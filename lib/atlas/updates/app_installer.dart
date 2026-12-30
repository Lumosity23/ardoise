import 'dart:io';
import 'dart:ui';

import 'package:flutter/services.dart';
import 'package:open_file/open_file.dart';
import 'package:path/path.dart' as p;

/// Puts a new version in the place of this one. Each system has its own way,
/// and the notes, which are elsewhere, aren't touched.
abstract final class AppInstaller {
  static const _channel = MethodChannel('ardoise/app');

  /// The number of the version on this device, or null where the app isn't
  /// updated by itself.
  static Future<int?> installedNumber(int built) async {
    if (Platform.isWindows || Platform.isMacOS) return built;
    if (!Platform.isAndroid) return null;
    try {
      return await _channel.invokeMethod<int>('numero');
    } on MissingPluginException {
      return null;
    }
  }

  static String get extension => switch (Platform.operatingSystem) {
    'windows' => 'exe',
    'macos' => 'zip',
    _ => 'apk',
  };

  /// Whether the app closes, and opens again by itself.
  static bool get restarts => Platform.isWindows || Platform.isMacOS;

  /// Returns what went wrong, for the log.
  static Future<String?> install(File file) async {
    if (Platform.isWindows) return _onWindows(file);
    if (Platform.isMacOS) return _onMac(file);
    // Android asks the user, and refuses an app signed with another key
    final result = await OpenFile.open(
      file.path,
      type: 'application/vnd.android.package-archive',
    );
    return result.type == .done ? null : result.message;
  }

  /// The installer goes over the version that is there, and opens the new one
  /// (`installers/desktop_inno_script.iss`).
  static Future<String?> _onWindows(File file) async {
    await Process.start(file.path, const [
      '/SILENT',
      '/NORESTART',
      '/CLOSEAPPLICATIONS',
      '/relancer=oui',
    ], mode: .detached);
    await _leave();
    return null;
  }

  static Future<String?> _onMac(File file) async {
    // …/Ardoise.app/Contents/MacOS/Ardoise
    final app = p.dirname(p.dirname(p.dirname(Platform.resolvedExecutable)));
    final problem = await replaceMacApp(zip: file, app: app);
    if (problem != null) return problem;
    // once this one is gone, or macOS would only bring it to the front
    await Process.start('/bin/sh', [
      '-c',
      r'while kill -0 "$1" 2>/dev/null; do sleep 0.2; done; open "$2"',
      'sh',
      '$pid',
      app,
    ], mode: .detached);
    await _leave();
    return null;
  }

  /// Puts the app that is in [zip] at [app]. The one before is only removed
  /// once the new one is there: whatever happens, there is an app.
  static Future<String?> replaceMacApp({
    required File zip,
    required String app,
  }) async {
    if (!app.endsWith('.app')) return 'Not an app: $app';
    final near = '${p.withoutExtension(app)}-nouvelle';
    final before = Directory('${p.withoutExtension(app)}-avant');
    final folder = Directory(near);
    try {
      // beside it, or it couldn't take its place at once
      if (folder.existsSync()) await folder.delete(recursive: true);
      if (before.existsSync()) await before.delete(recursive: true);
      await folder.create();
      final out = await Process.run('/usr/bin/ditto', [
        '-x', '-k', zip.path, near, //
      ]);
      if (out.exitCode != 0) return 'Not unpacked: ${out.stderr}';
      final apps = [
        await for (final entry in folder.list())
          if (entry is Directory && entry.path.endsWith('.app')) entry,
      ];
      if (apps.length != 1) return 'No app in the file';
      await Directory(app).rename(before.path);
      try {
        await apps.single.rename(app);
      } on FileSystemException {
        await before.rename(app);
        rethrow;
      }
      await before.delete(recursive: true);
      return null;
    } on FileSystemException catch (error) {
      // it was opened where it was downloaded, or belongs to somebody else
      return '$error';
    } finally {
      if (folder.existsSync()) await folder.delete(recursive: true);
    }
  }

  static Future<void> _leave() =>
      ServicesBinding.instance.exitApplication(AppExitType.required);
}
