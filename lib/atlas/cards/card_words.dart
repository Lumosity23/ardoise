import 'package:flutter/material.dart';
import 'package:flutter_math_fork/flutter_math.dart';

/// Words with formulas between `$`.
class const CardWords(
  final String text,
  final TextStyle? style, {
  super.key,
  final TextAlign textAlign = .center,
  final int? maxLines,
}) extends StatelessWidget {
  /// A decimal comma isn't followed by a space.
  static String _shown(String latex) =>
      latex.replaceAllMapped(RegExp(r'(\d),(?=\d)'), (m) => '${m[1]}{,}');

  @override
  Widget build(BuildContext context) {
    final parts = text.split(r'$');
    // one alone is money
    final hasFormulas = parts.length.isOdd;
    return Text.rich(
      TextSpan(
        children: [
          if (!hasFormulas)
            TextSpan(text: text)
          else
            for (final (i, part) in parts.indexed)
              if (i.isEven)
                TextSpan(text: part)
              else
                WidgetSpan(
                  alignment: .middle,
                  child: FittedBox(
                    fit: .scaleDown,
                    child: Math.tex(
                      _shown(part),
                      textStyle: style,
                      onErrorFallback: (_) => Text(part, style: style),
                    ),
                  ),
                ),
        ],
      ),
      textAlign: textAlign,
      style: style,
      maxLines: maxLines,
      overflow: maxLines == null ? null : .ellipsis,
    );
  }
}
