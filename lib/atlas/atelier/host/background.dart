import 'dart:async';
import 'dart:io';
import 'dart:ui';

import 'package:flutter/services.dart';
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;
import 'package:tray_manager/tray_manager.dart';
import 'package:window_manager/window_manager.dart';

/// The app without its window: it goes on while the computer is on, with a
/// small icon near the clock to come back, and may start with the computer.
class const Background() {
  static final _log = Logger('Background');

  /// Given by the system when it starts the app with the computer.
  static const argument = '--arriere-plan';

  /// What the icon opens, given by the app.
  static void Function()? onAtelier;

  static final _shell = _Shell();

  /// From now on, closing the window only hides it.
  Future<void> stay() => _shell.stay();

  /// Closing the window closes the app again.
  Future<void> leave() => _shell.leave();

  /// Brings the window back, from the icon or when the app is opened again.
  static Future<void> show() async {
    await windowManager.setSkipTaskbar(false);
    await windowManager.show();
    if (await windowManager.isMinimized()) await windowManager.restore();
    await windowManager.focus();
  }

  static Future<void> quit() async {
    await _shell.leave();
    await ServicesBinding.instance.exitApplication(AppExitType.required);
  }

  // ------------------------------------------------------- with the computer

  static const _name = 'Ardoise';
  static const _id = 'com.lumosity23.ardoise';

  /// Has the system open the app when the user signs in, or not any more. It's
  /// in the user's own settings: no administrator is needed.
  Future<void> startWithComputer(bool value) async {
    final app = Platform.resolvedExecutable;
    if (Platform.isWindows) return _onWindows(app, value);
    final home = Platform.environment['HOME'] ?? '';
    final file = File(
      Platform.isMacOS
          ? '$home/Library/LaunchAgents/$_id.plist'
          : '${Platform.environment['XDG_CONFIG_HOME'] ?? '$home/.config'}'
                '/autostart/$_id.desktop',
    );
    if (!value) {
      if (file.existsSync()) await file.delete();
      return;
    }
    await file.parent.create(recursive: true);
    await file.writeAsString(
      Platform.isMacOS
          // …/Ardoise.app/Contents/MacOS/Ardoise
          ? launchAgent(p.dirname(p.dirname(p.dirname(app))))
          : desktopEntry(app),
    );
  }

  static const _runKey = r'HKCU\Software\Microsoft\Windows\CurrentVersion\Run';

  static Future<void> _onWindows(String app, bool value) async {
    final result = await Process.run('reg', [
      if (value) ...[
        'add', _runKey, '/v', _name, '/t', 'REG_SZ', //
        '/d', '"$app" $argument', '/f',
      ] else ...[
        'delete', _runKey, '/v', _name, '/f', //
      ],
    ]);
    if (result.exitCode == 0) return;
    // it wasn't there
    if (!value) return _log.info('Not removed: ${result.stderr}');
    throw ProcessException('reg', const ['add'], '${result.stderr}');
  }

  /// `open` brings back the app that already runs, instead of a second one.
  static String launchAgent(String app) =>
      '''
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>$_id</string>
  <key>ProgramArguments</key>
  <array>
    <string>/usr/bin/open</string><string>-g</string><string>-j</string>
    <string>-a</string><string>${_xml(app)}</string>
    <string>--args</string><string>$argument</string>
  </array>
  <key>RunAtLoad</key><true/>
</dict>
</plist>
''';

  static String _xml(String text) => text
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;');

  static String desktopEntry(String app) {
    final quoted = app.replaceAllMapped(
      RegExp(r'["`$\\]'),
      (match) => '\\${match[0]}',
    );
    return '[Desktop Entry]\n'
        'Type=Application\n'
        'Name=$_name\n'
        'Exec="$quoted" $argument\n'
        'X-GNOME-Autostart-enabled=true\n';
  }
}

class _Shell with TrayListener, WindowListener {
  static final _log = Logger('Background');
  var _isStaying = false;

  Future<void> stay() async {
    if (_isStaying) return;
    _isStaying = true;
    windowManager.addListener(this);
    await windowManager.setPreventClose(true);
    try {
      trayManager.addListener(this);
      await trayManager.setIcon(
        Platform.isWindows
            ? 'assets/icon/pres-horloge.ico'
            : Platform.isMacOS
            ? 'assets/icon/pres-horloge-mac.png'
            : 'assets/icon/pres-horloge.png',
        isTemplate: Platform.isMacOS,
      );
      if (!Platform.isLinux) await trayManager.setToolTip('Ardoise');
      await trayManager.setContextMenu(
        Menu(
          items: [
            MenuItem(key: 'ouvrir', label: 'Ouvrir Ardoise'),
            MenuItem(key: 'atelier', label: 'Ton atelier'),
            MenuItem.separator(),
            MenuItem(key: 'quitter', label: 'Quitter Ardoise'),
          ],
        ),
      );
    } on Exception catch (e, st) {
      // some desktops of Linux have no place for it: opening the app again
      // brings the window back
      _log.warning('No icon near the clock', e, st);
    }
  }

  Future<void> leave() async {
    if (!_isStaying) return;
    _isStaying = false;
    windowManager.removeListener(this);
    trayManager.removeListener(this);
    await windowManager.setPreventClose(false);
    try {
      await trayManager.destroy();
    } on Exception catch (e) {
      _log.info('The icon stays: $e');
    }
  }

  @override
  void onWindowClose() {
    if (_isStaying) unawaited(_hide());
  }

  Future<void> _hide() async {
    if (await windowManager.isFullScreen()) {
      await windowManager.setFullScreen(false);
    }
    await windowManager.hide();
    await windowManager.setSkipTaskbar(true);
  }

  @override
  void onTrayIconMouseDown() => Platform.isMacOS
      ? unawaited(trayManager.popUpContextMenu())
      : unawaited(Background.show());

  @override
  void onTrayIconRightMouseDown() => unawaited(trayManager.popUpContextMenu());

  @override
  void onTrayMenuItemClick(MenuItem menuItem) {
    switch (menuItem.key) {
      case 'ouvrir':
        unawaited(Background.show());
      case 'atelier':
        unawaited(Background.show());
        Background.onAtelier?.call();
      case 'quitter':
        unawaited(Background.quit());
    }
  }
}
