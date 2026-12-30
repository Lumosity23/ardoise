import 'dart:async';

import 'package:flutter/material.dart';
import 'package:saber/atlas/accueil/french_dates.dart';
import 'package:saber/atlas/updates/app_installer.dart';
import 'package:saber/atlas/updates/app_updates.dart';
import 'package:saber/components/settings/settings_button.dart';

/// The little window that says a new version is there, and what it brings.
///
/// Closed during a download, it lets it go on, and comes back once it's done.
Future<void> showAppUpdate(BuildContext context) async {
  final updates = AppUpdates.instance;
  await showDialog<void>(
    context: context,
    builder: (window) => ListenableBuilder(
      listenable: updates,
      builder: (context, _) {
        final update = updates.update;
        final isBusy = updates.step == .downloading;
        return AlertDialog(
          icon: const Icon(Icons.auto_awesome_outlined),
          title: const Text('Ardoise a du nouveau'),
          scrollable: true,
          content: SizedBox(
            width: 380,
            child: update == null ? null : _News(update: update),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(isBusy ? 'Continuer sans attendre' : 'Plus tard'),
            ),
            if (!isBusy && update != null)
              FilledButton(
                // Android's own window only comes over this one: the button
                // itself goes away during the download
                onPressed: () =>
                    updates.start(mayInstall: () => window.mounted),
                child: Text(switch (updates) {
                  _ when updates.step == .ready =>
                    AppInstaller.restarts ? 'Fermer et installer' : 'Installer',
                  AppUpdates(problem: _?) => 'Reprendre',
                  _ => 'Mettre à jour (${update.megabytes})',
                }),
              ),
          ],
        );
      },
    ),
  );
  if (updates.step != .downloading) updates.later();
}

/// What the version brings, and how far its download is.
class const _News({required final AppUpdate update}) extends StatelessWidget {
  static const _most = 6;

  @override
  Widget build(BuildContext context) {
    final updates = AppUpdates.instance;
    final colors = ColorScheme.of(context);
    final more = update.news.length - _most;
    return Column(
      crossAxisAlignment: .start,
      mainAxisSize: .min,
      children: [
        for (final text in update.news.take(_most))
          Padding(
            padding: const .only(bottom: 10),
            child: Row(
              crossAxisAlignment: .start,
              children: [
                Padding(
                  padding: const .only(top: 2, right: 10),
                  child: Icon(Icons.check, size: 18, color: colors.primary),
                ),
                Expanded(child: Text(text)),
              ],
            ),
          ),
        if (more > 0)
          Text(more == 1 ? 'Et une autre chose' : 'Et $more autres choses'),
        if (updates.problem case final problem?)
          Padding(
            padding: const .only(top: 6),
            child: Text(problem, style: TextStyle(color: colors.error)),
          ),
        if (AppInstaller.restarts && updates.step != .downloading)
          Text(
            'Ardoise se ferme, puis s’ouvre à nouveau. Tes notes ne bougent pas.',
            style: TextStyle(color: colors.onSurfaceVariant),
          ),
        if (updates.step == .downloading) ...[
          const SizedBox(height: 10),
          LinearProgressIndicator(value: updates.progress),
          const SizedBox(height: 6),
          Text('${(updates.progress * 100).floor()} % de ${update.megabytes}'),
        ],
      ],
    );
  }
}

/// The updates in the settings, where the app can update itself.
class const AppUpdateTile({super.key}) extends StatelessWidget {
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: AppUpdates.instance,
    builder: (context, _) {
      final updates = AppUpdates.instance;
      if (updates.installed == null) return const SizedBox.shrink();
      final update = updates.update;
      return SettingsButton(
        title: 'Mises à jour',
        subtitle: switch (update) {
          _ when updates.step == .downloading =>
            'Téléchargement : ${(updates.progress * 100).floor()} %',
          final update? => 'Nouvelle version du ${shortDay(update.date)}',
          _ when updates.isKnown => 'Ardoise est à jour',
          _ => 'Toucher pour vérifier',
        },
        icon: Icons.system_update,
        onPressed: () => update == null
            ? unawaited(updates.check(now: true))
            : unawaited(showAppUpdate(context)),
      );
    },
  );
}
