import 'package:flutter/material.dart';
import 'package:saber/atlas/atelier/host/shares.dart';
import 'package:saber/atlas/ui/paper.dart';

/// What the user wants on all their devices: one box for each thing.
class const ShareChoice({
  super.key,
  required final Set<Share> chosen,

  /// Null while it can't be changed.
  required final void Function(Share what, bool isShared)? onChanged,
}) extends StatelessWidget {
  static (IconData, String, String?) _words(Share what) => switch (what) {
    .notes => (Icons.article_outlined, 'Tes notes', null),
    .boards => (
      Icons.co_present_outlined,
      'Tes Ardoises',
      'Les tableaux de tes leçons',
    ),
    .cards => (Icons.style_outlined, 'Tes cartes de révision', null),
    .teacher => (Icons.school_outlined, 'Ton prof', 'Le même répond partout'),
    .todo => (Icons.playlist_add_check_rounded, '« À faire »', null),
    .calendars => (Icons.calendar_today_outlined, 'Tes agendas', null),
    .settings => (
      Icons.palette_outlined,
      'Tes réglages',
      'Couleurs, thème, accueil, calculatrice',
    ),
  };

  /// In a few words, for a line that leads here.
  static String summary(Set<Share> chosen) {
    final count = Share.values.where((what) => what.isIn(chosen)).length;
    return switch (count) {
      0 => 'Rien pour l’instant',
      _ when count == Share.values.length => 'Tout',
      _ => '$count choses sur ${Share.values.length}'.replaceFirst(
        '1 choses',
        '1 chose',
      ),
    };
  }

  @override
  Widget build(BuildContext context) => PaperCard(
    padding: const .symmetric(vertical: 8),
    child: Material(
      type: .transparency,
      child: Column(
        crossAxisAlignment: .stretch,
        children: [for (final what in Share.values) _line(context, what)],
      ),
    ),
  );

  Widget _line(BuildContext context, Share what) {
    final colors = ColorScheme.of(context), styles = TextTheme.of(context);
    final (icon, title, use) = _words(what);
    final isIn = what.isIn(chosen);
    final waits = what.needsBoards && !chosen.contains(Share.boards);
    final change = onChanged;
    return CheckboxListTile(
      value: isIn,
      onChanged: waits || change == null
          ? null
          : (value) => change(what, value!),
      contentPadding: const .symmetric(horizontal: 18),
      secondary: Icon(
        icon,
        color: isIn ? colors.primary : colors.onSurfaceVariant,
      ),
      title: Text(title, style: styles.bodyLarge),
      subtitle: switch (waits ? 'Seulement avec tes Ardoises' : use) {
        null => null,
        final text => Text(text),
      },
    );
  }
}
