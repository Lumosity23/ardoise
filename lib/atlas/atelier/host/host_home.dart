import 'package:saber/atlas/accueil/accueil.dart';
import 'package:saber/atlas/atelier/host/shares.dart';
import 'package:saber/atlas/engine/board_store.dart';
import 'package:saber/atlas/hall/ardoise_hall.dart';

/// The home page of this computer, for the user's other devices: the part of
/// `atelier/accueil.js` that an app has.
class const HostHome() {
  /// Answers [path]. A [body] is what a device changed: the latest change of
  /// each thing wins, and the device gets them all.
  Future<Object?> answer(
    String path,
    Map<String, dynamic>? body,
    void Function(Share what) need,
    Map<String, String> query,
  ) async {
    final home = Accueil.instance;
    if (path == '/accueil/donnees' && body == null) {
      return home.forDevices(isFresh: query.containsKey('frais'));
    }
    if (body == null) throw const BoardRefusal('Il manque quelque chose.');
    try {
      switch (path) {
        case '/accueil/agenda':
          need(.calendars);
          return {
            'id': await home.takeCalendar(
              '${body['nom'] ?? ''}',
              '${body['url'] ?? ''}',
              '${body['sorte'] ?? 'cours'}',
            ),
          };
        case '/accueil/agenda/retirer':
          need(.calendars);
          await home.removeCalendar('${body['id']}');
          return const <String, Object?>{};
      }
      final part = HomePart.values
          .where((part) => path == '/accueil/${part.id}')
          .firstOrNull;
      if (part != null) {
        need(part.share);
        final changes = body['elements'];
        if (changes is! List || changes.length > 2000) {
          throw const BoardRefusal('Liste illisible.');
        }
        return await home.take(part, changes);
      }
    } on ArdoiseException catch (e) {
      throw BoardRefusal(e.message);
    }
    throw const BoardRefusal('Cet atelier ne sait pas faire ça.');
  }
}
