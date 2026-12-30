import 'package:flutter/gestures.dart';
import 'package:perfect_freehand/perfect_freehand.dart';

/// Some pens keep reporting that they touch the tablet once lifted: they still
/// move, with a pressure that no longer changes at all. A hand never does that.
///
/// Returns how many of the last [points] were drawn that way.
int pointsInTheAir(List<PointVector> points) {
  final pressure = points.lastOrNull?.pressure;
  if (pressure == null || pressure <= 0 || pressure >= 1) return 0;
  var count = 0;
  for (var i = points.length - 1; i >= 0; i--) {
    if (points[i].pressure != pressure) break;
    count++;
  }
  // a real stroke begins lightly
  if (count == points.length) return count >= 4 ? count : 0;
  return count >= 9 ? count - 1 : 0;
}

/// How long the pen touched the tablet. When it skims it between two letters,
/// the tablet reports a contact that is shorter than any dot made by hand:
/// measured on 270 strokes, the quickest dot took 37 ms, most stray marks less
/// than 30.
class PenContact {
  static const _shortest = Duration(milliseconds: 30);

  static Duration? _start;
  static var _isStray = false;

  /// Whether the contact that just ended was not meant.
  static bool get isStray => _isStray;

  static void handleEvent(PointerEvent event) {
    if (event is PointerDownEvent) {
      _isStray = false;
      _start = event.kind == .stylus ? event.timeStamp : null;
    } else if (event is PointerUpEvent) {
      // without a duration, nothing is known: the ink is kept
      final contact = event.timeStamp - (_start ?? event.timeStamp);
      _isStray = contact > .zero && contact < _shortest;
      _start = null;
    }
  }
}
