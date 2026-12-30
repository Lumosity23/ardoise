import 'dart:math' as math;
import 'dart:ui';

/// One pen stroke, as the calculator sees it.
class InkStroke {
  new(this.id, this.points) : bounds = _boundsOf(points);

  final String id;
  final List<Offset> points;
  final Rect bounds;

  static Rect _boundsOf(List<Offset> points) {
    var bounds = points.first & Size.zero;
    for (final point in points) {
      bounds = bounds.expandToInclude(point & Size.zero);
    }
    return bounds;
  }

  late final bool isBar =
      bounds.width > 6 && bounds.height < math.max(5, bounds.width * 0.38);

  /// The direction of a stroke that is nearly straight, from -90° to 90°, or
  /// null for any other stroke.
  late final double? slope = _slope();

  double? _slope() {
    final along = points.last - points.first;
    final length = along.distance;
    if (length < 6) return null;
    for (final point in points) {
      final from = point - points.first;
      final off = (along.dx * from.dy - along.dy * from.dx).abs() / length;
      if (off > math.max(3, length * 0.18)) return null;
    }
    return math.atan(along.dy / (along.dx == 0 ? 1e-9 : along.dx));
  }

  InkStroke turned(double angle, Offset pivot) =>
      InkStroke(id, [for (final p in points) turn(p, angle, pivot)]);
}

Offset turn(Offset point, double angle, Offset pivot) {
  final c = math.cos(angle), s = math.sin(angle), d = point - pivot;
  return pivot + Offset(d.dx * c - d.dy * s, d.dx * s + d.dy * c);
}

/// A piece of a handwritten calculation.
sealed class InkPart {
  const new();
}

/// Strokes next to each other, to be read as one word.
class InkWord extends InkPart {
  const new(this.signs);

  /// The strokes of each sign: a `+` is one sign of two strokes.
  final List<List<InkStroke>> signs;
  List<InkStroke> get strokes => [for (final sign in signs) ...sign];
}

/// Strokes written higher and after a word: a power.
class InkPower extends InkPart {
  const new(this.signs);
  final List<List<InkStroke>> signs;
  List<InkStroke> get strokes => [for (final sign in signs) ...sign];
}

/// Something above a bar, and something below it.
class InkFraction extends InkPart {
  const new(this.numerator, this.denominator);
  final List<InkPart> numerator, denominator;
}

/// A handwritten line that has at least one equals sign.
class InkLine {
  new(
    this.sides,
    this.bounds,
    this.ids, {
    this.angle = 0,
    this.pivot = Offset.zero,
    this.strokes = const [],
    this.strikes = const [],
  });

  /// How much the line slopes down, in radians. [sides] and [bounds] are those
  /// of the line once it's level again, turned around [pivot].
  final double angle;
  final Offset pivot;

  /// What's between the equals signs. The last side is empty if the line ends
  /// with an equals sign: that's where the result goes.
  final List<List<InkPart>> sides;
  final Rect bounds;
  final Set<String> ids;

  /// The strokes of the line as they were written, even if it slopes.
  final List<InkStroke> strokes;

  /// Flat strokes where the result goes: they strike out its last decimals.
  /// They aren't part of the calculation.
  final List<InkStroke> strikes;

  bool get wantsResult => sides.last.isEmpty;

  /// The strokes of the line, whatever the order they were written in.
  late final key = (ids.toList()..sort()).join(' ');

  /// The height of a digit: a fraction makes the line taller, not its digits.
  double get digitHeight {
    final heights =
        [
            for (final sign in signs)
              sign
                  .map((stroke) => stroke.bounds)
                  .reduce((a, b) => a.expandToInclude(b)),
          ].where((b) => b.height > b.width * 0.6).map((b) => b.height).toList()
          ..sort();
    if (heights.isEmpty) return bounds.height;
    // Dots and commas are the small ones.
    final digits = heights.where((h) => h > heights.last * 0.45).toList();
    return digits[digits.length ~/ 2];
  }

  /// Every sign in reading order, without the equals signs and fraction bars.
  Iterable<List<InkStroke>> get signs {
    Iterable<List<InkStroke>> of(List<InkPart> parts) => parts.expand(
      (part) => switch (part) {
        InkWord(:final signs) || InkPower(:final signs) => signs,
        InkFraction(:final numerator, :final denominator) => of(
          numerator,
        ).followedBy(of(denominator)),
      },
    );
    return sides.expand(of);
  }
}

/// Finds the handwritten lines with an equals sign, from top to bottom. A line
/// may slope: it's read as if the page had been turned.
List<InkLine> findInkLines(Iterable<InkStroke> strokes) {
  final all = strokes.toList();
  final lines = <InkLine>[];
  final taken = <String>{};
  void find(double angle, Offset pivot, [Set<String> equals = const {}]) {
    final reach = _reachOf(all, equals);
    final left = [
      for (final stroke in all)
        if (!taken.contains(stroke.id))
          if (angle == 0)
            stroke
          else if (_isBeside(stroke, angle, pivot, reach))
            stroke.turned(-angle, pivot),
    ];
    for (final line in _findLevelLines(left, all, angle, pivot)) {
      if (!line.ids.containsAll(equals)) continue;
      lines.add(line);
      taken.addAll(line.ids);
    }
  }

  // The sloping ones first: a slight slope can look level, but badly read.
  for (final (angle, pivot, equals) in _slopes(all)) {
    if (!taken.containsAll(equals)) find(angle, pivot, equals);
  }
  find(0, Offset.zero);
  double height(InkLine line) =>
      turn(line.bounds.center, line.angle, line.pivot).dy;
  return lines..sort((a, b) => height(a).compareTo(height(b)));
}

/// How far above and below its equals sign a line may go: far more than a
/// fraction in a fraction. Turning a whole lesson for each slope takes long.
double _reachOf(List<InkStroke> strokes, Set<String> equals) {
  var size = 0.0;
  for (final stroke in strokes) {
    if (equals.contains(stroke.id)) {
      size = math.max(size, stroke.bounds.longestSide);
    }
  }
  return size * 20;
}

bool _isBeside(InkStroke stroke, double angle, Offset pivot, double reach) {
  final d = stroke.bounds.center - pivot;
  final height = d.dy * math.cos(angle) - d.dx * math.sin(angle);
  return height.abs() - stroke.bounds.longestSide < reach;
}

/// Nobody writes perfectly level: up to this angle, a line isn't sloping.
const _level = 9 * math.pi / 180;

/// Further than this, two bars are more likely an 11 or a //.
const _steep = 60 * math.pi / 180;

/// The slopes of the lines, from what looks like an equals sign. The line says
/// it better than its equals sign, which is short.
List<(double, Offset, Set<String>)> _slopes(List<InkStroke> strokes) {
  final slopes = <(double, Offset, Set<String>)>[];
  final bars = [
    for (final stroke in strokes)
      if (stroke.slope case final slope? when slope.abs() < _steep)
        (stroke, slope),
  ];
  for (final (i, (a, slopeA)) in bars.indexed) {
    for (final (b, slopeB) in bars.skip(i + 1)) {
      if ((slopeA - slopeB).abs() > 0.45) continue;
      final lengthA = (a.points.last - a.points.first).distance;
      final apart = (a.bounds.center - b.bounds.center).distance;
      if (apart > lengthA * 1.3) continue;
      final sign = (slopeA + slopeB) / 2;
      final pivot = (a.bounds.center + b.bounds.center) / 2;
      if (_findEquals([a.turned(-sign, pivot), b.turned(-sign, pivot)])
          .isEmpty) {
        continue;
      }
      final slope = _slopeOfLine(strokes, a, b, sign, pivot);
      if (slope.abs() > _level) slopes.add((slope, pivot, {a.id, b.id}));
    }
  }
  return slopes;
}

/// Follows the signs before the equals sign, from one to the next.
double _slopeOfLine(
  List<InkStroke> strokes,
  InkStroke a,
  InkStroke b,
  double sign,
  Offset pivot,
) {
  final size = math.max(
    (a.points.last - a.points.first).distance,
    (b.points.last - b.points.first).distance,
  );
  final left = [
    for (final stroke in strokes)
      if (!identical(stroke, a) && !identical(stroke, b)) stroke,
  ];
  final centers = <Offset>[];
  var at = pivot;
  while (centers.length < 12) {
    InkStroke? next;
    var nearest = size * 2.6;
    for (final stroke in left) {
      final d = stroke.bounds.center - at;
      if (d.dx > 0 || d.dy.abs() > d.dx.abs() * 2 + size * 0.3) continue;
      if (d.distance < nearest) {
        nearest = d.distance;
        next = stroke;
      }
    }
    if (next == null) break;
    left.remove(next);
    centers.add(at = next.bounds.center);
  }
  // The equals sign alone has to slope clearly.
  final alone = sign.abs() < _level * 1.7 ? 0.0 : sign;
  if (centers.isEmpty) return alone;
  final far = centers.last - pivot;
  if (far.distance < size * 1.5 || far.dx.abs() < 1) return alone;
  final line = math.atan(far.dy / far.dx);
  // Everything must be about on the line, or this is a fraction.
  final straight = centers.every((center) {
    final d = center - pivot;
    return (far.dx * d.dy - far.dy * d.dx).abs() / far.distance < size * 0.6;
  });
  return straight && (line - sign).abs() < 0.6 ? line : alone;
}

List<InkLine> _findLevelLines(
  List<InkStroke> all,
  List<InkStroke> asWritten,
  double angle,
  Offset pivot,
) {
  final equals = _findEquals(all);
  final taken = <InkStroke>{};
  final lines = <InkLine>[];
  for (final sign in equals) {
    if (taken.contains(sign.$1)) continue;
    final row = _rowAround(sign, all);
    taken.addAll(row);
    final signs = [
      for (final other in equals)
        if (row.contains(other.$1) && row.contains(other.$2)) other,
    ]..sort((a, b) => a.$1.bounds.left.compareTo(b.$1.bounds.left));
    final bars = {
      for (final (a, b) in signs) ...[a, b],
    };
    final strikes = _strikesAfter(signs.last, row, all, taken);
    row.removeAll(strikes);
    taken.addAll(strikes);
    final rest = row.difference(bars);

    final sides = <List<InkPart>>[];
    var from = double.negativeInfinity;
    for (final to in [
      for (final (a, _) in signs) a.bounds.center.dx,
      double.infinity,
    ]) {
      sides.add(
        _layOut([
          for (final stroke in rest)
            if (stroke.bounds.center.dx >= from && stroke.bounds.center.dx < to)
              stroke,
        ]),
      );
      from = to;
    }
    if (sides.first.isEmpty) continue;
    final ids = {for (final stroke in row) stroke.id};
    lines.add(
      InkLine(
        sides,
        row.map((s) => s.bounds).reduce((a, b) => a.expandToInclude(b)),
        ids,
        angle: angle,
        pivot: pivot,
        strokes: [
          for (final stroke in asWritten)
            if (ids.contains(stroke.id)) stroke,
        ],
        strikes: strikes,
      ),
    );
  }
  return lines;
}

/// The bars on the right of the last equals sign, if there's nothing else
/// there: the result isn't ink, so they can only be drawn on it.
List<InkStroke> _strikesAfter(
  (InkStroke, InkStroke) sign,
  Set<InkStroke> row,
  List<InkStroke> all,
  Set<InkStroke> taken,
) {
  final bounds = sign.$1.bounds.expandToInclude(sign.$2.bounds);
  final size = math.max(bounds.width, bounds.height * 1.5);
  final after = [
    for (final stroke in all)
      if (!identical(stroke, sign.$1) &&
          !identical(stroke, sign.$2) &&
          (row.contains(stroke) || !taken.contains(stroke)) &&
          stroke.bounds.left > bounds.center.dx &&
          stroke.bounds.left < bounds.right + size * 14 &&
          (stroke.bounds.center.dy - bounds.center.dy).abs() < size * 1.1)
        stroke,
  ];
  return after.isNotEmpty && after.every((stroke) => stroke.isBar)
      ? after
      : const [];
}

/// Two bars of about the same width, one above the other, with nothing
/// in between.
List<(InkStroke, InkStroke)> _findEquals(List<InkStroke> strokes) {
  final bars = strokes.where((s) => s.isBar).toList();
  final used = <InkStroke>{};
  final found = <(InkStroke, InkStroke)>[];
  for (final a in bars) {
    if (used.contains(a)) continue;
    InkStroke? best;
    var bestGap = double.infinity;
    for (final b in bars) {
      if (identical(a, b) || used.contains(b)) continue;
      final small = math.min(a.bounds.width, b.bounds.width);
      final large = math.max(a.bounds.width, b.bounds.width);
      final overlap =
          math.min(a.bounds.right, b.bounds.right) -
          math.max(a.bounds.left, b.bounds.left);
      final gap = (a.bounds.center.dy - b.bounds.center.dy).abs();
      if (large > small * 2 || overlap < small * 0.6) continue;
      if (gap < large * 0.15 || gap > large * 1.1 || gap >= bestGap) continue;
      best = b;
      bestGap = gap;
    }
    if (best == null) continue;
    final both = a.bounds.expandToInclude(best.bounds);
    // A stroke across the bars makes it ≠, a stroke between them a fraction.
    final crossed = strokes.any(
      (s) =>
          !identical(s, a) &&
          !identical(s, best) &&
          s.bounds.overlaps(both.deflate(both.width * 0.1)),
    );
    if (crossed) continue;
    used.addAll([a, best]);
    found.add((a, best));
  }
  return found;
}

/// The strokes on the same row as the equals sign, without big gaps.
Set<InkStroke> _rowAround(
  (InkStroke, InkStroke) sign,
  List<InkStroke> strokes,
) {
  final row = {sign.$1, sign.$2};
  var bounds = sign.$1.bounds.expandToInclude(sign.$2.bounds);
  final axis = bounds.center.dy;
  // The height of a digit isn't known yet, the equals sign gives an idea.
  var size = math.max(bounds.width, bounds.height * 1.5);
  final bars = <InkStroke>[];
  while (true) {
    final next = strokes.where((stroke) {
      final b = stroke.bounds;
      final distance = math.max(bounds.left - b.right, b.left - bounds.right);
      if (distance > size * 1.6) return false;
      if (b.height > size * 6 || b.width > size * 12) return false;
      final isBeside =
          b.top < axis + size * 0.75 && b.bottom > axis - size * 0.75 ||
          // Above or below something already in the row: a fraction, a power.
          bars.any(
            (bar) =>
                b.center.dx > bar.bounds.left &&
                b.center.dx < bar.bounds.right &&
                (b.center.dy - bar.bounds.center.dy).abs() < size * 1.8,
          );
      return isBeside && !row.contains(stroke);
    }).toList();
    if (next.isEmpty) return row;
    for (final stroke in next) {
      row.add(stroke);
      if (stroke.isBar) bars.add(stroke);
      bounds = bounds.expandToInclude(stroke.bounds);
      size = math.max(size, math.min(stroke.bounds.height, size * 1.5));
    }
  }
}

/// What's over or under a fraction bar. People often write past the end of the
/// bar, so what follows closely is included too.
List<InkStroke> _sideOf(
  InkStroke bar,
  List<InkStroke> strokes, {
  required bool above,
}) {
  final slack = math.max(6.0, bar.bounds.height);
  final candidates = [
    for (final s in strokes)
      if (!identical(s, bar) &&
          (above
              ? s.bounds.bottom < bar.bounds.bottom + slack
              : s.bounds.top > bar.bounds.top - slack))
        s,
  ];
  final side = [
    for (final s in candidates)
      if (s.bounds.center.dx > bar.bounds.left &&
          s.bounds.center.dx < bar.bounds.right)
        s,
  ];
  if (side.isEmpty) return side;
  while (true) {
    final bounds = side
        .map((s) => s.bounds)
        .reduce((a, b) => a.expandToInclude(b));
    final next = [
      for (final s in candidates)
        if (!side.contains(s) &&
            s.bounds.top < bounds.bottom &&
            s.bounds.bottom > bounds.top &&
            math.max(
                  bounds.left - s.bounds.right,
                  s.bounds.left - bounds.right,
                ) <
                bounds.height * 0.6 &&
            s.bounds.center.dx > bar.bounds.left - bounds.height &&
            s.bounds.center.dx < bar.bounds.right + bounds.height)
          s,
    ];
    if (next.isEmpty) return side;
    side.addAll(next);
  }
}

List<InkPart> _layOut(List<InkStroke> strokes, [int depth = 0]) {
  if (strokes.isEmpty) return const [];

  // Fractions first: the longest bar with something above and below.
  final bars = strokes.where((s) => s.isBar).toList()
    ..sort((a, b) => b.bounds.width.compareTo(a.bounds.width));
  if (depth < 5) {
    for (final bar in bars) {
      final above = _sideOf(bar, strokes, above: true);
      final below = _sideOf(bar, strokes, above: false);
      // The bars of a 5, a ÷ or a ± also have strokes around them.
      bool holds(List<InkStroke> side) =>
          side.any((s) => s.bounds.height > 8 && !s.isBar);
      if (!holds(above) || !holds(below)) continue;
      final inside = {bar, ...above, ...below};
      return [
        ..._layOut([
          for (final s in strokes)
            if (!inside.contains(s) &&
                s.bounds.center.dx < bar.bounds.center.dx)
              s,
        ], depth + 1),
        InkFraction(_layOut(above, depth + 1), _layOut(below, depth + 1)),
        ..._layOut([
          for (final s in strokes)
            if (!inside.contains(s) &&
                s.bounds.center.dx >= bar.bounds.center.dx)
              s,
        ], depth + 1),
      ];
    }
  }

  // Then signs, from left to right: strokes on top of each other are one sign.
  final sorted = [...strokes]
    ..sort((a, b) => a.bounds.left.compareTo(b.bounds.left));
  final signs = <List<InkStroke>>[];
  Rect? last;
  for (final stroke in sorted) {
    final b = stroke.bounds;
    if (last != null &&
        math.min(last.right, b.right) - math.max(last.left, b.left) >
            math.min(last.width, b.width) * 0.4) {
      signs.last.add(stroke);
      last = last.expandToInclude(b);
    } else {
      signs.add([stroke]);
      last = b;
    }
  }

  final parts = <InkPart>[];
  Rect? base;
  for (final sign in signs) {
    final bounds = sign
        .map((s) => s.bounds)
        .reduce((a, b) => a.expandToInclude(b));
    final isPower =
        base != null &&
        base.height > 10 &&
        bounds.height > base.height * 0.2 &&
        bounds.bottom < base.top + base.height * 0.6 &&
        bounds.center.dy < base.top + base.height * 0.25;
    if (isPower) {
      if (parts.last case InkPower(:final signs)) {
        signs.add(sign);
      } else {
        parts.add(InkPower([sign]));
      }
      continue;
    }
    if (parts.lastOrNull case InkWord(:final signs)) {
      signs.add(sign);
    } else {
      parts.add(InkWord([sign]));
    }
    // A minus, a dot or a comma says nothing about the height of the line.
    final hangs =
        base != null &&
        bounds.top > base.top + base.height * 0.4 &&
        bounds.bottom > base.bottom + base.height * 0.1;
    if (base == null || bounds.height > base.height * 0.62 && !hangs) {
      base = bounds;
    }
  }
  return parts;
}
