import 'dart:convert';
import 'dart:io';
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:logging/logging.dart';
import 'package:path_provider/path_provider.dart';
import 'package:saber/atlas/calc/ink_scan.dart';
import 'package:saber/atlas/signs/ink_signs.dart';
import 'package:saber/data/editor/editor_core_info.dart';
import 'package:saber/data/file_manager/file_manager.dart';
import 'package:saber/pages/editor/editor.dart';

/// A title or a framed formula of a note, as it was written.
typedef Written = ({String strokeId, int level, List<List<Offset>> ink});

/// What a note brings to the summary of its course.
typedef NoteSummary = ({
  String path,
  List<Written> titles,
  List<Written> frames,
});

/// Reads the titles and framed formulas of the notes of a folder.
///
/// It comes from the notes themselves, so every device gets the same; what
/// was read is kept until the note changes.
class SignsIndex {
  @visibleForTesting
  new({this._directory});
  static var instance = SignsIndex();
  static final _log = Logger('SignsIndex');

  final Directory? _directory;
  final _known = <String, ({int time, NoteSummary summary})>{};

  /// The frames the user doesn't want: blocks of a diagram, mostly.
  final _hidden = <String>{};
  Future<void>? _loading;

  Future<File> get _file async {
    final directory =
        _directory ??
        Directory('${(await getApplicationSupportDirectory()).path}/ardoise');
    await directory.create(recursive: true);
    return File('${directory.path}/signes.json');
  }

  Future<void> _load() => _loading ??= () async {
    try {
      final file = await _file;
      if (!file.existsSync()) return;
      final json = jsonDecode(await file.readAsString()) as Map;
      _hidden.addAll((json['caches'] as List).cast());
      for (final MapEntry(key: path, :value)
          in (json['notes'] as Map).entries) {
        _known[path as String] = (
          time: value['t'] as int,
          summary: (
            path: path,
            titles: _writtenFrom(value['titres']),
            frames: _writtenFrom(value['cadres']),
          ),
        );
      }
    } catch (e, st) {
      _log.warning('Index not read', e, st);
    }
  }();

  static List<Written> _writtenFrom(dynamic json) => [
    for (final item in json as List)
      (
        strokeId: item['id'] as String,
        level: item['n'] as int,
        ink: [
          for (final points in (item['e'] as List).cast<List<dynamic>>())
            [
              for (var i = 0; i + 1 < points.length; i += 2)
                Offset(
                  (points[i] as num).toDouble(),
                  (points[i + 1] as num).toDouble(),
                ),
            ],
        ],
      ),
  ];

  static List<Object?> _writtenTo(List<Written> list) => [
    for (final (:strokeId, :level, :ink) in list)
      {
        'id': strokeId,
        'n': level,
        'e': [
          for (final points in ink)
            [
              for (final p in points) ...[p.dx.round(), p.dy.round()],
            ],
        ],
      },
  ];

  /// The save that is running: two at once would write the same file.
  @visibleForTesting
  Future<void> saving = .value();

  Future<void> _save() => saving = saving.then((_) async {
    try {
      final file = await _file;
      final next = File('${file.path}.part');
      await next.writeAsString(
        jsonEncode({
          'caches': _hidden.toList(),
          'notes': {
            for (final MapEntry(key: path, :value) in _known.entries)
              path: {
                't': value.time,
                'titres': _writtenTo(value.summary.titles),
                'cadres': _writtenTo(value.summary.frames),
              },
          },
        }),
      );
      await next.rename(file.path);
    } catch (e, st) {
      _log.warning('Index not kept', e, st);
    }
  });

  Future<void> hide(String strokeId) async {
    _hidden.add(strokeId);
    await _save();
  }

  /// The summaries of the notes in [folder], one after the other.
  Stream<NoteSummary> read(String folder) async* {
    await _load();
    final paths = [
      for (final path in await FileManager.getAllFiles())
        if (path.startsWith(folder == '/' ? '/' : '$folder/')) path,
    ]..sort();
    var hasNew = false;
    for (final path in paths) {
      final file = path + Editor.extension;
      if (!FileManager.doesFileExist(file)) continue;
      final time = FileManager.lastModified(file).millisecondsSinceEpoch;
      var known = _known[path];
      if (known == null || known.time != time) {
        try {
          known = (time: time, summary: await _summaryOf(path));
        } catch (e, st) {
          _log.warning('Note not read', e, st);
          continue;
        }
        _known[path] = known;
        hasNew = true;
      }
      final (:titles, :frames, path: _) = known.summary;
      if (titles.isEmpty && frames.isEmpty) continue;
      yield (
        path: path,
        titles: titles,
        frames: [
          for (final frame in frames)
            if (!_hidden.contains(frame.strokeId)) frame,
        ],
      );
    }
    if (hasNew) await _save();
  }

  static Future<NoteSummary> _summaryOf(String path) async {
    final note = await EditorCoreInfo.loadFromFilePath(path);
    try {
      final titles = <Written>[], frames = <Written>[];
      // On an infinite sheet writing goes from one tile to the next.
      for (final pages
          in note.isCanvas ? [note.pages] : note.pages.map((p) => [p])) {
        final signs = InkScan<InkSign>(findInkSigns, (sign) => sign.id);
        await signs.update(pages);
        for (final sign in signs.found) {
          final written = (
            strokeId: sign.id,
            level: sign is InkTitle ? sign.level : 0,
            ink: [for (final stroke in sign.strokes) stroke.points],
          );
          if (sign is InkTitle) titles.add(written);
          if (sign is InkFrame) frames.add(written);
        }
      }
      return (path: path, titles: titles, frames: frames);
    } finally {
      note.dispose();
    }
  }
}
