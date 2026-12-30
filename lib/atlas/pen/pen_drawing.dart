import 'dart:math';

import 'package:flutter/material.dart';
import 'package:saber/atlas/pen/pen_inputs.dart';
import 'package:saber/atlas/pen/pen_kind.dart';

/// The pen of the user, lying down with its tip on the left. What they press on
/// the real one turns red here, as on the page where one tries a gamepad.
class PenDrawing extends StatelessWidget {
  const new({
    super.key,
    required this.body,
    required this.inputs,
    required this.lit,
    required this.pressure,
  });

  final PenBody body;

  /// What it has, and among them what is pressed now.
  final Set<PenInput> inputs, lit;

  /// How hard the tip presses, from 0 to 1. Null in the air.
  final double? pressure;

  static const height = 176.0;
  static const red = Color(0xFFE5383B);

  @override
  Widget build(BuildContext context) {
    final colors = ColorScheme.of(context);
    return Semantics(
      image: true,
      label: lit.isEmpty
          ? 'Ton stylet'
          : 'Ton stylet : ${[for (final input in lit) input.title].join(', ')}',
      child: TweenAnimationBuilder(
        // the light goes out slowly: a gesture is over before one looks up
        tween: Tween<double>(end: lit.isEmpty ? 0 : 1),
        duration: Duration(milliseconds: lit.isEmpty ? 260 : 60),
        builder: (context, glow, _) => CustomPaint(
          size: const Size(double.infinity, height),
          painter: _PenPainter(
            body: body,
            inputs: inputs,
            lit: lit,
            glow: glow,
            pressure: pressure,
            colors: colors,
            style: TextTheme.of(context).labelLarge!,
          ),
        ),
      ),
    );
  }
}

class const _PenPainter({
  required final PenBody body,
  required final Set<PenInput> inputs,
  required final Set<PenInput> lit,
  required final double glow,
  required final double? pressure,
  required final ColorScheme colors,
  required final TextStyle style,
}) extends CustomPainter {
  /// Where each one is along a pen of this [length], from the tip. Their names
  /// don't touch, even on a phone.
  double _place(PenInput input, double length) {
    if (input == .tail) return length * 0.965;
    final others = [
      for (final other in inputs)
        if (other != .tail) other,
    ];
    final isCrowded = others.length > 3;
    final first = length * (isCrowded ? 0.2 : 0.27);
    final step = isCrowded
        ? (length * 0.82 - first) / (others.length - 1)
        : max(length * 0.11, 46.0);
    return first + step * others.indexOf(input);
  }

  @override
  void paint(Canvas canvas, Size size) {
    final length = min(size.width - 24, 640.0);
    final left = (size.width - length) / 2;
    final thick = (length * 0.062).clamp(28.0, 36.0) * _girth;
    const middle = 118.0;
    final cone = length * 0.13;

    final line = Paint()
      ..style = .stroke
      ..strokeWidth = 2
      ..strokeJoin = .round
      ..color = colors.onSurfaceVariant;
    final fill = Paint()..color = colors.surfaceContainerHighest;

    // the body
    final hasEraser = inputs.contains(PenInput.tail);
    final right = left + length;
    final end = hasEraser ? right - length * 0.07 : right;
    final round = Radius.circular(body == .pencil ? thick / 2 : thick / 4);
    final shaft = Path()
      ..moveTo(left + cone, middle - thick / 2)
      ..lineTo(end - round.x, middle - thick / 2)
      ..arcToPoint(Offset(end, middle - thick / 2 + round.y), radius: round)
      ..lineTo(end, middle + thick / 2 - round.y)
      ..arcToPoint(Offset(end - round.x, middle + thick / 2), radius: round)
      ..lineTo(left + cone, middle + thick / 2);
    if (body == .grip) {
      // it swells where it's held
      shaft.cubicTo(
        left + cone * 0.7,
        middle + thick * 0.62,
        left + cone * 0.4,
        middle + thick * 0.34,
        left + cone * 0.24,
        middle + thick * 0.12,
      );
      shaft
        ..lineTo(left + cone * 0.24, middle - thick * 0.12)
        ..cubicTo(
          left + cone * 0.4,
          middle - thick * 0.34,
          left + cone * 0.7,
          middle - thick * 0.62,
          left + cone,
          middle - thick / 2,
        );
    } else {
      shaft
        ..lineTo(left + cone * 0.24, middle + thick * 0.12)
        ..lineTo(left + cone * 0.24, middle - thick * 0.12);
    }
    shaft.close();
    canvas
      ..drawPath(shaft, fill)
      ..drawPath(shaft, line);
    if (body == .flat) {
      // its flat side
      canvas.drawLine(
        Offset(left + cone * 1.1, middle - thick * 0.16),
        Offset(end - thick * 0.6, middle - thick * 0.16),
        Paint()
          ..color = colors.outlineVariant
          ..strokeWidth = 1.5,
      );
    }

    // the tip, redder as it presses harder
    final tip = Path()
      ..moveTo(left + cone * 0.24, middle - thick * 0.12)
      ..lineTo(left, middle)
      ..lineTo(left + cone * 0.24, middle + thick * 0.12)
      ..close();
    final pressure = this.pressure;
    if (pressure != null) {
      canvas.drawCircle(
        Offset(left, middle),
        8 + 22 * pressure,
        Paint()..color = PenDrawing.red.withValues(alpha: 0.25),
      );
    }
    canvas.drawPath(
      tip,
      Paint()
        ..color = pressure != null ? PenDrawing.red : colors.onSurfaceVariant,
    );

    for (final input in inputs) {
      _paintInput(
        canvas,
        input,
        Offset(left + _place(input, length), middle),
        thick: thick,
        length: length,
        end: end,
      );
    }
  }

  double get _girth => switch (body) {
    .flat => 0.85,
    .pencil => 1.0,
    .twoButtons => 1.0,
    .grip => 1.3,
  };

  void _paintInput(
    Canvas canvas,
    PenInput input,
    Offset at, {
    required double thick,
    required double length,
    required double end,
  }) {
    final isLit = lit.contains(input);
    final red = PenDrawing.red;
    final ink = isLit ? red : colors.primary;

    final Rect place;
    switch (input) {
      case .tail:
        place = .fromLTRB(
          end,
          at.dy - thick * 0.42,
          end + length * 0.07,
          at.dy + thick * 0.42,
        );
      case .doubleTap || .squeeze:
        place = .fromCenter(
          center: at,
          width: length * 0.11,
          height: thick * 0.62,
        );
      case .button1 || .button2 || .button3:
        place = .fromCenter(
          center: at.translate(0, -thick * 0.08),
          width: length * 0.078,
          height: thick * 0.42,
        );
    }
    final shape = RRect.fromRectAndRadius(
      place,
      .circular(input == .tail ? place.height * 0.4 : place.height / 2),
    );
    if (isLit) {
      canvas.drawRRect(
        shape.inflate(10 * glow),
        Paint()..color = red.withValues(alpha: 0.28 * glow),
      );
    }
    // a place to tap is not a button: it only has an outline
    if (!input.isGesture || isLit) {
      canvas.drawRRect(shape, Paint()..color = isLit ? red : colors.surface);
    }
    final outline = Paint()
      ..style = .stroke
      ..strokeWidth = 2
      ..color = ink;
    input.isGesture
        ? _dashes(canvas, shape, outline)
        : canvas.drawRRect(shape, outline);

    // its name, above
    const radius = 19.0;
    final badge = Offset(place.center.dx, 34);
    canvas.drawLine(
      badge.translate(0, radius),
      Offset(place.center.dx, place.top),
      Paint()
        ..color = ink
        ..strokeWidth = 1.5,
    );
    canvas.drawCircle(
      badge,
      radius,
      Paint()..color = isLit ? red : colors.primaryContainer,
    );
    final text = TextPainter(
      text: TextSpan(
        text: input.mark,
        style: style.copyWith(
          color: isLit ? Colors.white : colors.onPrimaryContainer,
          fontWeight: .w700,
        ),
      ),
      textDirection: .ltr,
    )..layout();
    text
      ..paint(canvas, badge - Offset(text.width / 2, text.height / 2))
      ..dispose();
  }

  static void _dashes(Canvas canvas, RRect shape, Paint paint) {
    for (final metric in (Path()..addRRect(shape)).computeMetrics()) {
      for (var at = 0.0; at < metric.length; at += 9) {
        canvas.drawPath(metric.extractPath(at, at + 5), paint);
      }
    }
  }

  @override
  bool shouldRepaint(_PenPainter old) =>
      body != old.body ||
      inputs != old.inputs ||
      lit != old.lit ||
      glow != old.glow ||
      pressure != old.pressure ||
      colors != old.colors ||
      style != old.style;
}
