import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:saber/atlas/calc/calc_overlay.dart';
import 'package:saber/atlas/calc/ink_lines.dart';

/// Shows [strokes] as they were written, as large as there's room for.
class const InkView(
  final List<List<Offset>> strokes, {
  super.key,
  required final Color color,
  final double maxHeight = 48,
  final String? label,
}) extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final bounds = _bounds(strokes);
    return Semantics(
      label: label ?? 'Écrit à la main',
      image: true,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final scale = math.min(
            maxHeight / math.max(bounds.height, 1),
            constraints.maxWidth / math.max(bounds.width, 1),
          );
          return CustomPaint(
            size: bounds.size * scale,
            painter: _InkPainter(strokes, bounds, scale, color),
          );
        },
      ),
    );
  }
}

/// [strokes] in little room, wherever they are on the page: for a list that
/// goes to the other devices.
List<List<int>> compactInk(List<InkStroke> strokes, {double height = 60}) {
  if (strokes.isEmpty) return const [];
  final bounds = boundsOfPoints([for (final s in strokes) s.points]);
  // Coarser if there's a lot, rather than nothing.
  final count = strokes.fold(0, (sum, stroke) => sum + stroke.points.length);
  final step = math.max(1.5, count / 1200);
  final scale = math.min(1.0, height * 3 / math.max(bounds.height, 1));
  return [
    for (final stroke in strokes)
      () {
        final points = <int>[];
        Offset? last;
        for (final (i, point) in stroke.points.indexed) {
          final p = (point - bounds.topLeft) * scale;
          final isEnd = i == stroke.points.length - 1;
          if (last != null && !isEnd && (p - last).distance < step) continue;
          points.addAll([p.dx.round(), p.dy.round()]);
          last = p;
        }
        return points;
      }(),
  ];
}

Rect _bounds(List<List<Offset>> strokes) => boundsOfPoints(strokes).inflate(3);

Rect boundsOfPoints(List<List<Offset>> strokes) =>
    [for (final points in strokes) InkStroke('', points).bounds]
        .reduce((a, b) => a.expandToInclude(b));

class _InkPainter extends CustomPainter {
  const new(this.strokes, this.bounds, this.scale, this.color);
  final List<List<Offset>> strokes;
  final Rect bounds;
  final double scale;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    canvas
      ..scale(scale)
      ..translate(-bounds.left, -bounds.top);
    drawInk(canvas, strokes, color, math.max(1.6 / scale, bounds.height / 34));
  }

  @override
  bool shouldRepaint(_InkPainter old) =>
      old.strokes != strokes || old.color != color || old.scale != scale;
}

void drawInk(
  Canvas canvas,
  List<List<Offset>> strokes,
  Color color,
  double width,
) {
  final paint = Paint()
    ..color = color
    ..style = .stroke
    ..strokeCap = .round
    ..strokeJoin = .round
    ..strokeWidth = width;
  for (final points in strokes) {
    if (points.length == 1) {
      canvas.drawCircle(points.single, width / 2, Paint()..color = color);
    } else {
      canvas.drawPath(Path()..addPolygon(points, false), paint);
    }
  }
}

/// A picture of what is written in [area], to show it to the teacher. The
/// calculator's [results] are green: the user sees them but didn't write them.
Future<Uint8List?> pictureOfInk(
  Iterable<InkStroke> strokes,
  Rect area, {
  List<ShownResult> results = const [],
  int pixels = 160000,
}) async {
  // Few pixels: with the image, a question must fit in 1000 tokens.
  final scale = math.min(3.0, math.sqrt(pixels / (area.width * area.height)));
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder)
    ..drawColor(const Color(0xFFFFFFFF), .src)
    ..scale(scale)
    ..translate(-area.left, -area.top);
  drawInk(
    canvas,
    [
      for (final stroke in strokes)
        if (stroke.bounds.inflate(1).overlaps(area)) stroke.points,
    ],
    const Color(0xFF111111),
    2.2,
  );
  for (final result in results) {
    final painter = TextPainter(
      text: TextSpan(
        text: result.text,
        style: TextStyle(
          fontFamily: 'Dekko',
          fontSize: result.size,
          height: 1,
          color: const Color(0xFF1B7F3B),
        ),
      ),
      textDirection: .ltr,
    )..layout();
    canvas
      ..save()
      ..translate(result.pivot.dx, result.pivot.dy)
      ..rotate(result.angle)
      ..translate(-result.pivot.dx, -result.pivot.dy);
    painter
      ..paint(canvas, result.at - Offset(0, painter.height / 2))
      ..dispose();
    canvas.restore();
  }
  final picture = recorder.endRecording();
  final image = await picture.toImage(
    (area.width * scale).ceil(),
    (area.height * scale).ceil(),
  );
  picture.dispose();
  final bytes = await image.toByteData(format: .png);
  image.dispose();
  return bytes?.buffer.asUint8List();
}
