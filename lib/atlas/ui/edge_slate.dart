import 'package:flutter/material.dart';

/// A slate stuck to a side of the sheet: its corners are round on the side of
/// the paper, and hollow where it meets the edge.
class EdgeSlateBorder extends ShapeBorder {
  const new(this.side, {this.radius = 16});

  /// The edge it is stuck to.
  final AxisDirection side;
  final double radius;

  @override
  EdgeInsetsGeometry get dimensions => .zero;

  @override
  Path getOuterPath(Rect rect, {TextDirection? textDirection}) {
    // Drawn for the left edge, then turned to the right one.
    final isVertical = side == .left || side == .right;
    final width = isVertical ? rect.width : rect.height;
    final height = isVertical ? rect.height : rect.width;
    final round = Radius.circular(radius);
    final path = Path()
      ..moveTo(0, -radius)
      ..arcToPoint(Offset(radius, 0), radius: round, clockwise: false)
      ..lineTo(width - radius, 0)
      ..arcToPoint(Offset(width, radius), radius: round)
      ..lineTo(width, height - radius)
      ..arcToPoint(Offset(width - radius, height), radius: round)
      ..lineTo(radius, height)
      ..arcToPoint(Offset(0, height + radius), radius: round, clockwise: false)
      ..close();
    final turn = switch (side) {
      .left => (Matrix4.identity()),
      .right => Matrix4.diagonal3Values(
        -1,
        1,
        1,
      )..setTranslationRaw(width, 0, 0),
      // x and y are swapped
      .up => Matrix4(0, 1, 0, 0, 1, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1),
      .down => Matrix4(0, -1, 0, 0, 1, 0, 0, 0, 0, 0, 1, 0, 0, width, 0, 1),
    };
    return path.transform(turn.storage).shift(rect.topLeft);
  }

  @override
  Path getInnerPath(Rect rect, {TextDirection? textDirection}) =>
      getOuterPath(rect, textDirection: textDirection);

  @override
  void paint(Canvas canvas, Rect rect, {TextDirection? textDirection}) {}

  @override
  ShapeBorder scale(double t) => EdgeSlateBorder(side, radius: radius * t);

  @override
  bool operator ==(Object other) =>
      other is EdgeSlateBorder && other.side == side && other.radius == radius;

  @override
  int get hashCode => Object.hash(side, radius);
}

/// A tab of a folder: round above, and hollow where it meets the sheet below.
class TabBorder extends ShapeBorder {
  const new({this.radius = 12});

  final double radius;

  @override
  EdgeInsetsGeometry get dimensions => .zero;

  @override
  Path getOuterPath(Rect rect, {TextDirection? textDirection}) {
    final round = Radius.circular(radius);
    return Path()
      ..moveTo(rect.left - radius, rect.bottom)
      ..arcToPoint(
        Offset(rect.left, rect.bottom - radius),
        radius: round,
        clockwise: false,
      )
      ..lineTo(rect.left, rect.top + radius)
      ..arcToPoint(Offset(rect.left + radius, rect.top), radius: round)
      ..lineTo(rect.right - radius, rect.top)
      ..arcToPoint(Offset(rect.right, rect.top + radius), radius: round)
      ..lineTo(rect.right, rect.bottom - radius)
      ..arcToPoint(
        Offset(rect.right + radius, rect.bottom),
        radius: round,
        clockwise: false,
      )
      ..close();
  }

  @override
  Path getInnerPath(Rect rect, {TextDirection? textDirection}) =>
      getOuterPath(rect, textDirection: textDirection);

  @override
  void paint(Canvas canvas, Rect rect, {TextDirection? textDirection}) {}

  @override
  ShapeBorder scale(double t) => TabBorder(radius: radius * t);
}
