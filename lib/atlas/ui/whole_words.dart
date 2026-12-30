import 'package:flutter/material.dart';

/// A name whose words stay whole: the letters get a little smaller where the
/// longest word is wider than the room there is. Where even that isn't enough,
/// it's cut at the end of one line, not in the middle of a word.
class const WholeWords(
  final String text, {
  super.key,
  required final TextStyle style,
  final int maxLines = 2,
  final double smallest = 12,
}) extends StatelessWidget {
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, room) {
      final base = DefaultTextStyle.of(context).style.merge(style);
      final painter = TextPainter(
        textDirection: Directionality.of(context),
        textScaler: MediaQuery.textScalerOf(context),
      );
      bool fits(double size) {
        painter
          ..text = TextSpan(
            text: text,
            style: base.copyWith(fontSize: size),
          )
          ..layout();
        return painter.minIntrinsicWidth <= room.maxWidth;
      }

      var size = base.fontSize!, areWhole = fits(size);
      while (!areWhole && maxLines > 1 && size > smallest) {
        size -= 1;
        areWhole = fits(size);
      }
      painter.dispose();
      return Text(
        text,
        maxLines: areWhole ? maxLines : 1,
        softWrap: areWhole && maxLines > 1,
        overflow: .ellipsis,
        style: style.copyWith(fontSize: areWhole ? size : null),
      );
    },
  );
}
