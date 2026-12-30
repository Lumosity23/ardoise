import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:saber/atlas/engine/board_engine.dart';
import 'package:saber/atlas/hall/ardoise_hall.dart';
import 'package:saber/atlas/harness/teachers.dart';
import 'package:saber/atlas/pen/board_pen.dart';
import 'package:saber/atlas/prof/ardoise_pairing.dart';
import 'package:saber/atlas/prof/ardoise_window.dart';
import 'package:saber/atlas/ui/ardoise_theme.dart';
import 'package:saber/data/prefs.dart';
import 'package:saber/data/routes.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';

/// A board of the server, in full screen.
///
/// The folders are the app's, so going to the server's folders means leaving.
/// It opens at once from the copy this device keeps (see `BoardCopies`), and
/// the server adds what is new. Without a network one reads and writes on the
/// copy: only the teacher needs the network. Without a server, the board comes
/// from this device (see `BoardEngine`).
class ArdoisePage extends StatefulWidget {
  const new({super.key, this.id, this.code});

  /// The board to open. Without it, this only authorises.
  final String? id;

  /// The one-time code that authorises this device, from the QR code.
  final String? code;

  @override
  State<ArdoisePage> createState() => _ArdoisePageState();
}

enum _Step { opening, page, notPaired, offline, noView }

class _ArdoisePageState extends State<ArdoisePage> {
  final _hall = ArdoiseHall.instance;
  var _step = _Step.opening;
  Uri? _url;

  Uri get _server => Uri.parse(stows.ardoiseUrl.value);

  bool get _onlyPairs => widget.id == null;

  @override
  void initState() {
    super.initState();
    final code = widget.code;
    if (code != null && code.isNotEmpty) {
      _url = _server.replace(path: '/entrer', fragment: code);
      _step = .page;
    } else {
      _open();
    }
  }

  void _go(_Step step, [Uri? url]) {
    if (!mounted) return;
    setState(() {
      _step = step;
      _url = url;
    });
  }

  Future<void> _open() async {
    final id = widget.id;
    // the page finds the board by itself, on this device first
    id == null || !_hall.hasServer
        ? _go(.opening)
        : _go(.page, _server.replace(path: '/', queryParameters: {'a': id}));
    try {
      if (id != null && !_hall.hasServer) {
        await _hall.open(id);
        _go(.page, await BoardEngine.instance.page(id));
      } else if (id != null) {
        await _hall.open(id);
      } else {
        await _hall.refresh();
        return switch (_hall.state) {
          .ready => _leave(),
          .notPaired => _go(.notPaired),
          _ => _go(.offline),
        };
      }
    } on ArdoiseNotPaired {
      _go(.notPaired);
    } on ArdoiseOffline {
      if (id == null) _go(.offline);
    } on ArdoiseException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.maybeOf(context)
          ?.showSnackBar(SnackBar(content: Text(e.message)));
      _leave();
    }
  }

  /// The page went to the server's folders: either this device has just been
  /// authorised, or the user is done.
  void _onHall() {
    final wasPairing = _url?.path == '/entrer';
    if (wasPairing && !_onlyPairs) {
      _open();
    } else {
      _leave();
    }
  }

  /// The teacher's sessions have their own page in the app, over this one.
  Future<void> _onClaude() async {
    final id = widget.id;
    if (!mounted) return;
    if (!_hall.hasServer) return _onTeacher(id);
    if (id == null) return context.pushReplacement(RoutePaths.claude);
    final chosen = await context.push<String>(RoutePaths.claudeOver(id));
    if (!mounted) return;
    if (chosen != null && chosen != id) {
      return context.pushReplacement(RoutePaths.board(chosen));
    }
    // a session begun there may have put its board on every screen
    try {
      await _hall.open(id);
    } on ArdoiseException {
      // without a network the board says so by itself
    }
  }

  /// Opens the page of the teacher of this device. Nothing is sent to them:
  /// it's « Envoyer » that calls them.
  Future<void> _onTeacher(String? id) async {
    await Teachers.ready;
    if (!mounted || id == null) return;
    await context.push<void>(RoutePaths.teacher(id));
  }

  void _leave() {
    unawaited(_hall.refresh());
    if (!mounted) return;
    if (context.canPop()) {
      context.pop();
    } else {
      context.go(HomeRoutes.browseFilePath(null));
    }
  }

  @override
  Widget build(BuildContext context) {
    return switch (_step) {
      .opening => _withBack(const _Opening()),
      .offline => _withBack(ArdoiseMessage.notKept(onPressed: _open)),
      .noView => _withBack(
        ArdoiseMessage(
          icon: Icons.co_present_outlined,
          title: 'Il manque WebView2',
          text:
              'C’est un petit programme gratuit de Microsoft, qui montre le '
              'tableau. Installe-le, puis rouvre l’Ardoise.',
          action: 'Télécharger',
          onPressed: () => launchUrl(
            Uri.parse('https://go.microsoft.com/fwlink/p/?LinkId=2124703'),
          ),
        ),
      ),
      .notPaired => _withBack(
        ArdoisePairing(server: _server, onLink: (url) => _go(.page, url)),
      ),
      .page when !Platform.isAndroid => ArdoiseWindowView(
        key: ValueKey(_url),
        url: _url!,
        onHall: _onHall,
        onClaude: _onClaude,
        waiting: _withBack(const _Opening()),
        onFailed: (status) => _go(status == 0 ? .offline : .notPaired),
        onMissing: () => _go(.noView),
      ),
      .page => _AndroidPage(
        key: ValueKey(_url),
        url: _url!,
        onHall: _onHall,
        onClaude: _onClaude,
        onLeave: _leave,
        onOffline: () => _go(.offline),
      ),
    };
  }

  Widget _withBack(Widget child) => Stack(
    children: [
      Positioned.fill(child: child),
      SafeArea(
        child: Material(
          type: .transparency,
          child: BackButton(onPressed: _leave),
        ),
      ),
    ],
  );
}

class const _Opening() extends StatelessWidget {
  @override
  Widget build(BuildContext context) =>
      const Scaffold(body: Center(child: CircularProgressIndicator()));
}

class _AndroidPage extends StatefulWidget {
  const new({
    super.key,
    required this.url,
    required this.onHall,
    required this.onClaude,
    required this.onLeave,
    required this.onOffline,
  });

  final Uri url;
  final VoidCallback onHall, onClaude, onLeave, onOffline;

  @override
  State<_AndroidPage> createState() => _AndroidPageState();
}

class _AndroidPageState extends State<_AndroidPage> {
  late final WebViewController _web;
  late final _pen = BoardPen((script) => _web.runJavaScript(script));
  Timer? _leaving;
  var _progress = 0;

  @override
  void initState() {
    super.initState();
    _web = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setNavigationDelegate(
        NavigationDelegate(
          onProgress: (progress) {
            if (!mounted) return;
            setState(() => _progress = progress);
            _sayBottom();
            if (progress == 100) _pen.say();
          },
          onNavigationRequest: _onNavigation,
          onWebResourceError: (error) {
            if (mounted && (error.isForMainFrame ?? false)) widget.onOffline();
          },
        ),
      );
    if (_web.platform case final AndroidWebViewController android) {
      android
        ..setOnShowFileSelector(_pickFiles)
        ..setMediaPlaybackRequiresUserGesture(false);
    }
    _pen.start();
    _web.loadRequest(widget.url);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _web.setBackgroundColor(ColorScheme.of(context).surface);
    _sayBottom();
  }

  @override
  void dispose() {
    _leaving?.cancel();
    _pen.stop();
    super.dispose();
  }

  /// The tools of the board go down to the edge of the screen, like those of
  /// the notes, but stay above the line of the system.
  void _sayBottom() {
    final bottom = MediaQuery.viewPaddingOf(context).bottom;
    _web.runJavaScript(
      "document.documentElement?.style.setProperty('--bas', '${bottom}px')",
    );
  }

  Future<NavigationDecision> _onNavigation(NavigationRequest request) async {
    final uri = Uri.tryParse(request.url);
    if (!request.isMainFrame) return .navigate;
    if (uri?.host == widget.url.host) {
      if (uri!.path == '/claude') {
        if (mounted) widget.onClaude();
        return .prevent;
      }
      if (uri.path != '/hall') return .navigate;
      _leaving?.cancel();
      if (mounted) widget.onHall();
      return .prevent;
    }
    if (uri != null && (uri.isScheme('https') || uri.isScheme('http'))) {
      unawaited(launchUrl(uri, mode: LaunchMode.externalApplication));
    }
    return .prevent;
  }

  Future<List<String>> _pickFiles(FileSelectorParams params) async {
    final files = params.mode == FileSelectorMode.openMultiple
        ? await FilePicker.pickFiles()
        : [?await FilePicker.pickFile()];
    return [
      for (final file in files)
        if (file.path case final path?) Uri.file(path).toString(),
    ];
  }

  /// The board sends its last strokes before it goes back to the folders.
  /// Without a network it keeps them on the device and doesn't move.
  void _back(bool didPop, _) {
    if (didPop) return;
    if (_leaving?.isActive ?? false) return widget.onLeave();
    _leaving = Timer(const Duration(milliseconds: 1500), widget.onLeave);
    _web.runJavaScript(
      "(document.querySelector('#vers-hall') "
      "?? document.querySelector('#retour'))?.click()",
    );
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: _back,
      // the slate at the top of the board goes on under the clock
      child: AnnotatedRegion<SystemUiOverlayStyle>(
        value: ArdoiseTheme.systemBar(.dark),
        child: Scaffold(
          backgroundColor: ArdoiseTheme.slate,
          body: SafeArea(
            bottom: false,
            child: Stack(
              children: [
                WebViewWidget(controller: _web),
                if (_progress < 100)
                  LinearProgressIndicator(
                    value: _progress / 100,
                    minHeight: 2,
                    backgroundColor: Colors.transparent,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A full page with one thing to do.
class ArdoiseMessage extends StatelessWidget {
  const new({
    super.key,
    required this.icon,
    required this.title,
    required this.text,
    required this.action,
    required this.onPressed,
    this.field,
  });

  const new offline({super.key, required this.onPressed})
    : icon = Icons.cloud_off_outlined,
      title = 'Pas de réseau',
      text = 'Le prof a besoin d’internet. Tes notes, elles, marchent sans.',
      action = 'Réessayer',
      field = null;

  const new notKept({super.key, required this.onPressed})
    : icon = Icons.cloud_off_outlined,
      title = 'Pas de réseau',
      text =
          'Cette Ardoise n’est pas encore gardée sur cet appareil. '
          'Il faut internet la première fois.',
      action = 'Réessayer',
      field = null;

  final IconData icon;
  final String title, text, action;
  final VoidCallback onPressed;
  final Widget? field;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      body: Center(
        child: Padding(
          padding: const .all(32),
          child: Column(
            mainAxisSize: .min,
            children: [
              Icon(icon, size: 48, color: theme.colorScheme.onSurfaceVariant),
              const SizedBox(height: 24),
              Text(title, style: theme.textTheme.headlineMedium),
              const SizedBox(height: 8),
              Text(text, textAlign: .center, style: theme.textTheme.bodyLarge),
              if (field case final field?) ...[
                const SizedBox(height: 24),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 440),
                  child: field,
                ),
              ],
              const SizedBox(height: 24),
              FilledButton(onPressed: onPressed, child: Text(action)),
            ],
          ),
        ),
      ),
    );
  }
}
