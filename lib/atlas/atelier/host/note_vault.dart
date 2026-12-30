import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;

/// The notes of all the user's devices, on the computer that is their atelier.
/// It answers `/notes` as `atelier/notes.js` does: strokes and operations are
/// kept as they came, without being understood.
///
/// ```text
/// <note>.jsonl     what was sent, a batch by line, only added to
/// fichiers/        PDF and pictures, named after what's in them
/// ```
///
/// A batch is one line, so it's there or it isn't, whatever happens.
class NoteVault {
  new(this.folder) {
    _files.createSync(recursive: true);
  }

  final Directory folder;
  Directory get _files => Directory('${folder.path}/fichiers');

  static const _most = 2000;
  static final _uuid = RegExp(
    r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
  );
  static final _sha = RegExp(r'^[0-9a-f]{64}$');
  static const _kinds = {'add', 'erase', 'restore'};

  /// Those in use. The settings of all of them stay, the strokes don't.
  final _open = <String, _Note>{};
  late final Map<String, Map<String, dynamic>> _allMetas;

  /// All the notes are read once to know their settings: elsewhere, as it can
  /// be a year of them.
  late final Future<void> _ready = _readAll(folder.path)
      .then((metas) => _allMetas = metas);

  /// Nothing of this object goes to the other isolate.
  static Future<Map<String, Map<String, dynamic>>> _readAll(String path) =>
      Isolate.run(() => _metasIn(Directory(path)));

  /// One request of a device, or of this one: the same answers for both.
  Future<http.Response> exchange(
    String method,
    String path, {
    Map<String, String>? query,
    List<int>? body,
    String contentType = 'application/json',
  }) async {
    await _ready;
    try {
      final parts = path.split('/').skip(1).toList();
      if (parts.firstOrNull != 'notes')
        throw const _Refusal(404, 'Introuvable');
      if (parts.length == 1) return _json({'notes': _list()});
      final id = _idOf(parts[1]);
      return switch ((method, parts.skip(2).toList())) {
        ('POST', ['sync']) => _json(_receive(id, body ?? const [])),
        ('GET', ['sync']) => _json(
          _give(
            id,
            int.tryParse(query?['since'] ?? '') ?? 0,
            (int.tryParse(query?['limit'] ?? '') ?? 500).clamp(1, _most),
          ),
        ),
        ('PUT', ['assets', final sha]) when _sha.hasMatch(sha) => await _keep(
          id,
          sha,
          body ?? const [],
        ),
        ('GET', ['assets', final sha]) when _sha.hasMatch(sha) => await _asset(
          id,
          sha,
        ),
        _ => throw const _Refusal(404, 'Introuvable'),
      };
    } on _Refusal catch (e) {
      return _json({'detail': e.message}, e.code);
    }
  }

  static http.Response _json(Object? data, [int code = 200]) =>
      http.Response.bytes(
        utf8.encode(jsonEncode(data)),
        code,
        headers: const {'content-type': 'application/json'},
      );

  static String _idOf(Object? id) {
    final text = '${id ?? ''}'.toLowerCase();
    if (!_uuid.hasMatch(text)) {
      throw const _Refusal(422, 'Identifiant illisible.');
    }
    return text;
  }

  File _file(String id) => File('${folder.path}/$id.jsonl');

  static Map<String, Map<String, dynamic>> _metasIn(Directory folder) => {
    for (final file in folder.listSync().whereType<File>())
      if (file.uri.pathSegments.last case final name
          when name.endsWith('.jsonl') &&
              _uuid.hasMatch(name.substring(0, name.length - 6)))
        name.substring(0, name.length - 6): _Note.read(file).meta,
  };

  List<Object> _list() => [
    for (final MapEntry(:key, :value) in _allMetas.entries)
      {'id': key, 'meta': value},
  ];

  _Note _note(String id) {
    final note = _open.remove(id) ?? _Note.read(_file(id));
    // a year of notes doesn't stay in memory
    if (_open.length >= 4) _open.remove(_open.keys.first);
    return _open[id] = note;
  }

  _Note _known(String id) => _allMetas.containsKey(id)
      ? _note(id)
      : throw const _Refusal(404, 'Note inconnue.');

  /// A batch that comes twice changes nothing, and a stroke that's there is
  /// never written again. All of it is taken, or nothing.
  Map<String, Object?> _receive(String id, List<int> body) {
    const unreadable = _Refusal(422, 'Lot illisible.');
    final Object? read;
    try {
      read = jsonDecode(utf8.decode(body));
    } on FormatException {
      throw unreadable;
    }
    if (read is! Map) throw unreadable;
    final sentOps = read['ops'] ?? const [];
    final sentStrokes = read['strokes'] ?? const [], sent = read['meta'] ?? {};
    if (sentOps is! List || sentStrokes is! List || sent is! Map) {
      throw unreadable;
    }
    if (sentOps.length > _most || sentStrokes.length > _most) throw unreadable;

    final note = _note(id);
    final strokes = <String, String>{}, ops = <String, Map<String, Object?>>{};
    for (final stroke in sentStrokes) {
      final payload = stroke is Map ? stroke['payload'] : null;
      if (payload is! String || !_isBase64(payload)) {
        throw const _Refusal(422, 'Contenu du trait : base64 invalide.');
      }
      final stroke_ = _idOf((stroke as Map)['id']);
      if (!note.strokes.containsKey(stroke_)) strokes[stroke_] ??= payload;
    }
    for (final op in sentOps) {
      if (op is! Map ||
          !_kinds.contains(op['kind']) ||
          op['ts'] is! int ||
          (op['ts'] as int) < 0 ||
          op['device'] is! String ||
          (op['device'] as String).length > 100) {
        throw const _Refusal(422, 'Opération illisible.');
      }
      final stroke = _idOf(op['stroke_id']), opId = _idOf(op['id']);
      if (!note.strokes.containsKey(stroke) && !strokes.containsKey(stroke)) {
        // another device couldn't do it
        throw _Refusal(422, 'Trait inconnu dans cette note : $stroke.');
      }
      if (note.opIds.contains(opId)) continue;
      ops[opId] ??= {
        'id': opId,
        'ts': op['ts'],
        'device': op['device'],
        'kind': op['kind'],
        'stroke_id': stroke,
        'page_id': op['page_id'] == null ? null : _idOf(op['page_id']),
      };
    }
    // setting by setting, the newest wins; what's there stays if it's as old
    final meta = <String, dynamic>{};
    for (final MapEntry(:key, :value) in sent.entries) {
      if (value is! Map || !value.containsKey('v') || value['t'] is! int) {
        throw const _Refusal(422, 'Réglage illisible.');
      }
      final here = note.meta[key];
      if (here != null && (value['t'] as int) <= (here['t'] as int)) continue;
      meta['$key'] = {'v': value['v'], 't': value['t']};
    }
    final isNew = !_allMetas.containsKey(id);
    if (isNew || strokes.isNotEmpty || ops.isNotEmpty || meta.isNotEmpty) {
      note.add(_file(id), {
        if (strokes.isNotEmpty) 'strokes': strokes,
        if (ops.isNotEmpty) 'ops': ops.values.toList(),
        if (meta.isNotEmpty) 'meta': meta,
      });
      _allMetas[id] = note.meta;
    }
    return {
      'created_ops': ops.length,
      'created_strokes': strokes.length,
      'meta': note.meta,
    };
  }

  static bool _isBase64(String text) {
    try {
      base64.decode(text);
      return true;
    } on FormatException {
      return false;
    }
  }

  Map<String, Object?> _give(String id, int since, int limit) {
    final note = _known(id), from = since.clamp(0, note.ops.length);
    final to = (from + limit).clamp(0, note.ops.length);
    final strokes = <String, String>{};
    for (final op in note.ops.sublist(from, to)) {
      if (op['kind'] == 'erase') continue;
      final stroke = op['stroke_id'] as String;
      strokes[stroke] ??= note.strokes[stroke]!;
    }
    return {
      'ops': [
        for (var i = from; i < to; i++) {...note.ops[i], 'sync_seq': i + 1},
      ],
      'strokes': strokes,
      'meta': note.meta,
      'cursor': to == from ? since : to,
      'has_more': to < note.ops.length,
    };
  }

  Future<http.Response> _keep(String id, String sha, List<int> body) async {
    if ('${sha256.convert(body)}' != sha) {
      throw const _Refusal(422, 'L’empreinte ne correspond pas au contenu.');
    }
    final file = File('${_files.path}/$sha');
    if (!file.existsSync()) {
      final part = File(
        '${file.path}.${DateTime.now().microsecondsSinceEpoch}',
      );
      await part.writeAsBytes(body, flush: true);
      await part.rename(file.path);
    }
    final note = _note(id);
    if (!note.assets.contains(sha)) {
      note.add(_file(id), {
        'assets': [sha],
      });
      _allMetas[id] = note.meta;
    }
    return http.Response('', 204);
  }

  Future<http.Response> _asset(String id, String sha) async {
    final file = File('${_files.path}/$sha');
    if (!_known(id).assets.contains(sha) || !file.existsSync()) {
      throw const _Refusal(404, 'Fichier inconnu.');
    }
    return http.Response.bytes(
      await file.readAsBytes(),
      200,
      headers: const {'content-type': 'application/octet-stream'},
    );
  }
}

class const _Refusal(final int code, final String message) implements Exception;

class _Note {
  new();

  factory read(File file) {
    final note = _Note();
    if (!file.existsSync()) return note;
    final bytes = file.readAsBytesSync();
    for (final line in const LineSplitter().convert(
      utf8.decode(bytes, allowMalformed: true),
    )) {
      if (line.isEmpty) continue;
      try {
        note._take(jsonDecode(line) as Map<String, dynamic>);
      } on FormatException {
        continue; // the computer stopped in the middle: it was never answered
      }
    }
    if (bytes.isNotEmpty && bytes.last != 10) {
      file.writeAsBytesSync([10], mode: .append, flush: true);
    }
    return note;
  }

  final meta = <String, dynamic>{};
  final strokes = <String, String>{};
  final ops = <Map<String, dynamic>>[];
  final opIds = <String>{};
  final assets = <String>{};

  void add(File file, Map<String, dynamic> batch) {
    file.writeAsStringSync(
      '${jsonEncode(batch)}\n',
      mode: .append,
      flush: true,
    );
    _take(batch);
  }

  void _take(Map<String, dynamic> batch) {
    strokes.addAll((batch['strokes'] as Map? ?? const {}).cast());
    for (final op in (batch['ops'] as List? ?? const [])) {
      ops.add((op as Map).cast());
      opIds.add(op['id'] as String);
    }
    meta.addAll((batch['meta'] as Map? ?? const {}).cast());
    assets.addAll((batch['assets'] as List? ?? const []).cast());
  }
}
