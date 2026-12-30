import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

/// A stroke: where the pen was, and how hard it pressed.
class _Stroke {
  final points = <Offset>[];
  final forces = <double>[];
}

/// What is written on a [ScratchSheet]. Nothing of it is kept.
class Scratch extends ChangeNotifier {
  final _strokes = <_Stroke>[];
  bool get isEmpty => _strokes.isEmpty;

  /// Whether it can only be read.
  bool get isDone => _isDone;
  var _isDone = false;
  set isDone(bool isDone) {
    _isDone = isDone;
    notifyListeners();
  }

  void _changed() => notifyListeners();

  void undo() {
    if (_isDone || _strokes.isEmpty) return;
    _strokes.removeLast();
    notifyListeners();
  }

  void clear() {
    _strokes.clear();
    notifyListeners();
  }
}

/// A sheet to write an answer on before looking at the right one.
class ScratchSheet extends StatefulWidget {
  const new(this.scratch, {super.key, this.hint});

  final Scratch scratch;

  /// Shown while nothing is written.
  final String? hint;

  @override
  State<ScratchSheet> createState() => _ScratchSheetState();
}

class _ScratchSheetState extends State<ScratchSheet> {
  Scratch get _scratch => widget.scratch;

  /// The pen or finger that is writing.
  int? _pointer;
  var _hasPen = false;

  /// Whether that pen erases: its other end, or its button as in the notes.
  var _isErasing = false;

  void _down(PointerDownEvent event) {
    if (_pointer != null || _scratch.isDone) return;
    final isPen = event.kind == .stylus || event.kind == .invertedStylus;
    if (isPen) _hasPen = true;
    // The button that moves the page in the notes: nothing to move here.
    if (event.kind == .stylus && event.buttons & kSecondaryStylusButton != 0) {
      return;
    }
    // The hand resting on the screen.
    if (_hasPen && event.kind == .touch) return;
    if (event.kind == .mouse && event.buttons != kPrimaryButton) return;
    _pointer = event.pointer;
    _isErasing =
        event.kind == .invertedStylus ||
        event.kind == .stylus && event.buttons & kPrimaryStylusButton != 0;
    if (_isErasing) return _erase(event);
    _scratch._strokes.add(_Stroke());
    _move(event);
  }

  void _move(PointerEvent event) {
    if (event.pointer != _pointer || _scratch.isDone) return;
    if (_isErasing) return _erase(event);
    // taken back under the pen
    final stroke = _scratch._strokes.lastOrNull;
    if (stroke == null || stroke.points.lastOrNull == event.localPosition) {
      return;
    }
    final range = event.pressureMax - event.pressureMin;
    stroke.points.add(event.localPosition);
    stroke.forces.add(
      event.kind == .stylus && range > 0
          ? ((event.pressure - event.pressureMin) / range).clamp(0, 1)
          : .5,
    );
    _scratch._changed();
  }

  void _up(PointerEvent event) {
    if (event.pointer == _pointer) _pointer = null;
  }

  /// Takes away the strokes under the pen, whole.
  void _erase(PointerEvent event) {
    const reach = 12.0;
    final to = event.localPosition, from = to - event.localDelta;
    bool isTouched(_Stroke stroke) {
      for (var i = 0; i < stroke.points.length; i++) {
        final a = stroke.points[math.max(0, i - 1)], b = stroke.points[i];
        // a fast pen jumps: look all along its way
        final steps = ((to - from).distance / reach).ceil().clamp(1, 50);
        for (var step = 0; step <= steps; step++) {
          final pen = Offset.lerp(from, to, step / steps)!;
          final way = b - a, length = way.distanceSquared;
          final along = length == 0
              ? .0
              : (((pen - a).dx * way.dx + (pen - a).dy * way.dy) / length)
                    .clamp(.0, 1.0);
          if ((a + way * along - pen).distance <= reach) return true;
        }
      }
      return false;
    }

    if (!_scratch._strokes.any(isTouched)) return;
    _scratch._strokes.removeWhere(isTouched);
    _scratch._changed();
  }

  @override
  Widget build(BuildContext context) {
    final colors = ColorScheme.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.surfaceContainerLowest,
        border: Border.all(color: colors.outlineVariant),
        borderRadius: .circular(16),
      ),
      child: ClipRRect(
        borderRadius: .circular(16),
        child: Listener(
          behavior: .opaque,
          onPointerDown: _down,
          onPointerMove: _move,
          onPointerUp: _up,
          onPointerCancel: _up,
          child: ListenableBuilder(
            listenable: _scratch,
            builder: (context, _) => CustomPaint(
              size: .infinite,
              painter: _InkPainter(_scratch._strokes, colors.onSurface),
              child: _scratch.isEmpty && !_scratch.isDone
                  ? Center(
                      child: Text(
                        widget.hint ?? '',
                        textAlign: .center,
                        style: TextTheme.of(context).bodyMedium
                            ?.copyWith(color: colors.onSurfaceVariant),
                      ),
                    )
                  : const SizedBox.expand(),
            ),
          ),
        ),
      ),
    );
  }
}

class _InkPainter extends CustomPainter {
  new(this.strokes, this.color);
  final List<_Stroke> strokes;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeCap = .round;
    for (final _Stroke(:points, :forces) in strokes) {
      for (var i = 0; i < points.length; i++) {
        paint.strokeWidth = 1.6 + 2.8 * forces[i];
        canvas.drawLine(points[math.max(0, i - 1)], points[i], paint);
      }
    }
  }

  // The strokes are changed in place.
  @override
  bool shouldRepaint(_InkPainter old) => true;
}
