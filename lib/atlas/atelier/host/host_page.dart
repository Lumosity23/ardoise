import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:logging/logging.dart';
import 'package:saber/atlas/accueil/french_dates.dart';
import 'package:saber/atlas/atelier/host/atelier_host.dart';
import 'package:saber/atlas/atelier/host/devices.dart';
import 'package:saber/atlas/atelier/host/host_scenes.dart';
import 'package:saber/atlas/atelier/host/share_choice.dart';
import 'package:saber/atlas/atelier/host/tailscale.dart';
import 'package:saber/atlas/harness/teacher_choice.dart';
import 'package:saber/atlas/prof/teacher_doors.dart';
import 'package:saber/atlas/ui/paper.dart';
import 'package:saber/atlas/ui/step_view.dart';
import 'package:saber/data/prefs.dart';
import 'package:saber/data/routes.dart';
import 'package:url_launcher/url_launcher.dart';

/// What the user calls this computer.
String computerName(TargetPlatform platform) =>
    platform == .macOS ? 'Mac' : 'PC';

/// Makes this computer the atelier, one thing at a time: what it does, what it
/// changes here, who teaches, Tailscale, then the first device. Once it's done,
/// it only adds a device. It can be left at any time: the page of the atelier
/// says what is still to do.
class HostPage extends StatefulWidget {
  const new({super.key, this.launch = _launch});

  static const path = '/atelier/pc';

  /// Opens a page in the browser.
  final Future<bool> Function(Uri page) launch;
  static Future<bool> _launch(Uri page) =>
      launchUrl(page, mode: LaunchMode.externalApplication);

  @override
  State<HostPage> createState() => _HostPageState();
}

class _HostPageState extends State<HostPage> {
  static final _log = Logger('HostPage');

  /// The screens before it's on, then Tailscale, then the code.
  static const _before = 5, _count = _before + 2;

  AtelierHost get _host => AtelierHost.instance;
  late final String _pc = computerName(Theme.of(context).platform);

  var _page = 0;
  late var _starts = _host.startsWithComputer;
  var _isBusy = false;

  /// Whether the user has to open Tailscale by themselves to sign in.
  var _opensItAlone = false;

  /// The last device that had come before the code was shown.
  String? _known;
  HostDevice? _came;
  Uri? _link;
  Timer? _renewal;

  @override
  void initState() {
    super.initState();
    _known = _host.newcomer?.id;
    _host.addListener(_follow);
    _follow();
  }

  @override
  void dispose() {
    _host.removeListener(_follow);
    _renewal?.cancel();
    super.dispose();
  }

  void _follow() {
    if (!mounted) return;
    setState(() {
      final last = _host.newcomer;
      if (last != null && last.id != _known) {
        _known = last.id;
        _came = last;
        _forgetLink();
      }
      if (_host.state != .ready) {
        _forgetLink();
      } else if (_link == null && _came == null) {
        _renew();
      }
      if (_host.tailscale != .signedOut) _opensItAlone = false;
    });
  }

  void _forgetLink() {
    _renewal?.cancel();
    _link = null;
  }

  /// A code doesn't live long: there is always a good one on the screen.
  void _renew() {
    _link = _host.newLink();
    _renewal?.cancel();
    _renewal = Timer(HostDevices.codeLife - const Duration(minutes: 1), () {
      if (mounted && _host.state == .ready) setState(_renew);
    });
  }

  void _say(String text) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text)));

  Future<void> _turnOn() async {
    if (_isBusy) return;
    setState(() => _isBusy = true);
    try {
      // not before: nothing is left behind if the user stops on the way
      if (_starts != _host.startsWithComputer) {
        await _host.setStartsWithComputer(_starts);
      }
      // it may wait for the user in Tailscale: this page follows it
      unawaited(_host.turnOn().catchError(_failed));
    } on Exception catch (e, st) {
      await _failed(e, st);
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  Future<void> _failed(Object error, StackTrace stack) async {
    _log.severe('Not turned on', error, stack);
    try {
      await _host.turnOff();
    } on Object catch (e) {
      _log.warning('Nor off', e);
    }
    if (mounted) _say('Ça n’a pas marché. Ferme Ardoise, puis réessaie.');
  }

  Future<void> _open(Uri page) async {
    if (!await widget.launch(page) && mounted) {
      _say('Aucun navigateur ne s’ouvre. Va sur ${page.host}.');
    }
  }

  Future<void> _signIn() async {
    if (_isBusy) return;
    setState(() => _isBusy = true);
    final page = await _host.signInPage();
    if (!mounted) return;
    setState(() {
      _isBusy = false;
      _opensItAlone = page == null;
    });
    if (page != null) await _open(page);
  }

  Future<void> _teacher([TeacherDoor? door]) async {
    await context.push(RoutePaths.teacher(null, door));
    if (mounted) setState(() {});
  }

  void _leave() => context.canPop()
      ? context.pop()
      : context.go(HomeRoutes.routes.first.path);

  bool get _isOn => _host.isOn;

  @override
  Widget build(BuildContext context) {
    final (step, buttons, index) = _now();
    return PopScope(
      canPop: _isOn || _page == 0,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) setState(() => _page--);
      },
      child: Scaffold(
        body: SafeArea(
          child: Column(
            children: [
              Padding(
                padding: const .fromLTRB(16, 8, 16, 0),
                child: Row(
                  mainAxisAlignment: .spaceBetween,
                  children: [
                    if (!_isOn && _page > 0)
                      IconButton(
                        tooltip: 'Revenir',
                        onPressed: () => setState(() => _page--),
                        icon: const Icon(Icons.arrow_back),
                      )
                    else
                      const SizedBox(height: 48),
                    TextButton(onPressed: _leave, child: const Text('Fermer')),
                  ],
                ),
              ),
              Expanded(
                child: AnimatedSwitcher(
                  duration: MediaQuery.disableAnimationsOf(context)
                      ? .zero
                      : const Duration(milliseconds: 220),
                  child: KeyedSubtree(key: ValueKey(step.title), child: step),
                ),
              ),
              Padding(
                padding: const .fromLTRB(24, 12, 24, 20),
                child: Column(
                  spacing: 18,
                  children: [
                    StepDots(count: _count, current: index),
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 420),
                      child: Column(spacing: 8, children: buttons),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// What is shown now, its buttons, and which dot it is.
  (StepView, List<Widget>, int) _now() {
    if (!_isOn) return _explain();
    if (_came case final device?) return _linked(device);
    if (_host.state == .ready && _link != null) return _pair(_link!);
    return _wait();
  }

  Widget _button(
    String label,
    VoidCallback? onPressed, {
    bool isQuiet = false,
  }) {
    const size = Size.fromHeight(52);
    return isQuiet
        ? OutlinedButton(
            onPressed: onPressed,
            style: OutlinedButton.styleFrom(minimumSize: size),
            child: Text(label, textAlign: .center),
          )
        : FilledButton(
            onPressed: onPressed,
            style: FilledButton.styleFrom(minimumSize: size),
            child: Text(label, textAlign: .center),
          );
  }

  (StepView, List<Widget>, int) _explain() {
    final teacher = TeacherChoice.current;
    final platform = Theme.of(context).platform;
    final isShared = _host.shares(.teacher);
    final step = switch (_page) {
      0 => StepView(
        title: 'Ce $_pc, ton atelier',
        text:
            'Écris sur ta tablette, retrouve tout sur ton $_pc et ton '
            'téléphone. Et ton prof te répond partout.',
        scene: const HostTogether(),
      ),
      1 => StepView(
        title: 'Choisis ce qui te suit',
        text:
            'Coché : c’est pareil sur tous tes appareils. Décoché : chaque '
            'appareil garde le sien. Rien ne s’efface.',
        scene: ShareChoice(chosen: _host.chosen, onChanged: _host.setShare),
      ),
      2 => StepView(
        title: 'Ardoise reste ouverte',
        text:
            'Elle reste en arrière-plan tant que ton $_pc est allumé, même si '
            'tu fermes la fenêtre. ${switch (TrayPlace.of(platform)) {
              .bottom => 'Son icône est en bas, près de l’heure.',
              .top => 'Son icône est dans la barre du haut.',
              null => 'Pour la revoir, ouvre Ardoise comme d’habitude.',
            }}',
        scene: Column(
          crossAxisAlignment: .stretch,
          spacing: 20,
          children: [
            HostBackground(tray: TrayPlace.of(platform)),
            PaperCard(
              padding: .zero,
              child: CheckboxListTile(
                value: _starts,
                onChanged: (value) => setState(() => _starts = value!),
                controlAffinity: .leading,
                contentPadding: const .symmetric(horizontal: 12, vertical: 6),
                title: Text('Démarrer Ardoise avec le $_pc'),
                subtitle: const Text('Tu pourras changer d’avis.'),
              ),
            ),
          ],
        ),
      ),
      3 => StepView(
        title: 'Et quand ton $_pc dort ?',
        text:
            'Éteint ou en veille, il n’aide plus tes autres appareils. '
            'Rallume-le, avec Ardoise ouverte : tout reprend.',
        scene: HostAsleep(hasTeacher: _host.shares(.teacher)),
      ),
      _ when teacher != null => StepView(
        title: isShared ? 'Ton prof te suit' : 'Ton prof reste ici',
        text: isShared
            ? 'Celui que tu as choisi ici répondra aussi sur tes autres '
                  'appareils.'
            : 'Il répond sur ce $_pc. Chaque autre appareil aura le sien.',
        scene: PaperCard(
          child: Row(
            spacing: 14,
            children: [
              Icon(
                Icons.school_outlined,
                size: 30,
                color: ColorScheme.of(context).primary,
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: .start,
                  children: [
                    Text(
                      teacher.provider.title,
                      style: TextTheme.of(context).titleMedium,
                    ),
                    Text(teacher.name),
                  ],
                ),
              ),
              TextButton(onPressed: _teacher, child: const Text('Changer')),
            ],
          ),
        ),
      ),
      _ => StepView(
        title: 'Et ton prof ?',
        text: isShared
            ? 'Celui que tu choisis ici répondra aussi sur tes autres '
                  'appareils. Tu peux le faire plus tard.'
            : 'Celui-ci sera pour ce $_pc. Tu peux le faire plus tard.',
        scene: TeacherDoors(onOpen: _teacher),
      ),
    };
    final isLast = _page == _before - 1;
    return (
      step,
      [
        if (!isLast)
          _button('Suivant', () => setState(() => _page++))
        else
          _button(
            teacher == null
                ? 'Activer sans prof pour l’instant'
                : 'Activer sur ce $_pc',
            _isBusy ? null : _turnOn,
            isQuiet: teacher == null,
          ),
      ],
      _page,
    );
  }

  static const _alone = 'Cet écran avance tout seul.';

  (StepView, List<Widget>, int) _wait() {
    final state = _host.state, tailscale = _host.tailscale;
    final needs = state == .needsTailscale;
    final page = _host.page;
    final (
      String title,
      String text,
      int done,
      Widget? note,
      Widget? button,
    ) = switch (tailscale) {
      .missing when needs => (
        'Installe Tailscale',
        'Cette app gratuite relie tes appareils entre eux, en privé. '
            'Personne d’autre n’entre. $_alone',
        0,
        null,
        _button('Télécharger Tailscale', () => _open(Tailscale.downloadPage)),
      ),
      .signedOut when needs => (
        'Connecte-toi à Tailscale',
        'Retiens le compte que tu prends : ce sera le même sur ta '
            'tablette. $_alone',
        1,
        _opensItAlone
            ? Text(
                'Ouvre Tailscale sur ton $_pc, et connecte-toi dedans.',
                style: TextTheme.of(context).bodyLarge,
              )
            : null,
        _button('Me connecter', _isBusy ? null : _signIn),
      ),
      .stopped when needs => (
        'Allume Tailscale',
        'Il est installé, mais éteint. Ouvre-le sur ton $_pc, et '
            'active-le. $_alone',
        1,
        null,
        _button('Regarder de nouveau', _host.look),
      ),
      _ when state == .needsHttps && page != null => (
        'Donne ton accord',
        'Tailscale te le demande une seule fois, pour que tout soit '
            'chiffré. $_alone',
        2,
        Text(
          'Le nom de ton $_pc sera écrit dans une liste publique, comme '
          'pour tout site sécurisé. Tes notes, elles, restent privées.',
          style: TextTheme.of(context).bodyMedium,
        ),
        _button('Ouvrir la page', () => _open(page)),
      ),
      _ when state == .stuck => (
        'Il y a un souci',
        'Tu peux fermer cette page : j’essaie encore de mon côté.',
        tailscale == .ready ? 2 : 0,
        _host.problem == null
            ? null
            : SelectableText(
                _host.problem!,
                style: TextTheme.of(context).bodyLarge,
              ),
        _button('Réessayer', _host.look),
      ),
      _ => (
        'Je prépare ton $_pc',
        'La première fois, ça peut prendre une minute.',
        tailscale == .ready ? 2 : 0,
        const Padding(
          padding: .symmetric(vertical: 6),
          child: LinearProgressIndicator(),
        ),
        null,
      ),
    };
    return (
      StepView(
        title: title,
        text: text,
        scene: HostChecklist(
          steps: const [
            'Installer Tailscale',
            'Se connecter',
            'Ouvrir l’accès',
          ],
          done: done,
          child: note,
        ),
      ),
      [?button],
      _before,
    );
  }

  (StepView, List<Widget>, int) _pair(Uri link) => (
    StepView(
      title: 'Relie un appareil',
      text: 'Sur ta tablette ou ton téléphone :',
      more: const _Numbered([
        'Installe Ardoise et Tailscale.',
        'Ouvre Tailscale, avec le même compte qu’ici.',
        'Dans Ardoise : Paramètres, « Ton atelier », « Scanner le code ».',
      ]),
      scene: Column(
        spacing: 14,
        children: [
          QrView(data: '$link'),
          Text(
            'Il sert une seule fois, pendant 10 minutes.',
            textAlign: .center,
            style: TextTheme.of(context).bodyMedium,
          ),
        ],
      ),
    ),
    [
      _button('Copier le lien à la place', () {
        unawaited(Clipboard.setData(ClipboardData(text: '$link')));
        _say('Copié. Colle-le dans « Ton atelier », sur l’autre appareil.');
      }, isQuiet: true),
    ],
    _count - 1,
  );

  bool get _answers => TeacherChoice.current != null && _host.shares(.teacher);

  (StepView, List<Widget>, int) _linked(HostDevice device) => (
    StepView(
      title: switch (device.name) {
        'Tablette' => 'Ta tablette est reliée',
        'Téléphone' => 'Ton téléphone est relié',
        _ => 'Ton appareil est relié',
      },
      text:
          '${_host.shares(.notes) ? 'Tes notes arrivent dessus. ' : ''}'
          '${_answers ? 'Ton prof y répond aussi. ' : ''}'
          'Laisse ton $_pc allumé quand tu t’en sers.',
      scene: HostTogether(linked: device.name),
      beginsWithScene: true,
    ),
    [
      _button('Terminé', _leave),
      TextButton(
        onPressed: () {
          _came = null;
          _follow();
        },
        child: const Text('Relier un autre appareil'),
      ),
    ],
    _count - 1,
  );
}

class const _Numbered(final List<String> lines) extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final colors = ColorScheme.of(context), styles = TextTheme.of(context);
    return Column(
      crossAxisAlignment: .stretch,
      spacing: 14,
      children: [
        for (final (index, line) in lines.indexed)
          Row(
            spacing: 14,
            children: [
              CircleAvatar(
                radius: 15,
                backgroundColor: colors.primaryContainer,
                child: Text(
                  '${index + 1}',
                  style: styles.labelLarge?.copyWith(
                    color: colors.onPrimaryContainer,
                  ),
                ),
              ),
              Expanded(
                child: Text(
                  line,
                  style: styles.bodyLarge?.copyWith(fontSize: 18),
                ),
              ),
            ],
          ),
      ],
    );
  }
}

/// This computer once it's the atelier: how it goes in one sentence, the
/// devices, and what the user decided.
class HostOverview extends StatefulWidget {
  const new({super.key});

  @override
  State<HostOverview> createState() => _HostOverviewState();
}

class _HostOverviewState extends State<HostOverview> {
  AtelierHost get _host => AtelierHost.instance;
  var _isBusy = false;

  Future<void> _do(Future<void> Function() work) async {
    if (_isBusy) return;
    setState(() => _isBusy = true);
    try {
      await work();
    } on Exception catch (e, st) {
      Logger('HostOverview').severe('Not done', e, st);
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('Ça n’a pas marché.')));
      }
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  Future<bool> _asks(String title, String text, String yes) async =>
      await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(title),
          content: Text(text),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Annuler'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(yes),
            ),
          ],
        ),
      ) ??
      false;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([_host, stows.atlasTeacher]),
    builder: _build,
  );

  Widget _build(BuildContext context, _) {
    final pc = computerName(Theme.of(context).platform);
    final styles = TextTheme.of(context), colors = ColorScheme.of(context);
    final state = _host.state, devices = _host.devices;
    final teacher = TeacherChoice.current;
    void toHost() => context.push(HostPage.path);
    final (IconData icon, String title, String text) = switch (state) {
      .ready => (
        Icons.check_circle,
        'Ton atelier marche',
        'Garde ton $pc allumé. En veille, il ne répond plus.',
      ),
      .starting || .off => (
        Icons.hourglass_empty,
        'Ton atelier démarre',
        'Encore un instant.',
      ),
      .needsTailscale || .needsHttps => (
        Icons.pending_outlined,
        'Il reste quelque chose à faire',
        'Tes autres appareils n’atteignent pas ce $pc pour l’instant.',
      ),
      .stuck => (
        Icons.error_outline,
        'Ton atelier ne marche pas',
        _host.problem ?? 'Tes autres appareils n’atteignent pas ce $pc.',
      ),
    };
    return Column(
      crossAxisAlignment: .stretch,
      children: [
        PaperCard(
          isStressed: state != .ready && state != .starting,
          child: Column(
            crossAxisAlignment: .stretch,
            spacing: 14,
            children: [
              Row(
                spacing: 14,
                children: [
                  Icon(icon, size: 32, color: colors.primary),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: .start,
                      spacing: 2,
                      children: [
                        Text(title, style: styles.titleLarge),
                        Text(text, style: styles.bodyLarge),
                      ],
                    ),
                  ),
                ],
              ),
              if (state == .needsTailscale || state == .needsHttps)
                FilledButton(onPressed: toHost, child: const Text('Continuer'))
              else if (state == .stuck)
                FilledButton(
                  onPressed: _host.look,
                  child: const Text('Réessayer'),
                ),
            ],
          ),
        ),
        const SizedBox(height: 28),
        Text('Tes appareils', style: styles.titleMedium),
        const SizedBox(height: 4),
        if (devices.isEmpty)
          Padding(
            padding: const .symmetric(vertical: 8),
            child: Text(
              'Aucun pour l’instant.',
              style: styles.bodyLarge?.copyWith(color: colors.onSurfaceVariant),
            ),
          ),
        for (final device in devices) _device(device),
        if (state == .ready) ...[
          const SizedBox(height: 12),
          FilledButton.tonalIcon(
            onPressed: toHost,
            icon: const Icon(Icons.add),
            label: const Text('Relier un appareil'),
          ),
        ],
        const SizedBox(height: 28),
        Text('Ce qui te suit', style: styles.titleMedium),
        ListTile(
          contentPadding: .zero,
          leading: const Icon(Icons.sync),
          title: Text(ShareChoice.summary(_host.chosen)),
          subtitle: const Text('Ce qui est pareil sur tous tes appareils'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => _choose(context),
        ),
        const SizedBox(height: 16),
        Text('Ton prof', style: styles.titleMedium),
        ListTile(
          contentPadding: .zero,
          leading: const Icon(Icons.school_outlined),
          title: Text(teacher?.provider.title ?? 'Pas encore choisi'),
          subtitle: Text(teacher?.name ?? 'Choisis qui te fait cours'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => context.push(RoutePaths.teacher()),
        ),
        const Divider(height: 32),
        SwitchListTile(
          contentPadding: .zero,
          title: Text('Démarrer Ardoise avec le $pc'),
          subtitle: Text(
            _host.startsWithComputer
                ? 'Elle s’ouvre en arrière-plan, sans fenêtre.'
                : 'Après avoir allumé ton $pc, ouvre Ardoise toi-même.',
          ),
          value: _host.startsWithComputer,
          onChanged: _isBusy
              ? null
              : (value) => _do(() => _host.setStartsWithComputer(value)),
        ),
        const SizedBox(height: 12),
        TextButton(
          onPressed: _isBusy ? null : () => _stop(pc),
          child: const Text('Arrêter l’atelier'),
        ),
      ],
    );
  }

  Future<void> _choose(BuildContext context) => showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (context) => SafeArea(
      child: SingleChildScrollView(
        padding: const .fromLTRB(16, 0, 16, 24),
        child: Column(
          crossAxisAlignment: .stretch,
          mainAxisSize: .min,
          spacing: 16,
          children: [
            Text(
              'Choisis ce qui te suit',
              style: TextTheme.of(context).titleLarge,
            ),
            const Text(
              'Décoché : chaque appareil garde le sien. Rien ne s’efface.',
            ),
            ListenableBuilder(
              listenable: _host,
              builder: (context, _) =>
                  ShareChoice(chosen: _host.chosen, onChanged: _host.setShare),
            ),
          ],
        ),
      ),
    ),
  );

  Widget _device(HostDevice device) => ListTile(
    contentPadding: .zero,
    leading: Icon(switch (device.name) {
      'Tablette' => Icons.tablet_outlined,
      'Téléphone' => Icons.smartphone,
      _ => Icons.computer,
    }),
    title: Text(device.name),
    subtitle: Text('Relié ${_when(device.added)}'),
    trailing: IconButton(
      tooltip: 'Retirer',
      icon: const Icon(Icons.close),
      onPressed: () async {
        if (await _asks(
          'Retirer cet appareil ?',
          'Il ne pourra plus se servir de ton atelier. Les notes qu’il a déjà '
              'restent dessus.',
          'Retirer',
        )) {
          _host.removeDevice(device.id);
        }
      },
    ),
  );

  static String _when(DateTime added) =>
      switch (daysUntil(added, DateTime.now())) {
        0 => 'aujourd’hui à ${clockTime(added)}',
        -1 => 'hier à ${clockTime(added)}',
        _ => 'le ${shortDay(added)}',
      };

  Future<void> _stop(String pc) async {
    if (!await _asks(
      'Arrêter l’atelier ?',
      'Tes autres appareils ne pourront plus se servir de ce $pc. Tes notes '
          'restent sur chacun d’eux.',
      'Arrêter',
    )) {
      return;
    }
    await _do(_host.turnOff);
  }
}
