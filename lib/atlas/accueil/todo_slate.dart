import 'package:flutter/material.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:go_router/go_router.dart';
import 'package:saber/atlas/accueil/accueil.dart';
import 'package:saber/atlas/accueil/arrange_sheet.dart';
import 'package:saber/atlas/accueil/day_events.dart';
import 'package:saber/atlas/accueil/day_timeline.dart';
import 'package:saber/atlas/accueil/exam_line.dart';
import 'package:saber/atlas/accueil/french_dates.dart';
import 'package:saber/atlas/accueil/todo_block.dart';
import 'package:saber/atlas/cards/cards.dart';
import 'package:saber/atlas/files/note_paper.dart';
import 'package:saber/atlas/ui/ardoise_theme.dart';
import 'package:saber/atlas/ui/folder_cover.dart';
import 'package:saber/data/file_manager/file_manager.dart';
import 'package:saber/data/routes.dart';
import 'package:saber/pages/editor/editor.dart';

/// The second widget of the home: what there is to do, the note it's about,
/// and under it the exams ahead.
class const TodoSlate({
  super.key,
  required final DateTime now,

  /// The note last written in, to go on with it.
  required final String? lastNote,
  required final void Function(CalendarEvent exam) onExam,
}) extends StatefulWidget {
  @override
  State<TodoSlate> createState() => _TodoSlateState();
}

class _TodoSlateState extends State<TodoSlate> {
  String? _chosen;

  Accueil get _accueil => Accueil.instance;

  /// Labs and exercise sessions of the next days. Plain rules: a reminder has
  /// to come even when no AI ran.
  List<(CalendarEvent, String)> get _toPrepare {
    final known = {for (final todo in _accueil.todos) todo.text};
    final coming = <(CalendarEvent, String)>[];
    for (final event in _accueil.events) {
      if (event.kind != .lab && event.kind != .exercises) continue;
      final days = daysUntil(event.start, widget.now);
      if (event.start.isBefore(widget.now)) continue;
      if (days > (event.kind == .lab ? 5 : 2)) continue;
      final text = 'Préparer : ${event.title} (${shortDay(event.start)})';
      if (known.contains(text) || coming.any((other) => other.$2 == text)) {
        continue;
      }
      coming.add((event, text));
    }
    return coming;
  }

  List<Widget> _suggestions() => [
    if (_accueil.shows(.prepare))
      for (final (event, text) in _toPrepare.take(2))
        SlateRow(
          icon: event.icon!,
          iconColor: ArdoiseTheme.dimChalk,
          title: 'Préparer : ${event.title}',
          detail: inDays(event.start, widget.now),
          onTap: () => widget.onExam(event),
          action: IconButton(
            tooltip: 'Ajouter à « À faire »',
            onPressed: () => _accueil.addTodo(text, due: event.start),
            icon: const Icon(Icons.add_task, size: 20),
          ),
        ),
    for (final course in Cards.instance.courses.take(20))
      if (Cards.instance.dueIn(course) case final due when due > 0)
        SlateRow(
          icon: Icons.filter_none,
          iconColor: ArdoiseTheme.slateColors.tertiary,
          title: course.name,
          detail: due == 1 ? '1 carte à revoir' : '$due cartes à revoir',
          onTap: () => context.push(RoutePaths.review(course.id)),
        ),
  ].take(4).toList();

  Widget? _paper(Todo? todo) {
    final source = todo?.source;
    if (source != null &&
        FileManager.doesFileExist(source.path + Editor.extension)) {
      return NotePaper(
        note: source.path,
        detail: 'Ouvrir',
        onTap: () => TodoActions.open(context, todo!),
      );
    }
    if (widget.lastNote case final note?
        when FileManager.doesFileExist(note + Editor.extension)) {
      return NotePaper(
        note: note,
        detail: lastTouched(
          FileManager.lastModified(note + Editor.extension),
          DateTime.now(),
        ),
        onTap: () => context.push(RoutePaths.editFilePath(note)),
      );
    }
    return null;
  }

  @override
  Widget build(BuildContext context) => Theme(
    data: ArdoiseTheme.slateTheme(Theme.of(context).platform),
    child: ListenableBuilder(
      listenable: Listenable.merge([_accueil, Cards.instance]),
      builder: (context, _) {
        final todos = TodoBlock.shownAt(widget.now);
        final done = [
          for (final todo in _accueil.todos)
            if (todo.isDone) todo,
        ];
        return Material(
          color: ArdoiseTheme.slate,
          borderRadius: const .all(.circular(16)),
          clipBehavior: .antiAlias,
          child: LayoutBuilder(
            builder: (context, room) {
              final hasPaper = room.maxWidth >= 620;
              final chosen = !hasPaper
                  ? null
                  : todos.where((todo) => todo.id == _chosen).firstOrNull ??
                        todos.where((todo) => todo.source != null).firstOrNull;
              final paper = hasPaper ? _paper(chosen) : null;
              final list = Column(
                crossAxisAlignment: .stretch,
                children: [
                  TodoBlock(
                    most: 4,
                    selected: paper == null ? null : chosen,
                    onSelect: paper == null
                        ? null
                        : (todo) => setState(() => _chosen = todo.id),
                    after: _suggestions(),
                  ),
                ],
              );
              final hasExams =
                  _accueil.shows(.exams) &&
                  ExamLine.examsAt(widget.now).isNotEmpty;
              return Column(
                crossAxisAlignment: .stretch,
                children: [
                  Padding(
                    padding: const .fromLTRB(22, 12, 14, 8),
                    child: Row(
                      children: [
                        const Expanded(
                          child: Text('À faire', style: slateTitle),
                        ),
                        IconButton(
                          tooltip: 'Arranger l’accueil',
                          onPressed: () => showArrangeSheet(context),
                          icon: const Icon(Icons.tune),
                        ),
                        IconButton(
                          tooltip: 'Effacer ce qui est fait',
                          onPressed: done.isEmpty
                              ? null
                              : () => TodoActions.remove(context, done),
                          icon: const FaIcon(FontAwesomeIcons.eraser, size: 19),
                        ),
                      ],
                    ),
                  ),
                  Padding(
                    padding: const .symmetric(horizontal: 10),
                    child: Row(
                      crossAxisAlignment: .start,
                      children: [
                        Expanded(
                          child: ConstrainedBox(
                            constraints: BoxConstraints(
                              minHeight: paper == null ? 0 : 210,
                            ),
                            child: list,
                          ),
                        ),
                        if (paper != null) ...[
                          const SizedBox(width: 18),
                          SizedBox(
                            width: room.maxWidth > 700
                                ? 300
                                : room.maxWidth * .4,
                            height: 200,
                            child: paper,
                          ),
                          const SizedBox(width: 14),
                        ],
                      ],
                    ),
                  ),
                  if (hasExams)
                    Padding(
                      padding: const .fromLTRB(22, 8, 22, 18),
                      child: ExamLine(now: widget.now, onTap: widget.onExam),
                    )
                  else
                    const SizedBox(height: 12),
                ],
              );
            },
          ),
        );
      },
    ),
  );
}
