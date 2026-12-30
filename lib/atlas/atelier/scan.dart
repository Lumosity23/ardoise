import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// The user didn't let the app use the camera.
class const NoCamera() implements Exception;

/// Reads a QR code with the camera, without leaving the app.
abstract final class QrScan {
  static const _channel = MethodChannel('ardoise/scan');

  /// A computer shows the code, it has nothing to scan.
  static bool get isPossible => isPossibleOverride ?? Platform.isAndroid;
  @visibleForTesting
  static bool? isPossibleOverride;

  /// What the code says, or null if the user closed the camera. Throws
  /// [NoCamera] when they refused it.
  static Future<String?> read() async {
    try {
      return await _channel.invokeMethod<String>('scanner');
    } on PlatformException catch (e) {
      if (e.code == 'camera') throw const NoCamera();
      rethrow;
    }
  }
}
