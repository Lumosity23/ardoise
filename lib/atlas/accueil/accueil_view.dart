import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:saber/atlas/accueil/accueil.dart';
import 'package:saber/atlas/accueil/french_dates.dart';
import 'package:saber/atlas/accueil/light_markdown.dart';
import 'package:saber/atlas/hall/ardoise_hall.dart';
import 'package:saber/data/routes.dart';

/// The other blocks of the home page: what the teacher wrote,
/// the time spent.
///
/// A block with nothing to say isn't shown, so the page stays short.
class AccueilView extends StatefulWidget {
  const new({super.key});

  @override
  State<AccueilView> createState() => _AccueilViewState();
}

class _AccueilViewState extends State<AccueilView> {
  final _accueil = Accueil.instance;
  List<ClaudeSession> _sessions = const [];

  /// "In 12 minutes" has to stay true.
  late final Timer _minute;
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    _accueil.addListener(_redraw);
    _minute = Timer.periodic(const Duration(minutes: 1), (_) => _redraw());
    _lifecycle = AppLifecycleListener(onShow: _refresh);
    _refresh();
  }

  @override
  void dispose() {
    _minute.cancel();
    _lifecycle.dispose();
    _accueil.removeListener(_redraw);
    super.dispose();
  }

  void _redraw() {
    if (mounted) setState(() {});
  }

  void _refresh() {
    unawaited(_askSessions());
  }

  Future<void> _askSessions() async {
    try {
      final status = await ArdoiseHall.instance.claude();
      if (mounted) setState(() => _sessions = status.sessions);
    } on ArdoiseException {
      // they aren't shown
    }
  }

  Widget? _content(HomeBlock block) {
    final now = _accueil.clock();
    return switch (block.type) {
      // they have their own places on the page
      .next || .exams || .prepare || .todo => null,
      .birthdays => _birthdays(now),
      .sessions => _claude(now),
      .time => _time(),
      .roadbooks => _roadbooks(),
      .text => block.text.isEmpty ? null : LightMarkdown(block.text),
    };
  }

  Widget? _birthdays(DateTime now) {
    final birthdays = [
      for (final event in _accueil.events)
        if (event.kind == .birthday)
          if (daysUntil(event.start, now) case >= 0 && <= 10) event,
    ];
    if (birthdays.isEmpty) return null;
    return Column(
      crossAxisAlignment: .start,
      spacing: 8,
      children: [
        for (final event in birthdays.take(5))
          _Line(
            title: event.title,
            detail: [inDays(event.start, now), shortDay(event.start)],
            isStrong: daysUntil(event.start, now) == 0,
          ),
      ],
    );
  }

  Widget? _claude(DateTime now) {
    final sessions =
        [
          for (final session in _sessions)
            if (session.isRunning || session.lastUsed != null) session,
        ]..sort((a, b) {
          if (a.isRunning != b.isRunning) return a.isRunning ? -1 : 1;
          return (b.lastUsed ?? now).compareTo(a.lastUsed ?? now);
        });
    if (sessions.isEmpty) return null;
    final names = {
      for (final board in ArdoiseHall.instance.boards) board.id: board.name,
    };
    return Column(
      crossAxisAlignment: .start,
      spacing: 8,
      children: [
        for (final session in sessions.take(3))
          InkWell(
            onTap: () => context.push(RoutePaths.board(session.boardId)),
            child: _Line(
              title: names[session.boardId] ?? session.boardId,
              detail: [
                if (session.isRunning)
                  'ouverte'
                else if (session.lastUsed case final last?)
                  inDays(last, now),
                if (session.contextShare case final share?)
                  '${(share * 100).round()} % du contexte',
              ],
              isStrong: session.isRunning,
            ),
          ),
      ],
    );
  }

  Widget? _time() {
    final times = _accueil.weekTime.entries.where((e) => e.value >= 60).toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    if (times.isEmpty) return null;
    final longest = times.first.value;
    final total = times.fold(0, (sum, entry) => sum + entry.value);
    final text = TextTheme.of(context);
    return Column(
      crossAxisAlignment: .start,
      spacing: 8,
      children: [
        Text(
          '${duration(Duration(seconds: total))} ces 7 derniers jours',
          style: text.bodyMedium,
        ),
        for (final MapEntry(key: name, value: seconds) in times.take(5))
          Column(
            crossAxisAlignment: .start,
            spacing: 4,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      name,
                      maxLines: 1,
                      overflow: .ellipsis,
                      style: text.bodySmall,
                    ),
                  ),
                  Text(
                    duration(Duration(seconds: seconds)),
                    style: text.bodySmall,
                  ),
                ],
              ),
              FractionallySizedBox(
                widthFactor: math.max(.02, seconds / longest),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: ColorScheme.of(context).primary,
                    borderRadius: const .all(.circular(3)),
                  ),
                  child: const SizedBox(height: 6, width: double.infinity),
                ),
              ),
            ],
          ),
      ],
    );
  }

  Widget? _roadbooks() {
    final books = _accueil.roadbooks;
    if (books.isEmpty) return null;
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final book in books)
          ActionChip(
            avatar: const Icon(Icons.map_outlined, size: 18),
            label: Text(book.course),
            onPressed: () => context.push(RoutePaths.roadbook(book.id)),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final cards = [
      for (final block in _accueil.blocks)
        if (!block.isHidden)
          if (_content(block) case final content?)
            _BlockCard(
              key: ValueKey(block.id),
              title: block.name,
              isPinned: block.isPinned,
              isFromClaude: block.isFromClaude,
              child: content,
            ),
    ];
    return Column(
      crossAxisAlignment: .stretch,
      children: [
        LayoutBuilder(
          builder: (context, constraints) {
            final count = (constraints.maxWidth / 340).floor().clamp(1, 4);
            final columns = math.min(count, math.max(1, cards.length));
            return Row(
              crossAxisAlignment: .start,
              spacing: 12,
              children: [
                for (var column = 0; column < columns; column++)
                  Expanded(
                    child: Column(
                      crossAxisAlignment: .stretch,
                      spacing: 12,
                      children: [
                        for (var i = column; i < cards.length; i += columns)
                          cards[i],
                      ],
                    ),
                  ),
              ],
            );
          },
        ),
      ],
    );
  }
}

class const _BlockCard({
  super.key,
  required final String title,
  required final Widget child,
  final bool isPinned = false,
  final bool isFromClaude = false,
}) extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final colors = ColorScheme.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.surfaceContainer,
        border: Border.all(color: colors.outlineVariant),
        borderRadius: const .all(.circular(12)),
      ),
      child: Material(
        type: .transparency,
        child: Padding(
          padding: const .all(16),
          child: Column(
            crossAxisAlignment: .start,
            spacing: 12,
            children: [
              Row(
                spacing: 6,
                children: [
                  Expanded(
                    child: Text(
                      title,
                      style: TextTheme.of(context).titleSmall
                          ?.copyWith(color: colors.onSurfaceVariant),
                    ),
                  ),
                  if (isFromClaude)
                    Icon(
                      Icons.school_outlined,
                      size: 16,
                      color: colors.outline,
                      semanticLabel: 'Écrit par Claude',
                    ),
                  if (isPinned)
                    Icon(
                      Icons.push_pin_outlined,
                      size: 16,
                      color: colors.outline,
                      semanticLabel: 'Épinglé',
                    ),
                ],
              ),
              child,
            ],
          ),
        ),
      ),
    );
  }
}

/// A title, and what there is to know about it under it.
class const _Line({
  required final String title,
  required final List<String> detail,
  final bool isStrong = false,
}) extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final colors = ColorScheme.of(context);
    final text = TextTheme.of(context);
    return Column(
      crossAxisAlignment: .start,
      children: [
        Text(title, style: text.titleMedium),
        Text(
          detail.join(' · '),
          style: text.bodyMedium?.copyWith(
            color: isStrong ? colors.primary : colors.onSurfaceVariant,
          ),
        ),
      ],
    );
  }
}
