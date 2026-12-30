import 'dart:async';

import 'package:saber/atlas/pen/pen_inputs.dart';
import 'package:saber/data/prefs.dart';

/// What the pen does on the board of the teacher, which is a web page. It sees
/// the buttons by itself when the pen touches it, so it's told beforehand what
/// they do; and it's told at once about the rest.
class BoardPen {
  new(this._run);

  /// Runs a script in the page.
  final void Function(String script) _run;

  StreamSubscription<void>? _pressed;
  var _held = '';

  void start() {
    final pen = PenInputs.instance
      ..listen()
      ..addListener(_sayHeld);
    _pressed = pen.pressed.listen(_onPressed);
    for (final action in stows.atlasPen.values) {
      action.addListener(say);
    }
    for (final choice in _shapes) {
      choice.addListener(say);
    }
  }

  void stop() {
    PenInputs.instance.removeListener(_sayHeld);
    unawaited(_pressed?.cancel());
    for (final action in stows.atlasPen.values) {
      action.removeListener(say);
    }
    for (final choice in _shapes) {
      choice.removeListener(say);
    }
  }

  /// What the notes do of a stroke, the board does too.
  static final _shapes = [stows.atlasHoldToShape, stows.autoStraightenLines];

  /// Whenever the page is new, too.
  void say() => _run(
    "window.ardoiseBoutons = { b1: '${_nameOf(.button1)}', "
    "b2: '${_nameOf(.button2)}', bout: '${_nameOf(.tail)}' }; "
    "window.ardoiseTenu = '$_held'; "
    'window.ardoiseFormes = { tenir: ${stows.atlasHoldToShape.value}, '
    'droites: ${stows.autoStraightenLines.value} }',
  );

  /// Without a choice for it, the pen writes.
  static String _nameOf(PenInput input) =>
      _heldName(stows.atlasPen[input]!.value) ?? 'rien';

  static String? _heldName(PenAction? action) => switch (action) {
    .eraser => 'gomme',
    .move => 'glisse',
    .select => 'lasso',
    .highlighter => 'surligneur',
    _ => null,
  };

  void _sayHeld() {
    final pen = PenInputs.instance;
    final held = _heldName(pen.heldAmong(pen.keys)) ?? '';
    if (held == _held) return;
    _held = held;
    _run("window.ardoiseTenu = '$held'");
  }

  void _onPressed(PenInput input) {
    final action = switch (stows.atlasPen[input]!.value) {
      .undo => 'annuler',
      .redo => 'refaire',
      final action when input.isGesture => _heldName(action),
      _ => null,
    };
    if (action != null) _run("window.ardoiseStylet?.('$action')");
  }
}
