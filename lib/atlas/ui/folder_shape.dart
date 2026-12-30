import 'dart:math' as math;

import 'package:flutter/material.dart';

/// The outline of a folder: a back whose tab sticks out at the top left, and a
/// front that hides the rest of it. The same at every size, so that a folder
/// is never taken for a button or for the picture of a file.
class const FolderShape() extends ShapeBorder {
  static double _tab(double width) => (width * .12).clamp(2.0, 13.0);

  static double radius(double width) => (width * .12).clamp(1.5, 12.0);

  /// How far above its front the back is seen, tab included.
  static double backOf(double width) => _tab(width) * 1.6;

  /// What is held or drawn on: all but the top of the back.
  static Rect frontOf(Rect rect) => .fromLTRB(
    rect.left,
    rect.top + backOf(rect.width),
    rect.right,
    rect.bottom,
  );

  /// The back is lighter than the front: seen on a dark page as on paper.
  static Color backColor(Color front) {
    final color = HSLColor.fromColor(front);
    return color.withLightness(math.min(1, color.lightness + .13)).toColor();
  }

  @override
  Path getOuterPath(Rect rect, {TextDirection? textDirection}) {
    final Rect(:left, :top, :right, :bottom, :width) = rect;
    final r = radius(width), tab = _tab(width);
    final corner = Radius.circular(r), small = Radius.circular(tab * .7);
    // the tab goes down along a soft slope
    final slope = left + width * .38, foot = slope + tab * 1.5;
    return Path()
      ..moveTo(left, bottom - r)
      ..lineTo(left, top + tab * .7)
      ..arcToPoint(Offset(left + tab * .7, top), radius: small)
      ..lineTo(slope, top)
      ..cubicTo(
        slope + tab * .75,
        top,
        foot - tab * .75,
        top + tab,
        foot,
        top + tab,
      )
      ..lineTo(right - r, top + tab)
      ..arcToPoint(Offset(right, top + tab + r), radius: corner)
      ..lineTo(right, bottom - r)
      ..arcToPoint(Offset(right - r, bottom), radius: corner)
      ..lineTo(left + r, bottom)
      ..arcToPoint(Offset(left, bottom - r), radius: corner)
      ..close();
  }

  @override
  Path getInnerPath(Rect rect, {TextDirection? textDirection}) =>
      getOuterPath(rect, textDirection: textDirection);

  @override
  EdgeInsetsGeometry get dimensions => EdgeInsets.zero;

  @override
  void paint(Canvas canvas, Rect rect, {TextDirection? textDirection}) {}

  @override
  ShapeBorder scale(double t) => this;
}

/// A folder of this [color] that opens when it's touched.
class const FolderBody({
  super.key,
  required final Color color,
  required final VoidCallback onTap,

  /// Fills the front.
  final Widget? picture,

  /// Laid on the front, and touched before the folder.
  final Widget? child,
}) extends StatelessWidget {
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, room) {
      final width = room.maxWidth;
      final back = FolderShape.backOf(width);
      return Material(
        color: FolderShape.backColor(color),
        shape: const FolderShape(),
        clipBehavior: .antiAlias,
        child: Stack(
          fit: .expand,
          children: [
            Padding(
              padding: .only(top: back),
              child: ClipRRect(
                borderRadius: .vertical(
                  top: .circular(FolderShape.radius(width)),
                ),
                child: ColoredBox(color: color, child: picture),
              ),
            ),
            // over the picture, or nothing would answer the finger
            Material(
              type: .transparency,
              child: InkWell(
                onTap: onTap,
                child: Padding(
                  padding: .only(top: back),
                  child: child,
                ),
              ),
            ),
          ],
        ),
      );
    },
  );
}

/// The same folder, too small to hold anything: a mark in a line of text.
class const FolderMark(final Color color) extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    canvas
      ..clipPath(const FolderShape().getOuterPath(rect))
      ..drawRect(rect, Paint()..color = FolderShape.backColor(color))
      ..drawRRect(
        RRect.fromRectAndCorners(
          FolderShape.frontOf(rect),
          topLeft: .circular(FolderShape.radius(size.width)),
          topRight: .circular(FolderShape.radius(size.width)),
        ),
        Paint()..color = color,
      );
  }

  @override
  bool shouldRepaint(FolderMark old) => old.color != color;
}
