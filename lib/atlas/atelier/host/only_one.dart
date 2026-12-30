import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:logging/logging.dart';

/// Has the app open once on a computer: two of them would write the same
/// notes. The first one leaves in a file where it can be told that it was
/// opened again, and a word that only the programs of this user can read.
abstract final class OnlyOne {
  static final _log = Logger('OnlyOne');
  static ServerSocket? _here;

  /// Whether this is the first one. If it isn't, the other was told, unless
  /// this one [isQuiet], and has [onOpened] called.
  static Future<bool> begin(
    Directory folder, {
    required void Function() onOpened,
    bool isQuiet = false,
  }) async {
    final file = File('${folder.path}/ouverte.json');
    if (await _tell(file, isQuiet ? 'la' : 'ouvre')) return false;
    try {
      final word = base64UrlEncode([
        for (var i = 0; i < 18; i++) Random.secure().nextInt(256),
      ]);
      final server = _here = await ServerSocket.bind(
        InternetAddress.loopbackIPv4,
        0,
      );
      server.listen((socket) async {
        try {
          final said = await utf8.decoder
              .bind(socket)
              .transform(const LineSplitter())
              .first
              .timeout(const Duration(seconds: 2));
          if (said == '$word ouvre' || said == '$word la') {
            socket.write('oui\n');
            await socket.flush();
            if (said.endsWith('ouvre')) onOpened();
          }
        } on Object catch (e) {
          _log.info('Somebody else: $e');
        } finally {
          socket.destroy();
        }
      });
      await folder.create(recursive: true);
      await file.writeAsString(
        jsonEncode({'port': server.port, 'mot': word}),
        flush: true,
      );
    } on Exception catch (e, st) {
      _log.warning('It may be open twice', e, st);
    }
    return true;
  }

  static Future<bool> _tell(File file, String what) async {
    Socket? socket;
    try {
      final json = jsonDecode(await file.readAsString()) as Map;
      socket = await Socket.connect(
        InternetAddress.loopbackIPv4,
        json['port'] as int,
        timeout: const Duration(seconds: 1),
      );
      socket.write('${json['mot']} $what\n');
      final said = await utf8.decoder
          .bind(socket)
          .transform(const LineSplitter())
          .first
          .timeout(const Duration(seconds: 3));
      return said == 'oui';
    } on Object {
      return false; // it's closed, or that port is somebody else's now
    } finally {
      socket?.destroy();
    }
  }

  static Future<void> end() async => _here?.close();
}
