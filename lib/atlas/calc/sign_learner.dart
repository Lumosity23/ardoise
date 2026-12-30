import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:saber/atlas/calc/ink_lines.dart';

/// Learns how this user writes each sign, from the lines they confirmed or
/// corrected. It starts out knowing nothing and gets better with use.
///
/// It compares shapes with the examples it was given ($P point clouds, nearest
/// neighbour), so one more example counts immediately, without any training
/// phase, and everything stays on the device.
class SignLearner {
  static const _pointCount = 24;

  /// Enough to cover the ways one person writes a sign.
  static const _examplesPerSign = 16;

  /// How many examples of a sign are needed before trusting it.
  static const _minimumExamples = 2;

  /// Beyond this distance, a sign is unlike anything seen so far. In real
  /// notes, the same sign is mostly under 0.08 and other signs above 0.1.
  static const _farthest = 0.09;

  final _examples = <String, List<List<Offset>>>{};

  int get signCount => _examples.length;
  int get exampleCount =>
      _examples.values.fold(0, (sum, list) => sum + list.length);

  void add(String sign, List<InkStroke> strokes) {
    final cloud = _cloudOf(strokes);
    if (cloud == null) return;
    final examples = _examples[sign] ??= [];
    examples.add(cloud);
    if (examples.length > _examplesPerSign) examples.removeAt(0);
  }

  /// Learns the signs of a whole line, if [text] can be matched to them one by
  /// one. Returns whether it could.
  bool addLine(InkLine line, String text) {
    final signs = line.signs.toList();
    final letters = align(text, signs.length);
    if (letters == null) return false;
    for (final (index, sign) in signs.indexed) {
      add(letters[index], sign);
    }
    return true;
  }

  /// Splits [text] in [count] signs, or returns null if it doesn't fit: some
  /// letters were joined, or the brackets were not handwritten.
  static List<String>? align(String text, int count) {
    const superscripts = '⁰¹²³⁴⁵⁶⁷⁸⁹';
    final signs = [
      for (final letter in text.split(''))
        if (superscripts.contains(letter))
          '${superscripts.indexOf(letter)}'
        else
          switch (letter) {
            '=' || '^' => null,
            '−' || '–' => '-',
            '*' => '×',
            '⋅' => '·',
            _ when letter.trim().isEmpty => null,
            _ => letter,
          },
    ].nonNulls.toList();
    for (final ignored in const ['', '/', '()', '/()']) {
      final fit = [
        for (final sign in signs)
          if (!ignored.contains(sign)) sign,
      ];
      if (fit.length == count) return fit;
    }
    return null;
  }

  /// The text of [signs], or null if one of them isn't known well enough.
  String? read(List<List<InkStroke>> signs) {
    final text = StringBuffer();
    for (final sign in signs) {
      final letter = _readSign(sign);
      if (letter == null) return null;
      text.write(letter);
    }
    return text.toString();
  }

  String? _readSign(List<InkStroke> strokes) {
    final cloud = _cloudOf(strokes);
    if (cloud == null) return null;
    String? best;
    var bestDistance = double.infinity, otherDistance = double.infinity;
    for (final MapEntry(key: sign, value: examples) in _examples.entries) {
      var distance = double.infinity;
      for (final example in examples) {
        distance = math.min(distance, _distance(cloud, example));
      }
      if (distance < bestDistance) {
        otherDistance = bestDistance;
        bestDistance = distance;
        best = sign;
      } else {
        otherDistance = math.min(otherDistance, distance);
      }
    }
    if (best == null || _examples[best]!.length < _minimumExamples) return null;
    if (bestDistance > _farthest) return null;
    // Two signs that look alike: don't choose.
    if (otherDistance < bestDistance * 1.25) return null;
    return best;
  }

  @visibleForTesting
  static double? debugDistance(List<InkStroke> a, List<InkStroke> b) {
    final first = _cloudOf(a), second = _cloudOf(b);
    if (first == null || second == null) return null;
    return _distance(first, second);
  }

  /// The strokes as evenly spaced points, in a box of size 1.
  static List<Offset>? _cloudOf(List<InkStroke> strokes) {
    final bounds = strokes
        .map((s) => s.bounds)
        .reduce((a, b) => a.expandToInclude(b));
    final size = math.max(bounds.longestSide, 1e-3);
    var length = 0.0;
    for (final InkStroke(:points) in strokes) {
      for (var i = 1; i < points.length; i++) {
        length += (points[i] - points[i - 1]).distance;
      }
    }
    if (length < 1) return null; // a dot has no shape
    final step = length / (_pointCount - 1);
    final cloud = <Offset>[];
    var next = 0.0, walked = 0.0;
    for (final InkStroke(:points) in strokes) {
      for (var i = 1; i < points.length; i++) {
        final segment = (points[i] - points[i - 1]).distance;
        while (segment > 0 &&
            next <= walked + segment + 1e-9 &&
            cloud.length < _pointCount) {
          cloud.add(
            Offset.lerp(points[i - 1], points[i], (next - walked) / segment)!,
          );
          next += step;
        }
        walked += segment;
      }
    }
    while (cloud.length < _pointCount) {
      cloud.add(strokes.last.points.last);
    }
    return [for (final point in cloud) (point - bounds.center) / size];
  }

  /// The average distance between the points of two clouds, each matched to its
  /// closest free point. Tries a few starting points, as the match is greedy.
  static double _distance(List<Offset> a, List<Offset> b) {
    var best = double.infinity;
    for (var start = 0; start < _pointCount; start += 6) {
      best = math.min(best, _match(a, b, start));
      best = math.min(best, _match(b, a, start));
    }
    return best;
  }

  static double _match(List<Offset> a, List<Offset> b, int start) {
    final free = List.filled(_pointCount, true);
    var total = 0.0;
    for (var i = 0; i < _pointCount; i++) {
      final point = a[(start + i) % _pointCount];
      var closest = -1;
      var distance = double.infinity;
      for (var j = 0; j < _pointCount; j++) {
        if (!free[j]) continue;
        final d = (point - b[j]).distanceSquared;
        if (d < distance) {
          distance = d;
          closest = j;
        }
      }
      free[closest] = false;
      total += math.sqrt(distance);
    }
    return total / _pointCount;
  }
}
