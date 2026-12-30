import 'package:flutter/material.dart';
import 'package:saber/atlas/calc/calc_overlay.dart';
import 'package:saber/atlas/calc/calculator.dart';
import 'package:saber/atlas/calc/ink_lines.dart';
import 'package:saber/atlas/calc/samples.dart';

/// Shows a handwritten calculation next to how it was read, and lets the user
/// say it's right or type what they wrote. The app learns from both.
Future<void> showCalcCard(
  BuildContext context, {
  required InkLine line,
  required List<InkStroke> strokes,
  required String? text,
  required CalcSamples samples,
}) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  showDragHandle: true,
  constraints: const BoxConstraints(maxWidth: 520),
  builder: (context) =>
      CalcCard(line: line, strokes: strokes, text: text, samples: samples),
);

class CalcCard extends StatefulWidget {
  const new({
    super.key,
    required this.line,
    required this.strokes,
    required this.text,
    required this.samples,
  });

  final InkLine line;
  final List<InkStroke> strokes;
  final String? text;
  final CalcSamples samples;

  /// `^(2)` is how the app writes a power, `²` is how people do.
  static String readable(String text) {
    const superscripts = '⁰¹²³⁴⁵⁶⁷⁸⁹';
    return text
        .replaceAllMapped(
          RegExp(r'\^\((-?)(\d+)\)'),
          (match) =>
              '${match[1]!.isEmpty ? '' : '⁻'}'
              '${match[2]!.split('').map((d) => superscripts[int.parse(d)]).join()}',
        )
        .replaceAllMapped(
          RegExp(r'\(\(([\w,.]+)\)/\(([\w,.]+)\)\)'),
          (match) => '${match[1]}/${match[2]}',
        );
  }

  @override
  State<CalcCard> createState() => _CalcCardState();
}

class _CalcCardState extends State<CalcCard> {
  late final _first = CalcCard.readable(widget.text ?? '');
  late final _text = TextEditingController(text: _first);

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _save() {
    final text = _text.text.trim();
    final unchanged = widget.text != null && text == _first.trim();
    widget.samples.add(
      widget.line,
      unchanged ? widget.text! : text,
      unchanged ? SampleSource.confirmed : SampleSource.corrected,
      strokes: widget.strokes,
      firstReading: widget.text,
    );
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Padding(
      padding: .fromLTRB(
        24,
        0,
        24,
        24 + MediaQuery.viewInsetsOf(context).bottom,
      ),
      child: ListenableBuilder(
        listenable: _text,
        builder: (context, _) {
          final text = _text.text.trim();
          final result = Calculator().evaluate(text);
          final unchanged = widget.text != null && text == _first.trim();
          return Column(
            mainAxisSize: .min,
            crossAxisAlignment: .stretch,
            spacing: 16,
            children: [
              SizedBox(
                height: 72,
                child: CustomPaint(
                  painter: _InkPainter(
                    [
                      for (final stroke in widget.strokes)
                        if (widget.line.ids.contains(stroke.id))
                          stroke.turned(-widget.line.angle, widget.line.pivot),
                    ],
                    widget.line.bounds,
                    colors.onSurface,
                  ),
                ),
              ),
              if (result.latex case final latex?)
                Center(
                  child: SingleChildScrollView(
                    scrollDirection: .horizontal,
                    child: Row(
                      spacing: 10,
                      children: [
                        CalcFormula(
                          latex,
                          fontSize: 28,
                          color: colors.onSurface,
                        ),
                        if (result.name == null)
                          Text(
                            '= ${Calculator.format(result.value!)}',
                            style: theme.textTheme.headlineMedium?.copyWith(
                              color: colors.primary,
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              TextField(
                controller: _text,
                autocorrect: false,
                enableSuggestions: false,
                autofocus: widget.text == null,
                style: theme.textTheme.titleLarge,
                decoration: const InputDecoration(
                  labelText: 'Ce que tu as écrit',
                  hintText: '12 + 5 =',
                ),
                onSubmitted: (_) => text.isEmpty ? null : _save(),
              ),
              FilledButton(
                onPressed: text.isEmpty ? null : _save,
                child: Text(unchanged ? 'C’est juste' : 'Corriger'),
              ),
              Text(
                'Chaque réponse apprend ton écriture à l’app. '
                'Tout reste sur cet appareil.',
                textAlign: .center,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _InkPainter extends CustomPainter {
  const new(this.strokes, this.bounds, this.color);

  final List<InkStroke> strokes;
  final Rect bounds;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final box = bounds.inflate(4);
    final fitted = applyBoxFit(.scaleDown, box.size, size).destination;
    final scale = fitted.width / box.width;
    canvas.translate(
      (size.width - fitted.width) / 2,
      (size.height - fitted.height) / 2,
    );
    canvas.scale(scale);
    canvas.translate(-box.left, -box.top);
    final paint = Paint()
      ..color = color
      ..style = .stroke
      ..strokeWidth = 3 / scale.clamp(0.4, 1)
      ..strokeCap = .round
      ..strokeJoin = .round;
    for (final stroke in strokes) {
      canvas.drawPath(Path()..addPolygon(stroke.points, false), paint);
    }
  }

  @override
  bool shouldRepaint(_InkPainter oldDelegate) =>
      oldDelegate.color != color || oldDelegate.strokes != strokes;
}
