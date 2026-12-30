import 'package:flutter/material.dart';

/// One thing at a time: what it is, and what it looks like. Side by side where
/// there is room.
class const StepView({
  super.key,
  required final String title,
  required final String text,
  required final Widget scene,

  /// Whether the picture is over the words, where they aren't side by side.
  final bool beginsWithScene = false,

  /// Under the words, when a sentence isn't enough.
  final Widget? more,
}) extends StatelessWidget {
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, room) {
      final isWide = room.maxWidth >= 840;
      final styles = TextTheme.of(context);
      final align = isWide ? TextAlign.start : TextAlign.center;
      final words = Column(
        mainAxisSize: .min,
        crossAxisAlignment: isWide ? .start : .center,
        spacing: 12,
        children: [
          Text(
            title,
            textAlign: align,
            style: styles.headlineMedium?.copyWith(fontSize: isWide ? 34 : 28),
          ),
          Text(
            text,
            textAlign: align,
            style: styles.bodyLarge?.copyWith(fontSize: 18, height: 1.45),
          ),
          ?more,
        ],
      );
      return SingleChildScrollView(
        padding: const .symmetric(horizontal: 24, vertical: 12),
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: room.maxHeight - 24),
          child: Center(
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: isWide ? 980 : 460),
              child: isWide
                  ? Row(
                      spacing: 56,
                      children: [
                        Expanded(child: words),
                        Expanded(child: scene),
                      ],
                    )
                  : Column(
                      mainAxisSize: .min,
                      crossAxisAlignment: .stretch,
                      children: [
                        if (beginsWithScene) scene else words,
                        const SizedBox(height: 28),
                        if (beginsWithScene) words else scene,
                      ],
                    ),
            ),
          ),
        ),
      );
    },
  );
}

/// How far the user is among the steps.
class const StepDots({
  super.key,
  required final int count,
  required final int current,
}) extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final colors = ColorScheme.of(context);
    return Semantics(
      label: 'Écran ${current + 1} sur $count',
      child: Row(
        mainAxisAlignment: .center,
        spacing: 8,
        children: [
          for (var i = 0; i < count; i++)
            AnimatedContainer(
              duration: const Duration(milliseconds: 200),
              width: i == current ? 24 : 8,
              height: 8,
              decoration: BoxDecoration(
                color: i == current ? colors.primary : colors.outlineVariant,
                borderRadius: const .all(.circular(4)),
              ),
            ),
        ],
      ),
    );
  }
}
