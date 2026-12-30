import 'dart:async';

import 'package:flutter/services.dart';
import 'package:saber/atlas/hall/ardoise_hall.dart';

/// The pages are tested with a server that doesn't know the device yet: the
/// boards of the device itself would open a real port (see
/// `atlas_engine_test.dart` for those).
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  ArdoiseHall.instance = ArdoiseHall(readCookie: _noCookie);
  await testMain();
}

/// Asks the web view as the app does: there is none here.
Future<String?> _noCookie() async {
  try {
    return await const MethodChannel('ardoise/web').invokeMethod('cookie');
  } on MissingPluginException {
    return null;
  }
}
