import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:http/http.dart' as http;
import 'package:saber/atlas/atelier/atelier.dart';
import 'package:saber/atlas/atelier/host/atelier_host.dart';
import 'package:saber/atlas/atelier/host/host_page.dart';
import 'package:saber/atlas/atelier/host/share_choice.dart';
import 'package:saber/atlas/atelier/host/shares.dart';
import 'package:saber/atlas/atelier/host/tailscale.dart';
import 'package:saber/atlas/atelier/scan.dart';
import 'package:saber/atlas/hall/ardoise_hall.dart';
import 'package:saber/atlas/sync/atlas_sync_service.dart';
import 'package:saber/atlas/ui/paper.dart';
import 'package:saber/components/settings/settings_button.dart';
import 'package:saber/data/prefs.dart';
import 'package:saber/data/routes.dart';
import 'package:url_launcher/url_launcher.dart';

/// The line of the settings that leads to [AtelierPage].
class const AtelierTile({super.key}) extends StatelessWidget {
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([
      stows.ardoiseUrl,
      ArdoiseHall.instance,
      AtlasSyncService.instance.status,
      AtelierHost.instance,
    ]),
    builder: (context, _) => SettingsButton(
      title: 'Ton atelier',
      subtitle: switch (Atelier.address) {
        null when AtelierHost.instance.isOn =>
          switch (AtelierHost.instance.state) {
            .ready => 'C’est cet ordinateur, et il marche',
            .starting || .off => 'Il démarre',
            _ => 'C’est cet ordinateur. Il reste quelque chose à faire',
          },
        null => 'Tes notes et ton prof sur tous tes appareils',
        _ when ArdoiseHall.instance.state == .notPaired =>
          'Cet appareil n’est plus autorisé',
        _ => AtlasSyncService.instance.status.value.message,
      },
      icon: Atelier.address == null && !AtelierHost.instance.isOn
          ? Icons.devices_outlined
          : Icons.devices,
      onPressed: () => context.push(RoutePaths.atelier()),
    ),
  );
}

/// Makes this computer the user's atelier, or joins the one they have.
class const AtelierPage({
  super.key,

  /// The link that authorises this device, when it was opened from outside.
  /// It's only written in the field: nothing leaves before the user agrees.
  final String? link,
  @visibleForTesting final http.Client? client,

  /// Whether this device can be the atelier itself.
  @visibleForTesting final bool? canHost,
}) extends StatefulWidget {
  @override
  State<AtelierPage> createState() => _AtelierPageState();
}

class _AtelierPageState extends State<AtelierPage> {
  late final _link = TextEditingController(text: widget.link)
    ..addListener(() => setState(() => _problem = null));
  var _isBusy = false;
  String? _problem;

  /// The link stays out of the way where the camera reads it.
  late var _showsLink = widget.link != null || !QrScan.isPossible;

  @override
  void dispose() {
    _link.dispose();
    super.dispose();
  }

  Future<void> _scan() async {
    final String? code;
    try {
      code = await QrScan.read();
    } on NoCamera {
      if (!mounted) return;
      return _say(
        'Ardoise n’a pas le droit d’utiliser l’appareil photo. Tu peux '
        'l’autoriser dans les réglages de ton appareil, ou coller le lien.',
      );
    } on PlatformException {
      if (!mounted) return;
      return _say('L’appareil photo ne s’ouvre pas. Colle le lien à la place.');
    }
    if (code == null || !mounted) return;
    if (Atelier.linkOf(code) == null) {
      return _say(
        'Ce n’est pas le code d’Ardoise. Il est sur ton ordinateur : '
        'Paramètres, puis « Ton atelier ».',
      );
    }
    _link.text = code;
    await _join();
  }

  /// Shows [problem] beside the other way to join.
  void _say(String problem) => setState(() {
    _showsLink = true;
    _problem = problem;
  });

  Future<void> _join() async {
    final link = Atelier.linkOf(_link.text);
    if (link == null) {
      return setState(
        () =>
            _problem = 'Ce n’est pas le bon lien. Il finit par « /entrer#… ».',
      );
    }
    setState(() {
      _isBusy = true;
      _showsLink = true;
    });
    if (!await Atelier.answers(link, client: widget.client)) {
      if (!mounted) return;
      return setState(() {
        _isBusy = false;
        _problem =
            '${link.host} ne répond pas. Si tu utilises Tailscale, vérifie '
            'qu’il est allumé sur cet appareil, avec le même compte.';
      });
    }
    if (!mounted) return;
    await Atelier.join(link);
    if (!mounted) return;
    // the server's own page asks to agree, and keeps the key in the web view
    await context.push<void>(
      Uri(
        path: RoutePaths.boardRoute,
        queryParameters: {'code': link.fragment},
      ).toString(),
    );
    await ArdoiseHall.instance.refresh();
    final isIn = ArdoiseHall.instance.state == .ready;
    if (!isIn) await Atelier.leave();
    if (!mounted) return;
    setState(() {
      _isBusy = false;
      _problem = isIn
          ? null
          : 'Cet appareil n’a pas été autorisé. Un lien sert une seule fois, '
                'pendant 10 minutes : demandes-en un autre.';
    });
  }

  Future<void> _leave() async {
    final leaves = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Quitter cet atelier ?'),
        content: const Text(
          'Tes notes restent sur cet appareil, et dans l’atelier. Elles ne se '
          'mettront plus à jour toutes seules.\n\nLes Ardoises de l’atelier '
          'restent là-bas.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Annuler'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Quitter'),
          ),
        ],
      ),
    );
    if (leaves != true || !mounted) return;
    setState(() => _isBusy = true);
    await Atelier.leave();
    if (mounted) setState(() => _isBusy = false);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Ton atelier'),
      bottom: _isBusy
          ? const PreferredSize(
              preferredSize: Size.fromHeight(4),
              child: LinearProgressIndicator(),
            )
          : null,
    ),
    body: Align(
      alignment: .topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 640),
        child: ListenableBuilder(
          listenable: Listenable.merge([
            stows.ardoiseUrl,
            ArdoiseHall.instance,
            AtlasSyncService.instance.status,
            AtelierHost.instance,
          ]),
          builder: (context, _) => ListView(
            // another page, seen from its top
            key: ValueKey((
              Atelier.address != null && !_isBusy,
              AtelierHost.instance.isOn,
            )),
            padding: const .fromLTRB(16, 16, 16, 32),
            children: switch (Atelier.address) {
              final address? when !_isBusy => _joined(address),
              null when AtelierHost.instance.isOn => const [HostOverview()],
              _ => _alone(),
            },
          ),
        ),
      ),
    ),
  );

  /// Two ways: this computer, or another one that is already the atelier.
  List<Widget> _alone() {
    final styles = TextTheme.of(context), colors = ColorScheme.of(context);
    final quiet = styles.bodyMedium?.copyWith(color: colors.onSurfaceVariant);
    final canHost = widget.canHost ?? AtelierHost.isPossible;
    final pc = computerName(Theme.of(context).platform);
    return [
      Text(
        canHost
            ? 'Retrouve tes notes et ton prof sur ta tablette et ton '
                  'téléphone. Un seul ordinateur suffit, s’il reste allumé.'
            : 'Retrouve ici les notes et le prof de ton ordinateur, quand il '
                  'est allumé.',
        style: styles.bodyLarge?.copyWith(fontSize: 18, height: 1.45),
      ),
      const SizedBox(height: 24),
      if (canHost) ...[
        _Way(
          icon: Icons.computer,
          title: 'Utiliser ce $pc',
          text: 'Mes autres appareils se serviront de lui.',
          isStressed: true,
          child: FilledButton(
            onPressed: _isBusy ? null : () => context.push(HostPage.path),
            child: const Text('Voir comment ça marche'),
          ),
        ),
        Padding(
          padding: const .symmetric(vertical: 20),
          child: Row(
            spacing: 14,
            children: [
              const Expanded(child: Divider()),
              Text('ou', style: quiet),
              const Expanded(child: Divider()),
            ],
          ),
        ),
        _Way(
          icon: Icons.link,
          title: 'J’ai déjà un atelier',
          text: 'Il est sur un autre ordinateur. Colle son lien ici.',
          child: _paste(),
        ),
      ] else ...[
        const _Way(
          icon: Icons.computer,
          title: '1. Sur ton ordinateur',
          text:
              'Ouvre Ardoise, puis Paramètres, « Ton atelier » et « Utiliser '
              'ce PC ».',
        ),
        const SizedBox(height: 12),
        _Way(
          icon: Icons.vpn_lock_outlined,
          title: '2. Sur cet appareil',
          text:
              'Installe Tailscale et ouvre-le, avec le même compte que sur '
              'ton ordinateur.',
          child: OutlinedButton(
            onPressed: () => launchUrl(
              Tailscale.downloadPage,
              mode: LaunchMode.externalApplication,
            ),
            child: Text(switch (defaultTargetPlatform) {
              .android => 'Ouvrir le Play Store',
              .iOS => 'Ouvrir l’App Store',
              _ => 'Télécharger Tailscale',
            }),
          ),
        ),
        const SizedBox(height: 12),
        _Way(
          icon: Icons.qr_code_scanner,
          title: '3. Relie-les',
          text:
              '${QrScan.isPossible ? 'Scanne le code montré' : 'Colle le lien donné'} '
              'par ton ordinateur.',
          isStressed: true,
          child: Column(
            crossAxisAlignment: .stretch,
            spacing: 12,
            children: [
              if (QrScan.isPossible)
                FilledButton.icon(
                  onPressed: _isBusy ? null : _scan,
                  icon: const Icon(Icons.qr_code_scanner),
                  label: const Text('Scanner le code'),
                ),
              if (_showsLink)
                _paste()
              else
                TextButton(
                  onPressed: () => setState(() => _showsLink = true),
                  child: const Text('J’ai plutôt un lien'),
                ),
            ],
          ),
        ),
      ],
      const SizedBox(height: 20),
      Text(
        'Les Ardoises déjà faites sur cet appareil y restent. Tu les retrouves '
        'si tu quittes l’atelier.',
        style: quiet,
      ),
      const SizedBox(height: 12),
      ExpansionTile(
        tilePadding: .zero,
        childrenPadding: const .only(bottom: 8),
        shape: const Border(),
        collapsedShape: const Border(),
        title: Text('J’ai un serveur Linux', style: quiet),
        children: const [
          Padding(
            padding: .only(bottom: 12),
            child: Text(
              'Ton atelier peut aussi être un serveur, toujours allumé. '
              'Ouvre un terminal dessus et copie cette ligne. Elle fait tout, '
              'et te donne un lien à coller plus haut.',
            ),
          ),
          _Command(),
        ],
      ),
    ];
  }

  Widget _paste() {
    final host = Atelier.linkOf(_link.text)?.host;
    return Column(
      crossAxisAlignment: .stretch,
      spacing: 12,
      children: [
        TextField(
          controller: _link,
          enabled: !_isBusy,
          keyboardType: .url,
          autocorrect: false,
          onSubmitted: (_) => _join(),
          decoration: InputDecoration(
            hintText: 'https://…/entrer#…',
            errorText: _problem,
            errorMaxLines: 4,
          ),
        ),
        if (host != null) Text('Tes notes seront copiées sur $host.'),
        FilledButton.tonal(
          onPressed: _isBusy || _link.text.trim().isEmpty ? null : _join,
          child: const Text('Relier cet appareil'),
        ),
      ],
    );
  }

  List<Widget> _joined(Uri address) => [
    ListTile(
      contentPadding: .zero,
      leading: const Icon(Icons.devices),
      title: Text(address.host),
      subtitle: Text(AtlasSyncService.instance.status.value.message),
    ),
    if (ArdoiseHall.instance.isOnComputer)
      ListTile(
        contentPadding: .zero,
        leading: const Icon(Icons.sync),
        title: Text('Partagé : ${ShareChoice.summary(Share.chosen)}'),
        subtitle: const Text('Ça se choisit sur ton ordinateur'),
      ),
    const SizedBox(height: 8),
    if (ArdoiseHall.instance.state == .notPaired)
      FilledButton(
        onPressed: () => context.push(RoutePaths.board()),
        child: const Text('Autoriser cet appareil'),
      )
    else
      FilledButton.tonal(
        onPressed: AtlasSyncService.instance.status.value.isRunning
            ? null
            : AtlasSyncService.instance.syncAll,
        child: const Text('Synchroniser maintenant'),
      ),
    const SizedBox(height: 8),
    TextButton(onPressed: _leave, child: const Text('Quitter cet atelier')),
  ];
}

/// One thing the user may do here: what it is, then the way to do it.
class const _Way({
  required final IconData icon,
  required final String title,
  required final String text,
  final bool isStressed = false,
  final Widget? child,
}) extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final styles = TextTheme.of(context);
    return PaperCard(
      isStressed: isStressed,
      padding: const .all(20),
      child: Column(
        crossAxisAlignment: .stretch,
        spacing: 16,
        children: [
          Row(
            crossAxisAlignment: .start,
            spacing: 16,
            children: [
              Icon(icon, size: 30, color: ColorScheme.of(context).primary),
              Expanded(
                child: Column(
                  crossAxisAlignment: .start,
                  spacing: 4,
                  children: [
                    Text(title, style: styles.titleLarge),
                    Text(text, style: styles.bodyLarge),
                  ],
                ),
              ),
            ],
          ),
          ?child,
        ],
      ),
    );
  }
}

/// What installs the server, to copy into its terminal.
class const _Command() extends StatelessWidget {
  static const _line =
      'curl -fsSL https://github.com/Lumosity23/ardoise/releases/latest/'
      'download/atelier.sh | bash';

  @override
  Widget build(BuildContext context) => Card.filled(
    margin: const .only(bottom: 24),
    child: Padding(
      padding: const .fromLTRB(12, 4, 4, 4),
      child: Row(
        children: [
          const Expanded(
            child: SelectableText(
              _line,
              style: TextStyle(fontFamily: 'monospace'),
            ),
          ),
          IconButton(
            tooltip: 'Copier',
            onPressed: () {
              unawaited(Clipboard.setData(const ClipboardData(text: _line)));
              ScaffoldMessenger.maybeOf(context)
                  ?.showSnackBar(const SnackBar(content: Text('Copié')));
            },
            icon: const Icon(Icons.copy_outlined),
          ),
        ],
      ),
    ),
  );
}
