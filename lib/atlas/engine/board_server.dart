import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:logging/logging.dart';
import 'package:saber/atlas/atelier/host/host_copies.dart';
import 'package:saber/atlas/engine/board_store.dart';

/// Answers the board's page on this device the way the server of a teacher
/// does, so that the page and the app are the same with and without a server.
///
/// It only listens to this device. As every app of the device could call it,
/// it also asks for a key: [boardKey] for what the page needs, [hallKey] for
/// the rest. The page runs scripts a model wrote: they never get [hallKey].
class BoardServer {
  new({required this.store, required this.asset, this.preferredPort = 47420});

  final BoardStore store;

  /// A file of the page (`web/…`) or of the drawing tools (`outils/…`).
  final Future<Uint8List?> Function(String path) asset;

  /// The page keeps the place on every board under its address: a port that
  /// stays the same keeps them.
  final int preferredPort;

  static final _log = Logger('BoardServer');

  final boardKey = _newKey(), hallKey = _newKey();
  HttpServer? _http;
  Timer? _pulse;
  final _screens = <HttpResponse>{};

  static String _newKey() => base64UrlEncode([
    for (var i = 0; i < 18; i++) Random.secure().nextInt(256),
  ]);

  Uri get address => Uri(scheme: 'http', host: _host, port: _http!.port);
  static const _host = '127.0.0.1';

  Future<void> start() async {
    if (_http != null) return;
    final loopback = InternetAddress.loopbackIPv4;
    try {
      _http = await HttpServer.bind(loopback, preferredPort);
    } on SocketException {
      _http = await HttpServer.bind(loopback, 0);
    }
    _http!.listen(_answer, onError: (Object e) => _log.warning('Lost', e));
    _pulse = Timer.periodic(
      const Duration(seconds: 20),
      (_) => _sayAll(': \n\n'),
    );
  }

  Future<void> stop() async {
    _pulse?.cancel();
    final http = _http;
    _http = null;
    _screens.clear();
    await http?.close(force: true);
  }

  // -------------------------------------------------------------- the screens

  void _sayAll(String text) {
    final bytes = utf8.encode(text);
    for (final screen in _screens.toList()) {
      screen.add(bytes);
    }
  }

  /// Every screen has to ask again.
  void hangUp() {
    for (final screen in _screens.toList()) {
      unawaited(screen.close().then((_) {}, onError: (_) {}));
    }
  }

  /// What recognises the [journal]: a device that has the same beginning only
  /// needs the rest.
  static String seal(List<Map<String, dynamic>> journal, [int? length]) {
    final entries = journal.take(length ?? journal.length);
    final text = entries.map((entry) => '${jsonEncode(entry)}\n').join();
    return '${sha256.convert(utf8.encode(text))}'.substring(0, 24);
  }

  /// How many entries of the board [id] a device has [kept], from what it says
  /// of all of them: `id~length~seal,…`.
  static int alreadyThere(
    String? kept,
    String id,
    List<Map<String, dynamic>> journal,
  ) {
    for (final one in (kept ?? '').split(',')) {
      final [of, ...rest] = one.split('~');
      if (of != id || rest.length != 2) continue;
      final length = int.tryParse(rest[0]) ?? 0;
      final isSame =
          length > 0 &&
          length <= journal.length &&
          seal(journal, length) == rest[1];
      return isSame ? length : 0;
    }
    return 0;
  }

  void _tell(String event, Object? data) =>
      _sayAll('event: $event\ndata: ${jsonEncode(data)}\n\n');

  /// What the student sees of the teacher: `absent`, `regarde`, `prepare` or
  /// `attend`, and a sentence on what it's doing.
  void show(String state, [String phrase = '']) {
    if (state == _state && phrase == _phrase) return;
    _state = state;
    _phrase = phrase;
    _tell('etat', {'etat': state, 'phrase': phrase});
  }

  var _state = 'absent', _phrase = '';
  Map<String, Object?> get presence => {
    'etat': _state,
    'phrase': _phrase,
    'prof': _teacher,
    'id': store.open?.id ?? '',
    'seance': store.open?.name ?? '',
  };
  String get phrase => _phrase;

  /// The student sent something, on the board that's open.
  void Function(Board board)? onSent;

  /// Whether the student can call the teacher from the board, and how it's
  /// named there.
  var isCallable = false;
  static const _teacher = 'Le prof';

  /// Another board is on the screen.
  void Function(Board board)? onOpened;

  /// Something of the teacher on [board], for the screens too.
  void write(Board board, Iterable<Map<String, dynamic>> entries) {
    final added = board.add(entries);
    if (board.id != store.open?.id) return;
    for (final entry in added) _tell('entree', entry);
  }

  void showProgramme(Map<String, Object?>? programme) =>
      _tell('programme', programme);

  /// What has to be known for the course of a board, if it's written.
  Map<String, Object?>? Function(Board board)? programmeOf;

  void _open(String id) {
    if (store.open?.id == id) {
      store.openBoard(id);
      return;
    }
    _opened(store.openBoard(id));
  }

  void _opened(Board board) {
    show('absent');
    _tell('changement', const <String, Object?>{});
    onOpened?.call(board);
  }

  // -------------------------------------------------------------- the requests

  static const _types = {
    'html': 'text/html; charset=utf-8',
    'js': 'text/javascript; charset=utf-8',
    'mjs': 'text/javascript; charset=utf-8',
    'css': 'text/css; charset=utf-8',
    'woff2': 'font/woff2',
    'png': 'image/png',
    'jpg': 'image/jpeg',
    'jpeg': 'image/jpeg',
    'webp': 'image/webp',
    'gif': 'image/gif',
    'svg': 'image/svg+xml',
    'txt': 'text/plain; charset=utf-8',
    'wasm': 'application/wasm',
    'webmanifest': 'application/manifest+json',
  };

  /// A script of a board may only reach what the board itself needs.
  static String policyFor(Uri address) {
    const routes = [
      'eleve', 'avance', 'present', 'flux', 'journal', 'calcul', 'calculs', //
      'fichiers/', 'outils/libs/', 'web/', 'ouvrir', 'copies/une',
    ];
    final host = address.authority;
    return "connect-src ${routes.map((r) => '$host/$r').join(' ')} data: blob:; "
        "frame-src 'none'; object-src 'none'; worker-src blob:; "
        "form-action 'none'; base-uri 'none'";
  }

  Future<void> _answer(HttpRequest request) async {
    final response = request.response;
    try {
      response.headers
        ..set('cache-control', 'no-cache')
        ..set('x-content-type-options', 'nosniff')
        ..set('x-frame-options', 'DENY')
        ..set('referrer-policy', 'no-referrer');
      await _route(request);
    } on BoardRefusal catch (e) {
      await reply(response, e.message, status: 422);
    } on FormatException {
      await reply(response, 'Illisible', status: 400);
    } on Exception catch (e, st) {
      _log.warning('${request.method} ${request.uri.path}', e, st);
      await reply(response, 'Erreur', status: 500);
    }
  }

  static Future<void> reply(
    HttpResponse response,
    Object body, {
    int status = 200,
    String type = 'txt',
  }) async {
    try {
      response
        ..statusCode = status
        ..headers.set('content-type', _types[type] ?? type)
        ..add(body is List<int> ? body : utf8.encode(body as String));
      await response.close();
    } on Exception {
      // it went away: a page that closes
    } on StateError {
      // the answer had begun
    }
  }

  /// A whole course is several MB: it's made smaller on the way.
  static Future<void> json(HttpRequest request, Object? data) {
    List<int> body = utf8.encode(jsonEncode(data));
    final accepted = request.headers.value('accept-encoding') ?? '';
    if (body.length > 2000 && accepted.contains('gzip')) {
      body = gzip.encode(body);
      request.response.headers.set('content-encoding', 'gzip');
    }
    return reply(request.response, body, type: 'application/json');
  }

  static Future<Map<String, dynamic>> _body(HttpRequest request) async {
    const most = 20 * 1000 * 1000;
    final bytes = BytesBuilder(copy: false);
    await for (final part in request) {
      bytes.add(part);
      if (bytes.length > most) throw const FormatException('too large');
    }
    final text = utf8.decode(bytes.takeBytes());
    return switch (text.isEmpty ? const {} : jsonDecode(text)) {
      final Map<String, dynamic> body => body,
      _ => const {},
    };
  }

  Future<void> _route(HttpRequest request) async {
    final response = request.response, uri = request.uri;
    final path = uri.path, query = uri.queryParameters;
    Future<void> refuse() => reply(response, 'Refusé', status: 403);

    // another site that names itself after this address, or posts to it
    if (request.headers.value('host') != address.authority) return refuse();
    final origin = request.headers.value('origin');
    if (origin != null && origin != address.origin) return refuse();

    if (request.method == 'GET' &&
        (path.startsWith('/web/') || path.startsWith('/outils/libs/')))
      return _sendAsset(response, path.substring(1));
    if (path.startsWith('/hall/') || path == '/presence') {
      if (request.headers.value('x-ardoise-cle') != hallKey) return refuse();
    } else if (query['cle'] != boardKey) {
      return refuse();
    }
    return answerDevice(request, address: address);
  }

  /// What the page and the app ask, of this device or of another one that was
  /// let in: see `HostDoor`, which knows it under [address]. Its page is of the
  /// [version] it may have kept.
  Future<void> answerDevice(
    HttpRequest request, {
    required Uri address,
    String? version,
    bool callsTeacher = true,
  }) async {
    final response = request.response, uri = request.uri;
    final path = uri.path, query = uri.queryParameters;
    final isGet = request.method == 'GET', isPost = request.method == 'POST';
    if (isPost && path == '/hall/action') {
      _act(await _body(request));
      return json(request, const <String, Object?>{});
    }
    if (isGet && path == '/hall/donnees')
      return json(request, {'sorte': 'app', ...store.hall()});
    if (isGet && path == '/presence') return json(request, presence);
    if (path.startsWith('/hall/')) {
      return reply(response, 'Introuvable', status: 404);
    }
    if (isGet && path == '/') {
      response.headers.set('content-security-policy', policyFor(address));
      if (version == null) return _sendAsset(response, 'web/index.html');
      final page = utf8.decode((await asset('web/index.html'))!);
      return reply(
        response,
        HostCopies.versionedPage(page, version),
        type: 'html',
      );
    }
    if (isPost && path == '/ouvrir') {
      final id = (await _body(request))['id'];
      store.board('$id');
      _open('$id');
      return reply(response, 'ok');
    }
    final board = store.open;
    if (board == null) {
      return reply(response, 'Aucune Ardoise ouverte', status: 404);
    }
    if (isGet && path == '/flux') {
      return _follow(response, board, kept: query['garde'], version: version);
    }
    if (isGet && path == '/journal') {
      if (query['id'] != board.id) {
        return reply(response, 'Une autre Ardoise est ouverte', status: 409);
      }
      final from = int.tryParse(query['de'] ?? '') ?? 0;
      final to = int.tryParse(query['a'] ?? '') ?? board.journal.length;
      return json(request, board.journal.take(to).skip(from).toList());
    }
    if (isGet && path.startsWith('/fichiers/')) {
      return _sendPicture(response, uri.pathSegments, query['seance']);
    }
    if (isPost && path == '/eleve') {
      final body = await _body(request);
      _receive(body, callsTeacher: callsTeacher);
      return reply(response, 'ok');
    }
    if (isPost && path == '/avance') {
      _advance(await _body(request));
      return reply(response, 'ok');
    }
    if (isPost && path == '/present') {
      store.beat();
      _tell('temps', store.times());
      return reply(response, 'ok');
    }
    return reply(response, 'Introuvable', status: 404);
  }

  Future<void> _sendAsset(HttpResponse response, String path) async {
    final bytes = path.split('/').contains('..') ? null : await asset(path);
    if (bytes == null) return reply(response, 'Introuvable', status: 404);
    return reply(response, bytes, type: path.split('.').last);
  }

  Future<void> _sendPicture(
    HttpResponse response,
    List<String> segments,
    String? id,
  ) async {
    final board = id == null ? store.open! : store.board(id);
    final name = segments.last;
    final file = File('${board.folder.path}/fichiers/$name');
    // a name, not a path
    if (segments.length != 2 ||
        name.contains(RegExp(r'[/\\:]')) ||
        name.startsWith('.') ||
        !file.existsSync()) {
      return reply(response, 'Introuvable', status: 404);
    }
    response.headers.set('content-security-policy', 'sandbox');
    return reply(
      response,
      await file.readAsBytes(),
      type: name.split('.').last.toLowerCase(),
    );
  }

  void _act(Map<String, dynamic> what) {
    switch (what['quoi']) {
      case 'ouvrir':
        store.board('${what['id']}');
        _open('${what['id']}');
      case 'nouvelle':
        _opened(store.create(what['nom'], folder: what['dans']));
      default:
        store.act(what);
    }
  }

  void _receive(Map<String, dynamic> body, {bool callsTeacher = true}) {
    // written just before another board opened: it belongs to its own
    final id = body['seance'];
    final board = store.exists(id) ? store.board(id as String) : store.open!;
    final added = board.receive(body['entrees'], from: body['cid']);
    if (board.id != store.open?.id) return;
    for (final entry in added) _tell('entree', entry);
    if (added.any((entry) => Board.wakes(entry))) {
      _tell('etat', {'etat': _state, 'phrase': _phrase});
      if (callsTeacher) return onSent?.call(board);
      show('absent', 'Le prof reste sur ton PC');
    }
  }

  void _advance(Map<String, dynamic> body) {
    final board = store.open!;
    final id = body['id'], step = (body['n'] as num?)?.toInt() ?? 0;
    if (id is! String) return;
    if (body['seance'] != null && body['seance'] != board.id) return;
    board.advance(
      id,
      step,
      isDone: body['fini'] == true,
      places: body['places'] as Map?,
    );
    if (body['suite'] == true) {
      _tell('avance', {'cid': body['cid'], 'id': id, 'n': step});
    }
  }

  /// What a page that opens needs, then everything new as it comes.
  Future<void> _follow(
    HttpResponse response,
    Board board, {
    String? kept,
    String? version,
  }) async {
    final course = store.courseOf(board.id);
    final total = board.journal.length;
    // the page of this device keeps no copies
    final there = version == null
        ? 0
        : alreadyThere(kept, board.id, board.journal);
    response
      ..bufferOutput = false
      ..headers.set('content-type', 'text/event-stream')
      ..add(
        utf8.encode(
          'event: depart\ndata: ${jsonEncode({
            'seance': board.name,
            'id': board.id,
            'tailles': const <String, Object?>{},
            'la': there,
            if (version != null) ...{'version': version, 'sceau': seal(board.journal)},
            'total': total,
            // a long one is asked for apart
            'journal': total - there < 60 ? board.journal.sublist(there) : null,
            'avances': board.steps,
            'etat': _state,
            'phrase': _phrase,
            'appelable': isCallable,
            'prof': _teacher,
            'temps': store.times(),
            'programme': programmeOf?.call(board),
            'jour': const <Object?>[],
            'cours': {'nom': course.name, 'dossier': course.course},
          })}\n\n',
        ),
      );
    _screens.add(response);
    try {
      await response.done;
    } on Exception {
      // the page closed
    } finally {
      _screens.remove(response);
    }
  }
}
