import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:logging/logging.dart';

/// Android puts an app to sleep some seconds after another one is in front of
/// it: a page to sign in on, or whatever the user looks at while the teacher
/// writes. It doesn't as long as a notification says what the app does, which
/// the user should know anyway. See `WorkService.kt`.
abstract final class StayAwake {
  static const _channel = MethodChannel('ardoise/claude');
  static final _log = Logger('StayAwake');
  static final _reasons = <String>[];

  /// Does the [work], and says so as [why] in the meantime.
  static Future<T> during<T>(String why, Future<T> Function() work) async {
    _reasons.add(why);
    unawaited(_say());
    try {
      return await work();
    } finally {
      _reasons.remove(why);
      unawaited(_say());
    }
  }

  static Future<void> _say() async {
    if (!Platform.isAndroid) return;
    try {
      await _channel.invokeMethod<void>('works', _reasons.lastOrNull);
    } on Exception catch (e) {
      _log.warning('Not said', e);
    }
  }
}
