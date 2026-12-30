import 'dart:async';

import 'package:flutter/material.dart';
import 'package:saber/atlas/engine/board_store.dart';
import 'package:saber/atlas/harness/board_teacher.dart';
import 'package:saber/atlas/harness/claude_code.dart';
import 'package:saber/atlas/harness/claude_setup.dart';
import 'package:saber/atlas/harness/model.dart';
import 'package:saber/atlas/harness/teachers.dart';
import 'package:saber/atlas/harness/work_log.dart';

/// What a session is about, for people.
String workName(String session) {
  if (session == WorkLog.notes) return 'Questions dans tes notes';
  try {
    return Teachers.instance?.server.store.courseOf(session).name ?? session;
  } on BoardRefusal {
    return '$session (Ardoise supprimée)';
  }
}

String thousands(int number) =>
    '$number'.replaceAllMapped(RegExp(r'\B(?=(\d{3})+$)'), (_) => '\u202f');

/// What was read and written, short.
String usageText(Usage usage) => usage.input == 0 && usage.output == 0
    ? 'Rien de compté'
    : '${thousands(usage.input)} tokens lus, ${thousands(usage.output)} écrits';

String whenText(DateTime time, {DateTime? now}) {
  final today = now ?? DateTime.now();
  final hour = '${time.hour}:${'${time.minute}'.padLeft(2, '0')}';
  final days = DateTime(
    today.year,
    today.month,
    today.day,
  ).difference(DateTime(time.year, time.month, time.day)).inHours;
  return switch ((days / 24).round()) {
    0 => 'aujourd’hui à $hour',
    1 => 'hier à $hour',
    _ => 'le ${time.day}/${time.month} à $hour',
  };
}

IconData _iconOf(WorkStep step) => switch (step.kind) {
  WorkStep.word => Icons.chat_bubble_outline,
  WorkStep.sending => Icons.send_outlined,
  WorkStep.summary => Icons.compress,
  WorkStep.retry => Icons.wifi_off_outlined,
  'joue' => Icons.edit_outlined,
  'voir' => Icons.visibility_outlined,
  'aide' => Icons.help_outline,
  'retiens' => Icons.bookmark_outline,
  'programme' => Icons.checklist,
  'cours' => Icons.menu_book_outlined,
  _ => Icons.build_outlined,
};

/// The lines of all that runs now, and that nothing does when nothing does.
class const RunningNow({
  super.key,

  /// The teacher of the board it's over, who also has to look at it before
  /// there's anything to ask.
  final BoardTeacher? teacher,
}) extends StatelessWidget {
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([
      teacher,
      WorkLog.instance,
      ClaudeCode.running,
      ClaudeSetup.instance,
    ]),
    builder: (context, _) {
      final turns = WorkLog.instance.running;
      final setup = ClaudeSetup.instance;
      final job = setup.job;
      final isPreparing = turns.isEmpty && (teacher?.isWorking ?? false);
      if (turns.isEmpty && job == null && !isPreparing) {
        final isEnding = ClaudeCode.running.value > 0;
        return ListTile(
          leading: Icon(
            isEnding ? Icons.hourglass_empty : Icons.bedtime_outlined,
          ),
          title: Text(isEnding ? 'Claude Code s’éteint' : 'Rien ne tourne'),
          subtitle: const Text(
            'Le prof ne travaille que quand tu l’appelles ou que tu lui '
            'envoies quelque chose.',
          ),
        );
      }
      return Column(
        children: [
          if (job != null)
            ListTile(
              leading: const _Spinner(),
              title: const Text('Claude Agent'),
              subtitle: Text(
                setup.progress == null
                    ? job.title
                    : '${job.title} : ${(setup.progress! * 100).round()} %',
              ),
              trailing: setup.canStop
                  ? TextButton(
                      onPressed: setup.stop,
                      child: const Text('Annuler'),
                    )
                  : null,
            ),
          if (isPreparing)
            ListTile(
              leading: const _Spinner(),
              title: Text(workName(teacher!.board)),
              subtitle: const Text('Prend ce que tu as écrit'),
              trailing: FilledButton.tonal(
                onPressed: teacher!.stop,
                child: const Text('Arrêter'),
              ),
            ),
          for (final turn in turns) _RunningTurn(turn),
        ],
      );
    },
  );
}

class const _Spinner([final double size = 22]) extends StatelessWidget {
  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: size,
    child: const CircularProgressIndicator(strokeWidth: 2.5),
  );
}

class const _RunningTurn(final WorkTurn turn) extends StatelessWidget {
  static const _shown = 5;

  @override
  Widget build(BuildContext context) {
    final steps = turn.steps;
    final last = steps.length > _shown
        ? steps.sublist(steps.length - _shown)
        : steps;
    return Column(
      crossAxisAlignment: .stretch,
      children: [
        ListTile(
          leading: const _Spinner(),
          title: Text(workName(turn.session)),
          subtitle: Text('${turn.who}, ${turn.where}'),
          trailing: FilledButton.tonal(
            onPressed: turn.stop,
            child: const Text('Arrêter'),
          ),
        ),
        if (steps.length > last.length)
          Padding(
            padding: const .only(left: 16, bottom: 4),
            child: Text(
              '${steps.length - last.length} choses avant',
              style: TextTheme.of(context).bodySmall,
            ),
          ),
        for (final step in last) WorkStepTile(step),
        // between two tools it's the model that works
        if (last.isEmpty || last.last.isOver)
          const ListTile(
            dense: true,
            leading: Icon(Icons.more_horiz, size: 20),
            title: Text('Réfléchit…'),
          ),
      ],
    );
  }
}

/// One thing the teacher did. What was sent and received is under it, word for
/// word.
class const WorkStepTile(final WorkStep step, {super.key})
    extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final icon = step.isOver
        ? Icon(_iconOf(step), size: 20)
        : const Padding(padding: .all(2), child: _Spinner(16));
    final title = Text(step.title, maxLines: 3, overflow: .ellipsis);
    if (step.sent.isEmpty && step.received.isEmpty) {
      return ListTile(dense: true, leading: icon, title: title);
    }
    return Theme(
      data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
      child: ExpansionTile(
        key: ValueKey(step),
        dense: true,
        leading: icon,
        title: title,
        childrenPadding: const .fromLTRB(16, 0, 16, 12),
        expandedCrossAxisAlignment: .stretch,
        children: [
          if (step.sent.isNotEmpty) WordForWord('Parti', step.sent),
          if (step.received.isNotEmpty)
            WordForWord(
              step.kind == WorkStep.word ? 'Dit' : 'Reçu',
              step.received,
            ),
          if (step.images > 0)
            Text(
              step.images == 1 ? 'Avec 1 image' : 'Avec ${step.images} images',
              style: TextTheme.of(context).bodySmall,
            ),
        ],
      ),
    );
  }
}

class const WordForWord(final String title, final String text, {super.key})
    extends StatelessWidget {
  @override
  Widget build(BuildContext context) => Padding(
    padding: const .only(bottom: 8),
    child: Column(
      crossAxisAlignment: .stretch,
      children: [
        Text(title, style: TextTheme.of(context).labelMedium),
        const SizedBox(height: 4),
        DecoratedBox(
          decoration: BoxDecoration(
            color: ColorScheme.of(context).surfaceContainerHighest,
            borderRadius: .circular(8),
          ),
          child: Padding(
            padding: const .all(10),
            child: SelectableText(text, style: TextTheme.of(context).bodySmall),
          ),
        ),
      ],
    ),
  );
}

/// The sessions there were, those used last first.
class const WorkSessions({
  super.key,
  required final void Function(String session) onOpen,

  /// All of them without it.
  final int? most,
  final VoidCallback? onMore,
}) extends StatefulWidget {
  @override
  State<WorkSessions> createState() => _WorkSessionsState();
}

class _WorkSessionsState extends State<WorkSessions> {
  List<WorkSession>? _all;
  var _running = 0;

  @override
  void initState() {
    super.initState();
    WorkLog.instance.addListener(_onNews);
    unawaited(_read());
  }

  @override
  void dispose() {
    WorkLog.instance.removeListener(_onNews);
    super.dispose();
  }

  void _onNews() {
    // the files only change when a turn begins or ends, or one is deleted
    final running = WorkLog.instance.running.length;
    if (running == _running && running > 0) return;
    _running = running;
    unawaited(_read());
  }

  var _isUnreadable = false;
  Future<void> _read() async {
    List<WorkSession>? all;
    try {
      all = await WorkLog.instance.sessions();
    } on Exception catch (e) {
      debugPrint('Sessions not read: $e');
    }
    if (!mounted) return;
    setState(() {
      _all = all ?? _all;
      _isUnreadable = all == null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final all = _all;
    if (_isUnreadable) {
      return const ListTile(
        leading: Icon(Icons.error_outline),
        title: Text('Je n’arrive pas à lire les sessions'),
      );
    }
    if (all == null) return const SizedBox(height: 72);
    if (all.isEmpty) {
      return const ListTile(
        leading: Icon(Icons.history),
        title: Text('Aucune pour l’instant'),
        subtitle: Text('Chaque Ardoise a la sienne'),
      );
    }
    final shown = all.take(widget.most ?? all.length);
    return Column(
      children: [
        for (final session in shown)
          ListTile(
            leading: Icon(
              session.id == WorkLog.notes
                  ? Icons.question_mark
                  : Icons.co_present_outlined,
            ),
            title: Text(workName(session.id)),
            subtitle: Text(
              '${_capital(whenText(session.turns.first.start))}\n'
              '${session.turns.first.end == null && _isRunning(session) ? 'En cours' : usageText(session.usage)}',
            ),
            isThreeLine: true,
            trailing: const Icon(Icons.chevron_right),
            onTap: () => widget.onOpen(session.id),
          ),
        if (shown.length < all.length)
          ListTile(
            leading: const Icon(Icons.more_horiz),
            title: Text('Voir les ${all.length} sessions'),
            trailing: const Icon(Icons.chevron_right),
            onTap: widget.onMore,
          ),
      ],
    );
  }

  static bool _isRunning(WorkSession session) =>
      WorkLog.instance.running.any((turn) => turn.session == session.id);

  static String _capital(String text) =>
      text[0].toUpperCase() + text.substring(1);
}
