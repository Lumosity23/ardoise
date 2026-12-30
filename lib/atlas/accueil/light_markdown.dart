import 'package:flutter/material.dart';
import 'package:flutter_math_fork/flutter_math.dart';

/// The little bit of Markdown that blocks and roadbooks need: titles, lists,
/// boxes, bold, and `$formulas$`.
class const LightMarkdown(final String text, {super.key})
    extends StatelessWidget {
  static final _title = RegExp(r'^(#{1,4})\s+(.+)$');
  static final _box = RegExp(r'^\s*[-*]\s+\[( |x|X)\]\s+(.+)$');
  static final _item = RegExp(r'^\s*[-*•]\s+(.+)$');
  static final _mark = RegExp(r'\*\*(.+?)\*\*|\$([^$\n]+)\$');

  @override
  Widget build(BuildContext context) {
    final styles = TextTheme.of(context);
    final colors = ColorScheme.of(context);
    Widget led(Widget lead, String text) => Row(
      crossAxisAlignment: .start,
      spacing: 8,
      children: [
        lead,
        Expanded(child: _line(text, styles.bodyMedium!)),
      ],
    );
    return Column(
      crossAxisAlignment: .start,
      spacing: 6,
      children: [
        for (final line in text.trim().split('\n'))
          if (line.trim().isEmpty)
            const SizedBox(height: 4)
          else if (_title.firstMatch(line) case final title?)
            Padding(
              padding: const .only(top: 8),
              child: _line(title[2]!, switch (title[1]!.length) {
                1 => styles.titleLarge!,
                2 => styles.titleMedium!,
                _ => styles.titleSmall!,
              }),
            )
          else if (_box.firstMatch(line) case final box?)
            led(
              Icon(
                box[1] == ' ' ? Icons.check_box_outline_blank : Icons.check_box,
                size: 20,
                color: box[1] == ' ' ? colors.outline : colors.primary,
              ),
              box[2]!,
            )
          else if (_item.firstMatch(line) case final item?)
            led(Text('•', style: TextStyle(color: colors.primary)), item[1]!)
          else
            _line(line, styles.bodyMedium!),
      ],
    );
  }

  static Widget _line(String text, TextStyle style) =>
      Text.rich(TextSpan(style: style, children: _spans(text, style)));

  static List<InlineSpan> _spans(String text, TextStyle style) {
    final spans = <InlineSpan>[];
    var end = 0;
    for (final mark in _mark.allMatches(text)) {
      spans.add(TextSpan(text: text.substring(end, mark.start)));
      end = mark.end;
      spans.add(
        mark[1] != null
            ? TextSpan(
                style: const TextStyle(fontWeight: .w600),
                // bold formulas too
                children: _spans(mark[1]!, style),
              )
            : WidgetSpan(
                alignment: .middle,
                child: Math.tex(
                  mark[2]!,
                  textStyle: style,
                  onErrorFallback: (_) => Text(mark[0]!, style: style),
                ),
              ),
      );
    }
    spans.add(TextSpan(text: text.substring(end)));
    return spans;
  }
}
