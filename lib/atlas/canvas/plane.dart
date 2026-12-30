import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:saber/atlas/calc/calc_overlay.dart';
import 'package:saber/atlas/canvas/tile.dart';
import 'package:saber/atlas/signs/signs_overlay.dart';
import 'package:saber/atlas/ui/ardoise_theme.dart';
import 'package:saber/components/canvas/_circle_stroke.dart';
import 'package:saber/components/canvas/_rectangle_stroke.dart';
import 'package:saber/components/canvas/_stroke.dart';
import 'package:saber/components/canvas/inner_canvas.dart';
import 'package:saber/data/editor/editor_core_info.dart';
import 'package:saber/data/editor/page.dart';
import 'package:saber/data/extensions/color_extensions.dart';
import 'package:saber/data/prefs.dart';
import 'package:sbn/canvas_background_pattern.dart';

/// A [Stack] without edges: what is placed outside of it, even at negative
/// coordinates, can still be touched.
class Plane extends Stack {
  const new({super.key, super.children}) : super(clipBehavior: .none);

  @override
  RenderStack createRenderObject(BuildContext context) => _RenderPlane(
    alignment: alignment,
    textDirection: textDirection ?? Directionality.maybeOf(context),
    fit: fit,
    clipBehavior: clipBehavior,
  );
}

class _RenderPlane extends RenderStack {
  new({super.alignment, super.textDirection, super.fit, super.clipBehavior});

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) =>
      hitTestChildren(result, position: position);
}

/// Gives the infinite sheet a [size] to be laid out in, the one of the screen,
/// but no edges: far from its first corner, buttons can be touched too.
class const PlaneBox({
  super.key,
  required final Size size,
  required super.child,
}) extends SingleChildRenderObjectWidget {
  @override
  RenderConstrainedBox createRenderObject(BuildContext context) =>
      _RenderPlaneBox(additionalConstraints: .tight(size));

  @override
  void updateRenderObject(
    BuildContext context,
    RenderConstrainedBox renderObject,
  ) => renderObject.additionalConstraints = .tight(size);
}

class _RenderPlaneBox extends RenderConstrainedBox {
  new({required super.additionalConstraints});

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) =>
      hitTestChildren(result, position: position);
}

/// Where the ink and images of a tile really are. A stroke belongs to the tile
/// it starts in, and can go as far as it wants from there.
abstract final class TileBounds {
  static final _known = Expando<(int, int, Rect?)>();

  /// In the coordinates of the tile, or `null` if it's blank.
  static Rect? of(EditorPage page) {
    final counts = (page.strokes.version, page.images.length);
    if (_known[page] case (final strokes, final images, final bounds)
        when (strokes, images) == counts) {
      return bounds;
    }
    Rect? all;
    for (final stroke in page.strokes) {
      final bounds = ofStroke(stroke);
      if (bounds != null) all = all?.expandToInclude(bounds) ?? bounds;
    }
    for (final image in page.images) {
      all = all?.expandToInclude(image.dstRect) ?? image.dstRect;
    }
    _known[page] = (counts.$1, counts.$2, all);
    return all;
  }

  /// To be called when something on the tile was moved.
  static void forget(EditorPage page) => _known[page] = null;

  /// Everything on the plane, or `null` if nothing is.
  static Rect? ofPlane(List<EditorPage> pages) {
    Rect? all;
    for (final page in pages) {
      final bounds = of(page)?.shift(page.tile!.origin);
      if (bounds != null) all = all?.expandToInclude(bounds) ?? bounds;
    }
    return all;
  }

  static Rect? ofStroke(Stroke stroke) {
    if (stroke is CircleStroke || stroke is RectangleStroke) {
      return stroke.lowQualityPath.getBounds().inflate(stroke.options.size);
    }
    return stroke.inkBounds?.inflate(stroke.options.size);
  }
}

/// The part of an infinite sheet that is on the screen: its background, the
/// tiles whose ink can be seen, and the results of the calculations.
class PlaneView extends StatelessWidget {
  const new({
    super.key,
    required this.coreInfo,
    required this.viewport,
    required this.scale,
    required this.tileBuilder,
  });

  final EditorCoreInfo coreInfo;

  /// In the coordinates of the plane.
  final Rect viewport;
  final double scale;
  final Widget Function(BuildContext context, int pageIndex) tileBuilder;

  @override
  Widget build(BuildContext context) {
    final colorScheme = ColorScheme.of(context);
    final paper = PlanePaper.around(viewport, coreInfo.lineHeight, scale);
    return Plane(
      children: [
        Positioned.fromRect(
          rect: paper.area,
          child: RepaintBoundary(
            child: CustomPaint(
              painter: PlaneBackgroundPainter(
                paper: paper,
                pattern: coreInfo.backgroundPattern,
                background: paperOf(coreInfo, context),
                color: colorScheme.primary.withValues(alpha: 0.2),
                thickness: coreInfo.lineThickness.toDouble(),
              ),
            ),
          ),
        ),
        for (final (index, page) in coreInfo.pages.indexed)
          if (_isVisible(page))
            Positioned(
              key: ValueKey(page.id),
              left: page.tile!.origin.dx,
              top: page.tile!.origin.dy,
              width: TileCoord.side,
              height: TileCoord.side,
              child: tileBuilder(context, index),
            ),
        if (!coreInfo.readOnly)
          for (final overlay in [
            CalcOverlay.plane(tiles: coreInfo.pages),
            SignsOverlay(
              pages: coreInfo.pages,
              notePath: coreInfo.filePath,
              noteId: coreInfo.noteId,
            ),
          ])
            Positioned(
              left: 0,
              top: 0,
              width: TileCoord.side,
              height: TileCoord.side,
              child: overlay,
            ),
      ],
    );
  }

  bool _isVisible(EditorPage page) {
    final tile = page.tile!.origin & TileCoord.size;
    final visible =
        tile.overlaps(viewport) ||
        (TileBounds.of(page)?.shift(page.tile!.origin).overlaps(viewport) ??
            false);
    return page.isRendered = visible;
  }

  /// The colour of the sheet, by day or by night.
  static Color paperOf(EditorCoreInfo coreInfo, BuildContext context) {
    final invert =
        stows.editorAutoInvert.value && Theme.brightnessOf(context) == .dark;
    final color =
        coreInfo.backgroundColor ?? InnerCanvas.defaultBackgroundColor;
    return invert &&
            (color == InnerCanvas.defaultBackgroundColor ||
                color == Colors.white)
        ? ArdoiseTheme.slatePaper
        : color.withInversion(invert);
  }
}

/// The piece of background to draw. It's larger than the screen and only
/// changes once in a while, so that moving the view doesn't draw it again.
@immutable
class PlanePaper {
  const new(this.area, this.step);

  factory around(Rect viewport, int lineHeight, double scale) {
    // From afar, one line out of 2, 4, 8… or it would all turn grey.
    var step = lineHeight.toDouble();
    while (step * scale < 14) {
      step *= 2;
    }
    final block = step * 24;
    return PlanePaper(
      Rect.fromLTRB(
        (viewport.left / block).floor() * block,
        (viewport.top / block).floor() * block,
        (viewport.right / block).ceil() * block,
        (viewport.bottom / block).ceil() * block,
      ),
      step,
    );
  }

  final Rect area;

  /// The distance between two lines or dots.
  final double step;

  @override
  bool operator ==(Object other) =>
      other is PlanePaper && other.area == area && other.step == step;

  @override
  int get hashCode => Object.hash(area, step);
}

class PlaneBackgroundPainter extends CustomPainter {
  const new({
    required this.paper,
    required this.pattern,
    required this.background,
    required this.color,
    required this.thickness,
  });

  final PlanePaper paper;
  final CanvasBackgroundPattern pattern;
  final Color background, color;
  final double thickness;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = background);
    final step = paper.step;
    final paint = Paint()
      ..color = color
      ..strokeWidth = thickness;
    switch (pattern) {
      case .none:
        break;
      case .dots:
        // seen, but never louder than the ink
        final radius = thickness * .6;
        paint.color = color.withValues(alpha: color.a * 1.6);
        for (var y = 0.0; y < size.height; y += step) {
          for (var x = 0.0; x < size.width; x += step) {
            canvas.drawCircle(Offset(x, y), radius, paint);
          }
        }
      case final pattern:
        // A margin or a staff has no place on a sheet without edges: they
        // leave their lines.
        for (var y = 0.0; y < size.height; y += step) {
          canvas.drawLine(Offset(0, y), Offset(size.width, y), paint);
        }
        if (pattern != .grid) break;
        for (var x = 0.0; x < size.width; x += step) {
          canvas.drawLine(Offset(x, 0), Offset(x, size.height), paint);
        }
    }
  }

  @override
  bool shouldRepaint(PlaneBackgroundPainter old) =>
      old.paper != paper ||
      old.pattern != pattern ||
      old.background != background ||
      old.color != color ||
      old.thickness != thickness;
}
