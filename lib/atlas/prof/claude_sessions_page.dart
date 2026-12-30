import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:saber/atlas/hall/ardoise_hall.dart';
import 'package:saber/atlas/prof/ardoise_page.dart';
import 'package:saber/atlas/prof/model_picker.dart';
import 'package:saber/data/routes.dart';

/// The teacher's sessions on the server: which one is open, for how long, how
/// full it is, and what can be done with it.
class ClaudeSessionsPage extends StatefulWidget {
  const new({super.key, this.boardId});

  /// The board this page is over, if it was opened from there.
  final String? boardId;

  static const interval = Duration(seconds: 2);

  /// Reading the guide and the board takes about a minute.
  static const patience = Duration(minutes: 4);

  @override
  State<ClaudeSessionsPage> createState() => _ClaudeSessionsPageState();
}

class _ClaudeSessionsPageState extends State<ClaudeSessionsPage> {
  final _hall = ArdoiseHall.instance;
  bool get _isOnComputer => _hall.isOnComputer;

  ClaudeStatus? _status;
  ArdoiseException? _problem;

  /// What the user asked for and the server hasn't confirmed yet.
  ({String boardId, String text, ClaudeModel? model})? _pending;

  Timer? _timer;
  var _asking = false;
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(
      onHide: () => _timer?.cancel(),
      onShow: _start,
    );
    if (_hall.boards.isEmpty) unawaited(_hall.refresh());
    _hall.addListener(_redraw);
    _start();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _lifecycle.dispose();
    _hall.removeListener(_redraw);
    super.dispose();
  }

  void _redraw() {
    if (mounted) setState(() {});
  }

  void _start() {
    _timer?.cancel();
    _timer = Timer.periodic(ClaudeSessionsPage.interval, (_) => _ask());
    unawaited(_ask());
  }

  Future<void> _ask() async {
    if (_asking) return;
    _asking = true;
    try {
      final status = await _hall.claude();
      if (mounted) {
        setState(() {
          _status = status;
          _problem = null;
        });
      }
    } on ArdoiseException catch (e) {
      if (mounted) setState(() => _problem = e);
    } finally {
      _asking = false;
    }
  }

  Future<void> _do(
    String boardId,
    String text,
    Future<void> Function() action, {
    ClaudeModel? model,
  }) async {
    if (_pending != null) return;
    setState(() => _pending = (boardId: boardId, text: text, model: model));
    String? error;
    try {
      await action();
    } on ArdoiseException catch (e) {
      error = e.message;
    }
    await _ask();
    if (!mounted) return;
    setState(() => _pending = null);
    if (error != null) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(error)));
    }
  }

  String _name(String boardId) {
    for (final board in _hall.boards) {
      if (board.id == boardId) return board.name;
    }
    final presence = _status?.presence;
    return presence?.boardId == boardId ? presence!.boardName : boardId;
  }

  /// Goes on with the conversation about [boardId].
  void _resume(String boardId) =>
      _do(boardId, 'Je démarre la session…', () => _hall.callClaude(boardId));

  /// Begins a conversation, once its model is chosen.
  Future<void> _begin(String boardId, {bool fresh = false}) async {
    final model = await _chooseModel(boardId);
    if (model == null || !mounted) return;
    await _do(
      boardId,
      'Je démarre la session…',
      () => _hall.callClaude(boardId, fresh: fresh, model: model),
      model: model,
    );
  }

  Future<ClaudeModel?> _chooseModel(String boardId) async {
    // the teacher is chosen on that computer
    if (_isOnComputer) return (await _hall.claudeModels()).firstOrNull;
    return pickClaudeModel(
      context,
      title: 'Quel modèle ?',
      subtitle:
          'Pour « ${_name(boardId)} ». La session le garde jusqu’à la fin.',
    );
  }

  void _close(String boardId) =>
      _do(boardId, 'Je ferme la session…', _hall.closeClaude);

  Future<bool> _confirm(String title, String text, String action) async =>
      await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(title),
          content: Text(text),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Annuler'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(action),
            ),
          ],
        ),
      ) ??
      false;

  Future<void> _restart(String boardId) async {
    final sure = await _confirm(
      'Repartir de zéro ?',
      '${_hall.teacher} oublie votre conversation sur « ${_name(boardId)} ». '
          'Ton tableau ne change pas.',
      'Nouvelle session',
    );
    if (sure && mounted) await _begin(boardId, fresh: true);
  }

  Future<void> _delete(String boardId) async {
    final sure = await _confirm(
      'Supprimer cette session ?',
      'La conversation sur « ${_name(boardId)} » est effacée. '
          'Ton tableau ne change pas.',
      'Supprimer',
    );
    if (!sure) return;
    await _do(
      boardId,
      'Je supprime la session…',
      () => _hall.deleteClaude(boardId),
    );
  }

  Future<void> _choose() async {
    final known = {for (final s in _status!.sessions) s.boardId};
    final boards = [
      for (final board in _hall.boards)
        if (!known.contains(board.id)) board,
    ]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    final id = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            ListTile(
              title: Text(
                'Sur quel cours ?',
                style: TextTheme.of(context).titleLarge,
              ),
              subtitle: const Text(
                'Une session par cours. Celle qui est ouverte se fermera.',
              ),
            ),
            if (boards.isEmpty)
              const ListTile(
                title: Text('Tous tes cours ont déjà leur session.'),
              ),
            for (final board in boards)
              ListTile(
                leading: const Icon(Icons.co_present_outlined),
                title: Text(board.name),
                subtitle: board.folder == '/' ? null : Text(board.folder),
                onTap: () => Navigator.pop(context, board.id),
              ),
          ],
        ),
      ),
    );
    if (id != null && mounted) await _begin(id);
  }

  @override
  Widget build(BuildContext context) {
    final status = _status;
    return Scaffold(
      body: CustomScrollView(
        slivers: [
          SliverAppBar(
            pinned: true,
            title: Column(
              crossAxisAlignment: .start,
              children: [
                Text(_isOnComputer ? 'Le prof' : 'Sessions Claude'),
                Text(
                  _isOnComputer
                      ? 'Il enseigne depuis ton PC'
                      : 'Claude Agent sur ton serveur',
                  style: TextTheme.of(context).bodySmall,
                ),
              ],
            ),
          ),
          if (status == null)
            SliverFillRemaining(
              hasScrollBody: false,
              child: switch (_problem) {
                null => const Center(child: CircularProgressIndicator()),
                ArdoiseOffline() => ArdoiseMessage.offline(onPressed: _ask),
                final problem => ArdoiseMessage(
                  icon: Icons.error_outline,
                  title: '${_hall.teacher} est injoignable',
                  text: problem.message,
                  action: 'Réessayer',
                  onPressed: _ask,
                ),
              },
            )
          else
            SliverSafeArea(
              top: false,
              minimum: const .fromLTRB(16, 8, 16, 96),
              sliver: SliverToBoxAdapter(
                child: Align(
                  alignment: .topLeft,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 720),
                    child: Column(
                      crossAxisAlignment: .stretch,
                      spacing: 12,
                      children: _cards(status),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
      floatingActionButton:
          status == null || !status.isInstalled || !status.isSignedIn
          ? null
          : FloatingActionButton.extended(
              onPressed: _pending == null ? _choose : null,
              icon: const Icon(Icons.add),
              label: const Text('Nouvelle session'),
            ),
    );
  }

  List<Widget> _cards(ClaudeStatus status) {
    final presence = status.presence;
    final elsewhere = status.running == null && presence.state != .away;
    final sessions = status.sessions.toList()
      ..sort((a, b) {
        if (a.isRunning != b.isRunning) return a.isRunning ? -1 : 1;
        final never = DateTime(0);
        return (b.lastUsed ?? never).compareTo(a.lastUsed ?? never);
      });
    final pending = _pending;
    final isNew =
        pending != null && !sessions.any((s) => s.boardId == pending.boardId);
    final none = sessions.isEmpty && !isNew;
    return [
      if (_problem case final problem?)
        _Note(icon: Icons.cloud_off_outlined, text: problem.message),
      if (!status.isInstalled)
        const _Note(
          icon: Icons.info_outline,
          text: 'Ce serveur ne sait pas lancer Claude.',
        )
      else if (!status.isSignedIn)
        _Note(
          icon: Icons.key_outlined,
          text: _isOnComputer
              ? 'Choisis d’abord ton prof, dans Ardoise sur ton PC.'
              : 'Ton compte Claude n’est pas relié au serveur.',
        ),
      if (elsewhere)
        _Note(
          icon: Icons.computer_outlined,
          text:
              '${_hall.teacher} écoute déjà « ${presence.boardName} » depuis '
              'une session ouverte ailleurs, sur ton PC. Elle se ferme là-bas.',
        ),
      if (isNew)
        _SessionCard(
          name: _name(pending.boardId),
          session: ClaudeSession(
            boardId: pending.boardId,
            model: pending.model?.name,
          ),
          state: (text: pending.text, color: _Dot.busy),
          isBusy: true,
        ),
      if (none && status.isInstalled && status.isSignedIn)
        _Note(
          icon: Icons.school_outlined,
          text:
              'Aucune session. ${_hall.teacher} ne vient que si tu le '
              'demandes, et garde une session par cours.',
          action: 'Lancer sur « ${presence.boardName} »',
          onPressed: () => _begin(presence.boardId),
        ),
      for (final session in sessions)
        _SessionCard(
          name: _name(session.boardId),
          session: session,
          state: pending?.boardId == session.boardId
              ? (text: pending!.text, color: _Dot.busy)
              : _state(session, presence),
          isBusy:
              pending?.boardId == session.boardId ||
              _isArriving(session, presence),
          isLocked: pending != null,
          onOpen: () => widget.boardId == null
              ? context.push(RoutePaths.board(session.boardId))
              // the board that is under this page goes there by itself
              : context.pop(session.boardId),
          onCall: () => _resume(session.boardId),
          onClose: () => _close(session.boardId),
          onRestart: () => _restart(session.boardId),
          onDelete: () => _delete(session.boardId),
        ),
    ];
  }

  bool _isArriving(ClaudeSession session, ArdoisePresence presence) =>
      session.isRunning &&
      presence.state == .away &&
      DateTime.now().difference(session.since!) < ClaudeSessionsPage.patience;

  ({String text, _Dot color}) _state(
    ClaudeSession session,
    ArdoisePresence presence,
  ) {
    if (!session.isRunning) return (text: 'Fermée', color: .off);
    if (_isArriving(session, presence)) {
      return (
        text: '${_hall.teacher} arrive : il lit son guide et ton tableau',
        color: .busy,
      );
    }
    return switch (presence.state) {
      .away => (text: 'Il n’écoute plus. Ferme-la, puis reprends', color: .bad),
      .ready => (text: 'Prêt, il t’écoute', color: .good),
      .working => (text: presence.label, color: .busy),
    };
  }
}

enum _Dot { off, busy, good, bad }

/// `à l’instant`, `12 min`, `3 h 05`, `2 j`.
String _duration(Duration time) {
  final minutes = time.inMinutes;
  if (minutes < 1) return 'moins d’une minute';
  if (minutes < 60) return '$minutes min';
  if (time.inHours < 24) {
    return '${time.inHours} h ${'${minutes % 60}'.padLeft(2, '0')}';
  }
  return '${time.inDays} j';
}

/// `60 400`, with thin spaces.
String _count(int number) => '$number'.replaceAllMapped(
  RegExp(r'(\d)(?=(\d{3})+$)'),
  (match) => '${match[1]}\u202f',
);

class _SessionCard extends StatelessWidget {
  const new({
    required this.name,
    required this.session,
    required this.state,
    this.isBusy = false,
    this.isLocked = false,
    this.onOpen,
    this.onCall,
    this.onClose,
    this.onRestart,
    this.onDelete,
  });

  final String name;
  final ClaudeSession session;
  final ({String text, _Dot color}) state;

  /// Something is under way here.
  final bool isBusy;

  /// Something is under way, here or on another session.
  final bool isLocked;
  final VoidCallback? onOpen, onCall, onClose, onRestart, onDelete;

  @override
  Widget build(BuildContext context) {
    final colors = ColorScheme.of(context);
    final text = TextTheme.of(context);
    final quiet = text.bodyMedium?.copyWith(color: colors.onSurfaceVariant);
    final dark = colors.brightness == .dark;
    final now = DateTime.now();
    final time = switch (session) {
      ClaudeSession(isRunning: true, :final since?) =>
        'Ouverte depuis ${_duration(now.difference(since))}',
      ClaudeSession(isRunning: false, :final lastUsed?) =>
        'Utilisée il y a ${_duration(now.difference(lastUsed))}',
      _ => null,
    };
    return Card.outlined(
      margin: .zero,
      clipBehavior: .antiAlias,
      child: Column(
        crossAxisAlignment: .stretch,
        children: [
          SizedBox(
            height: 3,
            child: isBusy ? const LinearProgressIndicator(minHeight: 3) : null,
          ),
          Padding(
            padding: const .fromLTRB(20, 13, 12, 16),
            child: Column(
              crossAxisAlignment: .start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        name,
                        style: text.titleLarge,
                        maxLines: 1,
                        overflow: .ellipsis,
                      ),
                    ),
                    if (session.model case final model?)
                      Padding(
                        padding: const .symmetric(horizontal: 8),
                        child: _Model(model),
                      ),
                    if (onDelete != null)
                      IconButton(
                        tooltip: 'Supprimer',
                        onPressed: isLocked ? null : onDelete,
                        icon: const Icon(Icons.delete_outline),
                      ),
                  ],
                ),
                Row(
                  spacing: 10,
                  children: [
                    DecoratedBox(
                      decoration: BoxDecoration(
                        shape: .circle,
                        color: switch (state.color) {
                          .good =>
                            dark
                                ? const Color(0xFF6BCB85)
                                : const Color(0xFF2B8A45),
                          .busy => colors.primary,
                          .bad => colors.error,
                          .off => colors.outline,
                        },
                      ),
                      child: const SizedBox.square(dimension: 10),
                    ),
                    Expanded(child: Text(state.text, style: text.bodyLarge)),
                  ],
                ),
                if (time != null)
                  Padding(
                    padding: const .only(top: 4, left: 20),
                    child: Text(time, style: quiet),
                  ),
                if (session.contextUsed case final used?)
                  Padding(
                    padding: const .only(top: 14, right: 8),
                    child: _Context(
                      used: used,
                      size: session.contextSize,
                      share: session.contextShare,
                    ),
                  ),
                if (onCall != null) ...[
                  const SizedBox(height: 16),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    crossAxisAlignment: .center,
                    children: [
                      if (session.isRunning) ...[
                        FilledButton(
                          onPressed: isLocked ? null : onOpen,
                          child: const Text('Aller au tableau'),
                        ),
                        OutlinedButton(
                          onPressed: isLocked ? null : onClose,
                          child: const Text('Fermer'),
                        ),
                      ] else
                        FilledButton(
                          onPressed: isLocked ? null : onCall,
                          child: const Text('Reprendre'),
                        ),
                      TextButton(
                        onPressed: isLocked ? null : onRestart,
                        child: const Text('Repartir de zéro'),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Which model holds the conversation.
class const _Model(final String name) extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final colors = ColorScheme.of(context);
    return Semantics(
      label: 'Modèle : $name',
      excludeSemantics: true,
      child: DecoratedBox(
        decoration: ShapeDecoration(
          color: colors.surfaceContainerHighest,
          shape: const StadiumBorder(),
        ),
        child: Padding(
          padding: const .symmetric(horizontal: 12, vertical: 5),
          child: Text(
            name,
            style: TextTheme.of(context).labelLarge
                ?.copyWith(color: colors.onSurfaceVariant),
          ),
        ),
      ),
    );
  }
}

/// How full the conversation is.
class const _Context({
  required final int used,
  required final int? size,
  required final double? share,
}) extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final colors = ColorScheme.of(context);
    final style = TextTheme.of(context).bodyMedium
        ?.copyWith(color: colors.onSurfaceVariant);
    return Column(
      crossAxisAlignment: .start,
      spacing: 6,
      children: [
        Text(switch ((size, share)) {
          (final size?, final share?) =>
            'Contexte : ${(share * 100).round()} %  '
                '(${_count(used)} sur ${_count(size)} tokens)',
          _ => 'Contexte : ${_count(used)} tokens',
        }, style: style),
        if (share case final share?)
          ClipRRect(
            borderRadius: .circular(3),
            child: LinearProgressIndicator(
              value: share,
              minHeight: 6,
              color: share > .8 ? colors.error : colors.primary,
              backgroundColor: colors.surfaceContainerHighest,
            ),
          ),
      ],
    );
  }
}

class const _Note({
  required final IconData icon,
  required final String text,
  final String? action,
  final VoidCallback? onPressed,
}) extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final colors = ColorScheme.of(context);
    return Card.filled(
      margin: .zero,
      color: colors.surfaceContainer,
      child: Padding(
        padding: const .all(20),
        child: Row(
          crossAxisAlignment: .start,
          spacing: 16,
          children: [
            Icon(icon, color: colors.onSurfaceVariant),
            Expanded(
              child: Column(
                crossAxisAlignment: .start,
                spacing: 16,
                children: [
                  Text(text, style: TextTheme.of(context).bodyLarge),
                  if (action case final action?)
                    FilledButton(onPressed: onPressed, child: Text(action)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
