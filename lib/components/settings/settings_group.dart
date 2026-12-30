import 'package:flutter/material.dart';
import 'package:saber/atlas/ui/paper.dart';

/// The settings that go together, on one card. A child may hide itself.
class const SettingsGroup({
  super.key,
  final String? title,

  /// What is good to know, under the card.
  final String? note,
  required final List<Widget> children,
}) extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final styles = TextTheme.of(context), colors = ColorScheme.of(context);
    return Column(
      crossAxisAlignment: .stretch,
      children: [
        if (title case final title?)
          Padding(
            padding: const .only(left: 4, bottom: 8),
            child: Semantics(
              header: true,
              child: Text(title, style: styles.titleMedium),
            ),
          ),
        PaperCard(
          padding: const .symmetric(vertical: 6),
          child: ClipRRect(
            borderRadius: const .all(.circular(10)),
            // the lines of the pages look like those of the settings
            child: ListTileTheme.merge(
              contentPadding: const .symmetric(horizontal: 16, vertical: 4),
              titleTextStyle: styles.bodyLarge?.copyWith(
                color: colors.onSurface,
                fontSize: 17,
              ),
              subtitleTextStyle: styles.bodyMedium?.copyWith(
                color: colors.onSurfaceVariant,
                fontSize: 14,
              ),
              child: SegmentedButtonTheme(
                data: SegmentedButtonThemeData(
                  style: ButtonStyle(
                    side: .all(BorderSide(color: colors.outlineVariant)),
                  ),
                ),
                child: Column(crossAxisAlignment: .stretch, children: children),
              ),
            ),
          ),
        ),
        if (note case final note?)
          Padding(
            padding: const .fromLTRB(4, 8, 4, 0),
            child: Text(
              note,
              style: styles.bodyMedium?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
          ),
      ],
    );
  }
}

/// The groups one under the other, not too wide to be read.
class const SettingsGroups({super.key, required final List<Widget> children})
    extends StatelessWidget {
  static const double maxWidth = 680;

  @override
  Widget build(BuildContext context) => Align(
    alignment: .topCenter,
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: maxWidth),
      child: Padding(
        padding: const .fromLTRB(16, 8, 16, 40),
        child: Column(
          crossAxisAlignment: .stretch,
          spacing: 28,
          children: children,
        ),
      ),
    ),
  );
}

/// A whole page of groups, that scrolls from anywhere on it.
class const SettingsList({super.key, required final List<Widget> children})
    extends StatelessWidget {
  @override
  Widget build(BuildContext context) =>
      ListView(children: [SettingsGroups(children: children)]);
}
