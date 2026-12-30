import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:saber/atlas/canvas/plane.dart';
import 'package:saber/atlas/ui/ardoise_theme.dart';
import 'package:saber/data/editor/page.dart';
import 'package:saber/data/extensions/matrix4_extensions.dart';
import 'package:saber/data/prefs.dart';

/// The whole of an infinite sheet on a small slate, with a frame around what is
/// on the screen. One touches a place to go there, or drags the frame.
///
/// It leaves while one writes, and isn't there when everything can be seen.
class MiniMap extends StatefulWidget {
  const new({
    super.key,
    required this.pages,
    required this.view,
    required this.screen,
    required this.writing,
    required this.onLookAt,
  });

  final List<EditorPage> pages;
  final TransformationController view;

  /// The size of the part of the screen where the sheet is.
  final Size screen;

  /// Whether the pen is on the sheet.
  final ValueNotifier<bool> writing;

  /// Puts a point of the plane in the corner of the screen.
  final void Function(Offset topLeft, double scale) onLookAt;

  /// How long the pen is away before the map comes back.
  static const patience = Duration(milliseconds: 1200);

  static Size sizeFor(Size screen) {
    final width = math.min(224.0, screen.width * .36);
    return Size(width, width * .53);
  }

  @override
  State<MiniMap> createState() => MiniMapState();
}

class MiniMapState extends State<MiniMap> with SingleTickerProviderStateMixin {
  Timer? _comeBack;
  var _isAway = false;

  late final _travel = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 280),
  )..addListener(_onTravel);
  (Offset, Offset)? _way;

  @override
  void initState() {
    super.initState();
    widget.writing.addListener(_onWriting);
  }

  @override
  void didUpdateWidget(MiniMap oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.writing == widget.writing) return;
    oldWidget.writing.removeListener(_onWriting);
    widget.writing.addListener(_onWriting);
  }

  @override
  void dispose() {
    widget.writing.removeListener(_onWriting);
    _comeBack?.cancel();
    _travel.dispose();
    super.dispose();
  }

  void _onWriting() {
    _comeBack?.cancel();
    if (widget.writing.value) {
      _travel.stop();
      if (!_isAway) setState(() => _isAway = true);
    } else {
      _comeBack = Timer(
        MiniMap.patience,
        () => setState(() => _isAway = false),
      );
    }
  }

  double get _scale => widget.view.value.approxScale;

  /// What is on the screen, in the coordinates of the plane.
  Rect get seen => widget.view.toScene(Offset.zero) & (widget.screen / _scale);

  void _centreOn(Offset point) => widget.onLookAt(
    point - (widget.screen / _scale / 2).bottomRight(Offset.zero),
    _scale,
  );

  void _onTravel() {
    final (from, to) = _way!;
    final t = Curves.easeOutCubic.transform(_travel.value);
    _centreOn(Offset.lerp(from, to, t)!);
  }

  void _goTo(Offset point) {
    if (MediaQuery.disableAnimationsOf(context)) return _centreOn(point);
    _way = (seen.center, point);
    _travel.forward(from: 0);
  }

  /// Between the middle of the frame and the pointer that holds it.
  var _held = Offset.zero;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: stows.atlasMiniMap,
    builder: (context, isWanted, _) {
      final ink = isWanted ? TileBounds.ofPlane(widget.pages) : null;
      if (ink == null) return const SizedBox.shrink();
      return AnimatedBuilder(
        animation: widget.view,
        builder: (context, _) {
          // half a line of margin: nobody looks for what is that close
          final isUseful =
              !seen.inflate(20).contains(ink.topLeft) ||
              !seen.inflate(20).contains(ink.bottomRight);
          final isShown = isUseful && !_isAway;
          return IgnorePointer(
            ignoring: !isShown,
            child: AnimatedOpacity(
              opacity: isShown ? 1 : 0,
              duration: const Duration(milliseconds: 160),
              child: _map(ink),
            ),
          );
        },
      );
    },
  );

  MapPlace? _place;
  var _isHeld = false;

  /// All the ink, or what is around the screen on a sheet that is too large.
  /// Then the map only moves when the frame comes near its edge, and never
  /// under the finger that drags it.
  MapPlace _placeFor(Rect ink, Size size) {
    final fit = MapPlace.fit(ink, size);
    if (fit.scale >= MapPlace.least) return _place = fit;
    final near = MapPlace.near(ink, size, seen.center);
    final now = _place;
    if (now == null || now.size != size || now.scale != near.scale) {
      return _place = near;
    }
    final middle = Rect.fromCenter(
      center: now.window.center,
      width: now.window.width * .6,
      height: now.window.height * .6,
    );
    return _isHeld || middle.contains(seen.center) ? now : _place = near;
  }

  Widget _map(Rect ink) {
    final size = MiniMap.sizeFor(widget.screen);
    final place = _placeFor(ink, size);
    return Semantics(
      button: true,
      label: 'Mini-carte de la feuille',
      child: GestureDetector(
        behavior: .opaque,
        // a frame is held where the finger landed, not where it was noticed
        dragStartBehavior: DragStartBehavior.down,
        onTapUp: (details) => _goTo(place.toPlane(details.localPosition)),
        onPanStart: (details) {
          _travel.stop();
          _isHeld = true;
          final point = place.toPlane(details.localPosition);
          _held = place.frame(seen).contains(details.localPosition)
              ? seen.center - point
              : Offset.zero;
          _centreOn(point + _held);
        },
        onPanUpdate: (details) =>
            _centreOn(place.toPlane(details.localPosition) + _held),
        onPanEnd: (_) => setState(() => _isHeld = false),
        onPanCancel: () => _isHeld = false,
        child: ClipRRect(
          borderRadius: const .all(.circular(14)),
          child: SizedBox.fromSize(
            size: size,
            child: ColoredBox(
              color: ArdoiseTheme.slate,
              child: CustomPaint(
                foregroundPainter: _FramePainter(place.frame(seen)),
                child: RepaintBoundary(
                  child: CustomPaint(
                    painter: _InkPainter(
                      place: place,
                      drawings: [
                        for (final page in widget.pages)
                          if (place.shows(page)) ?TileDrawing.of(page),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// How the plane is laid on the map: all the ink, as large as possible. If
/// that is too small to recognise anything, a part of it.
@immutable
class MapPlace {
  const new(this.size, this.scale, this.shift);

  factory fit(Rect ink, Size size) {
    final scale = math.min(
      // a single word isn't blown up to fill the map
      .12,
      math.min(
        (size.width - 2 * margin) / math.max(ink.width, 1),
        (size.height - 2 * margin) / math.max(ink.height, 1),
      ),
    );
    return MapPlace(size, scale, size.center(.zero) - ink.center * scale);
  }

  /// The part of a large sheet that is around [center].
  factory near(Rect ink, Size size, Offset center) {
    double middle(double center, double from, double to, double side) =>
        to - from <= side
        ? (from + to) / 2
        : center.clamp(from + side / 2, to - side / 2);
    final window = size / least, area = ink.inflate(margin / least);
    final shown = Offset(
      middle(center.dx, area.left, area.right, window.width),
      middle(center.dy, area.top, area.bottom, window.height),
    );
    return MapPlace(size, least, size.center(.zero) - shown * least);
  }

  static const margin = 14.0;

  /// With this scale the map shows about one long lesson: any smaller, and it
  /// would be a line with nothing to recognise.
  static const least = .01;

  final Size size;
  final double scale;

  /// Where the origin of the plane is on the map.
  final Offset shift;

  Offset toPlane(Offset onMap) => (onMap - shift) / scale;

  /// What the map shows of the plane.
  Rect get window => toPlane(.zero) & size / scale;

  bool shows(EditorPage page) =>
      TileBounds.of(page)?.shift(page.tile!.origin).overlaps(window) ?? false;

  /// The frame around what is [seen]. It never leaves the map, and stays large
  /// enough to be caught.
  Rect frame(Rect seen) {
    final all = (Offset.zero & size).deflate(3);
    final raw = Rect.fromPoints(
      seen.topLeft * scale + shift,
      seen.bottomRight * scale + shift,
    );
    final width = raw.width.clamp(18.0, all.width);
    final height = raw.height.clamp(14.0, all.height);
    return Rect.fromLTWH(
      (raw.center.dx - width / 2).clamp(all.left, all.right - width),
      (raw.center.dy - height / 2).clamp(all.top, all.bottom - height),
      width,
      height,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is MapPlace &&
      other.size == size &&
      other.scale == scale &&
      other.shift == shift;

  @override
  int get hashCode => Object.hash(size, scale, shift);
}

/// The ink of a tile with few points, kept until something changes on the tile.
class TileDrawing {
  new _(this._bounds, this.ink, this.images);

  static final _known = Expando<TileDrawing>();

  /// The bounds this was drawn for: [TileBounds] makes new ones if the ink
  /// changes.
  final Rect _bounds;

  /// In the coordinates of the plane.
  final Path ink;
  final List<Rect> images;

  /// The distance under which two points are the same one on the map.
  static const _step = 12.0;

  static TileDrawing? of(EditorPage page) {
    final bounds = TileBounds.of(page);
    if (bounds == null) return null;
    final known = _known[page];
    if (known != null && identical(known._bounds, bounds)) return known;

    final origin = page.tile!.origin;
    final ink = Path();
    for (final stroke in page.strokes) {
      Offset? last, skipped;
      for (final point in stroke.path) {
        if (last == null) {
          ink.moveTo(point.dx + origin.dx, point.dy + origin.dy);
          last = point;
        } else if ((point - last).distanceSquared >= _step * _step) {
          ink.lineTo(point.dx + origin.dx, point.dy + origin.dy);
          last = point;
          skipped = null;
        } else {
          skipped = point;
        }
      }
      if (last == null) continue;
      // the end, or a dot, which has to be longer than nothing to be drawn
      final end = (skipped ?? last) + origin;
      ink.lineTo(end.dx + (skipped == null ? .1 : 0), end.dy);
    }
    return _known[page] = TileDrawing._(bounds, ink, [
      for (final image in page.images) image.dstRect.shift(origin),
    ]);
  }
}

class _InkPainter extends CustomPainter {
  const new({required this.place, required this.drawings});

  final MapPlace place;
  final List<TileDrawing> drawings;

  @override
  void paint(Canvas canvas, Size size) {
    canvas
      ..translate(place.shift.dx, place.shift.dy)
      ..scale(place.scale);
    final image = Paint()..color = const Color(0xFF39414C);
    final ink = Paint()
      ..color = const Color(0xFFD5DAE0)
      ..style = .stroke
      ..strokeCap = .round
      ..strokeJoin = .round
      ..strokeWidth = .8 / place.scale;
    for (final drawing in drawings) {
      for (final rect in drawing.images) {
        canvas.drawRect(rect, image);
      }
    }
    for (final drawing in drawings) {
      canvas.drawPath(drawing.ink, ink);
    }
  }

  @override
  bool shouldRepaint(_InkPainter old) {
    if (old.place != place || old.drawings.length != drawings.length) {
      return true;
    }
    for (final (index, drawing) in drawings.indexed) {
      if (!identical(old.drawings[index], drawing)) return true;
    }
    return false;
  }
}

class _FramePainter extends CustomPainter {
  const new(this.frame);

  final Rect frame;

  @override
  void paint(Canvas canvas, Size size) {
    final shape = RRect.fromRectAndRadius(frame, const .circular(5));
    canvas
      ..drawRRect(shape, Paint()..color = const Color(0x1FF3F4F1))
      ..drawRRect(
        shape.deflate(.75),
        Paint()
          ..color = ArdoiseTheme.chalk
          ..style = .stroke
          ..strokeWidth = 1.5,
      );
  }

  @override
  bool shouldRepaint(_FramePainter old) => old.frame != frame;
}
