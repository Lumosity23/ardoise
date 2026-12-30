import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:saber/atlas/accueil/accueil.dart';
import 'package:saber/atlas/accueil/day_events.dart';
import 'package:saber/atlas/accueil/french_dates.dart';
import 'package:saber/atlas/ui/ardoise_theme.dart';

/// The exams ahead, on a line that starts today: how far they are is seen, and
/// how close to each other.
class const ExamLine({
  super.key,
  required final DateTime now,
  required final void Function(CalendarEvent exam) onTap,
}) extends StatelessWidget {
  static const height = 74.0;

  static List<CalendarEvent> examsAt(DateTime now) => [
    for (final event in Accueil.instance.events)
      if (event.kind == .exam &&
          event.end.isAfter(now) &&
          daysUntil(event.start, now) <= 60)
        event,
  ]..sort((a, b) => a.start.compareTo(b.start));

  @override
  Widget build(BuildContext context) {
    final exams = examsAt(now);
    if (exams.isEmpty) return const SizedBox.shrink();
    return LayoutBuilder(
      builder: (context, room) {
        final letters = MediaQuery.textScalerOf(context).scale(1);
        if (room.maxWidth < 460) {
          return _list(exams, isNarrow: room.maxWidth < 340 * letters);
        }
        final layout = ExamLayout(
          exams: [
            for (final exam in exams) (exam.name, daysUntil(exam.start, now)),
          ],
          now: now,
          width: room.maxWidth,
          base: DefaultTextStyle.of(context).style,
        );
        return Semantics(
          label: [
            for (final exam in exams)
              'Examen : ${exam.name}, ${inDays(exam.start, now)}',
          ].join('. '),
          child: MouseRegion(
            cursor: SystemMouseCursors.click,
            child: GestureDetector(
              behavior: .opaque,
              onTapUp: (tap) {
                final at = tap.localPosition.dx;
                var nearest = 0;
                for (var i = 0; i < exams.length; i++) {
                  if ((layout.examsAt[i] - at).abs() <
                      (layout.examsAt[nearest] - at).abs()) {
                    nearest = i;
                  }
                }
                onTap(exams[nearest]);
              },
              child: CustomPaint(
                size: Size(room.maxWidth, height),
                painter: _LinePainter(layout),
              ),
            ),
          ),
        );
      },
    );
  }

  /// Too narrow for a line: one under the other.
  Widget _list(List<CalendarEvent> exams, {required bool isNarrow}) => Column(
    children: [
      for (final (index, exam) in exams.take(5).indexed)
        InkWell(
          borderRadius: const .all(.circular(10)),
          onTap: () => onTap(exam),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 40),
            child: Row(
              spacing: 12,
              children: [
                Container(
                  width: 10,
                  height: 10,
                  decoration: BoxDecoration(
                    shape: .circle,
                    color: index == 0 ? ArdoiseTheme.chalk : null,
                    border: Border.all(color: ArdoiseTheme.chalk, width: 2),
                  ),
                ),
                Expanded(
                  child: Padding(
                    padding: .symmetric(vertical: isNarrow ? 5 : 0),
                    // the date is under the name on a phone, and wherever they
                    // don't both fit
                    child: OverflowBar(
                      alignment: .spaceBetween,
                      overflowAlignment: .start,
                      spacing: isNarrow ? double.maxFinite : 12,
                      children: [
                        Text(
                          exam.name,
                          maxLines: 1,
                          overflow: .ellipsis,
                          style: const TextStyle(
                            color: ArdoiseTheme.chalk,
                            fontSize: 15,
                            fontWeight: .w600,
                          ),
                        ),
                        Text(
                          '${exam.start.day} ${monthName(exam.start)}, '
                          '${inDays(exam.start, now)}',
                          style: const TextStyle(
                            color: ArdoiseTheme.dimChalk,
                            fontSize: 14,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
    ],
  );
}

/// Where everything is on the line, so that no word covers another.
class ExamLayout {
  new({
    required List<(String name, int days)> exams,
    required DateTime now,
    required this.width,
    TextStyle base = const TextStyle(),
  }) {
    final dim = base.copyWith(
      color: ArdoiseTheme.dimChalk,
      fontSize: 14,
      height: 20 / 14,
      fontWeight: .w400,
    );
    final strong = dim.copyWith(color: ArdoiseTheme.chalk, fontWeight: .w600);
    final days = math.max(14, exams.last.$2);
    double x(num day) => _edge + day * (width - 2 * _edge) / days;
    examsAt = [for (final (_, day) in exams) x(day)];

    TextPainter text(List<TextSpan> spans) => TextPainter(
      text: TextSpan(children: spans),
      textDirection: .ltr,
      maxLines: 1,
      ellipsis: '…',
    )..layout(maxWidth: width);

    final (firstName, firstDay) = exams.first;
    final first = text([
      TextSpan(text: firstName, style: strong),
      TextSpan(
        text: switch (firstDay) {
          0 => ' aujourd’hui',
          1 => ' demain',
          _ => ' dans $firstDay jours',
        },
        style: dim,
      ),
    ]);
    labels.add((first, _inside(examsAt.first, first.width), 0));

    final today = text([TextSpan(text: 'Aujourd’hui', style: dim)]);
    final taken = <(double, double)>[(0, today.width)];
    labels.add((today, 0, _below));

    // the others are under the line; those that would touch are said together
    var groups = [
      for (var i = 1; i < exams.length; i++) [i],
    ];
    TextPainter say(List<int> group) => text([
      for (final (index, i) in group.indexed) ...[
        if (index > 0) TextSpan(text: ', ', style: dim),
        TextSpan(text: exams[i].$1, style: strong),
        TextSpan(
          text: ' ${now.add(Duration(days: exams[i].$2)).day}',
          style: dim,
        ),
      ],
    ]);
    double startOf(List<int> group, double length) {
      final middle = (examsAt[group.first] + examsAt[group.last]) / 2;
      return math.max(_inside(middle, length), today.width + _gap);
    }

    while (true) {
      final said = [for (final group in groups) say(group)];
      var touching = -1;
      for (var i = 1; i < groups.length && touching < 0; i++) {
        final end =
            startOf(groups[i - 1], said[i - 1].width) + said[i - 1].width;
        if (startOf(groups[i], said[i].width) < end + _gap) touching = i;
      }
      if (touching < 0) {
        for (final (i, label) in said.indexed) {
          final start = startOf(groups[i], label.width);
          if (start + label.width > width + 1) {
            label.layout(maxWidth: math.max(0, width - start));
          }
          labels.add((label, start, _below));
          taken.add((start, start + label.width));
        }
        break;
      }
      groups = [
        for (final (i, group) in groups.indexed)
          if (i == touching - 1)
            [...group, ...groups[touching]]
          else if (i != touching)
            group,
      ];
    }

    for (
      var month = DateTime(now.year, now.month + 1);
      daysUntil(month, now) < days;
      month = DateTime(month.year, month.month + 1)
    ) {
      final at = x(daysUntil(month, now));
      months.add(at);
      final name = text([TextSpan(text: monthName(month), style: dim)]);
      final start = _inside(at, name.width);
      if (taken.every(
        (label) =>
            start > label.$2 + _gap || start + name.width + _gap < label.$1,
      )) {
        labels.add((name, start, _below));
        taken.add((start, start + name.width));
      }
    }
  }

  static const _edge = 7.0, _gap = 14.0, _below = 48.0;
  static const lineAt = 36.0;
  final double width;

  /// Where each exam is, from left to right, and where a month begins.
  late final List<double> examsAt;
  final months = <double>[];

  /// The words, with their left and top edges.
  final labels = <(TextPainter, double, double)>[];

  double _inside(double middle, double length) =>
      (middle - length / 2).clamp(0, math.max(0, width - length));
}

class const _LinePainter(final ExamLayout layout) extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    const y = ExamLayout.lineAt;
    const grey = Color(0xFF59626F);
    final line = Paint()
      ..color = grey
      ..strokeWidth = 2;
    canvas.drawLine(
      const Offset(ExamLayout._edge, y),
      Offset(layout.examsAt.last, y),
      line,
    );
    for (final x in layout.months) {
      canvas.drawLine(Offset(x, y - 6), Offset(x, y + 6), line);
    }
    final fill = Paint();
    for (final (index, x) in layout.examsAt.indexed.toList().reversed) {
      canvas.drawCircle(
        Offset(x, y),
        index == 0 ? 7 : 5,
        fill..color = ArdoiseTheme.chalk,
      );
      if (index > 0) {
        canvas.drawCircle(Offset(x, y), 3, fill..color = ArdoiseTheme.slate);
      }
    }
    canvas.drawCircle(
      const Offset(ExamLayout._edge, y),
      7,
      fill..color = ArdoiseTheme.slateColors.tertiary,
    );
    for (final (label, x, top) in layout.labels) {
      label.paint(canvas, Offset(x, top));
    }
  }

  @override
  bool shouldRepaint(_LinePainter old) => old.layout != layout;
}
