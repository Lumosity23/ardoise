import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';

/// Another device of the user, which may use the atelier of this computer.
class const HostDevice({
  required final String id,

  /// `Tablette`, `Téléphone` or `Ordinateur`.
  required final String name,
  required final DateTime added,
  required final DateTime lastSeen,
});

/// The devices that may use this computer. Each has a key of its own, that this
/// file doesn't hold: only what recognises it. The same as `appareils.js`.
class HostDevices {
  new(this._file, {DateTime Function()? clock})
    : _clock = clock ?? DateTime.now {
    try {
      _all = (jsonDecode(_file.readAsStringSync()) as List)
          .cast<Map<String, dynamic>>();
    } on FileSystemException {
      // nobody came yet
    } on FormatException {
      // they have to be authorised again
    }
  }

  final File _file;
  final DateTime Function() _clock;
  var _all = <Map<String, dynamic>>[];

  static const codeLife = Duration(minutes: 10);
  static const _cookie = '__Host-ardoise';
  static const _year = 365 * 24 * 60 * 60;
  final _codes = <String, DateTime>{};

  static String _random(int bytes) => base64UrlEncode([
    for (var i = 0; i < bytes; i++) Random.secure().nextInt(256),
  ]).replaceAll('=', '');

  static String _print(String key) => '${sha256.convert(utf8.encode(key))}';

  List<HostDevice> get all => [
    for (final one in _all)
      HostDevice(
        id: one['id'] as String,
        name: one['nom'] as String,
        added: .fromMillisecondsSinceEpoch(one['cree'] as int),
        lastSeen: .fromMillisecondsSinceEpoch(one['vu'] as int),
      ),
  ];

  void _save() {
    _file.parent.createSync(recursive: true);
    File('${_file.path}.part')
      ..writeAsStringSync(jsonEncode(_all), flush: true)
      ..renameSync(_file.path);
  }

  /// What a new device shows to come in, once.
  String newCode() {
    final now = _clock();
    _codes.removeWhere((_, end) => end.isBefore(now));
    final code = _random(18);
    _codes[code] = now.add(codeLife);
    return code;
  }

  /// The cookie of a new device, or null if the [code] isn't good any more.
  String? enter(Object? code, String agent) {
    final end = _codes.remove(code);
    if (end == null || end.isBefore(_clock())) return null;
    final key = _random(32), now = _clock().millisecondsSinceEpoch;
    _all.add({
      'id': _random(6),
      'h': _print(key),
      'nom': _nameOf(agent),
      'cree': now,
      'vu': now,
    });
    _save();
    return '$_cookie=$key; Path=/; Max-Age=$_year; HttpOnly; SameSite=Lax; '
        'Secure';
  }

  static String _nameOf(String agent) {
    final isAndroid = agent.contains('Android');
    if (agent.contains(RegExp('iPad|Tablet')) ||
        (isAndroid && !agent.contains('Mobile'))) {
      return 'Tablette';
    }
    return isAndroid || agent.contains('iPhone') ? 'Téléphone' : 'Ordinateur';
  }

  /// The id of the device that sent this cookie header, if it may come in.
  String? who(String? cookies) {
    for (final cookie in (cookies ?? '').split(RegExp(r';\s*'))) {
      if (!cookie.startsWith('$_cookie=')) continue;
      final print = _print(cookie.substring(_cookie.length + 1));
      for (final one in _all) {
        if (one['h'] != print) continue;
        final now = _clock().millisecondsSinceEpoch;
        if (now - (one['vu'] as int) > Duration.millisecondsPerHour) {
          one['vu'] = now;
          _save();
        }
        return one['id'] as String;
      }
    }
    return null;
  }

  void remove(String id) {
    _all.removeWhere((one) => one['id'] == id);
    _save();
  }
}
