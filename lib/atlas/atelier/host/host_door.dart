import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:logging/logging.dart';
import 'package:qr/qr.dart';
import 'package:saber/atlas/atelier/host/devices.dart';
import 'package:saber/atlas/atelier/host/host_copies.dart';
import 'package:saber/atlas/atelier/host/host_home.dart';
import 'package:saber/atlas/atelier/host/host_teacher.dart';
import 'package:saber/atlas/atelier/host/note_vault.dart';
import 'package:saber/atlas/atelier/host/shares.dart';
import 'package:saber/atlas/cards/cards.dart';
import 'package:saber/atlas/engine/board_server.dart';
import 'package:saber/atlas/engine/board_store.dart';
import 'package:saber/atlas/sync/atlas_sync_service.dart';

/// Where the user's other devices come in on this computer. It only listens to
/// this computer: Tailscale brings them, over https. They ask what they would
/// ask of `atelier/serveur.js`, and what isn't here is refused.
///
/// A device has a cookie, that no script can read. A board runs scripts that a
/// model wrote: the policy of its page only lets them reach the board.
class HostDoor {
  new({
    required this.boards,
    required this.devices,
    required this.vault,
    required this.onCame,
    required this.newLink,
    HostTeacher? teacher,
    this.ports = const [47421, 47422, 47423, 0],
  }) : teacher = teacher ?? HostTeacher(boards) {
    copies = HostCopies(boards);
  }

  final BoardServer boards;
  final HostDevices devices;
  final NoteVault vault;
  final HostTeacher teacher;
  late final HostCopies copies;
  static const home = HostHome();

  /// A new device was authorised.
  final void Function() onCame;
  final Uri Function() newLink;

  /// The one that Tailscale knows stays the same, if it's free.
  final List<int> ports;

  static final _log = Logger('HostDoor');

  HttpServer? _http;
  int get port => _http!.port;

  /// Under which the devices know this computer. Until it's known, only
  /// whether it's an atelier can be asked.
  Uri? address;

  Timer? _soon;

  Future<void> open() async {
    for (final port in ports) {
      try {
        _http = await HttpServer.bind(InternetAddress.loopbackIPv4, port);
        break;
      } on SocketException {
        if (port == ports.last) rethrow;
      }
    }
    _http!.listen(_answer, onError: (Object e) => _log.warning('Lost', e));
  }

  Future<void> close() async {
    _soon?.cancel();
    final http = _http;
    _http = null;
    await http?.close(force: true);
  }

  /// Ends what is being followed: a device that was removed has to ask again.
  void hangUp() => boards.hangUp();

  Future<void> _answer(HttpRequest request) async {
    final response = request.response;
    try {
      response.headers
        ..set('cache-control', 'no-cache')
        ..set('x-content-type-options', 'nosniff')
        ..set('x-frame-options', 'DENY')
        ..set('cross-origin-opener-policy', 'same-origin')
        ..set('referrer-policy', 'no-referrer');
      await _route(request);
    } on BoardRefusal catch (e) {
      await BoardServer.reply(response, e.message, status: 422);
    } on FormatException {
      await BoardServer.reply(response, 'Illisible', status: 400);
    } catch (e, st) {
      _log.warning('${request.method} ${request.uri.path}', e, st);
      await BoardServer.reply(response, 'Erreur', status: 500);
    }
  }

  /// What a board and its copies are, without anybody's work in it.
  static bool _isPublic(String path) =>
      path.startsWith('/web/') || path.startsWith('/outils/libs/');

  static const _pages = {'/hall', '/claude'};

  Future<void> _route(HttpRequest request) async {
    final response = request.response, uri = request.uri, path = uri.path;
    final isGet = request.method == 'GET', isPost = request.method == 'POST';
    Future<void> refuse([String why = 'Refusé']) =>
        BoardServer.reply(response, why, status: 403);
    Future<void> give(Object? data) => BoardServer.json(request, data);

    if (isGet && path == '/atelier') {
      return give({'sorte': 'app', 'nom': Platform.localHostname});
    }
    final address = this.address;
    if (address == null || request.headers.value('host') != address.authority) {
      return refuse();
    }
    final origin = request.headers.value('origin');
    if (origin != null && origin != address.origin) return refuse();

    if (isGet && _isPublic(path)) return copies.sendAsset(response, path);
    if (isGet && path == '/sw.js') return copies.sendWorker(response, address);
    if (path == '/entrer') {
      if (isGet) return copies.sendAsset(response, '/web/entrer.html');
      if (!isPost) return refuse();
      final code = (await _body(request, 10000))['code'];
      final cookie = devices.enter(
        code,
        request.headers.value('user-agent') ?? '',
      );
      if (cookie == null) return refuse('Ce code a expiré ou a déjà servi.');
      response.headers.set('set-cookie', cookie);
      onCame();
      return BoardServer.reply(response, 'ok');
    }

    final device = devices.who(request.headers.value('cookie'));
    if (device == null) {
      if (request.headers.value('sec-fetch-mode') != 'navigate') {
        return refuse();
      }
      return copies.sendAsset(response, '/web/entrer.html', status: 403);
    }

    if (isGet && _pages.contains(path)) {
      // the app opens its own pages instead
      return BoardServer.reply(response, _done, type: 'html');
    }
    if (isGet && path == '/hall/donnees') {
      // always: this is how a device knows what to ask for
      return give({
        'sorte': 'app',
        'partage': [for (final what in _shared) what.name],
        ...Share.boards.isIn(_shared)
            ? boards.store.hall()
            : const {'dossiers': <Object>[], 'ardoises': <Object>[]},
      });
    }
    if (path == '/notes' || path.startsWith('/notes/')) {
      _need(.notes);
      return _notes(request);
    }
    if (path == '/copies' || path.startsWith('/copies/')) {
      _need(.boards);
      return isGet ? copies.answer(request, address) : refuse();
    }
    if (isPost && path == '/appareils/lien') {
      final link = '${newLink()}';
      return give({'url': link, 'svg': qrOf(link)});
    }
    if (path.startsWith('/claude/')) {
      _need(.teacher);
      return give(
        await teacher.answer(
          path.substring('/claude/'.length),
          isPost ? await _body(request, 12000000) : const {},
        ),
      );
    }
    if (path.startsWith('/accueil/')) {
      final body = isPost ? await _body(request, 12000000) : null;
      return give(await home.answer(path, body, _need, uri.queryParameters));
    }
    switch (path) {
      case '/soul':
        _need(.teacher);
        final body = isPost ? await _body(request, 100000) : null;
        return give(await teacher.soul(body));
      case '/cartes/echange' when isPost:
        _need(.cards);
        final body = await _body(request, 12000000);
        return give(
          await Cards.instance.exchange(
            body['cartes'] as List? ?? const [],
            body['essais'] as List? ?? const [],
          ),
        );
    }
    _need(.boards);
    return boards.answerDevice(
      request,
      address: address,
      callsTeacher: Share.teacher.isIn(_shared),
      version: await copies.version,
    );
  }

  static Set<Share> get _shared => Share.chosen;

  /// Refuses what the user keeps on this computer. The device may not know yet.
  static void _need(Share what) {
    if (what.isIn(_shared)) return;
    throw const BoardRefusal(
      'Ton PC ne partage pas ça. Tu peux le changer sur ton PC : '
      'Paramètres, « Ton atelier ».',
    );
  }

  static const _done =
      '<!DOCTYPE html><html lang="fr"><meta charset="utf-8">'
      '<meta name="viewport" content="width=device-width, initial-scale=1">'
      '<title>Ardoise</title><body style="font:18px/1.5 system-ui;'
      'margin:15vh auto;max-width:26em;padding:0 24px"><h1>C’est relié</h1>'
      '<p>Ouvre maintenant l’app Ardoise sur cet appareil.</p>';

  static Future<Uint8List> _bytes(HttpRequest request, int most) async {
    final bytes = BytesBuilder(copy: false);
    await for (final part in request) {
      bytes.add(part);
      if (bytes.length > most) throw const FormatException('too large');
    }
    return bytes.takeBytes();
  }

  static Future<Map<String, dynamic>> _body(
    HttpRequest request,
    int most,
  ) async {
    final text = utf8.decode(await _bytes(request, most));
    return switch (text.isEmpty ? const {} : jsonDecode(text)) {
      final Map<String, dynamic> body => body,
      _ => const {},
    };
  }

  Future<void> _notes(HttpRequest request) async {
    final isRead = request.method == 'GET';
    final answer = await vault.exchange(
      request.method,
      request.uri.path,
      query: request.uri.queryParameters,
      body: isRead ? null : await _bytes(request, 300000000),
    );
    if (!isRead && answer.statusCode < 300) {
      // this computer has its own notes: it gets the news once it's quiet
      _soon?.cancel();
      _soon = Timer(
        const Duration(seconds: 8),
        () => unawaited(AtlasSyncService.instance.syncAll()),
      );
    }
    if (answer.statusCode == 204) {
      request.response.statusCode = 204;
      return request.response.close();
    }
    await BoardServer.reply(
      request.response,
      answer.bodyBytes,
      status: answer.statusCode,
      type: answer.headers['content-type']!,
    );
  }

  /// [text] as a QR code, in black for a white page.
  static String qrOf(String text) {
    final image = QrImage(
      QrCode.fromData(data: text, errorCorrectLevel: QrErrorCorrectLevel.M),
    );
    final n = image.moduleCount;
    final path = StringBuffer();
    for (var y = 0; y < n; y++) {
      for (var x = 0; x < n; x++) {
        if (image.isDark(y, x)) path.write('M$x ${y}h1v1h-1z');
      }
    }
    return '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 $n $n" '
        'shape-rendering="crispEdges"><path d="$path"/></svg>';
  }
}
