import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:logging/logging.dart';
import 'package:saber/atlas/hall/ardoise_hall.dart';
import 'package:saber/atlas/prof/ardoise_window.dart';
import 'package:saber/data/prefs.dart';
import 'package:webview_flutter/webview_flutter.dart';

/// Keeps a copy of every board on this device, so that they open at once and
/// can be read and written on without a network. Only the teacher needs one.
///
/// The copies are in the web view, where the boards are drawn: a page of the
/// server without anything to see (`/copies`) brings them up to date. It only
/// downloads what is new.
class BoardCopies {
  @visibleForTesting
  new({Future<bool> Function(Uri page)? load, DateTime Function()? clock})
    : _load = load ?? _loadHidden,
      _clock = clock ?? DateTime.now;

  static final instance = BoardCopies();

  static final _log = Logger('BoardCopies');
  static const _channel = MethodChannel('ardoise/web');

  final Future<bool> Function(Uri page) _load;
  final DateTime Function() _clock;

  /// What the server had when the copies were last brought up to date.
  String? _kept;
  var _isRunning = false;

  /// From now on, whenever the list of the boards is read.
  void start() => ArdoiseHall.instance.addListener(refresh);

  /// The teacher may write without the list changing: once an hour, it's
  /// looked at anyway.
  String get _now => [
    _clock().millisecondsSinceEpoch ~/ Duration.millisecondsPerHour,
    for (final board in ArdoiseHall.instance.boards)
      '${board.id} ${board.lastWorked?.millisecondsSinceEpoch}',
  ].join('\n');

  Future<void> refresh() async {
    final hall = ArdoiseHall.instance;
    if (!hall.hasServer) return; // they are on this device already
    if (_isRunning || hall.state != .ready || hall.boards.isEmpty) return;
    final now = _now;
    if (now == _kept) return;
    _isRunning = true;
    try {
      final page = Uri.parse(stows.ardoiseUrl.value).replace(path: '/copies');
      if (await _load(page)) _kept = now;
    } catch (e, st) {
      _log.warning('Boards not kept', e, st);
    }
    _isRunning = false;
  }

  /// Says whether everything is kept.
  static Future<bool> _loadHidden(Uri page) async {
    if (Platform.isAndroid) return _loadOnAndroid(page);
    if (Platform.isLinux) return _loadOnLinux(page);
    return false;
  }

  static Future<bool> _loadOnAndroid(Uri page) async {
    final done = Completer<bool>();
    void end(bool isDone) {
      if (!done.isCompleted) done.complete(isDone);
    }

    final web = WebViewController();
    await web.setJavaScriptMode(JavaScriptMode.unrestricted);
    await web.addJavaScriptChannel(
      'Ardoise',
      onMessageReceived: (message) => end(message.message == 'fini'),
    );
    await web.setNavigationDelegate(
      NavigationDelegate(
        onWebResourceError: (error) {
          if (error.isForMainFrame ?? false) end(false);
        },
        onHttpError: (error) {
          if (error.request?.uri.path == page.path) end(false);
        },
      ),
    );
    await web.loadRequest(page);
    final isDone = await done.future.timeout(
      const Duration(minutes: 5),
      onTimeout: () => false,
    );
    await web.loadRequest(Uri.parse('about:blank'));
    return isDone;
  }

  /// The window has one web view. It's borrowed while no board is open: a
  /// board that opens takes it back, and this is done again later.
  static Future<bool> _loadOnLinux(Uri page) async {
    if (ArdoiseWindowView.isInUse) return false;
    await _channel.invokeMethod<void>('load', {
      'url': page.toString(),
      'background': '#262b33',
    });
    for (var i = 0; i < 40; i++) {
      await Future<void>.delayed(const Duration(seconds: 1));
      if (ArdoiseWindowView.isInUse) return false;
    }
    await _channel.invokeMethod<void>('close');
    return true;
  }
}
