import 'package:flutter/gestures.dart';

/// What a hand does on the sheet, from the first finger down to the last one
/// up. The fingers of a pinch neither land nor leave together: the first one
/// begins to draw, and the last one would, once the others are gone.
class HandOnScreen {
  /// Someone who draws for longer than this meant it, even if another finger
  /// touches the screen afterwards.
  static const _landing = Duration(milliseconds: 400);

  final _fingers = <int>{}, _pens = <int>{};
  Duration _start = .zero;
  var _hasSeveralFingers = false;
  var _isPinch = false;

  /// Whether several fingers have been there since the first one landed.
  bool get hasSeveralFingers => _hasSeveralFingers;

  /// Whether the second finger came quickly enough to have been expected: what
  /// the first one drew was not meant.
  bool get isPinch => _isPinch;

  /// Whether [event] comes from the palm that rests while the pen writes.
  bool isPalm(PointerEvent event) => event.kind == .touch && _pens.isNotEmpty;

  void handleEvent(PointerEvent event) {
    final pointers = switch (event.kind) {
      .touch => _fingers,
      .stylus || .invertedStylus => _pens,
      _ => null,
    };
    if (pointers == null) return;
    if (event is PointerUpEvent || event is PointerCancelEvent) {
      pointers.remove(event.pointer);
    } else if (event is PointerDownEvent) {
      if (event.kind == .touch && _fingers.isEmpty) {
        _start = event.timeStamp;
        _hasSeveralFingers = _isPinch = false;
      }
      pointers.add(event.pointer);
      if (_fingers.length == 2 && !_hasSeveralFingers) {
        _hasSeveralFingers = true;
        _isPinch = event.timeStamp - _start < _landing;
      }
    }
  }
}

/// Fingers and pens move the same sheet, but the pen comes first: when it
/// touches the screen, the hand that holds it rests there too and means
/// nothing. Its touches are forgotten, those that come later are ignored.
class PenFirstScaleGestureRecognizer extends ScaleGestureRecognizer {
  new({super.debugOwner});

  final _fingers = <int, PointerDownEvent>{};
  final _pens = <int>{};

  /// The pens on this sheet and on the one beside it, where the hand may rest.
  static final _allPens = <int>{};

  @override
  bool isPointerAllowed(PointerDownEvent event) =>
      (event.kind != .touch || _allPens.isEmpty) &&
      super.isPointerAllowed(event);

  @override
  void addAllowedPointer(PointerDownEvent event) {
    if (event.kind == .touch) {
      _fingers[event.pointer] = event;
    } else if (event.kind == .stylus || event.kind == .invertedStylus) {
      _fingers.values.toList().forEach(_cancel);
      _pens.add(event.pointer);
      _allPens.add(event.pointer);
    }
    super.addAllowedPointer(event);
  }

  void _cancel(PointerDownEvent finger) => handleEvent(
    PointerCancelEvent(
      timeStamp: finger.timeStamp,
      pointer: finger.pointer,
      kind: finger.kind,
      device: finger.device,
      position: finger.position,
    ).transformed(finger.transform),
  );

  @override
  void handleEvent(PointerEvent event) {
    if (event is PointerMoveEvent && _allPens.isNotEmpty) {
      // a pen is writing beside
      final finger = _fingers[event.pointer];
      if (finger != null) return _cancel(finger);
    }
    if (event is PointerUpEvent || event is PointerCancelEvent)
      _forget(event.pointer);
    super.handleEvent(event);
  }

  @override
  void rejectGesture(int pointer) {
    _forget(pointer);
    super.rejectGesture(pointer);
  }

  void _forget(int pointer) {
    _fingers.remove(pointer);
    if (_pens.remove(pointer)) _allPens.remove(pointer);
  }

  @override
  void dispose() {
    _allPens.removeAll(_pens);
    super.dispose();
  }
}
