import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:saber/atlas/harness/claude_here.dart';
import 'package:saber/atlas/harness/claude_setup.dart';
import 'package:saber/atlas/harness/provider.dart';
import 'package:saber/atlas/harness/work_log.dart';
import 'package:saber/atlas/prof/work_views.dart';
import 'package:saber/atlas/rappels/bell.dart';
import 'package:url_launcher/url_launcher.dart';

/// Claude Code on this device: whether it's there, whose account is in it, what
/// is left of the plan, and all that can be done to it.
class ClaudePanel extends StatefulWidget {
  const new({super.key, this.beforeRemoving});

  /// The teacher leaves first, if it was this one.
  final VoidCallback? beforeRemoving;

  @override
  State<ClaudePanel> createState() => _ClaudePanelState();
}

class _ClaudePanelState extends State<ClaudePanel> {
  ClaudeSetup get _setup => ClaudeSetup.instance;

  PlanLimit? _limit;

  @override
  void initState() {
    super.initState();
    WorkLog.instance.addListener(_readLimit);
    unawaited(_readLimit());
    // after the first frame: those who listen are being built
    WidgetsBinding.instance.addPostFrameCallback((_) {
      // it would only slow the teacher down
      if (_setup.isKnown && WorkLog.instance.running.isNotEmpty) return;
      _setup.look();
    });
  }

  @override
  void dispose() {
    WorkLog.instance.removeListener(_readLimit);
    super.dispose();
  }

  Future<void> _readLimit() async {
    final limit = await WorkLog.instance.limit;
    if (mounted) setState(() => _limit = limit);
  }

  static Future<void> _open(Uri page) async {
    // over the app: behind another one, it would be put to sleep, and with it
    // Claude Code, that the page comes back to
    if (!await launchUrl(page, mode: LaunchMode.inAppBrowserView)) {
      throw const ProviderRefusal('Aucun navigateur ne s’ouvre.');
    }
  }

  /// What it does is said in a notification, if the user wants to see them.
  Future<void> _install() async {
    if (Platform.isAndroid) await AndroidBell().askToRing();
    await _setup.install();
  }

  /// All that Claude Code offers, for those who have no plan of their own.
  Future<void> _signInOtherwise() async {
    final account = await showDialog<ClaudeAccount>(
      context: context,
      builder: (context) => SimpleDialog(
        title: const Text('Autre façon de se connecter'),
        children: [
          for (final (account, title, use) in const [
            (
              ClaudeAccount.console,
              'Compte Anthropic Console',
              'Sans abonnement : tu paies ce que tu utilises',
            ),
            (
              ClaudeAccount.school,
              'Compte d’école ou d’entreprise',
              'Par la page de connexion de ton école (SSO)',
            ),
          ])
            ListTile(
              contentPadding: const .symmetric(horizontal: 24),
              title: Text(title),
              subtitle: Text(use),
              onTap: () => Navigator.pop(context, account),
            ),
        ],
      ),
    );
    if (account != null) await _setup.signIn(_open, account);
  }

  Future<void> _remove() async {
    final isSure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Enlever Claude Code ?'),
        content: const Text(
          'Il s’efface de cet appareil, avec ton compte et la mémoire des '
          'conversations. Tes Ardoises et tes notes restent.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Annuler'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Enlever'),
          ),
        ],
      ),
    );
    if (isSure != true) return;
    widget.beforeRemoving?.call();
    await _setup.remove();
  }

  static String _limitText(PlanLimit limit) {
    final window = switch (limit.window) {
      'five_hour' => 'des 5 heures',
      final week? when week.startsWith('seven_day') => 'de la semaine',
      _ => 'de l’abonnement',
    };
    final resets = limit.resets;
    if (resets != null && resets.isBefore(DateTime.now())) {
      return 'La limite $window est repartie à zéro';
    }
    final how = limit.isReached
        ? 'Limite $window atteinte'
        : limit.used == null
        ? 'Loin de la limite $window'
        : '${(limit.used! * 100).round()} % de la limite $window';
    return resets == null
        ? how
        : '$how. Elle repart à zéro ${whenText(resets)}';
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _setup,
    builder: (context, _) {
      final setup = _setup, job = setup.job;
      final isBusy = job != null;
      if (!setup.isKnown && job != .installing) {
        return const ListTile(
          leading: Icon(Icons.search),
          title: Text('Je regarde si Claude Code est là…'),
        );
      }
      return Column(
        crossAxisAlignment: .stretch,
        children: [
          if (setup.problem case final problem?)
            Padding(
              padding: const .all(16),
              child: Text(
                problem,
                style: TextStyle(
                  color: ColorScheme.of(context).error,
                  fontSize: 16,
                ),
              ),
            ),
          if (setup.version == null)
            ..._missing(setup)
          else ...[
            if (setup.plan case final plan?)
              ListTile(
                leading: const Icon(Icons.account_circle_outlined),
                title: Text(ClaudeSetup.planName(plan)),
                subtitle: Text(
                  _limit == null || plan == 'api'
                      ? 'Connecté'
                      : _limitText(_limit!),
                ),
                trailing: setup.isOurs
                    ? TextButton(
                        onPressed: isBusy ? null : setup.signOut,
                        child: const Text('Déconnecter'),
                      )
                    : null,
              )
            else if (setup.isOurs)
              ..._signIn(setup)
            else
              const ListTile(
                leading: Icon(Icons.info_outline),
                title: Text('Tu n’es pas connecté à Claude Code'),
                subtitle: Text(
                  'Ouvre un terminal, tape « claude » et connecte-toi.',
                ),
              ),
            ListTile(
              leading: Icon(
                setup.isOurs ? Icons.tablet_android : Icons.computer,
              ),
              title: Text('Claude Code ${setup.version}'),
              subtitle: Text(
                setup.isOurs
                    ? 'Sur cet appareil, ${(setup.size ?? 0) ~/ 1000000} Mo'
                    : 'Sur cet ordinateur, installé par toi',
              ),
              trailing: setup.isOurs
                  ? TextButton(
                      onPressed: isBusy ? null : _remove,
                      child: const Text('Enlever'),
                    )
                  : null,
            ),
            if (job == .installing)
              _progress(setup)
            else if (setup.newer case final newer?)
              ListTile(
                leading: const Icon(Icons.update),
                title: Text('Version $newer disponible'),
                subtitle: const Text('${ClaudeHere.downloadSize} Mo'),
                trailing: TextButton(
                  onPressed: isBusy ? null : setup.install,
                  child: const Text('Mettre à jour'),
                ),
              ),
          ],
        ],
      );
    },
  );

  List<Widget> _missing(ClaudeSetup setup) => !setup.isOurs
      ? const [
          ListTile(
            leading: Icon(Icons.info_outline),
            title: Text('Claude Code n’est pas sur cet ordinateur'),
          ),
        ]
      : [
          const ListTile(
            leading: Icon(Icons.download_outlined),
            title: Text('Claude Code n’est pas encore sur cet appareil'),
            subtitle: Text(
              '${ClaudeHere.downloadSize} Mo à télécharger chez Anthropic, de '
              'préférence en Wi-Fi. Il prend ensuite ${ClaudeHere.keptSize} Mo.',
            ),
          ),
          if (setup.reserve case final reserve?)
            ListTile(
              leading: const Icon(Icons.warning_amber),
              title: Text(reserve),
            ),
          if (setup.job == .installing)
            _progress(setup)
          else
            Padding(
              padding: const .symmetric(horizontal: 16, vertical: 8),
              child: FilledButton(
                onPressed: setup.job == null ? _install : null,
                child: const Text('Installer'),
              ),
            ),
        ];

  Widget _progress(ClaudeSetup setup) => ListTile(
    title: LinearProgressIndicator(value: setup.progress),
    subtitle: Padding(
      padding: const .only(top: 8),
      child: Text(
        setup.progress == null
            ? 'Je le mets en place…'
            : '${(setup.progress! * 100).round()} %. Tu peux faire autre chose.',
      ),
    ),
    trailing: TextButton(onPressed: setup.stop, child: const Text('Annuler')),
  );

  List<Widget> _signIn(ClaudeSetup setup) => [
    const ListTile(
      leading: Icon(Icons.login),
      title: Text('Connecte ton compte Claude'),
      subtitle: Text(
        'La page d’Anthropic s’ouvre. Ardoise ne voit ni ton mot de passe, ni '
        'ton compte.',
      ),
    ),
    Padding(
      padding: const .symmetric(horizontal: 16, vertical: 8),
      child: setup.job == .signingIn
          ? OutlinedButton(
              onPressed: setup.stop,
              child: const Text('Annuler la connexion'),
            )
          : FilledButton(
              onPressed: setup.job == null ? () => setup.signIn(_open) : null,
              child: const Text('Me connecter'),
            ),
    ),
    if (setup.job != .signingIn)
      TextButton(
        onPressed: setup.job == null ? _signInOtherwise : null,
        child: const Text('Autre façon de se connecter'),
      ),
  ];
}
