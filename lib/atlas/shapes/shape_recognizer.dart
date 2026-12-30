// The method and most of the thresholds come from rnote-egui
// (https://github.com/anyhowfeel/rnote-egui, GPL-3.0-or-later),
// crates/rnote-compose/src/recognition, rewritten in Dart.

import 'dart:math';
import 'dart:ui';

enum ShapeKind { line, polyline, curve, polygon, triangle, rectangle, ellipse }

/// What a freehand stroke was meant to be.
class RecognizedShape {
  const new(this.kind, this.outline, this.anchor, {this.closed = false});

  final ShapeKind kind;

  /// The corners, or many points if the shape is round.
  final List<Offset> outline;

  /// The point that stays in place when the shape is dragged.
  final Offset anchor;
  final bool closed;

  static const _axisSnap = 6 * pi / 180;
  static const _rotationSnap = 4 * pi / 180;

  /// The shape resized and turned so that what was at [grab] follows [target].
  RecognizedShape dragged(Offset grab, Offset target) {
    if (kind == .line) {
      final start = outline.first;
      final end = outline.last + (target - grab);
      return .new(kind, [start, _snapToAxis(start, end)], start);
    }
    final from = grab - anchor, to = target - anchor;
    if (from.distance < 1e-6 || to.distance < 1e-6) return this;
    final scale = (to.distance / from.distance).clamp(0.05, 50.0);
    var angle = _angleBetween(from, to);
    if (angle.abs() < _rotationSnap) angle = 0;
    final turn = Offset(cos(angle), sin(angle)) * scale;
    return .new(
      kind,
      [
        for (final point in outline)
          anchor +
              Offset(
                (point - anchor).dx * turn.dx - (point - anchor).dy * turn.dy,
                (point - anchor).dx * turn.dy + (point - anchor).dy * turn.dx,
              ),
      ],
      anchor,
      closed: closed,
    );
  }

  /// The outline with points at most [step] apart, so that a stroke through
  /// them keeps its corners.
  List<Offset> points(double step) {
    final corners = [...outline, if (closed) outline.first];
    return [
      corners.first,
      for (var i = 1; i < corners.length; i++)
        for (
          var j = 1,
              count = max(
                1,
                ((corners[i] - corners[i - 1]).distance / step).ceil(),
              );
          j <= count;
          j++
        )
          Offset.lerp(corners[i - 1], corners[i], j / count)!,
    ];
  }
}

const _samples = 192;
const _cornerWindow = 5;

/// Recognizes a line, polyline, curve, polygon, triangle, rectangle, circle or
/// ellipse. `null` if the stroke is not close enough to any of them.
///
/// With [closedOnly] it doesn't look for the curve an open stroke may be, which
/// takes the longest.
RecognizedShape? recognizeShape(List<Offset> input, {bool closedOnly = false}) {
  final size = _extent(input);
  if (!size.isFinite || size <= 0) return null;
  final distinct = <Offset>[];
  for (final point in input) {
    if (distinct.isEmpty || (distinct.last - point).distance >= size * 0.004) {
      distinct.add(point);
    }
  }
  if (distinct.length < 2) return null;
  final points = _resample(distinct);

  if (_isStraight(points)) {
    final start = points.first;
    return .new(.line, [start, _snapToAxis(start, points.last)], start);
  }
  final outline = _closedOutline(points);
  if (outline != null) return _recognizeClosed(outline);
  return closedOnly ? null : _recognizeOpen(points);
}

/// If the stroke comes back to its start, its outline without what's too much.
List<Offset>? _closedOutline(List<Offset> points) {
  final size = _extent(points);
  if (_length(points) < size * 1.9) return null;
  var closest = points.length * 3 ~/ 4;
  for (var i = closest; i < points.length; i++) {
    if ((points[i] - points.first).distance <
        (points[closest] - points.first).distance) {
      closest = i;
    }
  }
  if ((points[closest] - points.first).distance >= size * 0.2) return null;
  return _resample(points.sublist(0, closest + 1));
}

RecognizedShape? _recognizeClosed(List<Offset> outline) {
  final size = _extent(outline);
  final ellipse = _fitEllipse(outline);
  final ellipseError = ellipse == null
      ? double.infinity
      : _meanDistance(outline, ellipse.outline, closed: true) / size;

  final corners = _fitCorners(outline, closed: true);
  if (corners != null) {
    final polygon = _withoutStubs(corners);
    if (polygon.length >= 3 &&
        _meanDistance(outline, polygon, closed: true) / size <
            ellipseError * 0.85) {
      return _polygon(polygon);
    }
  }
  return ellipseError < 0.032 ? ellipse : null;
}

RecognizedShape? _recognizeOpen(List<Offset> points) {
  final size = _extent(points);
  final corners = _fitCorners(points, closed: false);
  final curve = _fitCurve(points);
  // A single curve can't follow a real corner, so if it fits it is one.
  final isSmooth = curve != null && curve.error < size * 0.025;
  if (!isSmooth && corners != null && corners.length >= 3) {
    final error = _meanDistance(points, corners, closed: false) / size;
    if (curve == null || error < curve.error / size * 0.8) {
      return .new(.polyline, corners, points.first);
    }
  }
  if (curve == null || curve.error >= size * 0.04) return null;
  return .new(.curve, curve.points, points.first);
}

/// Replaces very short sides, a clumsy corner, by where their neighbours meet.
List<Offset> _withoutStubs(List<Offset> corners) {
  final result = [...corners];
  while (result.length > 3) {
    final n = result.length;
    Offset at(int i) => result[i % n];
    double length(int i) => (at(i + 1) - at(i)).distance;
    var stub = 0;
    var perimeter = 0.0;
    for (var i = 0; i < n; i++) {
      perimeter += length(i);
      if (length(i) < length(stub)) stub = i;
    }
    if (length(stub) >= perimeter * 0.07) break;
    final before = stub + n - 1, after = stub + 1;
    final meeting = _intersect(
      (at(before), at(before + 1) - at(before)),
      (at(after), at(after + 1) - at(after)),
    );
    if (meeting == null ||
        (meeting - (at(stub) + at(stub + 1)) / 2).distance >=
            length(stub) * 2) {
      break;
    }
    result[stub] = meeting;
    result.removeAt((stub + 1) % n);
  }
  return result;
}

RecognizedShape _polygon(List<Offset> corners) {
  final rectangle = _fitRectangle(corners);
  if (rectangle != null) return rectangle;
  final exact = corners.length == 3 ? _regularTriangle(corners) : corners;
  return .new(
    corners.length == 3 ? .triangle : .polygon,
    exact,
    _mean(exact),
    closed: true,
  );
}

RecognizedShape? _fitRectangle(List<Offset> corners) {
  if (corners.length != 4) return null;
  final edges = [for (var i = 0; i < 4; i++) corners[(i + 1) % 4] - corners[i]];
  var sine = 0.0, cosine = 0.0;
  for (var i = 0; i < 4; i++) {
    final turn = _angleBetween(edges[i], edges[(i + 1) % 4]).abs();
    if ((turn - pi / 2).abs() >= 20 * pi / 180) return null;
    // The angles of the edges repeat every quarter turn.
    sine += edges[i].distance * sin(4 * edges[i].direction);
    cosine += edges[i].distance * cos(4 * edges[i].direction);
  }
  var angle = atan2(sine, cosine) / 4;
  if (angle.abs() < RecognizedShape._axisSnap) angle = 0;

  final axis = Offset(cos(angle), sin(angle)), normal = _perp(axis);
  final u = [for (final c in corners) _dot(c, axis)]..sort();
  final v = [for (final c in corners) _dot(c, normal)]..sort();
  final center =
      axis * ((u[0] + u[1] + u[2] + u[3]) / 4) +
      normal * ((v[0] + v[1] + v[2] + v[3]) / 4);
  var halfU = (u[2] + u[3] - u[0] - u[1]) / 4;
  var halfV = (v[2] + v[3] - v[0] - v[1]) / 4;
  if (min(halfU, halfV) / max(halfU, halfV) > 0.9) {
    halfU = halfV = (halfU + halfV) / 2;
  }
  return .new(
    .rectangle,
    [
      for (final (x, y) in const [(-1, -1), (1, -1), (1, 1), (-1, 1)])
        center + axis * (x * halfU) + normal * (y * halfV),
    ],
    center,
    closed: true,
  );
}

/// Makes a triangle that is nearly equilateral, right angled or isosceles
/// exactly so, and a side that is nearly level exactly level.
List<Offset> _regularTriangle(List<Offset> corners) {
  Offset leg(int from, int to) => corners[(from + to) % 3] - corners[from];
  double turn(int i) => _angleBetween(leg(i, 1), leg(i, 2));
  bool similar(double a, double b) => (a - b).abs() <= max(a, b) * 0.1;

  var result = [...corners];
  final right = [
    for (var i = 0; i < 3; i++)
      if ((turn(i).abs() - pi / 2).abs() < 10 * pi / 180) i,
  ].firstOrNull;
  if ([0, 1, 2].every((i) => (turn(i).abs() - pi / 3).abs() < 9 * pi / 180)) {
    final center = _mean(corners);
    final radius = [for (final c in corners) (c - center).distance].average;
    final step = turn(0).sign * 2 * pi / 3;
    // Tripled, the directions of the three corners are the same.
    final directions = [for (final c in corners) (c - center).direction];
    var first =
        atan2(
          [for (final d in directions) sin(3 * d)].average,
          [for (final d in directions) cos(3 * d)].average,
        ) /
        3;
    first += ((directions[0] - first) / step).round() * step;
    result = [
      for (var i = 0; i < 3; i++)
        center + Offset.fromDirection(first + step * i, radius),
    ];
  } else if (right != null) {
    final a = leg(right, 1), b = leg(right, 2);
    final correction = (turn(right) - turn(right).sign * pi / 2) / 2;
    final equal = similar(a.distance, b.distance);
    final both = (a.distance + b.distance) / 2;
    result[(right + 1) % 3] =
        corners[right] +
        .fromDirection(a.direction + correction, equal ? both : a.distance);
    result[(right + 2) % 3] =
        corners[right] +
        .fromDirection(b.direction - correction, equal ? both : b.distance);
  } else {
    for (var i = 0; i < 3; i++) {
      if (!similar(leg(i, 1).distance, leg(i, 2).distance)) continue;
      final left = corners[(i + 1) % 3], other = corners[(i + 2) % 3];
      final middle = (left + other) / 2;
      final normal = _perp(other - left) / (other - left).distance;
      result[i] = middle + normal * _dot(corners[i] - middle, normal);
      break;
    }
  }

  // Turn it until its most level side is level.
  var tilt = double.infinity;
  for (var i = 0; i < 3; i++) {
    final direction = (result[(i + 1) % 3] - result[i]).direction;
    final off = direction - (direction / (pi / 2)).round() * pi / 2;
    if (off.abs() < tilt.abs()) tilt = off;
  }
  if (tilt.abs() >= RecognizedShape._axisSnap) return result;
  final center = _mean(result);
  return [
    for (final c in result)
      center +
          .fromDirection((c - center).direction - tilt, (c - center).distance),
  ];
}

RecognizedShape? _fitEllipse(List<Offset> outline) {
  Rect boundsAlong(Offset axis) {
    final normal = _perp(axis);
    var box = Rect.fromCircle(
      center: Offset(_dot(outline.first, axis), _dot(outline.first, normal)),
      radius: 0,
    );
    for (final p in outline) {
      final at = Offset(_dot(p, axis), _dot(p, normal));
      box = .fromLTRB(
        min(box.left, at.dx),
        min(box.top, at.dy),
        max(box.right, at.dx),
        max(box.bottom, at.dy),
      );
    }
    return box;
  }

  var axis = _fitLine(outline).$2;
  var box = boundsAlong(axis);
  if (box.shortestSide <= 0) return null;
  final isCircle = box.shortestSide / box.longestSide > 0.85;
  var angle = axis.direction;
  final quarter = (angle / (pi / 2)).round() * pi / 2;
  if (isCircle) {
    angle = 0;
  } else if ((angle - quarter).abs() < RecognizedShape._axisSnap * 1.5) {
    angle = quarter;
  }
  axis = .fromDirection(angle);
  box = boundsAlong(axis);
  final normal = _perp(axis);
  final center = axis * box.center.dx + normal * box.center.dy;
  final mean = (box.width + box.height) / 4;
  final a = isCircle ? mean : box.width / 2;
  final b = isCircle ? mean : box.height / 2;
  return .new(
    .ellipse,
    [
      for (var i = 0; i < _samples; i++)
        center +
            axis * (a * cos(2 * pi * i / _samples)) +
            normal * (b * sin(2 * pi * i / _samples)),
    ],
    center,
    closed: true,
  );
}

/// The corners of the path, if it is made of straight edges.
List<Offset>? _fitCorners(List<Offset> points, {required bool closed}) {
  final size = _extent(points), n = points.length;
  final turns = _sharpTurns(points, closed: closed);
  final indices = closed ? turns : [0, ...turns, n - 1];
  final count = indices.length;
  if (count > 20 || count < (closed ? 3 : 2)) return null;

  final lines = <(Offset, Offset)>[];
  for (var i = 0; i < (closed ? count : count - 1); i++) {
    final from = indices[i];
    var to = indices[(i + 1) % count];
    if (to <= from) to += n;
    final edge = [for (var j = from; j <= to; j++) points[j % n]];
    final chord = (edge.last - edge.first).distance;
    // A trembling hand trembles as much on short edges.
    final allowance = max(chord * 0.135, size * 0.02);
    if (edge.any(
      (p) => _segmentDistance(p, edge.first, edge.last) > allowance,
    )) {
      return null;
    }
    final trim = edge.length ~/ 8;
    lines.add(_fitLine(edge.sublist(trim, edge.length - trim)));
  }

  // Where the edges meet is more exact than the corners, which get rounded.
  final corners = [
    for (var i = 0; i < count; i++)
      () {
        final drawn = points[indices[i]];
        if (!closed && (i == 0 || i == count - 1)) return drawn;
        final meeting = _intersect(
          lines[(i + lines.length - 1) % lines.length],
          lines[i],
        );
        return meeting != null && (meeting - drawn).distance < size * 0.04
            ? meeting
            : drawn;
      }(),
  ];
  return _withoutTrembles(corners, size, closed: closed);
}

/// Drops the corners that only come from a trembling hand: too close to
/// another one, or where the path goes nearly straight on.
List<Offset> _withoutTrembles(
  List<Offset> corners,
  double size, {
  required bool closed,
}) {
  final result = [...corners];
  for (var i = 0; !closed && i < result.length - 1 && result.length > 2;) {
    if ((result[i + 1] - result[i]).distance >= size * 0.06) {
      i++;
    } else if (i == 0) {
      result.removeAt(1); // the ends stay where they were drawn
    } else if (i == result.length - 2) {
      result.removeAt(i);
    } else {
      result[i] = (result[i] + result[i + 1]) / 2;
      result.removeAt(i + 1);
    }
  }
  final low = closed ? 0 : 1;
  for (var i = low; i < result.length - low;) {
    if (result.length <= 3) break;
    final n = result.length;
    final before = result[(i + n - 1) % n], after = result[(i + 1) % n];
    final turn = _angleBetween(result[i] - before, after - result[i]).abs();
    if (turn < 15 * pi / 180) {
      result.removeAt(i);
    } else {
      i++;
    }
  }
  return result;
}

/// Where the direction changes a lot within a short stretch, which tells
/// corners from curves whatever the length of the edges.
List<int> _sharpTurns(List<Offset> points, {required bool closed}) {
  final n = points.length;
  if (n <= 2 * _cornerWindow) return [];
  final turns = <(int, double)>[];
  for (
    var i = closed ? 0 : _cornerWindow;
    i < (closed ? n : n - _cornerWindow);
    i++
  ) {
    final before = points[(i + n - _cornerWindow) % n];
    final after = points[(i + _cornerWindow) % n];
    final turn = _angleBetween(points[i] - before, after - points[i]).abs();
    if (turn >= 26 * pi / 180) turns.add((i, turn));
  }
  turns.sort((a, b) => b.$2.compareTo(a.$2));
  final corners = <int>[];
  for (final (i, _) in turns) {
    final isIsolated = corners.every((other) {
      final apart = (i - other).abs();
      return (closed ? min(apart, n - apart) : apart) > _cornerWindow;
    });
    if (isIsolated) corners.add(i);
  }
  return corners..sort();
}

bool _isStraight(List<Offset> points) {
  final start = points.first, end = points.last;
  final chord = (end - start).distance;
  if (chord <= 0 || _length(points) >= chord * 1.15) return false;
  var furthest = 0.0, left = 0.0, right = 0.0;
  for (final p in points) {
    final side = _cross(end - start, p - start) / (chord * chord);
    furthest = max(furthest, _segmentDistance(p, start, end) / chord);
    left = max(left, side);
    right = max(right, -side);
  }
  // A shaky line strays to both sides, a curve doesn't.
  return furthest <= (left > 0.015 && right > 0.015 ? 0.1 : 0.065);
}

/// The simplest of a quadratic or cubic curve that follows the points.
({List<Offset> points, double error})? _fitCurve(List<Offset> points) {
  final size = _extent(points);
  final quadratic = _fitBezier(points, cubic: false);
  if (quadratic != null && quadratic.error < size * 0.018) return quadratic;
  return _fitBezier(points, cubic: true) ?? quadratic;
}

({List<Offset> points, double error})? _fitBezier(
  List<Offset> points, {
  required bool cubic,
}) {
  final start = points.first, end = points.last;
  final total = _length(points);
  if (total <= 0) return null;
  var travelled = 0.0;
  final at = [
    for (var i = 0; i < points.length; i++)
      (travelled += i == 0 ? 0 : (points[i] - points[i - 1]).distance) / total,
  ];

  ({List<Offset> points, double error})? fitted;
  for (var round = 0; round < 12; round++) {
    var a11 = 0.0, a12 = 0.0, a22 = 0.0;
    var b1 = Offset.zero, b2 = Offset.zero;
    for (final (i, p) in points.indexed) {
      final t = at[i], s = 1 - t;
      final w1 = cubic ? 3 * s * s * t : 2 * s * t;
      final w2 = cubic ? 3 * s * t * t : 0.0;
      final ends = cubic
          ? start * (s * s * s) + end * (t * t * t)
          : start * (s * s) + end * (t * t);
      a11 += w1 * w1;
      a12 += w1 * w2;
      a22 += w2 * w2;
      b1 += (p - ends) * w1;
      b2 += (p - ends) * w2;
    }
    final determinant = cubic ? a11 * a22 - a12 * a12 : a11;
    if (determinant.abs() < 1e-12) return null;
    final c1 = cubic ? (b1 * a22 - b2 * a12) / determinant : b1 / a11;
    final c2 = cubic ? (b2 * a11 - b1 * a12) / determinant : Offset.zero;

    const steps = 96;
    final curve = [
      for (var i = 0; i <= steps; i++)
        () {
          final t = i / steps, s = 1 - t;
          return cubic
              ? start * (s * s * s) +
                    c1 * (3 * s * s * t) +
                    c2 * (3 * s * t * t) +
                    end * (t * t * t)
              : start * (s * s) + c1 * (2 * s * t) + end * (t * t);
        }(),
    ];
    var error = 0.0;
    for (final (i, p) in points.indexed) {
      var best = 0;
      for (var j = 1; j <= steps; j++) {
        if ((curve[j] - p).distanceSquared <
            (curve[best] - p).distanceSquared) {
          best = j;
        }
      }
      at[i] = best / steps;
      error = max(error, (curve[best] - p).distance);
    }
    fitted = (points: curve, error: error);
  }
  return fitted;
}

// --- geometry ---------------------------------------------------------------

double _dot(Offset a, Offset b) => a.dx * b.dx + a.dy * b.dy;
double _cross(Offset a, Offset b) => a.dx * b.dy - a.dy * b.dx;
Offset _perp(Offset a) => Offset(-a.dy, a.dx);
double _angleBetween(Offset a, Offset b) => atan2(_cross(a, b), _dot(a, b));

Offset _mean(List<Offset> points) =>
    points.reduce((a, b) => a + b) / points.length.toDouble();

double _length(List<Offset> points) {
  var length = 0.0;
  for (var i = 1; i < points.length; i++) {
    length += (points[i] - points[i - 1]).distance;
  }
  return length;
}

/// The diagonal of the bounding box.
double _extent(List<Offset> points) {
  if (points.isEmpty) return 0;
  var low = points.first, high = points.first;
  for (final p in points) {
    low = Offset(min(low.dx, p.dx), min(low.dy, p.dy));
    high = Offset(max(high.dx, p.dx), max(high.dy, p.dy));
  }
  return (high - low).distance;
}

/// [_samples] points at equal distances.
List<Offset> _resample(List<Offset> points) {
  final step = _length(points) / (_samples - 1);
  final result = [points.first];
  var travelled = 0.0;
  for (var i = 1; i < points.length; i++) {
    final from = points[i - 1], to = points[i];
    final length = (to - from).distance;
    while (result.length < _samples - 1 &&
        result.length * step <= travelled + length) {
      final share = length == 0
          ? 0.0
          : (result.length * step - travelled) / length;
      result.add(Offset.lerp(from, to, share)!);
    }
    travelled += length;
  }
  return result..add(points.last);
}

/// The line closest to the points: one of its points, and its direction.
(Offset, Offset) _fitLine(List<Offset> points) {
  final center = _mean(points);
  var xx = 0.0, xy = 0.0, yy = 0.0;
  for (final p in points) {
    final d = p - center;
    xx += d.dx * d.dx;
    xy += d.dx * d.dy;
    yy += d.dy * d.dy;
  }
  return (center, .fromDirection(atan2(2 * xy, xx - yy) / 2));
}

Offset? _intersect((Offset, Offset) a, (Offset, Offset) b) {
  final denominator = _cross(a.$2, b.$2);
  if (denominator.abs() < 1e-6) return null;
  return a.$1 + a.$2 * (_cross(b.$1 - a.$1, b.$2) / denominator);
}

Offset _snapToAxis(Offset start, Offset end) {
  final delta = end - start;
  final quarter = (delta.direction / (pi / 2)).round() * pi / 2;
  return (delta.direction - quarter).abs() < RecognizedShape._axisSnap * 0.75
      ? start + .fromDirection(quarter, delta.distance)
      : end;
}

double _segmentDistance(Offset p, Offset a, Offset b) {
  final ab = b - a;
  if (ab == Offset.zero) return (p - a).distance;
  final t = (_dot(p - a, ab) / ab.distanceSquared).clamp(0.0, 1.0);
  return (p - a - ab * t).distance;
}

double _meanDistance(
  List<Offset> points,
  List<Offset> path, {
  required bool closed,
}) {
  final segments = closed ? path.length : path.length - 1;
  return [
    for (final p in points)
      [
        for (var i = 0; i < segments; i++)
          _segmentDistance(p, path[i], path[(i + 1) % path.length]),
      ].reduce(min),
  ].average;
}

extension on List<double> {
  double get average => reduce((a, b) => a + b) / length;
}
