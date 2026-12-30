import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:logging/logging.dart';
import 'package:path_provider/path_provider.dart';
import 'package:saber/atlas/atelier/host/shares.dart';
import 'package:saber/atlas/engine/board_engine.dart';
import 'package:saber/atlas/engine/board_server.dart';
import 'package:saber/atlas/sync/patient_request.dart';
import 'package:saber/data/file_manager/file_manager.dart';
import 'package:saber/data/prefs.dart';

/// One of the teacher's boards, shown among the notes.
class const Ardoise({
  required final String id,
  required final String name,

  /// The app's folder it's in: `/` or `/Maths/Analyse`.
  required final String folder,

  /// When the student last wrote on it.
  final DateTime? lastWorked,
});

enum TeacherState { ready, working, away }

/// What the teacher is doing, and on which board.
class const ArdoisePresence({
  required final TeacherState state,
  required final String boardId,
  required final String boardName,

  /// What the teacher says they're doing, or empty.
  final String phrase = '',

  /// Who they are, for people.
  final String teacher = 'Claude',
}) {
  factory fromJson(dynamic json) => ArdoisePresence(
    state: switch (json['etat']) {
      'attend' => .ready,
      'regarde' || 'prepare' => .working,
      _ => .away,
    },
    boardId: json['id'] as String,
    boardName: json['seance'] as String,
    phrase: json['phrase'] as String? ?? '',
    teacher: json['prof'] as String? ?? 'Claude',
  );

  String get label => switch (state) {
    .away => '$teacher n’est pas là',
    _ when phrase.isNotEmpty => phrase,
    .ready => '$teacher est prêt',
    .working => '$teacher travaille',
  };

  String get detail => state == .away ? 'L’appeler' : 'Sur « $boardName »';
}

/// A model Claude Code offers on the server, the same ones as with `/model`.
class const ClaudeModel({
  /// A short name like `opus` follows the newest version.
  required final String id,

  /// Its name, like `Opus 5.6`.
  required final String name,

  /// Whether a newer version replaced it.
  final bool isOlder = false,
}) {
  /// What is known without the server.
  static const basics = [
    ClaudeModel(id: 'haiku', name: 'Haiku'),
    ClaudeModel(id: 'sonnet', name: 'Sonnet'),
    ClaudeModel(id: 'opus', name: 'Opus'),
  ];

  String get use => switch (name.toLowerCase().split(' ').first) {
    'haiku' => 'Rapide et économe. Questions simples, petits exercices.',
    'sonnet' => 'Équilibré. Bien pour un cours normal.',
    'opus' => 'Très fort, consomme plus. Sujets difficiles.',
    'fable' => 'Le plus fort. Peut demander des crédits en plus.',
    _ => 'Nouveau modèle.',
  };
}

/// One conversation with the teacher on the server: there is one per board.
class const ClaudeSession({
  required final String boardId,
  final bool isRunning = false,
  final DateTime? since,
  final DateTime? lastUsed,

  /// How much of the conversation the model holds, in tokens.
  final int? contextUsed,
  final int? contextSize,

  /// Its name, like `Opus 5.6`.
  final String? model,
}) {
  factory fromJson(dynamic json) => ClaudeSession(
    boardId: json['cours'] as String,
    isRunning: json['marche'] == true,
    since: _date(json['depuis']),
    lastUsed: _date(json['vu']),
    contextUsed: (json['utilise'] as num?)?.round(),
    contextSize: (json['taille'] as num?)?.round(),
    model: json['modele'] as String?,
  );

  static DateTime? _date(dynamic time) =>
      time is num ? .fromMillisecondsSinceEpoch(time.round()) : null;

  /// From 0 to 1, or null when it isn't known.
  double? get contextShare => switch ((contextUsed, contextSize)) {
    (final used?, final size?) when size > 0 => (used / size).clamp(0, 1),
    _ => null,
  };
}

class const ClaudeStatus({
  required final ArdoisePresence presence,

  /// Whether the server can run sessions.
  final bool isInstalled = true,

  /// Whether the server is signed in to the user's Claude account.
  final bool isSignedIn = true,
  final List<ClaudeSession> sessions = const [],
}) {
  factory fromJson(dynamic json) => ClaudeStatus(
    presence: .fromJson(json['presence']),
    isInstalled: json['branche'] == true,
    isSignedIn: json['connecte'] == true,
    sessions: [
      for (final session in json['sessions'] as List) .fromJson(session),
    ],
  );

  ClaudeSession? get running {
    for (final session in sessions) {
      if (session.isRunning) return session;
    }
    return null;
  }
}

class const _Folder(final String id, final String name, final String? parent);

/// Something the user can read and act on.
class ArdoiseException implements Exception {
  const new(this.message);
  final String message;

  @override
  String toString() => message;
}

/// This device isn't authorised (yet, or any more).
class ArdoiseNotPaired extends ArdoiseException {
  const new() : super('Cet appareil n’est pas encore autorisé');
}

class ArdoiseOffline extends ArdoiseException {
  const new() : super('Il faut internet pour ça');
}

enum ArdoiseHallState { unknown, notPaired, offline, ready }

/// The boards, arranged in the same folders as the notes: those of the user's
/// server, or those of this device when they have none (see [hasServer]).
///
/// Folders are matched by name: the board in the server's folder "Maths" is in
/// the app's `/Maths`, on every device. The server's folders are created here,
/// and an app folder is created on the server once a board is put in it.
/// What was last seen is kept on disk, so boards stay listed without a network.
class ArdoiseHall extends ChangeNotifier {
  @visibleForTesting
  new({http.Client? client, Future<String?> Function()? readCookie})
    : _client = client ?? http.Client(),
      _readCookie = readCookie ?? _cookieOfWebView,
      _isFake = readCookie != null;

  static var instance = ArdoiseHall();

  static final _log = Logger('ArdoiseHall');
  static const _timeout = Duration(seconds: 10);
  static const _channel = MethodChannel('ardoise/web');

  final http.Client _client;
  final Future<String?> Function() _readCookie;
  final bool _isFake;

  /// Whether this device goes with a server, for what the user wants there.
  bool get isJoined => _isFake || stows.ardoiseUrl.value.isNotEmpty;

  /// Whether [what] is on that server too. On another computer, the user
  /// chooses it; a whole server has everything.
  bool shares(Share what) =>
      isJoined && (!isOnComputer || what.isIn(Share.chosen));

  /// Whether the boards are on a server, and not on this device.
  bool get hasServer => shares(.boards);

  /// Whether that server is another computer of the user, with the app open:
  /// see `AtelierHost`.
  bool get isOnComputer => isJoined && stows.atlasServerIsApp.value;

  /// Whether the server also prepares the home, and reads the agendas and the
  /// handwriting: `atelier/` in the repository.
  bool get hasWholeServer => isJoined && !isOnComputer;

  /// Who teaches there, for people.
  String get teacher => hasWholeServer ? 'Claude' : 'Le prof';

  var _state = ArdoiseHallState.unknown;
  ArdoiseHallState get state => _state;

  /// Whether there is a server that knows this device, as far as we can tell.
  bool get isPaired => switch (_state) {
    _ when !isJoined => false,
    .ready => true,
    .offline => _boards.isNotEmpty || !hasServer,
    .unknown || .notPaired => false,
  };

  List<_Folder> _folders = const [];
  List<Ardoise> _boards = const [];
  String? _openId;
  List<Ardoise> get boards => _boards;

  Future<void>? _refreshing;
  Directory? _cache;

  Uri get _server => Uri.parse(stows.ardoiseUrl.value);

  /// The page that authorises a device keeps its key in the web view.
  static Future<String?> _cookieOfWebView() async {
    if (Platform.isIOS) return null;
    if (stows.ardoiseUrl.value.isEmpty) return null;
    try {
      return await _channel.invokeMethod<String>('cookie', {
        'url': stows.ardoiseUrl.value,
      });
    } on MissingPluginException {
      return null;
    }
  }

  // ------------------------------------------------------------------ requests

  static Future<BoardServer> _engine() async {
    try {
      return await BoardEngine.instance.server;
    } on Exception catch (e, st) {
      _log.severe('The boards of this device are out of reach', e, st);
      throw const ArdoiseException('Les Ardoises ne s’ouvrent pas');
    }
  }

  Future<http.Response> _send(
    String path, {
    Map<String, String>? query,
    Object? body,

    /// The one that has the boards.
    bool? toServer,
  }) async {
    final Uri server;
    final Map<String, String> pass;
    if (toServer ?? hasServer) {
      final cookie = await _readCookie();
      if (cookie == null || cookie.isEmpty) throw const ArdoiseNotPaired();
      server = _server;
      pass = {'cookie': cookie, 'x-ardoise': '1'};
    } else {
      final engine = await _engine();
      server = engine.address;
      pass = {'x-ardoise-cle': engine.hallKey};
    }
    final url = server.replace(path: path, queryParameters: query);
    final headers = {
      ...pass,
      if (body != null) 'content-type': 'application/json',
    };
    final http.Response response;
    try {
      response =
          await (body == null
                  ? _client.get(url, headers: headers)
                  : _client.post(url, headers: headers, body: jsonEncode(body)))
              .timeout(_timeout);
    } on Exception {
      throw const ArdoiseOffline();
    }
    return switch (response.statusCode) {
      200 => response,
      401 || 403 => throw const ArdoiseNotPaired(),
      422 => throw ArdoiseException(utf8.decode(response.bodyBytes)),
      final code => throw ArdoiseException('Le serveur a répondu $code'),
    };
  }

  /// One request to a page of the server, and what it answers.
  Future<dynamic> call(
    String path, {
    Map<String, String>? query,
    Object? body,
  }) async {
    if (!isJoined) throw const ArdoiseNotPaired();
    final response = await _send(
      path,
      query: query,
      body: body,
      toServer: true,
    );
    return jsonDecode(utf8.decode(response.bodyBytes));
  }

  /// A large file of the server, as it comes. With [from], what comes after
  /// that many bytes.
  Future<http.ByteStream> download(String path, {int from = 0}) async {
    final cookie = await _readCookie();
    if (cookie == null || cookie.isEmpty) throw const ArdoiseNotPaired();
    final request = http.Request('GET', _server.replace(path: path))
      ..headers['cookie'] = cookie
      ..headers['x-ardoise'] = '1';
    if (from > 0) request.headers['range'] = 'bytes=$from-';
    final http.StreamedResponse response;
    try {
      response = await _client.send(request).timeout(_timeout);
    } on Exception {
      throw const ArdoiseOffline();
    }
    return switch (response.statusCode) {
      200 when from == 0 => response.stream,
      206 when from > 0 => response.stream,
      401 || 403 => throw const ArdoiseNotPaired(),
      final code => throw ArdoiseException('Le serveur a répondu $code'),
    };
  }

  /// One request to the account behind the board's server, for the notes.
  /// Throws only when there is no answer. A large file has the time it needs.
  Future<http.Response> exchange(
    String method,
    String path, {
    Map<String, String>? query,
    List<int>? body,
    String contentType = 'application/json',
  }) async {
    final cookie = await _readCookie().timeout(_timeout);
    if (cookie == null || cookie.isEmpty) {
      throw http.ClientException('Cet appareil n’est pas autorisé');
    }
    final request =
        http.Request(
            method,
            _server.replace(path: path, queryParameters: query),
          )
          ..headers['cookie'] = cookie
          ..headers['x-ardoise'] = '1'
          ..headers['content-type'] = contentType;
    if (body != null) request.bodyBytes = body;
    return sendPatiently(_client, request);
  }

  Future<void> _act(String action, Map<String, Object?> what) =>
      _send('/hall/action', body: {'quoi': action, ...what});

  // --------------------------------------------------------------------- state

  /// Asks the server what's new. Never throws: see [state].
  Future<void> refresh() =>
      _refreshing ??= _refresh().whenComplete(() => _refreshing = null);

  Future<void> _refresh() async {
    try {
      if (_state == .unknown) await _readCache();
      String? json;
      ArdoiseException? problem;
      if (isJoined) {
        try {
          json = await _ask('/hall/donnees', toServer: true);
          _readShares(json);
        } on ArdoiseException catch (e) {
          problem = e; // the boards may be on this device all the same
        }
      }
      if (!hasServer) json = await _ask('/hall/donnees');
      if (json != null) {
        // the folders of another place aren't gone
        final before = _isFromServer == hasServer
            ? _paths.values.toSet()
            : const <String>{};
        _isFromServer = hasServer;
        _read(json);
        await _mirrorFolders(before);
        await _writeCache(json);
      }
      if (problem != null) throw problem;
      _state = .ready;
    } on ArdoiseNotPaired {
      _state = .notPaired;
      if (hasServer) {
        _folders = const [];
        _boards = const [];
      }
    } on ArdoiseException catch (e) {
      _log.info('Boards not refreshed: $e');
      _state = .offline;
    } catch (e, st) {
      _log.warning('Boards not refreshed', e, st);
      _state = .offline;
    }
    notifyListeners();
  }

  Future<String> _ask(String path, {bool? toServer}) async =>
      utf8.decode((await _send(path, toServer: toServer)).bodyBytes);

  /// Whether what is listed was read on a server.
  bool? _isFromServer;

  /// What the server is, and what the user wants on it.
  void _readShares(String json) {
    if (_isFake) return;
    final data = jsonDecode(json) as Map;
    final isApp = data['sorte'] == 'app';
    if (stows.atlasServerIsApp.value != isApp) {
      stows.atlasServerIsApp.value = isApp;
    }
    if (data['partage'] case final List<dynamic> names) {
      Share.chosen = {
        for (final what in Share.values)
          if (names.contains(what.name)) what,
      };
    }
  }

  /// The server is another one, or none: nothing here comes from it any more.
  Future<void> forgetServer() async {
    await _refreshing;
    _state = .unknown;
    _folders = const [];
    _boards = const [];
    _openId = null;
    _models = null;
    _thumbnails.clear();
    final cache = await _cacheDirectory;
    for (final file in cache.listSync().whereType<File>()) {
      final name = file.uri.pathSegments.last;
      if (name == 'hall.json' || name.endsWith('.png')) await file.delete();
    }
    await refresh();
  }

  void _read(String json) {
    final data = jsonDecode(json) as Map<String, dynamic>;
    _folders = [
      for (final folder in data['dossiers'] as List)
        _Folder(folder['id'], _safeName(folder['nom']), folder['dans']),
    ];
    final paths = _paths;
    _openId = null;
    _boards = [
      for (final board in data['ardoises'] as List)
        Ardoise(
          id: board['id'],
          name: board['nom'],
          folder: paths[board['dans']] ?? '/',
          lastWorked: switch (board['fin']) {
            final num time => .fromMillisecondsSinceEpoch(time.round()),
            _ => null,
          },
        ),
    ];
    for (final board in data['ardoises'] as List) {
      if (board['ici'] == true) _openId = board['id'];
    }
  }

  /// A folder name that is one folder here, whatever the server says.
  static String _safeName(String name) {
    final safe = name.replaceAll(RegExp(r'[/\\:*?"<>|\x00-\x1f]'), '-').trim();
    return safe.replaceAll('.', '').isEmpty ? 'Dossier' : safe;
  }

  /// The app's path of every folder of the server, by id.
  Map<String, String> get _paths {
    final byId = {for (final folder in _folders) folder.id: folder};
    String pathOf(_Folder folder, [int depth = 0]) {
      final parent = byId[folder.parent];
      if (parent == null || depth > 50) return '/${folder.name}';
      return '${pathOf(parent, depth + 1)}/${folder.name}';
    }

    return {for (final folder in _folders) folder.id: pathOf(folder)};
  }

  String? _folderId(String path) {
    for (final MapEntry(:key, :value) in _paths.entries) {
      if (value == path) return key;
    }
    return null;
  }

  /// Makes the server's folders exist here, and removes the ones that were
  /// removed there if nothing is in them.
  Future<void> _mirrorFolders(Set<String> before) async {
    final now = _paths.values.toSet();
    for (final path in now) {
      if (!FileManager.isDirectory(path)) await FileManager.createFolder(path);
    }
    final gone = before.difference(now).toList()
      ..sort((a, b) => b.length.compareTo(a.length));
    for (final path in gone) {
      try {
        // not recursive: this fails when there's anything inside
        await Directory(FileManager.documentsDirectory + path).delete();
      } on FileSystemException {
        // it has notes, or is already gone
      }
    }
  }

  // --------------------------------------------------------------------- cache

  Future<Directory> get _cacheDirectory async => _cache ??= await Directory(
    '${(await getApplicationSupportDirectory()).path}/ardoise',
  ).create(recursive: true);

  Future<void> _readCache() async {
    try {
      final file = File('${(await _cacheDirectory).path}/hall.json');
      if (!file.existsSync()) return;
      _read(await file.readAsString());
      _isFromServer = hasServer;
      notifyListeners();
    } catch (e) {
      _log.info('No list of boards kept: $e');
    }
  }

  Future<void> _writeCache(String json) async {
    try {
      final file = File('${(await _cacheDirectory).path}/hall.json');
      await file.writeAsString(json);
    } catch (e) {
      _log.warning('List of boards not kept', e);
    }
  }

  final _thumbnails = <String, Future<File?>>{};

  /// A picture of [board], from the disk when it hasn't changed.
  Future<File?> thumbnail(Ardoise board) {
    final version = board.lastWorked?.millisecondsSinceEpoch ?? 0;
    final key = '${Uri.encodeComponent(board.id)}.$version.png';
    return _thumbnails[key] ??= _thumbnail(board, key);
  }

  Future<File?> _thumbnail(Ardoise board, String key) async {
    final directory = await _cacheDirectory;
    final file = File('${directory.path}/$key');
    if (file.existsSync()) return file;
    final prefix = key.substring(0, key.indexOf('.') + 1);
    final olds = [
      for (final old in directory.listSync().whereType<File>())
        if (old.uri.pathSegments.last case final name
            when name.endsWith('.png') &&
                Uri.decodeComponent(name)
                    .startsWith(Uri.decodeComponent(prefix)))
          old,
    ];
    try {
      final response = await _send('/hall/miniature', query: {'id': board.id});
      await file.writeAsBytes(response.bodyBytes);
      for (final old in olds) {
        await old.delete();
      }
      return file;
    } on ArdoiseException {
      _thumbnails.remove(key); // try again next time
      return olds.firstOrNull;
    }
  }

  // ------------------------------------------------------------------- actions

  List<Ardoise> boardsIn(String? folder) {
    final path = folder == null || folder.isEmpty ? '/' : folder;
    return [
      for (final board in _boards)
        if (board.folder == path) board,
    ]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
  }

  /// The server's folder for [path], created if needed. Null is the root.
  Future<String?> _ensureFolder(String? path) async {
    String? id;
    var current = '';
    for (final name in (path ?? '').split('/')) {
      if (name.isEmpty) continue;
      current += '/$name'; // ignore: use_string_buffers
      if (_folderId(current) == null) {
        await _act('dossier', {'nom': name, 'dans': id});
        await _refreshOrThrow();
      }
      id = _folderId(current);
      if (id == null)
        throw const ArdoiseException('Ce dossier est introuvable');
    }
    return id;
  }

  Future<void> _refreshOrThrow() async {
    await _refreshing; // one that started before the change
    await refresh();
    switch (_state) {
      case .ready:
        return;
      case .notPaired:
        throw const ArdoiseNotPaired();
      case .unknown || .offline:
        throw const ArdoiseOffline();
    }
  }

  /// Creates a board in [folder] and returns its id.
  Future<String> create(String name, String? folder) async {
    await _act('nouvelle', {'nom': name, 'dans': await _ensureFolder(folder)});
    await _refreshOrThrow();
    // a new board is the open one
    return _openId ?? (throw const ArdoiseException('Ardoise introuvable'));
  }

  // ------------------------------------------------------------ the teacher

  Future<ClaudeStatus> claude() async {
    if (!shares(.teacher)) throw const ArdoiseNotPaired();
    final response = await _send('/claude/sessions');
    return .fromJson(jsonDecode(utf8.decode(response.bodyBytes)));
  }

  List<ClaudeModel>? _models;

  /// What can be chosen: the server's list, or the basic names without it.
  Future<List<ClaudeModel>> claudeModels() async {
    try {
      final list = await call('/claude/modeles') as List;
      final models = [
        for (final model in list.cast<Map<String, dynamic>>())
          ClaudeModel(
            id: model['valeur'] as String,
            name: model['nom'] as String,
            isOlder: model['ancien'] == true,
          ),
      ];
      if (models.isNotEmpty) _models = models;
    } on ArdoiseException {
      // offline: the last list will do
    }
    return _models ?? ClaudeModel.basics;
  }

  /// Opens the board [id] and calls the teacher there. They go on with the
  /// conversation about that board, unless it has to be [fresh]. The [model]
  /// is for a conversation that begins.
  Future<void> callClaude(
    String id, {
    bool fresh = false,
    ClaudeModel? model,
  }) async {
    await open(id);
    await _send(
      fresh ? '/claude/relancer' : '/claude/lancer',
      body: {'modele': ?model?.id},
    );
  }

  Future<void> closeClaude() => _send('/claude/fermer', body: const {});

  Future<void> deleteClaude(String id) =>
      _send('/claude/supprimer', body: {'cours': id});

  /// Puts [id] on every screen, for the teacher too.
  Future<void> open(String id) => _act('ouvrir', {'id': id});

  Future<void> move(Ardoise board, String folder) async {
    await _act('ranger', {
      'type': 'ardoise',
      'id': board.id,
      'dans': await _ensureFolder(folder),
    });
    await _refreshOrThrow();
  }

  Future<void> rename(Ardoise board, String name) async {
    await _act('renommer', {'type': 'ardoise', 'id': board.id, 'nom': name});
    await _refreshOrThrow();
  }

  /// Renames a folder here and on the server, or nowhere.
  Future<void> renameFolder(String path, String newName) async {
    path = _normalise(path);
    if (_folderId(path) case final id?) {
      await _act('renommer', {'type': 'dossier', 'id': id, 'nom': newName});
    }
    await FileManager.renameDirectory(path, newName);
    unawaited(refresh());
  }

  /// Deletes a folder with its notes. Its boards move to the folder above.
  Future<void> deleteFolder(String path) async {
    path = _normalise(path);
    if (_folderId(path) case final id?) await _act('defaire', {'id': id});
    await FileManager.deleteDirectory(path);
    unawaited(refresh());
  }

  static String _normalise(String path) =>
      '/${path.split('/').where((name) => name.isNotEmpty).join('/')}';

  // ------------------------------------------------------------------ teacher

  /// Whether the teacher is there, or null when nobody can tell.
  Future<ArdoisePresence?> presence() async {
    try {
      final response = await _send('/presence');
      return ArdoisePresence.fromJson(
        jsonDecode(utf8.decode(response.bodyBytes)),
      );
    } catch (e) {
      _log.fine('Presence unknown: $e');
      return null;
    }
  }

  // ------------------------------------------------------------------- devices

  /// A link that authorises one more device, once, for 10 minutes.
  Future<({String url, String svg})> pairingLink() async {
    final json = jsonDecode(
      (await _send('/appareils/lien', body: {}, toServer: true)).body,
    );
    return (url: json['url'] as String, svg: json['svg'] as String);
  }
}
