import 'dart:async';

import 'package:flutter/services.dart';
import 'package:saber/atlas/shapes/shape_recognizer.dart';
import 'package:saber/components/canvas/_stroke.dart';
import 'package:saber/data/tools/pen.dart';

/// Draw, keep the pen still, and the stroke becomes a neat shape. While the
/// pen stays down, moving it resizes the shape.
///
/// An idea of rnote-egui, see `docs/INSPIRATIONS.md`.
class HoldToShape {
  new({required this.onChanged});

  /// The stroke being drawn was replaced.
  final VoidCallback onChanged;

  static const holdDuration = Duration(milliseconds: 550);

  // In pixels on the screen, whatever the zoom.
  static const _restRadius = 6.0;
  static const _minSize = 32.0;

  var _isActive = false;
  Timer? _timer;
  double _scale = 1;
  Offset _rest = .zero, _last = .zero;

  Stroke? _drawn;
  RecognizedShape? _shape;
  Offset _grab = .zero;

  /// What the user really drew, if it was replaced by a shape.
  Stroke? get drawn => _drawn;

  /// [scale] is how many pixels of the screen one unit of the page takes.
  void start(Offset position, {required double scale}) {
    cancel();
    _isActive = true;
    _scale = scale;
    _rest = _last = position;
    _wait();
  }

  /// Returns true if the pen is now resizing a shape instead of drawing.
  bool update(Offset position) {
    if (!_isActive) return false;
    _last = position;
    final shape = _shape;
    if (shape != null) {
      final isStill = (position - _grab).distance * _scale <= _restRadius;
      _show(isStill ? shape : shape.dragged(_grab, position));
      return true;
    }
    if ((position - _rest).distance * _scale > _restRadius) {
      _rest = position;
      _wait();
    }
    return false;
  }

  /// Forgets the current stroke.
  void cancel() {
    _isActive = false;
    _timer?.cancel();
    _timer = null;
    _drawn = null;
    _shape = null;
  }

  void _wait() {
    _timer?.cancel();
    _timer = Timer(holdDuration, _recognize);
  }

  void _recognize() {
    final stroke = Pen.currentStroke;
    if (stroke == null) return;
    final points = stroke.path.toList();
    if (points.length < 3) return;

    // Without the trembling of the pen at rest.
    var end = points.length;
    while (end > 1 &&
        (points[end - 1] - _last).distance * _scale <= _restRadius) {
      end--;
    }
    final path = [...points.take(end), _last];
    var bounds = path.first & Size.zero;
    for (final point in path) {
      bounds = bounds.expandToInclude(point & Size.zero);
    }
    if (bounds.size.bottomRight(.zero).distance * _scale < _minSize) return;

    final shape = recognizeShape(path);
    if (shape == null) return;
    _drawn = stroke;
    _shape = shape;
    _grab = _last;
    unawaited(HapticFeedback.selectionClick());
    _show(shape);
  }

  void _show(RecognizedShape shape) {
    final drawn = _drawn!;
    final previous = Pen.currentStroke;
    Pen.currentStroke = drawn.atlasThrough(
      shape.points(drawn.options.size / 2),
      // the same stroke while it's being resized
      id: identical(previous, drawn) ? null : previous?.id,
    );
    onChanged();
  }
}
