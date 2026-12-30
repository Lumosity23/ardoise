import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:saber/data/prefs.dart';

/// What somebody can do with a pen besides writing.
enum PenInput {
  /// The button next to the tip.
  button1('Bouton 1'),
  button2('Bouton 2'),
  button3('Bouton 3'),

  /// The other end of the pen.
  tail('Le bout gomme'),

  /// Tapping the body of the pen twice.
  doubleTap('Double tap'),
  squeeze('Pincer le stylet');

  new(this.title);

  final String title;

  /// Whether it only happens. The others last until they are let go.
  bool get isGesture => this == doubleTap || this == squeeze;

  /// How it shows on the drawing of the pen.
  String get mark => switch (this) {
    button1 => '1',
    button2 => '2',
    button3 => '3',
    tail => 'G',
    doubleTap => '×2',
    squeeze => '><',
  };
}

/// What a [PenInput] does. Saved by index: only add at the end.
enum PenAction {
  eraser('Gomme'),
  undo('Annuler'),
  redo('Rétablir'),
  select('Lasso'),
  nothing('Rien'),
  move('Déplacer la page'),
  highlighter('Surligneur');

  new(this.title);

  final String title;

  /// Whether it's done at once, and not for as long as a button is held.
  bool get isInstant => this == undo || this == redo;

  /// Moving the page only makes sense while a button is held.
  static List<PenAction> of(PenInput input) => [
    for (final action in const [
      eraser,
      select,
      highlighter,
      move,
      undo,
      redo,
      nothing,
    ])
      if (action != move || !input.isGesture) action,
  ];
}

/// What the user presses on the pen, however the device says it: with what
/// touches the screen, as the keys of a keyboard, or in a way of its brand
/// (see `PenSignals.kt`).
class PenInputs with ChangeNotifier {
  new _();

  static final instance = PenInputs._();

  static const channel = EventChannel('ardoise/stylet');

  /// The buttons that are down, from what is on or over the screen, and from
  /// the keys. Many pens say both: a button is only pressed once.
  var _fromPointer = const <PenInput>{};
  final _fromKeys = <PenInput>{};
  Set<PenInput> get down => {..._fromPointer, ..._fromKeys};

  /// Those that came as keys: a web page doesn't see them.
  Set<PenInput> get keys => _fromKeys;

  final _pressed = StreamController<PenInput>.broadcast(sync: true);

  /// Each button when it goes down, and each gesture.
  Stream<PenInput> get pressed => _pressed.stream;

  /// What the button that is down does for as long as it's held.
  PenAction? get held => heldAmong(down);

  PenAction? heldAmong(Set<PenInput> inputs) {
    for (final input in PenInput.values) {
      if (!inputs.contains(input)) continue;
      final action = stows.atlasPen[input]!.value;
      if (!action.isInstant && action != .nothing) return action;
    }
    return null;
  }

  var _isListening = false;

  /// Can be called many times.
  void listen() {
    if (_isListening) return;
    _isListening = true;
    // also tells when the pen goes away
    GestureBinding.instance.pointerRouter.addGlobalRoute(onPointer);
    if (defaultTargetPlatform != .android) return;
    channel.receiveBroadcastStream().listen(onSignal, onError: (_) {});
  }

  /// Whoever needs to know before it draws gives its events first: the same one
  /// can come twice.
  void onPointer(PointerEvent event) {
    if (event.kind != .stylus && event.kind != .invertedStylus) return;
    // Flutter makes up hover events that know of no button
    if (event is PointerHoverEvent && event.synthesized) return;
    _forget?.cancel();
    final now = switch (event) {
      PointerCancelEvent() ||
      PointerRemovedEvent() ||
      PointerAddedEvent() => const <PenInput>{},
      PointerUpEvent() => buttonsOf(event).difference(const {PenInput.tail}),
      _ => buttonsOf(event),
    };
    _change(() => _fromPointer = now);
    // a button that is still held is not pressed again when the pen hovers, but
    // not all of them do
    if (event is PointerUpEvent && now.isNotEmpty) {
      _forget = Timer(
        const Duration(milliseconds: 250),
        () => _change(() => _fromPointer = const {}),
      );
    }
  }

  Timer? _forget;

  static Set<PenInput> buttonsOf(PointerEvent event) {
    final second = event.buttons & kSecondaryStylusButton != 0;
    // that is how Windows says that the pen is upside down
    final isWindows = defaultTargetPlatform == .windows;
    return {
      if (event.buttons & kPrimaryStylusButton != 0) .button1,
      if (second && !isWindows) .button2,
      if (event.kind == .invertedStylus || second && isWindows) .tail,
    };
  }

  /// What `PenSignals.kt` sends: the name of a [PenInput], after a `+` when it
  /// goes down and a `-` when it's let go.
  void onSignal(Object? signal) {
    if (signal is! String || signal.isEmpty) return;
    final phase = signal[0];
    final name = phase == '+' || phase == '-' ? signal.substring(1) : signal;
    final input = PenInput.values.asNameMap()[name];
    if (input == null) return;
    switch (phase) {
      case '+':
        _change(() => _fromKeys.add(input));
      case '-':
        _change(() => _fromKeys.remove(input));
      default:
        _tell(input);
    }
  }

  void _change(void Function() change) {
    final before = down;
    change();
    final now = down;
    if (setEquals(before, now)) return;
    notifyListeners();
    now.difference(before).forEach(_tell);
  }

  void _tell(PenInput input) {
    final heard = stows.atlasPenHeard.value;
    if (!heard.contains(input.name)) {
      stows.atlasPenHeard.value = [...heard, input.name];
    }
    _pressed.add(input);
  }

  /// As if nothing was held, when the app comes back: a button that was let go
  /// elsewhere would stay down.
  void reset() => _change(() {
    _forget?.cancel();
    _fromPointer = const {};
    _fromKeys.clear();
  });
}
