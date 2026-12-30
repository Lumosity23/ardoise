import 'package:http/http.dart' as http;
import 'package:logging/logging.dart';
import 'package:saber/atlas/accueil/accueil.dart';
import 'package:saber/atlas/atelier/host/shares.dart';
import 'package:saber/atlas/cards/cards.dart';
import 'package:saber/atlas/hall/ardoise_hall.dart';
import 'package:saber/atlas/sync/atlas_sync_service.dart';
import 'package:saber/data/prefs.dart';

/// The user's own server, `atelier/` in the repository: it keeps their notes
/// and boards for all their devices, and Claude Code teaches there.
///
/// Without one, everything stays on this device: see [ArdoiseHall.hasServer].
abstract final class Atelier {
  static final _log = Logger('Atelier');

  /// Where the server is, or null without one.
  static Uri? get address => switch (stows.ardoiseUrl.value) {
    '' => null,
    final url => Uri.tryParse(url),
  };

  /// The link that authorises a device, `https://…/entrer#code`, or null if
  /// [pasted] isn't one. The code is only good once, so without it there is
  /// nothing to join.
  static Uri? linkOf(String pasted) {
    final link = Uri.tryParse(pasted.trim());
    if (link == null || link.host.isEmpty || link.path != '/entrer') {
      return null;
    }
    // over plain http anybody on the way could read the notes
    final isHere = const {'localhost', '127.0.0.1'}.contains(link.host);
    final isSafe = link.isScheme('https') || (link.isScheme('http') && isHere);
    if (!isSafe || link.userInfo.isNotEmpty) return null;
    return RegExp(r'^[\w-]{4,}$').hasMatch(link.fragment) ? link : null;
  }

  /// Whether the server of [link] answers, and is one.
  static Future<bool> answers(Uri link, {http.Client? client}) async {
    final web = client ?? http.Client();
    try {
      final response = await web
          .get(Uri.parse('${link.origin}/web/style.css'))
          .timeout(const Duration(seconds: 12));
      return response.statusCode == 200;
    } on Exception catch (e) {
      _log.info('${link.host} is out of reach: $e');
      return false;
    } finally {
      if (client == null) web.close();
    }
  }

  /// From now on the boards are those of the server of [link]. The device
  /// still has to be authorised there, with the link.
  static Future<void> join(Uri link) => _moveTo(link.origin);

  /// Everything is on this device again. The notes are still there, and what
  /// the server has stays on it.
  static Future<void> leave() => _moveTo('');

  static Future<void> _moveTo(String origin) async {
    // what was exchanged with one server says nothing about another
    await AtlasSyncService.instance.forgetServer(() async {
      stows.ardoiseUrl.value = origin;
      // it says so by itself
      stows.atlasServerIsApp.value = false;
      Share.chosen = Share.values.toSet();
      await Future.wait([
        Accueil.instance.forgetServer(),
        Cards.instance.forgetServer(),
      ]);
      await ArdoiseHall.instance.forgetServer();
    });
  }
}
