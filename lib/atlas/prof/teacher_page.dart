import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:http/http.dart' as http;
import 'package:saber/atlas/harness/chatgpt.dart';
import 'package:saber/atlas/harness/claude_code.dart';
import 'package:saber/atlas/harness/claude_setup.dart';
import 'package:saber/atlas/harness/provider.dart';
import 'package:saber/atlas/harness/stay_awake.dart';
import 'package:saber/atlas/harness/teacher_choice.dart';
import 'package:saber/atlas/harness/teachers.dart';
import 'package:saber/atlas/harness/work_log.dart';
import 'package:saber/atlas/prof/claude_panel.dart';
import 'package:saber/atlas/prof/model_advice.dart';
import 'package:saber/atlas/prof/model_choice.dart';
import 'package:saber/atlas/prof/teacher_doors.dart';
import 'package:saber/atlas/prof/work_views.dart';
import 'package:saber/components/settings/settings_group.dart';
import 'package:saber/data/prefs.dart';
import 'package:saber/data/routes.dart';
import 'package:url_launcher/url_launcher.dart';

/// Who teaches on the boards of this device: the user chooses a provider, gives
/// their key, and chooses a model. Over a [board], it also calls and stops the
/// teacher, and says what went wrong.
class TeacherPage extends StatefulWidget {
  const new({
    super.key,
    this.board,
    this.door,
    @visibleForTesting this.client,
    @visibleForTesting this.findClaude = ClaudeCode.find,
  });

  final String? board;

  /// What was chosen on another page, that this one only has to finish: it
  /// closes when there's a teacher.
  final TeacherDoor? door;
  final http.Client? client;
  final Future<ClaudeCode?> Function() findClaude;

  @override
  State<TeacherPage> createState() => _TeacherPageState();
}

class _TeacherPageState extends State<TeacherPage> {
  TeacherChoice? get _choice => TeacherChoice.current;

  /// What is being chosen; nothing when all is.
  late var _isChoosing = _choice == null;
  Provider? _provider;
  List<ModelInfo>? _models;

  /// Whether they chose to give a key, but not yet whose.
  var _showsKeys = false;

  /// Whether the teacher stays and only its model changes.
  var _keepsProvider = false;

  /// Whether there is something to see of the teachers before.
  var _hasWorked = false;

  Future<void> _lookBack() async {
    try {
      final sessions = await WorkLog.instance.sessions();
      if (mounted && sessions.isNotEmpty) setState(() => _hasWorked = true);
    } on Exception {
      // it's only a way to them
    }
  }

  final _key = TextEditingController(), _url = TextEditingController();
  var _isBusy = false;
  String? _problem;

  /// Whether it's the account that has nothing to teach with.
  var _needsPlan = false;

  /// The ChatGPT accounts of this device.
  var _accounts = const <ChatGptAccount>[];
  var _isSigningIn = false;
  Uri? _signInPage;

  /// The one that didn't let its plan be used.
  ChatGptAccount? _refusing;

  /// The Claude Code of this computer, and how the user is signed in to it.
  ClaudeCode? _claude;
  String? _claudePlan;

  @override
  void initState() {
    super.initState();
    unawaited(_lookBack());
    if (widget.door case final door?) {
      _isChoosing = true;
      _showsKeys = door == .key;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_open(door));
      });
    }
  }

  @override
  void dispose() {
    if (_isSigningIn) TeacherChoice.chatGpt.stopSigningIn();
    _key.dispose();
    _url.dispose();
    super.dispose();
  }

  Future<void> _do(Future<void> Function() work) async {
    if (_isBusy) return;
    setState(() {
      _isBusy = true;
      _problem = null;
      _needsPlan = false;
    });
    try {
      await work();
    } on ProviderRefusal catch (e) {
      _needsPlan = e.isAboutPlan;
      _problem = switch (e.status) {
        401 || 403 when _provider?.access == .key =>
          '${_provider?.title} ne reconnaît pas cette clé.',
        _ => e.message,
      };
    } on SignInStopped {
      // as they wanted
    } on Exception {
      _problem = 'Ça n’a pas marché. Vérifie l’adresse et le réseau.';
    }
    if (mounted) setState(() => _isBusy = false);
  }

  static Provider? _with(Access access) =>
      Provider.here.where((provider) => provider.access == access).firstOrNull;

  Future<void> _open(TeacherDoor door) async {
    switch (door) {
      case .chatGpt:
        await _pick(_with(.chatGpt)!);
        // nothing to choose from: their page opens at once
        if (mounted && _provider != null && _accounts.isEmpty) await _signIn();
      case .claude when _with(.claudeCode) == null:
        widget.door == null
            ? await context.push(RoutePaths.atelier())
            : context.pushReplacement(RoutePaths.atelier());
      case .claude:
        await _pick(_with(.claudeCode)!);
      case .key:
        setState(() => _showsKeys = true);
    }
  }

  /// Another model of the same teacher.
  Future<void> _changeModel() async {
    final choice = _choice!;
    _keepsProvider = true;
    if (choice.provider.access == .claudeCode) {
      return setState(() {
        _provider = choice.provider;
        _models = ClaudeCode.models;
      });
    }
    await _do(() async {
      if (choice.provider.access == .chatGpt) {
        _provider = choice.provider;
        _accounts = await TeacherChoice.chatGpt.accounts;
        return _useChatGpt();
      }
      final models = await TeacherChoice.clientOf(
        choice.provider,
        client: widget.client,
      ).models();
      models.sort((a, b) => b.created.compareTo(a.created));
      _provider = choice.provider;
      _models = models;
    });
    if (_models == null) _keepsProvider = false;
  }

  Future<void> _pick(Provider provider) {
    // its page opens at once, and says what it finds when it does
    setState(() {
      _provider = provider;
      _models = null;
    });
    return _do(() async {
      switch (provider.access) {
        case .chatGpt:
          _accounts = await TeacherChoice.chatGpt.accounts;
        case .claudeCode when ClaudeSetup.instance.isOurs:
          break; // its panel looks by itself
        case .claudeCode:
          _claude = await widget.findClaude();
          _claudePlan = await _claude?.account();
        case .key || .open:
          break;
      }
      final kept = await TeacherKeys.of(provider);
      final before = _choice?.provider;
      _key.text = kept;
      _url.text = before?.id == provider.id ? before!.url : provider.url;
    });
  }

  /// Asks for the models, which also tells whether the key is good. It's kept
  /// only then.
  Future<void> _connect() => _do(() async {
    final chosen = _provider!, key = _key.text.trim();
    final provider = chosen.asksUrl ? chosen.at(_url.text.trim()) : chosen;
    final models = await ProviderClient(
      provider,
      pass: () async => provider.pass(key),
      client: widget.client,
    ).models();
    await TeacherKeys.keep(provider, key);
    _provider = provider;
    _models = models..sort((a, b) => b.created.compareTo(a.created));
  });

  /// Signs in on OpenAI's page, then asks which models the plan has.
  Future<void> _signIn([ChatGptAccount? account]) => _do(() async {
    final chatGpt = TeacherChoice.chatGpt;
    final isFirst = _accounts.isEmpty;
    setState(() => _isSigningIn = true);
    try {
      await StayAwake.during(
        'Connexion à ChatGPT',
        () => chatGpt.signIn(
          account: account,
          asksAgain: account != null && account.client == _refusing?.client,
          open: (page) async {
            if (mounted) setState(() => _signInPage = page);
            final isOpen = await launchUrl(
              page,
              // the browser of the system in both cases, but over the app: a
              // phone would put it to sleep behind another one
              mode: Platform.isAndroid
                  ? .inAppBrowserView
                  : .externalApplication,
            );
            if (!isOpen) {
              throw const ProviderRefusal('Aucun navigateur ne s’ouvre.');
            }
          },
        ),
      );
    } on PlanNotShared catch (e) {
      _refusing = e.account;
      rethrow;
    } finally {
      _isSigningIn = false;
      _signInPage = null;
      _accounts = await chatGpt.accounts;
    }
    _refusing = null;
    await _useChatGpt();
    if (isFirst && mounted) await _sayPlanIsUsed();
  });

  Future<void> _copySignInPage() async {
    final messenger = ScaffoldMessenger.of(context);
    await Clipboard.setData(ClipboardData(text: '$_signInPage'));
    messenger.showSnackBar(const SnackBar(content: Text('Adresse copiée.')));
  }

  Future<void> _useChatGpt() async {
    final models = await TeacherChoice.clientOf(
      _provider!,
      client: widget.client,
    ).models();
    // an empty list would say nothing
    if (models.isEmpty) throw const ProviderRefusal.noPlan();
    _models = models;
  }

  /// The lesson would stop at the first word: better to know it now. What is
  /// asked is a few words long.
  Future<void> _tryPlan(TeacherChoice choice) async {
    try {
      await choice.open(client: widget.client).answers();
    } on ProviderRefusal catch (e) {
      if (e.isAboutPlan) _models = null; // back to the accounts
      rethrow;
    }
  }

  Future<void> _sayPlanIsUsed() => showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Tu utilises ton abonnement ChatGPT'),
      content: const Text(
        'Ce que le prof fait dans Ardoise compte dans ton abonnement. Tu peux '
        'le voir et le limiter dans les réglages de ChatGPT.',
      ),
      actions: [
        TextButton(
          onPressed: () => launchUrl(
            ChatGpt.usagePage,
            mode: LaunchMode.externalApplication,
          ),
          child: const Text('Voir les réglages'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Compris'),
        ),
      ],
    ),
  );

  Future<void> _choose(ModelInfo model) => _do(() async {
    var choice = TeacherChoice(
      provider: _provider!,
      model: model.id,
      title: model.title,
      context: model.context,
      seesImages: model.seesImages,
      longest: _choice?.longest ?? TeacherChoice.usualLongest,
    );
    if (choice.seesImages == null) {
      const word = 'chimie';
      final sees = await choice
          .open(client: widget.client)
          .reads(await _pictureOf(word), word);
      choice = choice.copyWith(seesImages: sees);
    }
    if (choice.provider.access == .chatGpt) await _tryPlan(choice);
    TeacherChoice.current = choice;
    if (widget.door != null && mounted) return context.pop();
    _isChoosing = false;
    _showsKeys = false;
    _keepsProvider = false;
    _provider = null;
    _models = null;
  });

  static Future<Uint8List> _pictureOf(String word) async {
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder)
      ..drawColor(const Color(0xFFFFFFFF), BlendMode.src);
    TextPainter(
        text: TextSpan(
          text: word,
          style: const TextStyle(color: Color(0xFF000000), fontSize: 64),
        ),
        textDirection: TextDirection.ltr,
      )
      ..layout()
      ..paint(canvas, const Offset(40, 40));
    final image = await recorder.endRecording().toImage(400, 160);
    final png = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    return Uint8List.sublistView(png!);
  }

  /// One step back, or out of the page.
  void _back() {
    if (_isSigningIn) return TeacherChoice.chatGpt.stopSigningIn();
    if (_keepsProvider) {
      setState(() {
        _keepsProvider = false;
        _provider = null;
        _models = null;
      });
    } else if (_models != null) {
      setState(() => _models = null);
    } else if (_provider != null) {
      // the page they came from has the other ways
      if (widget.door != null && widget.door != .key) return context.pop();
      setState(() => _provider = null);
    } else if (_showsKeys && widget.door == null) {
      setState(() => _showsKeys = false);
    } else if (widget.door != null) {
      context.pop();
    } else if (_isChoosing && _choice != null) {
      setState(() => _isChoosing = false);
    } else {
      context.pop();
    }
    _problem = null;
  }

  Future<void> _call() async {
    final teachers = await Teachers.ready;
    if (!mounted) return;
    unawaited(teachers?.call(widget.board!));
    context.pop(); // it's on the board that one sees it
  }

  Future<void> _forget() async {
    final choice = _choice;
    if (choice == null) return;
    TeacherChoice.current = null;
    var isCut = true;
    if (choice.provider.access == .chatGpt) {
      isCut = await TeacherChoice.chatGpt.signOut();
    } else {
      await TeacherKeys.keep(choice.provider, '');
    }
    if (!mounted) return;
    setState(() => _isChoosing = true);
    if (!isCut) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Déconnecté ici, mais ChatGPT n’a pas répondu. Tu peux couper '
            'l’accès dans ses réglages.',
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final isFirst =
        _models == null &&
        _provider == null &&
        (!_showsKeys || widget.door != null) &&
        !(_isChoosing && _choice != null && widget.door == null);
    return PopScope(
      canPop: isFirst,
      onPopInvokedWithResult: (didPop, _) => didPop ? null : _back(),
      child: Scaffold(
        appBar: AppBar(
          leading: BackButton(onPressed: _back),
          title: Text(switch ((_provider, _models)) {
            (_, _?) => 'Quel modèle ?',
            (final provider?, _) => provider.title,
            _ when _showsKeys => 'Ta clé d’API',
            _ when _isChoosing => 'Choisis ton prof',
            _ => 'Ton prof',
          }),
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
            constraints: const BoxConstraints(
              maxWidth: SettingsGroups.maxWidth,
            ),
            child: switch ((_provider, _models)) {
              (final provider?, final models?) => ModelChoice(
                key: ObjectKey(models),
                provider: provider,
                models: models,
                problem: _problem,
                selected: provider.id == _choice?.provider.id
                    ? _choice?.model
                    : null,
                onChosen: _isBusy ? null : _choose,
              ),
              (final provider?, _) => switch (provider.access) {
                .chatGpt => _chatGptConnection(provider),
                .claudeCode => _claudeConnection(provider),
                _ => _connection(provider),
              },
              _ when _showsKeys => _keyList(),
              _ when _isChoosing && widget.door != null =>
                const SizedBox.shrink(),
              _ when _isChoosing => _doors(),
              _ => _summary(_choice!),
            },
          ),
        ),
      ),
    );
  }

  Widget get _problemText => Padding(
    padding: const .symmetric(vertical: 12),
    child: Text(
      _problem!,
      style: TextStyle(color: ColorScheme.of(context).error, fontSize: 16),
    ),
  );

  Widget _quiet(String text) => Text(
    text,
    style: TextTheme.of(context).bodyMedium
        ?.copyWith(color: ColorScheme.of(context).onSurfaceVariant),
  );

  // -------------------------------------------------------------- who runs it

  Widget _doors() => ListView(
    padding: const .all(24),
    children: [
      Text(
        'Le prof est une IA qui te fait cours au tableau.',
        textAlign: .center,
        style: TextTheme.of(context).bodyLarge,
      ),
      const SizedBox(height: 28),
      TeacherDoors(onOpen: _isBusy ? null : _open),
      if (_problem != null) _problemText,
      if (_hasWorked) ...[
        const SizedBox(height: 20),
        TextButton(
          onPressed: () => context.push(RoutePaths.work()),
          child: const Text('Ce que le prof a déjà fait'),
        ),
      ],
    ],
  );

  Widget _keyList() => SettingsList(
    children: [
      SettingsGroup(
        title: 'La clé vient de chez qui ?',
        note: 'Avec une clé, tu paies seulement ce que tu utilises.',
        children: [
          for (final provider in Provider.here)
            if (!provider.isPlan)
              ListTile(
                title: Text(provider.title),
                subtitle: Text(provider.description),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => _pick(provider),
              ),
        ],
      ),
    ],
  );

  /// The teacher that was chosen, alone: the others are behind a line.
  Widget _who(TeacherChoice choice) => SettingsGroup(
    title: 'Qui fait cours',
    children: [
      ListTile(
        leading: choice.provider.access == .chatGpt
            ? const ChatGptLogo(size: 26)
            : Icon(_iconOf(choice.provider)),
        title: Text(choice.provider.title),
        subtitle: Text(
          [
            modelName(ModelInfo(id: choice.model, title: choice.name)),
            if (choice.seesImages == false)
              'Il ne voit pas ton écriture : réponds-lui au clavier.',
          ].join('\n'),
        ),
      ),
      if (_problem != null)
        Padding(padding: const .symmetric(horizontal: 16), child: _problemText),
      ListTile(
        enabled: !_isBusy,
        leading: const Icon(Icons.tune),
        title: const Text('Changer de modèle'),
        trailing: const Icon(Icons.chevron_right),
        onTap: _changeModel,
      ),
      ListTile(
        leading: const Icon(Icons.swap_horiz),
        title: const Text('Changer de prof'),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => setState(() => _isChoosing = true),
      ),
      if (choice.provider.access == .chatGpt)
        ListTile(
          leading: const Icon(Icons.speed_outlined),
          title: const Text('Utilise ton abonnement ChatGPT'),
          subtitle: const Text('Voir ce qui reste, mettre une limite'),
          trailing: const Icon(Icons.open_in_new),
          onTap: () => launchUrl(
            ChatGpt.usagePage,
            mode: LaunchMode.externalApplication,
          ),
        ),
    ],
  );

  static IconData _iconOf(Provider provider) => switch (provider.access) {
    .claudeCode when Platform.isAndroid => Icons.tablet_android,
    .claudeCode => Icons.computer,
    .chatGpt => Icons.account_circle_outlined,
    .key => Icons.key_outlined,
    .open => Icons.lan_outlined,
  };

  static const _whereItGoes =
      'Ce que tu envoies au tableau, et les pages du cours que le prof lit, '
      'partent chez ce fournisseur.';

  /// What to do without a plan.
  Widget _planButtons(String? problem) => Wrap(
    spacing: 8,
    runSpacing: 8,
    children: [
      if (ProviderRefusal.pageAbout(problem) case (:final title, :final page))
        FilledButton.icon(
          onPressed: () =>
              launchUrl(page, mode: LaunchMode.externalApplication),
          icon: const Icon(Icons.open_in_new),
          label: Text(title),
        ),
      OutlinedButton.icon(
        onPressed: () => setState(() {
          _problem = null;
          _needsPlan = false;
          _provider = null;
          _isChoosing = _showsKeys = true;
        }),
        icon: const Icon(Icons.key_outlined),
        label: const Text('Ajouter une clé d’API'),
      ),
    ],
  );

  Widget _chatGptConnection(Provider provider) => ListView(
    padding: const .fromLTRB(16, 8, 16, 40),
    children: [
      Text(
        'Le prof utilise ton abonnement ChatGPT. Tu te connectes sur la page '
        'de ChatGPT : Ardoise ne voit ni ton mot de passe, ni tes '
        'conversations.',
        style: TextTheme.of(context).bodyLarge,
      ),
      const SizedBox(height: 24),
      if (_isSigningIn) ...[
        const Text(
          'Connecte-toi dans la page qui s’est ouverte, puis reviens ici.',
        ),
        const SizedBox(height: 16),
        OutlinedButton(
          onPressed: TeacherChoice.chatGpt.stopSigningIn,
          child: const Text('Annuler'),
        ),
        const SizedBox(height: 24),
        // some browsers block their page, or the way back to the app
        Text(
          'La page tourne sans fin ? Copie son adresse et colle-la dans un '
          'autre navigateur, comme Chrome. Laisse Ardoise ouverte.',
          style: TextTheme.of(context).bodyMedium,
        ),
        const SizedBox(height: 8),
        Align(
          alignment: .centerLeft,
          child: TextButton.icon(
            onPressed: _signInPage == null ? null : _copySignInPage,
            icon: const Icon(Icons.copy_outlined),
            label: const Text('Copier l’adresse'),
          ),
        ),
      ] else ...[
        if (_accounts.isNotEmpty) ...[
          SettingsGroup(
            title: 'Avec quel compte ?',
            children: [
              for (final (index, account) in _accounts.indexed)
                ListTile(
                  enabled: !_isBusy,
                  leading: const Icon(Icons.account_circle_outlined),
                  title: Text(account.email),
                  // the same address may have several, at school and at home
                  subtitle:
                      _accounts.where((o) => o.email == account.email).length >
                          1
                      ? Text('Compte ${index + 1}')
                      : null,
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => _signIn(account),
                ),
            ],
          ),
          const SizedBox(height: 16),
        ],
        ChatGptButton(
          onPressed: _isBusy ? null : _signIn,
          label: _accounts.isEmpty
              ? 'Continuer avec ChatGPT'
              : 'Un autre compte ChatGPT',
        ),
      ],
      if (_problem != null) _problemText,
      if (_needsPlan && !_isBusy) _planButtons(_problem),
      const SizedBox(height: 24),
      _quiet(_whereItGoes),
    ],
  );

  Widget _claudeConnection(Provider provider) {
    if (ClaudeSetup.instance.isOurs) return _claudeHere();
    final (said, step) = switch ((_claude, _claudePlan)) {
      (null, _) => (
        'Claude Code n’est pas sur cet ordinateur. Installe-le, connecte-toi '
            'dedans avec ton abonnement Claude, puis reviens ici.',
        'Comment l’installer',
      ),
      (_, null) => (
        'Claude Code est là, mais tu n’y es pas connecté. Ouvre un terminal, '
            'tape « claude » et connecte-toi, puis reviens ici.',
        null,
      ),
      (_, 'api') => (
        'Claude Code est prêt. Il utilise une clé : tu paies ce que tu '
            'utilises.',
        null,
      ),
      _ => ('Claude Code est prêt, avec ton abonnement Claude.', null),
    };
    final isReady = _claude != null && _claudePlan != null;
    return ListView(
      padding: const .fromLTRB(16, 8, 16, 40),
      children: [
        Text(
          'Le prof utilise le Claude Code de cet ordinateur. Il n’a que le '
          'tableau et ton cours : il ne touche à rien d’autre ici.',
          style: TextTheme.of(context).bodyLarge,
        ),
        const SizedBox(height: 24),
        if (!_isBusy) ...[
          SettingsGroup(
            children: [
              ListTile(
                leading: Icon(
                  isReady ? Icons.check_circle : Icons.info_outline,
                  color: isReady ? ColorScheme.of(context).primary : null,
                ),
                title: Text(said),
              ),
              if (step != null)
                ListTile(
                  leading: const Icon(Icons.open_in_new),
                  title: Text(step),
                  onTap: () => launchUrl(
                    ClaudeCode.setupPage,
                    mode: LaunchMode.externalApplication,
                  ),
                ),
            ],
          ),
        ],
        if (_problem != null) _problemText,
        const SizedBox(height: 16),
        FilledButton(
          onPressed: _isBusy
              ? null
              : isReady
              ? () => setState(() {
                  _models = ClaudeCode.models;
                })
              : () => _pick(provider),
          child: Text(isReady ? 'Continuer' : 'Vérifier encore'),
        ),
        const SizedBox(height: 24),
        _onServer,
        const SizedBox(height: 16),
        _quiet(_whereItGoes),
      ],
    );
  }

  /// The same subscription, but Claude Code runs on their own server.
  Widget get _onServer => SettingsGroup(
    children: [
      ListTile(
        leading: const Icon(Icons.dns_outlined),
        title: const Text('Plutôt sur ton serveur ?'),
        subtitle: const Text(
          'Avec Ardoise-atelier, pour tous tes appareils, téléphone compris',
        ),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => context.push(RoutePaths.atelier()),
      ),
    ],
  );

  /// Where it's the app that installs it.
  Widget _claudeHere() => ListenableBuilder(
    listenable: ClaudeSetup.instance,
    builder: (context, _) => ListView(
      padding: const .fromLTRB(16, 8, 16, 40),
      children: [
        Text(
          'Claude Code s’installe dans Ardoise, avec ton abonnement Claude. Il '
          'n’a que le tableau et ton cours : il ne voit rien d’autre de cet '
          'appareil.',
          style: TextTheme.of(context).bodyLarge,
        ),
        const SizedBox(height: 16),
        const SettingsGroup(
          children: [ClaudePanel(beforeRemoving: _leaveClaude)],
        ),
        if (ClaudeSetup.instance.isReady) ...[
          const SizedBox(height: 16),
          FilledButton(
            onPressed: () => setState(() {
              _models = ClaudeCode.models;
            }),
            child: const Text('Continuer'),
          ),
        ],
        const SizedBox(height: 24),
        _onServer,
        const SizedBox(height: 16),
        _quiet(_whereItGoes),
      ],
    ),
  );

  Widget _connection(Provider provider) => ListView(
    padding: const .fromLTRB(16, 8, 16, 40),
    children: [
      Text(provider.description, style: TextTheme.of(context).bodyLarge),
      const SizedBox(height: 24),
      if (provider.asksUrl) ...[
        TextField(
          controller: _url,
          keyboardType: .url,
          autocorrect: false,
          decoration: const InputDecoration(
            labelText: 'Adresse',
            hintText: 'https://…/v1',
          ),
        ),
        const SizedBox(height: 16),
      ],
      if (provider.access == .key)
        TextField(
          controller: _key,
          obscureText: true,
          autocorrect: false,
          enableSuggestions: false,
          onSubmitted: (_) => _connect(),
          decoration: const InputDecoration(
            labelText: 'Ta clé',
            helperText: 'Elle reste sur cet appareil, dans son coffre.',
          ),
        ),
      if (provider.keyPage case final page?)
        Align(
          alignment: .centerLeft,
          child: TextButton.icon(
            onPressed: () => launchUrl(
              Uri.parse(page),
              mode: LaunchMode.externalApplication,
            ),
            icon: const Icon(Icons.open_in_new),
            label: const Text('Obtenir une clé'),
          ),
        ),
      if (_problem != null) _problemText,
      const SizedBox(height: 16),
      FilledButton(
        onPressed: _isBusy ? null : _connect,
        child: const Text('Continuer'),
      ),
      const SizedBox(height: 24),
      _quiet(
        provider.id == 'ollama'
            ? Platform.isAndroid || Platform.isIOS
                  ? 'Sur un téléphone, mets l’adresse de ton ordinateur à la '
                        'place de « localhost ». Rien ne sort de chez toi.'
                  : 'Rien ne sort de chez toi.'
            : _whereItGoes,
      ),
    ],
  );

  // --------------------------------------------------------------- all chosen

  Widget _summary(TeacherChoice choice) => ListenableBuilder(
    listenable: Listenable.merge([stows.atlasTeacher, Teachers.instance]),
    builder: (context, _) {
      final board = widget.board;
      final teacher = board == null ? null : Teachers.instance?.of(board);
      final needsPlan = ProviderRefusal.pageAbout(teacher?.problem) != null;
      final canCall = board != null && !(teacher?.isWorking ?? false);
      return SettingsList(
        children: [
          if (teacher?.problem != null || canCall)
            Column(
              crossAxisAlignment: .stretch,
              spacing: 16,
              children: [
                if (teacher?.problem case final problem?)
                  Text(
                    problem,
                    style: TextStyle(
                      color: ColorScheme.of(context).error,
                      fontSize: 16,
                    ),
                  ),
                if (needsPlan) _planButtons(teacher?.problem),
                if (canCall)
                  FilledButton.icon(
                    onPressed: _call,
                    icon: const Icon(Icons.school_outlined),
                    label: Text(
                      teacher?.problem == null
                          ? 'Appeler le prof'
                          : 'Réessayer',
                    ),
                  ),
              ],
            ),
          SettingsGroup(
            title: 'En ce moment',
            children: [RunningNow(teacher: teacher)],
          ),
          _who(choice),
          if (choice.provider.access == .claudeCode)
            const SettingsGroup(
              title: 'Claude Code',
              children: [ClaudePanel(beforeRemoving: _leaveClaude)],
            ),
          SettingsGroup(
            title: 'Ses sessions',
            children: [
              WorkSessions(
                most: 3,
                onOpen: (id) => context.push(RoutePaths.work(id)),
                onMore: () => context.push(RoutePaths.work()),
              ),
            ],
          ),
          _manners(choice),
          SettingsGroup(
            children: [
              ListTile(
                leading: const Icon(Icons.logout),
                title: Text(switch (choice.provider.access) {
                  .chatGpt => 'Se déconnecter de ChatGPT',
                  .key => 'Oublier ce prof et sa clé',
                  _ => 'Oublier ce prof',
                }),
                onTap: _forget,
              ),
            ],
          ),
        ],
      );
    },
  );

  Widget _manners(TeacherChoice choice) => SettingsGroup(
    title: 'Comment il travaille',
    children: [
      ValueListenableBuilder(
        valueListenable: stows.atlasTeacherAnswers,
        builder: (context, answers, _) => SwitchListTile(
          secondary: const Icon(Icons.bolt_outlined),
          title: const Text('Répondre dès que j’envoie'),
          subtitle: Text(
            answers
                ? 'Sinon, il attend que tu l’appelles'
                : 'Il attend que tu l’appelles',
          ),
          value: answers,
          onChanged: (value) => stows.atlasTeacherAnswers.value = value,
        ),
      ),
      ListTile(
        leading: const Icon(Icons.favorite_outline),
        title: const Text('Comment j’aime avoir cours'),
        subtitle: const Text('Le prof le lit au début de chaque leçon'),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => context.push(RoutePaths.soul),
      ),
      ListTile(
        leading: const Icon(Icons.history),
        title: const Text('Mémoire de la leçon'),
        subtitle: Text(
          choice.provider.isPlan
              ? 'Après, il garde un résumé. Plus longue, elle use plus vite '
                    'ton abonnement.'
              : 'Après, il garde un résumé. Plus longue, elle coûte plus cher.',
        ),
      ),
      Padding(
        padding: const .fromLTRB(16, 0, 16, 12),
        child: SegmentedButton<int>(
          // the words need the room on a phone
          showSelectedIcon: false,
          segments: [
            for (final MapEntry(:key, :value) in TeacherChoice.lengths.entries)
              ButtonSegment(value: key, label: Text(value)),
          ],
          selected: {choice.longest},
          onSelectionChanged: (chosen) => setState(
            () =>
                TeacherChoice.current = choice.copyWith(longest: chosen.single),
          ),
        ),
      ),
    ],
  );

  static void _leaveClaude() {
    if (TeacherChoice.current?.provider.access == .claudeCode) {
      TeacherChoice.current = null;
    }
  }
}
