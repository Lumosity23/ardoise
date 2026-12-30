import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// A board on a computer: a web view of the system that the window lays over
/// this widget (`linux/runner/ardoise_view.cc`, `windows/runner/ardoise_web.cpp`,
/// `macos/Runner/ArdoiseWeb.swift`).
///
/// It is above everything Flutter draws, so it is hidden as soon as another
/// page or a dialog comes over this one, and closed when this widget goes away.
class ArdoiseWindowView extends StatefulWidget {
  const new({
    super.key,
    required this.url,
    required this.onHall,
    required this.onClaude,
    required this.onFailed,
    required this.onMissing,
    required this.waiting,
  });

  final Uri url;

  /// The page wants to show the server's folders.
  final VoidCallback onHall;

  /// The page wants to show the teacher's sessions.
  final VoidCallback onClaude;

  /// With the HTTP status, or 0 without a network.
  final ValueChanged<int> onFailed;

  /// The system has no web view: an old Windows without WebView2.
  final VoidCallback onMissing;

  final Widget waiting;

  /// Whether a page of the server is open, on screen or under another page.
  static bool get isInUse => _ArdoiseWindowViewState._current != null;

  @override
  State<ArdoiseWindowView> createState() => _ArdoiseWindowViewState();
}

class _ArdoiseWindowViewState extends State<ArdoiseWindowView> {
  static const _channel = MethodChannel('ardoise/web');

  /// The one on screen: the channel is shared, and during a transition the
  /// page that leaves must not close the one that arrives.
  static _ArdoiseWindowViewState? _current;

  var _isOpen = false;

  /// Whether something is over this page. The board goes on meanwhile.
  var _isCovered = false;
  Timer? _settled;

  @override
  void initState() {
    super.initState();
    _current = this;
    _channel.setMethodCallHandler(_onCall);
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final isCovered = !(ModalRoute.isCurrentOf(context) ?? true);
    if (isCovered == _isCovered) return;
    _isCovered = isCovered;
    if (isCovered && _current == this) _channel.invokeMethod<void>('hide');
  }

  @override
  void dispose() {
    _settled?.cancel();
    if (_current == this) {
      _current = null;
      _channel
        ..setMethodCallHandler(null)
        ..invokeMethod<void>('close');
    }
    super.dispose();
  }

  Future<void> _load() async {
    if (!mounted) return;
    final background = ColorScheme.of(context).surface.toARGB32() & 0xFFFFFF;
    try {
      await _channel.invokeMethod<void>('load', {
        'url': widget.url.toString(),
        'background': '#${background.toRadixString(16).padLeft(6, '0')}',
      });
    } on PlatformException {
      if (mounted) widget.onMissing();
    }
  }

  Future<void> _onCall(MethodCall call) async {
    if (!mounted) return;
    switch (call.method) {
      case 'hall':
        widget.onHall();
      case 'claude':
        widget.onClaude();
      case 'loaded':
        final status = (call.arguments as Map)['status'] as int;
        if (status == 0 || status == 401 || status == 403) {
          widget.onFailed(status);
        } else {
          setState(() => _isOpen = true);
        }
    }
  }

  void _place() {
    if (!mounted || !_isOpen || _isCovered) return;
    final box = context.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return;
    final place = box.localToGlobal(Offset.zero) & box.size;
    _channel.invokeMethod<void>('show', {
      'x': place.left.round(),
      'y': place.top.round(),
      'width': place.width.round(),
      'height': place.height.round(),
    });
  }

  @override
  Widget build(BuildContext context) {
    if (!_isOpen) return widget.waiting;
    return LayoutBuilder(
      builder: (context, _) {
        WidgetsBinding.instance.addPostFrameCallback((_) => _place());
        // and once more when the page has finished sliding in
        _settled?.cancel();
        _settled = Timer(const Duration(milliseconds: 400), _place);
        return ColoredBox(
          color: ColorScheme.of(context).surface,
          child: const SizedBox.expand(),
        );
      },
    );
  }
}
