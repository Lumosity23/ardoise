import 'dart:math' as math;
import 'dart:ui';

import 'package:saber/atlas/calc/ink_lines.dart';
import 'package:saber/atlas/shapes/shape_recognizer.dart';

/// Something the user marked with the pen, without leaving their sentence.
sealed class InkSign {
  const new(this.id, this.sign, this.strokes);

  /// The first stroke of the sign: it names the sign across devices.
  final String id;

  /// Where the sign itself is.
  final Rect sign;

  /// What the sign is about, without the sign.
  final List<InkStroke> strokes;

  Rect get bounds => strokes.isEmpty ? sign : boundsOf(strokes);
}

/// `# Chapter`, `## Section`
class InkTitle extends InkSign {
  const new(super.id, super.sign, super.strokes, this.level);
  final int level;
}

/// `☐ to do`, with a mark in the box once it's done, or a star next to it.
class InkBox extends InkSign {
  const new(
    super.id,
    super.sign,
    super.strokes, {
    required this.isTicked,
    required this.isStarred,
  });
  final bool isTicked, isStarred;
}

/// What comes before a `?`.
class InkQuestion extends InkSign {
  const new(super.id, super.sign, super.strokes);
}

/// What the user framed, to find it in the summary of the course.
class InkFrame extends InkSign {
  const new(super.id, super.sign, super.strokes);
}

Rect boundsOf(Iterable<InkStroke> strokes) =>
    strokes.map((s) => s.bounds).reduce((a, b) => a.expandToInclude(b));

/// Finds the signs, from top to bottom. When in doubt there's no sign: what
/// was missed can be written again, what is wrong gets in the way.
List<InkSign> findInkSigns(List<InkStroke> strokes) {
  if (strokes.isEmpty) return const [];
  final used = <InkStroke>{};
  final signs = <InkSign>[];

  final hashes = _findHashes(strokes);
  used.addAll(hashes.expand((hash) => hash));
  signs.addAll(_titles(hashes, strokes));

  final rectangles = _findRectangles(strokes, used);
  final corners = {for (final (parts, _) in rectangles) ...parts};
  for (final (parts, rect) in rectangles) {
    final ids = parts.toSet();
    final inside = [
      for (final stroke in strokes)
        if (!ids.contains(stroke) &&
            !used.contains(stroke) &&
            rect
                .inflate(rect.shortestSide * .12)
                .contains(stroke.bounds.center))
          stroke,
    ];
    final isNeat = _isRectangle([for (final part in parts) ...part.points]);
    final box = _box(
      parts,
      rect,
      inside,
      strokes,
      used,
      corners,
      isNeat: isNeat,
    );
    if (box != null) {
      signs.add(box);
      used
        ..addAll(parts)
        ..addAll(inside);
    } else if (isNeat && _holdsWriting(rect, inside)) {
      signs.add(InkFrame(parts.first.id, rect, inside));
      used.addAll(parts);
    }
  }

  signs.addAll(_questions(strokes, used));
  return signs..sort((a, b) => a.sign.top.compareTo(b.sign.top));
}

// ----------------------------------------------------------------------- lines

/// What is written on the right of [start] on the same line, up to a gap.
List<InkStroke> _lineAfter(
  Rect start,
  Iterable<InkStroke> strokes, {
  double gap = 2.6,
}) {
  final height = start.height;
  final band = Rect.fromLTRB(
    start.left,
    start.top - height * .35,
    start.right,
    start.bottom + height * .35,
  );
  final candidates = [
    for (final stroke in strokes)
      if (stroke.bounds.center.dx > start.right &&
          stroke.bounds.center.dy > band.top &&
          stroke.bounds.center.dy < band.bottom &&
          stroke.bounds.height < height * 4)
        stroke,
  ]..sort((a, b) => a.bounds.left.compareTo(b.bounds.left));
  final line = <InkStroke>[];
  var right = start.right;
  // The letters tell better than the sign how far apart words are.
  for (final stroke in candidates) {
    if (stroke.bounds.left - right > height * gap) break;
    line.add(stroke);
    right = math.max(right, stroke.bounds.right);
  }
  return line;
}

/// A long line goes on below, when that starts under its words and not under
/// its box. Another box or a frame in the way is something else.
List<InkStroke> _withNextLines(
  Rect box,
  List<InkStroke> first,
  List<InkStroke> strokes,
  Set<InkStroke> corners,
) {
  final height = _letterHeight(first);
  final words = boundsOf(first);
  if (words.width < height * 8) return first;
  final all = [...first];
  var line = first;
  for (var i = 0; i < 4; i++) {
    // Tails of letters don't count: the middle of a line is where its strokes
    // have their centres.
    final middle = ([for (final stroke in line) stroke.bounds.center.dy]
      ..sort())[line.length ~/ 2];
    final below = [
      for (final stroke in strokes)
        if (!all.contains(stroke) &&
            stroke.bounds.height < height * 2.5 &&
            stroke.bounds.center.dy > middle + height * .8 &&
            stroke.bounds.center.dy < middle + height * 2.4 &&
            stroke.bounds.left < words.right + height * 3 &&
            stroke.bounds.right > box.left - height)
          stroke,
    ]..sort((a, b) => a.bounds.left.compareTo(b.bounds.left));
    if (below.isEmpty) break;
    final start = below.first.bounds;
    if (start.left < box.right - box.width * .2 ||
        start.left > words.left + height * 1.5 ||
        corners.any(
          (stroke) =>
              stroke.bounds.top < below.first.bounds.bottom &&
              stroke.bounds.bottom > middle + height * .8 &&
              stroke.bounds.left < words.right &&
              stroke.bounds.right > box.left,
        )) {
      break;
    }
    final next = <InkStroke>[];
    var right = start.left;
    for (final stroke in below) {
      if (stroke.bounds.left - right > height * 2.6) break;
      next.add(stroke);
      right = math.max(right, stroke.bounds.right);
    }
    all.addAll(next);
    line = next;
  }
  return all;
}

/// Whether something is written just before [start]: then it's no beginning.
bool _isBeginning(Rect start, Iterable<InkStroke> strokes) => !strokes.any(
  (stroke) =>
      stroke.bounds.center.dx < start.left &&
      start.left - stroke.bounds.right < start.height * 1.2 &&
      stroke.bounds.bottom > start.top + start.height * .15 &&
      stroke.bounds.top < start.bottom - start.height * .15,
);

/// The height of a letter with a stem, roughly.
double _letterHeight(List<InkStroke> line) {
  final heights = [for (final stroke in line) stroke.bounds.height]..sort();
  return heights[(heights.length * .8).floor().clamp(0, heights.length - 1)];
}

// ---------------------------------------------------------------------- titles

/// The `#`: two steep strokes that both cross two flat ones.
List<List<InkStroke>> _findHashes(List<InkStroke> strokes) {
  final steep = <InkStroke>[], flat = <InkStroke>[];
  for (final stroke in strokes) {
    final slope = stroke.slope?.abs();
    if (slope == null) continue;
    if (slope > 50 * math.pi / 180) steep.add(stroke);
    if (slope < 35 * math.pi / 180) flat.add(stroke);
  }
  bool crosses(InkStroke a, InkStroke b) =>
      _cross(a.points.first, a.points.last, b.points.first, b.points.last);

  final hashes = <List<InkStroke>>[];
  final used = <InkStroke>{};
  steep.sort((a, b) => a.bounds.left.compareTo(b.bounds.left));
  for (final (i, a) in steep.indexed) {
    for (final b in steep.skip(i + 1)) {
      if (b.bounds.left > a.bounds.right + a.bounds.height * 1.4) break;
      if (used.contains(a) || used.contains(b)) continue;
      if (!a.bounds.inflate(a.bounds.height).overlaps(b.bounds)) continue;
      if (!_similar(a.bounds.height, b.bounds.height, 2)) continue;
      final both = a.bounds.expandToInclude(b.bounds);
      if (both.width > both.height * 1.4) continue;
      final across = [
        for (final c in flat)
          if (!used.contains(c) &&
              c.bounds.width < both.height * 2.4 &&
              crosses(a, c) &&
              crosses(b, c))
            c,
      ];
      // More than two is a grid.
      if (across.length != 2 ||
          !_similar(across[0].bounds.width, across[1].bounds.width, 2)) {
        continue;
      }
      final hash = [a, b, ...across];
      // A globe or a window has more in it than a `#`.
      if (strokes.any(
        (s) => !hash.contains(s) && both.contains(s.bounds.center),
      )) {
        continue;
      }
      used.addAll(hash);
      hashes.add(hash);
    }
  }
  return hashes;
}

bool _similar(double a, double b, double times) =>
    math.max(a, b) <= math.min(a, b) * times;

bool _cross(Offset a, Offset b, Offset c, Offset d) {
  double side(Offset p, Offset q, Offset r) =>
      (q.dx - p.dx) * (r.dy - p.dy) - (q.dy - p.dy) * (r.dx - p.dx);
  return side(a, b, c) * side(a, b, d) < 0 && side(c, d, a) * side(c, d, b) < 0;
}

Iterable<InkTitle> _titles(
  List<List<InkStroke>> hashes,
  List<InkStroke> strokes,
) sync* {
  final left = [...hashes]
    ..sort((a, b) => boundsOf(a).left.compareTo(boundsOf(b).left));
  while (left.isNotEmpty) {
    final group = [left.removeAt(0)];
    var bounds = boundsOf(group.first);
    left.removeWhere((hash) {
      final next = boundsOf(hash);
      final follows =
          next.left - bounds.right < bounds.height * 1.1 &&
          (next.center.dy - bounds.center.dy).abs() < bounds.height * .6;
      if (follows) {
        group.add(hash);
        bounds = bounds.expandToInclude(next);
      }
      return follows;
    });
    final own = {for (final hash in group) ...hash};
    final others = [
      for (final stroke in strokes)
        if (!own.contains(stroke)) stroke,
    ];
    if (group.length > 4 || !_isBeginning(bounds, others)) continue;
    final line = _lineAfter(bounds, others);
    if (line.isEmpty) continue;
    // A `#` as tall as the text, not a drawing with a legend.
    if (!_similar(_letterHeight(line), bounds.height, 3.5)) continue;
    yield InkTitle(group.first.first.id, bounds, line, group.length);
  }
}

// ----------------------------------------------------------- boxes and frames

/// What each stroke is, whatever is around it: the same one is looked at
/// several times.
final _looseRectangles = Expando<bool>(), _hooks = Expando<bool>();

/// Rectangles drawn in one or two strokes, the largest first.
List<(List<InkStroke>, Rect)> _findRectangles(
  List<InkStroke> strokes,
  Set<InkStroke> used,
) {
  final found = <(List<InkStroke>, Rect)>[];
  final open = <InkStroke>[];
  for (final stroke in strokes) {
    if (used.contains(stroke)) continue;
    final bounds = stroke.bounds;
    if (bounds.shortestSide < 8 || stroke.points.length < 5) continue;
    final ends = (stroke.points.last - stroke.points.first).distance;
    if (ends < bounds.longestSide * .45) {
      if (_looseRectangles[stroke] ??= _isRectangle(
        stroke.points,
        isLoose: true,
      )) {
        found.add(([stroke], bounds));
        continue;
      }
    }
    open.add(stroke);
  }
  // An L and a 7 make a box too.
  final taken = <InkStroke>{};
  open.sort((a, b) => a.bounds.left.compareTo(b.bounds.left));
  for (final (i, a) in open.indexed) {
    for (final b in open.skip(i + 1)) {
      if (b.bounds.left > a.bounds.right) break;
      if (!a.bounds.inflate(4).overlaps(b.bounds)) continue;
      if (taken.contains(a) || taken.contains(b)) continue;
      if (!_similar(a.bounds.width, b.bounds.width, 1.5) ||
          !_similar(a.bounds.height, b.bounds.height, 1.5)) {
        continue;
      }
      final near = a.bounds.longestSide * .3;
      final forward = b.points, backward = [...b.points.reversed];
      for (final points in [forward, backward]) {
        if ((a.points.last - points.first).distance > near ||
            (a.points.first - points.last).distance > near) {
          continue;
        }
        if (!_isRectangle([...a.points, ...points], isLoose: true)) continue;
        found.add(([a, b], a.bounds.expandToInclude(b.bounds)));
        taken.addAll([a, b]);
        break;
      }
    }
  }
  return found..sort(
    (a, b) => (b.$2.width * b.$2.height).compareTo(a.$2.width * a.$2.height),
  );
}

/// The shape recognizer is made for drawings: on something as small as a box,
/// the trembling of a hand bothers it. Here the corners decide: a circle stays
/// at a fifth of its size from those of the square around it.
///
/// Drawn fast, a box has round corners, up to those of a D: if [isLoose] this
/// is accepted, and what's around the box has to decide.
bool _isRectangle(List<Offset> points, {bool isLoose = false}) {
  final b = boundsOf([InkStroke('', points)]);
  final side = b.shortestSide;
  if (side <= 0) return false;
  final toCorners = [
    for (final corner in [b.topLeft, b.topRight, b.bottomRight, b.bottomLeft])
      points.map((p) => (p - corner).distance).reduce(math.min) / side,
  ];
  // Everything is along the sides, nothing goes through the middle.
  double toSide(Offset p) => math.min(
    math.min(p.dx - b.left, b.right - p.dx),
    math.min(p.dy - b.top, b.bottom - p.dy),
  );
  if (toCorners.reduce(math.max) < (isLoose ? .28 : .18) &&
      toCorners.reduce((a, b) => a + b) / 4 < (isLoose ? .175 : .14) &&
      points.every((p) => toSide(p) < side * .25)) {
    return true;
  }
  // A frame that slopes a little, longer than it's high.
  return b.longestSide > side * 1.3 &&
      toCorners.reduce(math.max) < .6 &&
      recognizeShape(points, closedOnly: true)?.kind == .rectangle;
}

InkBox? _box(
  List<InkStroke> parts,
  Rect rect,
  List<InkStroke> inside,
  List<InkStroke> strokes,
  Set<InkStroke> used,
  Set<InkStroke> corners, {
  required bool isNeat,
}) {
  if (!_similar(rect.width, rect.height, 1.6) || inside.length > 5) return null;
  final own = {...parts, ...inside};
  final others = [
    for (final stroke in strokes)
      if (!own.contains(stroke) && !used.contains(stroke)) stroke,
  ];
  if (!_isBeginning(rect, others)) return null;
  var line = _lineAfter(rect, others);
  if (line.isEmpty) return null;
  // The D of a word touches the next letter, or nearly.
  if (!isNeat && line.first.bounds.left - rect.right < rect.height * .5) {
    return null;
  }
  var isStarred = inside.any(_isStar);
  // A star may also stand between the box and the words.
  if (_isStar(line.first) && line.length > 1) {
    isStarred = true;
    line = line.sublist(1);
  }
  // A box is about as tall as the words; a block of a diagram is taller.
  if (!_similar(_letterHeight(line), rect.height, 2.6)) return null;
  line = _withNextLines(rect, line, others, corners);
  // The square of an equation isn't something to do.
  final marks = inside.where((stroke) => !_isStar(stroke)).toList();
  return InkBox(
    parts.first.id,
    rect,
    line,
    isTicked:
        marks.isNotEmpty &&
        boundsOf(marks).longestSide > rect.shortestSide * .12,
    isStarred: isStarred,
  );
}

/// A star drawn in one go: its five branches turn around its centre twice.
bool _isStar(InkStroke stroke) {
  final bounds = stroke.bounds;
  if (stroke.points.length < 6 ||
      !_similar(bounds.width, bounds.height, 1.7) ||
      (stroke.points.last - stroke.points.first).distance >
          bounds.longestSide * .5) {
    return false;
  }
  var turned = 0.0;
  final center = bounds.center;
  for (var i = 1; i < stroke.points.length; i++) {
    final from = stroke.points[i - 1] - center;
    final to = stroke.points[i] - center;
    turned += math.atan2(
      from.dx * to.dy - from.dy * to.dx,
      from.dx * to.dx + from.dy * to.dy,
    );
  }
  return turned.abs() > 3.1 * math.pi;
}

/// A frame has a formula in it, a block of a diagram a letter or two.
bool _holdsWriting(Rect rect, List<InkStroke> inside) {
  if (inside.length < 4) return false;
  final content = boundsOf(inside);
  if (inside.length < 6 && content.width < content.height * 1.2) return false;
  return rect.inflate(rect.shortestSide * .15).contains(content.topLeft) &&
      rect.inflate(rect.shortestSide * .15).contains(content.bottomRight) &&
      content.width > content.height * .8 &&
      content.width > rect.width * .35;
}

// ------------------------------------------------------------------- questions

Iterable<InkQuestion> _questions(
  List<InkStroke> strokes,
  Set<InkStroke> used,
) sync* {
  for (final hook in strokes) {
    if (used.contains(hook) || !(_hooks[hook] ??= _isHook(hook))) continue;
    final b = hook.bounds;
    final end = hook.points.last;
    final dot = strokes
        .where(
          (s) =>
              s.bounds.longestSide < b.height * .28 &&
              s.bounds.top > b.bottom - b.height * .05 &&
              s.bounds.center.dy < b.bottom + b.height * .7 &&
              (s.bounds.center.dx - end.dx).abs() < b.height * .3,
        )
        .firstOrNull;
    if (dot == null) continue;
    final sign = b.expandToInclude(dot.bounds);
    final line = _lineBefore(sign, [
      for (final stroke in strokes)
        if (stroke != hook && stroke != dot && !used.contains(stroke)) stroke,
    ]);
    yield InkQuestion(hook.id, sign, line);
  }
}

/// The upper part of a `?`: over to the right, then back and down.
bool _isHook(InkStroke stroke) {
  final b = stroke.bounds, points = stroke.points;
  if (points.length < 5 || b.height < 10) return false;
  if (b.width < b.height * .18 || b.width > b.height * .85) return false;
  final start = points.first, end = points.last;
  double x(Offset p) => (p.dx - b.left) / b.width;
  double y(Offset p) => (p.dy - b.top) / b.height;
  if (x(start) > .55 || y(start) > .65 || y(end) < .85 || x(end) > .92) {
    return false;
  }
  final right = points.reduce((a, b) => b.dx > a.dx ? b : a);
  if (y(right) > .62) return false;
  var length = 0.0;
  for (var i = 1; i < points.length; i++) {
    length += (points[i] - points[i - 1]).distance;
  }
  if (length < b.height * 1.25 || length > b.height * 3.2) return false;
  // Under its hook a `?` goes straight down: no leg to the left like a 3.
  final low = [
    for (final p in points)
      if (y(p) > .72) x(p),
  ];
  return low.isNotEmpty &&
      (low.reduce(math.max) - low.reduce(math.min)) * b.width < b.height * .19;
}

List<InkStroke> _lineBefore(Rect sign, Iterable<InkStroke> strokes) {
  final height = sign.height;
  final candidates = [
    for (final stroke in strokes)
      if (stroke.bounds.center.dx < sign.left &&
          stroke.bounds.center.dy > sign.top - height * .35 &&
          stroke.bounds.center.dy < sign.bottom + height * .35 &&
          stroke.bounds.height < height * 3)
        stroke,
  ]..sort((a, b) => b.bounds.right.compareTo(a.bounds.right));
  final line = <InkStroke>[];
  var left = sign.left;
  for (final stroke in candidates) {
    if (left - stroke.bounds.right > height * 2) break;
    line.add(stroke);
    left = math.min(left, stroke.bounds.left);
  }
  return line.reversed.toList();
}
