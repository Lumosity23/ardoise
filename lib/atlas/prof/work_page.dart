import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:saber/atlas/harness/teachers.dart';
import 'package:saber/atlas/harness/work_log.dart';
import 'package:saber/atlas/prof/work_views.dart';
import 'package:saber/components/settings/settings_group.dart';
import 'package:saber/data/routes.dart';

/// All that the teacher did for one board, or without a [session] which ones
/// there are.
class WorkPage extends StatefulWidget {
  const new({super.key, this.session});

  final String? session;

  @override
  State<WorkPage> createState() => _WorkPageState();
}

class _WorkPageState extends State<WorkPage> {
  WorkSession? _session;

  @override
  void initState() {
    super.initState();
    WorkLog.instance.addListener(_read);
    unawaited(_read());
  }

  @override
  void dispose() {
    WorkLog.instance.removeListener(_read);
    super.dispose();
  }

  var _isReading = false, _isOld = false;
  Future<void> _read() async {
    final id = widget.session;
    _isOld = true;
    if (id == null || _isReading) return;
    _isReading = true;
    while (_isOld && mounted) {
      _isOld = false;
      final session = await WorkLog.instance.session(id);
      if (mounted) setState(() => _session = session);
    }
    _isReading = false;
  }

  bool get _isWorking =>
      WorkLog.instance.running.any((turn) => turn.session == widget.session);

  Future<bool> _isSure(String title, String text, String action) async =>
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

  Future<void> _restart() async {
    if (!await _isSure(
      'Recommencer la conversation ?',
      'Le prof oublie ce que vous vous êtes dit ici. Ton Ardoise ne change '
          'pas, et ce qu’il sait de toi non plus.',
      'Recommencer',
    )) {
      return;
    }
    await (await Teachers.ready)?.restart(widget.session!);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Il recommencera avec ce qui est écrit.')),
    );
  }

  Future<void> _forget() async {
    final isNotes = widget.session == WorkLog.notes;
    if (!await _isSure(
      'Supprimer cette session ?',
      isNotes
          ? 'La liste de tes questions s’efface d’ici. Tes notes ne changent '
                'pas.'
          : 'Le prof oublie la conversation, et cette page s’efface. Ton '
                'Ardoise reste.',
      'Supprimer',
    )) {
      return;
    }
    if (!isNotes) await (await Teachers.ready)?.restart(widget.session!);
    await WorkLog.instance.forget(widget.session!);
    if (mounted) context.pop();
  }

  @override
  Widget build(BuildContext context) {
    final id = widget.session, session = _session;
    return Scaffold(
      appBar: AppBar(
        title: Text(id == null ? 'Les sessions du prof' : workName(id)),
        actions: [
          if (id != null)
            PopupMenuButton<void Function()>(
              enabled: !_isWorking && (session?.turns.isNotEmpty ?? false),
              onSelected: (action) => action(),
              itemBuilder: (context) => [
                if (id != WorkLog.notes)
                  PopupMenuItem(
                    value: _restart,
                    child: const Text('Recommencer la conversation'),
                  ),
                PopupMenuItem(
                  value: _forget,
                  child: const Text('Supprimer la session'),
                ),
              ],
            ),
        ],
      ),
      body: Align(
        alignment: .topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: SettingsGroups.maxWidth),
          child: id == null
              ? SettingsList(
                  children: [
                    SettingsGroup(
                      children: [
                        WorkSessions(
                          onOpen: (id) => context.push(RoutePaths.work(id)),
                        ),
                      ],
                    ),
                  ],
                )
              : session == null
              ? const SizedBox()
              : ListView.builder(
                  padding: const .all(16),
                  itemCount: session.turns.length + 1,
                  itemBuilder: (context, index) => index == 0
                      ? Padding(
                          padding: const .only(bottom: 8),
                          child: Text(
                            session.turns.isEmpty
                                ? 'Rien ici.'
                                : '${usageText(session.usage)} en tout, dont '
                                      '${_percent(session)} % relus à prix '
                                      'réduit. Touche une ligne pour voir ce '
                                      'qui est parti et revenu.',
                          ),
                        )
                      : _Turn(session.turns[index - 1]),
                ),
        ),
      ),
    );
  }

  static int _percent(WorkSession session) {
    final usage = session.usage;
    return usage.input == 0 ? 0 : 100 * usage.cached ~/ usage.input;
  }
}

class const _Turn(final WorkTurn turn) extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final end = turn.end;
    final isRunning = WorkLog.instance.running.contains(turn);
    final how = switch (turn) {
      _ when isRunning => 'En cours',
      WorkTurn(isStopped: true) => 'Tu l’as arrêté',
      WorkTurn(end: null) => 'Coupé : l’app s’est fermée',
      _ => '${end!.difference(turn.start).inSeconds} s',
    };
    return Padding(
      padding: const .only(bottom: 10),
      child: SettingsGroup(
        children: [
          Padding(
            padding: const .fromLTRB(16, 4, 16, 8),
            child: Text(
              '${whenText(turn.start)}, $how\n'
              '${turn.who}, ${turn.where}'
              '${isRunning ? '' : '\n${usageText(turn.usage)}'}',
              style: TextTheme.of(context).bodySmall,
            ),
          ),
          WorkStepTile(
            WorkStep(WorkStep.sending, at: turn.start, sent: turn.asked)
              ..images = turn.images
              ..isOver = true,
          ),
          for (final step in turn.steps) WorkStepTile(step),
          if (turn.answer.isNotEmpty)
            WorkStepTile(
              WorkStep(WorkStep.word, at: end!)
                ..received = turn.answer
                ..isOver = true,
            ),
          if (turn.problem case final problem?)
            Padding(
              padding: const .fromLTRB(16, 4, 16, 8),
              child: Text(
                problem,
                style: TextStyle(color: ColorScheme.of(context).error),
              ),
            ),
        ],
      ),
    );
  }
}
