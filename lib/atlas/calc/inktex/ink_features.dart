import 'dart:math' as math;
import 'dart:typed_data';

/// How InkTeX v2 sees handwriting: pieces of strokes ([InkFeatures]) and a
/// picture ([InkStrip]). This follows its own preparation (`ink_preprocess.py`
/// and `vision_raster.py`, MIT, Oscar Laredo) number for number: the model was
/// trained on that.

/// One stroke: x and y of its points, one after the other.
typedef Xy = Float64List;

double _median(List<double> values) {
  final sorted = [...values]..sort();
  final half = sorted.length ~/ 2;
  return sorted.length.isOdd
      ? sorted[half]
      : (sorted[half - 1] + sorted[half]) / 2;
}

class _Box {
  new(Iterable<Xy> strokes, [int from = 0, int? to]) {
    for (final xy in strokes) {
      for (var i = from; i < (to ?? xy.length ~/ 2); i++) {
        left = math.min(left, xy[2 * i]);
        right = math.max(right, xy[2 * i]);
        top = math.min(top, xy[2 * i + 1]);
        bottom = math.max(bottom, xy[2 * i + 1]);
      }
    }
  }
  double left = double.infinity, top = double.infinity;
  double right = double.negativeInfinity, bottom = double.negativeInfinity;
  double get width => right - left;
  double get height => bottom - top;
}

/// The usual height of a sign.
double glyphScale(List<Xy> strokes) {
  final all = _Box(strokes);
  final largest = [all.height, all.width, 1e-6].reduce(math.max);
  final sizes = <double>[];
  for (final xy in strokes) {
    final box = _Box([xy]);
    final size = math.max(box.height, .5 * box.width);
    if (size > 1e-6 * largest) sizes.add(size);
  }
  if (sizes.isEmpty) return largest;
  final low = math.max(all.height > 1e-6 ? .08 * all.height : 1e-6, 1e-6);
  final high = [all.height, largest * .5, low].reduce(math.max);
  return _median(sizes).clamp(low, high);
}

class InkFeatures {
  new _(this.count, this.points, this.pointMask, this.meta, this.mask);

  static const size = 8, _hop = 7, pointWidth = 20, metaWidth = 10;
  static const _buckets = [128, 256, 512, 768];
  static const _spacing = .05, _clip = 32.0;

  /// Room for that many pieces; the masks are 1 where there's nothing.
  final int count;
  final Float32List points, meta;
  final Uint8List pointMask, mask;

  factory of(List<Xy> strokes) {
    final scale = glyphScale(strokes);
    final all = _Box(strokes);
    final originX = .5 * (all.left + all.right);
    final originY = _median([
      for (final box in strokes.map((xy) => _Box([xy])))
        .5 * (box.top + box.bottom),
    ]);
    final normal = [
      for (final xy in strokes)
        _withoutRepeats(
          Xy.fromList([
            for (var i = 0; i < xy.length; i += 2) ...[
              (xy[i] - originX) / scale,
              (xy[i + 1] - originY) / scale,
            ],
          ]),
        ),
    ];

    late double spacing;
    late List<(Xy, double)> even;
    for (final factor in const [1, 1.35, 1.8, 2.5, 3.5, 5, 7.5]) {
      spacing = _spacing * factor;
      even = [for (final xy in normal) _evenly(xy, spacing)];
      final pieces = even.fold(0, (sum, e) {
        final n = e.$1.length ~/ 2;
        return sum + (n <= size ? 1 : 1 + ((n - size) / _hop).ceil());
      });
      if (pieces <= _buckets.last) break;
    }

    final total = even.fold(0, (sum, e) => sum + e.$1.length ~/ 2);
    final pieces = <(Float32List points, Float32List meta)>[];
    var cursor = 0;
    (double, double)? lastEnd;
    for (final (index, (xy, length)) in even.indexed) {
      final n = xy.length ~/ 2;
      final features = _features(xy, index, cursor, total, spacing, lastEnd);
      cursor += n;
      lastEnd = (xy[2 * n - 2], xy[2 * n - 1]);
      final box = _Box([xy]);
      final isDot =
          n == 1 || (math.max(box.width, box.height) < .22 && length < .30);
      final starts = [for (var a = 0; a == 0 || a < n - size; a += _hop) a];
      if (n > size && starts.last + _hop < n) starts.add(starts.last + _hop);
      for (final (rank, a) in starts.indexed) {
        if (pieces.length == _buckets.last) break;
        final b = math.min(a + size, n);
        final part = _Box([xy], a, b);
        var x = .0, y = .0, arc = .0;
        for (var i = a; i < b; i++) {
          x += xy[2 * i] / (b - a);
          y += xy[2 * i + 1] / (b - a);
          if (i > a) {
            arc += _hypot(
              xy[2 * i] - xy[2 * i - 2],
              xy[2 * i + 1] - xy[2 * i - 1],
            );
          }
        }
        pieces.add((
          Float32List.sublistView(features, a * pointWidth, b * pointWidth),
          Float32List.fromList([
            x.clamp(-_clip, _clip),
            y.clamp(-_clip, _clip),
            _log1p(part.width),
            _log1p(part.height),
            _log1p(arc),
            features[a * pointWidth + 11],
            features[(b - 1) * pointWidth + 11],
            _log1p(index.toDouble()) / 5,
            _log1p(rank.toDouble()) / 4,
            isDot ? 1 : 0,
          ]),
        ));
      }
    }

    final count = _buckets.firstWhere((b) => pieces.length <= b);
    final result = InkFeatures._(
      count,
      Float32List(count * size * pointWidth),
      Uint8List(count * size)..fillRange(0, count * size, 1),
      Float32List(count * metaWidth),
      Uint8List(count)..fillRange(0, count, 1),
    );
    for (final (i, (points, meta)) in pieces.indexed) {
      result.points.setAll(i * size * pointWidth, points);
      final filled = points.length ~/ pointWidth;
      result.pointMask.fillRange(i * size, i * size + filled, 0);
      result.meta.setAll(i * metaWidth, meta);
      result.mask[i] = 0;
    }
    return result;
  }

  static Xy _withoutRepeats(Xy xy) {
    final n = xy.length ~/ 2;
    if (n <= 2) return xy;
    final kept = <double>[xy[0], xy[1]];
    for (var i = 1; i < n - 1; i++) {
      final dx = xy[2 * i] - kept[kept.length - 2];
      final dy = xy[2 * i + 1] - kept.last;
      if (_hypot(dx, dy) >= 1e-3) kept.addAll([xy[2 * i], xy[2 * i + 1]]);
    }
    return Xy.fromList(kept..addAll([xy[2 * n - 2], xy[2 * n - 1]]));
  }

  /// Points at the same distance from each other along the stroke, and its
  /// length.
  static (Xy, double) _evenly(Xy xy, double spacing) {
    final n = xy.length ~/ 2;
    if (n <= 1) return (xy, 0);
    final along = Float64List(n);
    for (var i = 1; i < n; i++) {
      along[i] =
          along[i - 1] +
          _hypot(xy[2 * i] - xy[2 * i - 2], xy[2 * i + 1] - xy[2 * i - 1]);
    }
    final total = along.last;
    if (total <= 1e-9) return (Xy.sublistView(xy, 0, 2), 0);
    final steps = (total / spacing).floor();
    final targets = [for (var i = 0; i <= steps; i++) i * spacing];
    if (steps == 0 || total - targets.last > 1e-6 * math.max(1, total)) {
      targets.add(total);
    } else {
      targets.last = total;
    }
    final result = Xy(targets.length * 2);
    var j = 0;
    for (final (i, target) in targets.indexed) {
      while (j < n - 2 && along[j + 1] <= target) {
        j++;
      }
      final gap = along[j + 1] - along[j];
      final part = gap <= 0 ? 1.0 : ((target - along[j]) / gap).clamp(0.0, 1.0);
      for (final axis in const [0, 1]) {
        final from = xy[2 * j + axis], to = xy[2 * j + 2 + axis];
        result[2 * i + axis] = from + (to - from) * part;
      }
    }
    return (result, total);
  }

  static Float32List _features(
    Xy xy,
    int index,
    int cursor,
    int total,
    double spacing,
    (double, double)? lastEnd,
  ) {
    final n = xy.length ~/ 2;
    final box = _Box([xy]);
    final middleX = .5 * (box.left + box.right);
    final middleY = .5 * (box.top + box.bottom);
    final extent = [box.width, box.height, 1e-4].reduce(math.max);
    final sin = Float64List(n);
    final cos = Float64List(n)..fillRange(0, n, 1);
    final step = Float64List(n);
    for (var i = 1; i < n; i++) {
      final dx = xy[2 * i] - xy[2 * i - 2];
      final dy = xy[2 * i + 1] - xy[2 * i - 1];
      step[i] = _hypot(dx, dy);
      // without a move, the direction stays
      final moves = step[i] > 1e-9;
      sin[i] = moves ? dy / step[i] : (i == 1 ? 0 : sin[i - 1]);
      cos[i] = moves ? dx / step[i] : (i == 1 ? 1 : cos[i - 1]);
    }
    if (n > 1) {
      sin[0] = sin[1];
      cos[0] = cos[1];
    }
    final result = Float32List(n * pointWidth);
    for (var i = 0; i < n; i++) {
      final x = xy[2 * i], y = xy[2 * i + 1], at = i * pointWidth;
      result[at] = x.clamp(-_clip, _clip);
      result[at + 1] = y.clamp(-_clip, _clip);
      result[at + 2] = (x - middleX) / extent;
      result[at + 3] = (y - middleY) / extent;
      if (i > 0) {
        result[at + 4] = (x - xy[2 * i - 2]).clamp(-_clip, _clip);
        result[at + 5] = (y - xy[2 * i - 1]).clamp(-_clip, _clip);
      }
      result[at + 6] = sin[i];
      result[at + 7] = cos[i];
      result[at + 8] = i < 2 ? 0 : sin[i] * cos[i - 1] - cos[i] * sin[i - 1];
      result[at + 9] = i < 2 ? 1 : cos[i] * cos[i - 1] + sin[i] * sin[i - 1];
      result[at + 10] = _log1p(step[i] / spacing);
      result[at + 11] = n > 1 ? i / (n - 1) : 0;
      result[at + 12] = _log1p(index.toDouble()) / 5;
      result[at + 13] = (cursor + i) / math.max(total - 1, 1);
    }
    result[14] = 1;
    result[(n - 1) * pointWidth + 15] = 1;
    // 16 and 17 are for the time, which isn't kept.
    if (lastEnd case (final x, final y)) {
      result[18] = (xy[0] - x).clamp(-_clip, _clip);
      result[19] = (xy[1] - y).clamp(-_clip, _clip);
    }
    return result;
  }
}

double _hypot(double x, double y) => math.sqrt(x * x + y * y);
double _log1p(double x) => math.log(1 + x);

/// The strokes drawn on a strip: first how much ink there is, then when it was
/// written.
class InkStrip {
  new _(this.width, this.usedWidth, this.pixels);

  static const height = 192, _padding = 12, _detail = 3;
  static const _glyph = 38.0;
  static const _widths = [256, 512, 768, 1024];

  final int width, usedWidth;

  /// Both pictures one after the other, from 0 to 1.
  final Float32List pixels;

  factory of(List<Xy> strokes) {
    final box = _Box(strokes);
    const innerHeight = height - 2 * _padding;
    final innerWidth = _widths.last - 2 * _padding;
    final scale = [
      _glyph / math.max(glyphScale(strokes), 1e-6),
      if (box.height > 1e-9) innerHeight / box.height,
      if (box.width > 1e-9) innerWidth / box.width,
    ].reduce(math.min);
    final used = (box.width * scale + 2 * _padding).ceil();
    final width = _widths.firstWhere(
      (w) => used <= w,
      orElse: () => _widths.last,
    );
    final offsetX = _padding - box.left * scale;
    final offsetY = (height - box.height * scale) / 2 - box.top * scale;

    // Drawn three times as large, then reduced.
    final wide = width * _detail;
    const high = height * _detail;
    const radius = 4.0; // the 38 pixels of a sign / 14, times 3, halved
    final when = Uint8List(wide * high);
    void segment(double x0, double y0, double x1, double y1, int value) {
      final dx = x1 - x0, dy = y1 - y0;
      final length2 = dx * dx + dy * dy;
      final top = math.max(0, (math.min(y0, y1) - radius).ceil());
      final bottom = math.min(high - 1, (math.max(y0, y1) + radius).floor());
      final left = math.max(0, (math.min(x0, x1) - radius).ceil());
      final right = math.min(wide - 1, (math.max(x0, x1) + radius).floor());
      for (var y = top; y <= bottom; y++) {
        for (var x = left; x <= right; x++) {
          final t = length2 == 0
              ? 0.0
              : (((x - x0) * dx + (y - y0) * dy) / length2).clamp(0.0, 1.0);
          final ex = x - x0 - t * dx, ey = y - y0 - t * dy;
          if (ex * ex + ey * ey <= radius * radius) when[y * wide + x] = value;
        }
      }
    }

    final count = strokes.fold(0, (sum, xy) => sum + xy.length ~/ 2);
    var start = 0;
    for (final xy in strokes) {
      final n = xy.length ~/ 2;
      double? lastX, lastY;
      for (var i = 0; i < n; i++) {
        final x = (xy[2 * i] * scale + offsetX) * _detail;
        final y = (xy[2 * i + 1] * scale + offsetY) * _detail;
        if (lastX != null &&
            i < n - 1 &&
            (x - lastX).abs() < 1 &&
            (y - lastY!).abs() < 1) {
          continue;
        }
        final value = 1 + (254 * (start + i) / math.max(count - 1, 1)).round();
        segment(lastX ?? x, lastY ?? y, x, y, value);
        lastX = x;
        lastY = y;
      }
      start += n;
    }

    final pixels = Float32List(2 * width * height);
    for (var y = 0; y < height; y++) {
      for (var x = 0; x < width; x++) {
        var inked = 0, latest = 0;
        for (var j = 0; j < _detail; j++) {
          final row = (y * _detail + j) * wide + x * _detail;
          for (var i = 0; i < _detail; i++) {
            final value = when[row + i];
            if (value == 0) continue;
            inked++;
            if (value > latest) latest = value;
          }
        }
        if (inked == 0) continue;
        final at = y * width + x;
        pixels[at] = (255 * inked / (_detail * _detail)).round() / 255;
        pixels[width * height + at] = latest / 255;
      }
    }
    return InkStrip._(width, math.min(width, math.max(16, used)), pixels);
  }
}
