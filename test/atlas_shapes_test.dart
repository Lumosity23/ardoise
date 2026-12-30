import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:saber/atlas/shapes/shape_recognizer.dart';

/// Goes through [corners] like a hand: many points, that tremble.
List<Offset> draw(List<Offset> corners, {double tremble = 1.5, int seed = 1}) {
  final random = Random(seed);
  Offset shake() =>
      Offset(random.nextDouble() - 0.5, random.nextDouble() - 0.5) *
      (2 * tremble);
  return [
    for (var i = 1; i < corners.length; i++)
      for (var j = 0; j < 30; j++)
        Offset.lerp(corners[i - 1], corners[i], j / 30)! + shake(),
    corners.last + shake(),
  ];
}

List<Offset> arc(double rx, double ry, {double from = 0, double to = 2 * pi}) =>
    [
      for (var i = 0; i <= 60; i++)
        const Offset(300, 300) +
            Offset(
              rx * cos(from + (to - from) * i / 60),
              ry * sin(from + (to - from) * i / 60),
            ),
    ];

void main() {
  RecognizedShape? shape(List<Offset> points) => recognizeShape(points);

  test('lines, made level when nearly so', () {
    final line = shape(draw(const [Offset(50, 100), Offset(350, 110)]))!;
    expect(line.kind, ShapeKind.line);
    expect(line.outline.first.dy, line.outline.last.dy);
    final slanted = shape(draw(const [Offset(50, 100), Offset(250, 300)]))!;
    expect(slanted.kind, ShapeKind.line);
    expect(
      (slanted.outline.last - const Offset(250, 300)).distance,
      lessThan(5),
    );
  });

  test('circles and ellipses', () {
    final circle = shape(draw(arc(100, 94)))!;
    expect(circle.kind, ShapeKind.ellipse);
    final radii = [
      for (final p in circle.outline) (p - circle.anchor).distance,
    ];
    expect(radii.reduce(max) - radii.reduce(min), lessThan(0.01));
    expect(circle.anchor.dx, closeTo(300, 4));

    final ellipse = shape(draw(arc(160, 70)))!;
    expect(ellipse.kind, ShapeKind.ellipse);
    // not quite closed, or with too much at the end
    expect(shape(draw(arc(100, 100, to: 5.9)))?.kind, ShapeKind.ellipse);
    expect(shape(draw(arc(100, 100, to: 6.8)))?.kind, ShapeKind.ellipse);
  });

  test('rectangles get right angles', () {
    final rectangle = shape(
      draw(const [
        Offset(100, 100),
        Offset(305, 108),
        Offset(298, 222),
        Offset(97, 215),
        Offset(102, 104),
      ]),
    )!;
    expect(rectangle.kind, ShapeKind.rectangle);
    final [a, b, c, _] = rectangle.outline;
    expect(a.dy, closeTo(b.dy, 0.01));
    expect(b.dx, closeTo(c.dx, 0.01));
  });

  test('triangles', () {
    final triangle = shape(
      draw(const [
        Offset(100, 300),
        Offset(300, 304),
        Offset(104, 120),
        Offset(100, 296),
      ]),
    )!;
    expect(triangle.kind, ShapeKind.triangle);
    // A right angle where there almost was one
    final corners = triangle.outline;
    final corner = corners.reduce((a, b) => a.dy - a.dx > b.dy - b.dx ? a : b);
    final [b, c] = [...corners]..remove(corner);
    final dot =
        (b - corner).dx * (c - corner).dx + (b - corner).dy * (c - corner).dy;
    expect(dot.abs(), lessThan(1));
  });

  test('open paths with corners, and curves', () {
    final zigzag = shape(
      draw(const [
        Offset(100, 100),
        Offset(200, 200),
        Offset(300, 100),
        Offset(400, 200),
      ]),
    )!;
    expect(zigzag.kind, ShapeKind.polyline);
    expect(zigzag.outline, hasLength(4));
    expect(shape(draw(arc(200, 200, to: pi / 2)))?.kind, ShapeKind.curve);
    for (var seed = 0; seed < 10; seed++) {
      final hill = [
        for (var i = 0; i < 60; i++)
          Offset(i * 2.6, 300 - sin(i / 60 * pi) * 70),
      ];
      expect(shape(draw(hill, tremble: 1, seed: seed))?.kind, ShapeKind.curve);
      final v = draw(const [
        Offset(100, 100),
        Offset(160, 220),
        Offset(230, 90),
      ], seed: seed);
      expect(shape(v)?.kind, ShapeKind.polyline);
      expect(shape(v)?.outline, hasLength(3));
    }
  });

  test('a scribble stays a scribble', () {
    final random = Random(3);
    expect(
      shape([
        for (var i = 0; i < 80; i++)
          Offset(random.nextDouble() * 200, random.nextDouble() * 200),
      ]),
      isNull,
    );
    expect(shape(const [Offset(5, 5)]), isNull);
    expect(shape(const [Offset(5, 5), Offset(5, 5)]), isNull);
    expect(shape(const []), isNull);
  });

  test('dragging resizes a shape around its middle', () {
    final circle = shape(draw(arc(100, 100)))!;
    final grab = circle.outline.first;
    final bigger = circle.dragged(
      grab,
      circle.anchor + (grab - circle.anchor) * 2,
    );
    expect(bigger.anchor, circle.anchor);
    expect(
      (bigger.outline.first - bigger.anchor).distance,
      closeTo((grab - circle.anchor).distance * 2, 0.1),
    );
  });
}
