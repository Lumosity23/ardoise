import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:logging/logging.dart';
import 'package:saber/atlas/harness/backstage.dart';

/// The [Backstage] of this device: a web view of the system that nobody sees.
///
/// Each system has its own few lines behind the same channel:
/// `ouvrir` loads an address, `appel` runs a script and gives what it promised
/// as JSON, `taille` resizes, `photo` gives a PNG, and `fermer` ends it all,
/// even a script that never ends.
class HiddenPage implements Backstage, BackstagePage {
  new(
    this.address, {
    this.patience = const Duration(seconds: 25),
    this.rest = const Duration(minutes: 2),
  });

  /// The page, asked for every time: the local server may have moved.
  final Future<Uri> Function() address;

  /// A script that isn't done by then is stopped.
  final Duration patience;

  /// It's closed when nobody needed it for so long: it takes memory.
  final Duration rest;

  static const _channel = MethodChannel('ardoise/coulisse');

  /// A system may say that the page is there before its modules have run.
  static const _whenReady =
      'new Promise((ready, never) => { '
      'const since = Date.now(); '
      '(function look() { '
      'if (window.coulisse) ready(true); '
      'else if (Date.now() - since > 15000) never(new Error("no coulisse")); '
      'else setTimeout(look, 20); '
      '})(); })';
  static final _log = Logger('HiddenPage');

  Future<void> _last = Future.value();
  Timer? _resting;

  @override
  Future<T> use<T>(
    BoardScene scene,
    Future<T> Function(BackstagePage page) work,
  ) {
    final before = _last, done = Completer<void>();
    _last = done.future;
    return () async {
      await before;
      _resting?.cancel();
      try {
        // the page is new each time: nothing is left of the script before
        await resize(1280, 900);
        await _ask<void>('ouvrir', {'url': '${await address()}'});
        try {
          await _ask<String>('appel', {'code': _whenReady});
          await call('charger', scene.toJson());
        } on ScriptError catch (e) {
          // nothing of the teacher's ran yet: it's not theirs to correct
          _log.warning('The page is not ready: $e');
          throw const BackstageProblem('La page du tableau ne s’ouvre pas.');
        }
        return await work(this);
      } finally {
        _resting = Timer(rest, close);
        done.complete();
      }
    }();
  }

  Future<T?> _ask<T>(String method, [Object? arguments]) async {
    try {
      return await _channel
          .invokeMethod<T>(method, arguments)
          .timeout(patience);
    } on TimeoutException {
      await close();
      throw BackstageProblem(
        'trop long : une boucle sans fin, ou une attente qui ne finit pas '
        '(${patience.inSeconds} s)',
      );
    } on MissingPluginException {
      throw const BackstageProblem(
        'Le prof ne peut pas encore écrire au tableau sur cet appareil.',
      );
    } on PlatformException catch (e) {
      // `js` is what the script said, and the teacher can do something about it
      if (e.code == 'js') throw ScriptError(e.message ?? 'erreur');
      _log.warning('$method: ${e.code} ${e.message}');
      throw const BackstageProblem('La page du tableau ne s’ouvre pas.');
    }
  }

  @override
  Future<Object?> call(String name, [Object? argument]) async {
    final given = argument == null ? '' : _inScript(jsonEncode(argument));
    final json = await _ask<String>('appel', {
      'code': 'coulisse.$name($given)',
    });
    return json == null || json.isEmpty ? null : jsonDecode(json);
  }

  /// JSON is JavaScript, but for two line breaks that old engines refuse.
  static String _inScript(String json) =>
      json.replaceAll('\u2028', r'\u2028').replaceAll('\u2029', r'\u2029');

  @override
  Future<void> resize(int width, int height) =>
      _ask<void>('taille', {'w': width, 'h': height});

  @override
  Future<Uint8List> shoot() async =>
      await _ask<Uint8List>('photo') ??
      (throw const BackstageProblem('La photo du tableau n’a pas marché.'));

  @override
  Future<void> close() async {
    _resting?.cancel();
    try {
      await _channel
          .invokeMethod<void>('fermer')
          .timeout(const Duration(seconds: 5));
    } on Exception catch (e) {
      _log.warning('Not closed: $e');
    }
  }
}
