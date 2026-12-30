import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:saber/atlas/accueil/accueil.dart';
import 'package:saber/atlas/accueil/course_match.dart';
import 'package:saber/atlas/accueil/day_events.dart';
import 'package:saber/atlas/accueil/day_timeline.dart';
import 'package:saber/atlas/accueil/french_dates.dart';
import 'package:saber/atlas/accueil/todo_block.dart';
import 'package:saber/atlas/files/course_folders.dart';
import 'package:saber/atlas/files/note_paper.dart';
import 'package:saber/atlas/hall/ardoise_hall.dart';
import 'package:saber/atlas/hall/folders.dart';
import 'package:saber/atlas/ui/ardoise_theme.dart';
import 'package:saber/atlas/ui/course_color.dart';
import 'package:saber/atlas/ui/dialogs.dart';
import 'package:saber/atlas/ui/folder_cover.dart';
import 'package:saber/atlas/ui/plain_text.dart';
import 'package:saber/data/file_manager/file_manager.dart';
import 'package:saber/data/routes.dart';
import 'package:saber/pages/editor/editor.dart';

/// Opens [day] in large, over the page. It grows out of [from], the place of
/// the small one on the screen.
Future<void> showDay(
  BuildContext context,
  DateTime day, {
  required Rect? from,
  CalendarEvent? event,
}) => Navigator.of(context, rootNavigator: true).push(
  PageRouteBuilder<void>(
    opaque: false,
    barrierDismissible: true,
    barrierLabel: 'Fermer ma journée',
    barrierColor: const Color(0x8F181B21),
    transitionDuration: MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 240),
    reverseTransitionDuration: const Duration(milliseconds: 160),
    pageBuilder: (context, animation, _) => _DayPage(
      day: day,
      event: event,
      from: from,
      opening: CurvedAnimation(
        parent: animation,
        curve: Curves.easeOutCubic,
        reverseCurve: Curves.easeInCubic,
      ),
    ),
  ),
);

class const _DayPage({
  required final DateTime day,
  required final CalendarEvent? event,
  required final Rect? from,
  required final Animation<double> opening,
}) extends StatefulWidget {
  @override
  State<_DayPage> createState() => _DayPageState();
}

class _DayPageState extends State<_DayPage> {
  static const _header = 82.0, _bottom = 18.0;
  final _scroll = ScrollController();
  late var _day = widget.day;
  late var _selected = widget.event;

  Accueil get _accueil => Accueil.instance;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _show(DateTime day, [CalendarEvent? event]) => setState(() {
    _day = day;
    _selected = event;
  });

  void _move(int days) =>
      _show(DateTime(_day.year, _day.month, _day.day + days));

  Future<void> _add() async {
    final text = await askName(
      context,
      'À faire pour ${dayName(_day).toLowerCase()} ${monthName(_day)}',
      'Ajouter',
    );
    if (text != null) TodoActions.add(text, due: _day);
  }

  @override
  Widget build(BuildContext context) => Theme(
    data: ArdoiseTheme.slateTheme(Theme.of(context).platform),
    child: ListenableBuilder(
      listenable: Listenable.merge([_accueil, widget.opening]),
      builder: (context, _) {
        final screen = MediaQuery.sizeOf(context);
        final now = _accueil.clock();
        final events = DayEvents.of(_accueil.events, _day);
        if (screen.width < 700 || screen.height < 480) {
          return _narrow(events, now);
        }
        // from a reminder it comes from nowhere: it's in the middle
        final asked =
            widget.from ??
            Rect.fromLTWH(
              math.max(26, (screen.width - 868) / 2),
              24,
              DayColumn.width,
              screen.height - 48,
            );
        // the tablet may have been turned since
        final from = Rect.fromLTRB(
          asked.left,
          asked.top,
          asked.right,
          math.min(asked.bottom, screen.height - 24),
        );
        final target = Rect.fromLTWH(
          from.left,
          from.top,
          math.min(868, screen.width - from.left - 26),
          from.height,
        );
        final rect = Rect.lerp(from, target, widget.opening.value)!;
        return Stack(
          children: [
            Positioned.fromRect(
              rect: rect,
              child: Material(
                color: ArdoiseTheme.slate,
                borderRadius: const .all(.circular(16)),
                clipBehavior: .antiAlias,
                child: OverflowBox(
                  alignment: .topLeft,
                  minWidth: target.width,
                  maxWidth: target.width,
                  child: _wide(events, now, rect.width, target.size),
                ),
              ),
            ),
          ],
        );
      },
    ),
  );

  Widget _title() => FittedBox(
    fit: .scaleDown,
    alignment: .centerLeft,
    child: Text('${dayName(_day)} ${monthName(_day)}', style: slateTitle),
  );

  List<Widget> _buttons() => [
    IconButton(
      tooltip: 'Le jour d’avant',
      onPressed: () => _move(-1),
      icon: const Icon(Icons.chevron_left),
    ),
    IconButton(
      tooltip: 'Le jour d’après',
      onPressed: () => _move(1),
      icon: const Icon(Icons.chevron_right),
    ),
    IconButton(
      tooltip: 'Agendas',
      onPressed: () => context.push(RoutePaths.agendas),
      icon: const Icon(Icons.calendar_month_outlined),
    ),
    IconButton(
      tooltip: 'Ajouter à ce jour',
      onPressed: _add,
      icon: const Icon(Icons.add),
    ),
    IconButton(
      tooltip: 'Fermer',
      color: ArdoiseTheme.chalk,
      onPressed: () => Navigator.pop(context),
      icon: const Icon(Icons.close),
    ),
  ];

  /// The day at the left, and at the right the event that was touched, of one
  /// piece with its block. [width] grows while it opens.
  Widget _wide(DayEvents events, DateTime now, double width, Size size) {
    final opening = widget.opening.value;
    final detailsAt = math.min(392.0, size.width * .45);
    final selected =
        events.timed.where((event) => event.id == _selected?.id).firstOrNull ??
        events.currentAt(now);
    final wholeHeight = math.min(events.whole.length, 2) * 28.0;
    final top = _header + wholeHeight;
    final room = size.height - top - _bottom;
    final scale = DayScale(events, room);
    final index = selected == null ? -1 : events.timed.indexOf(selected);
    // level with the first block
    final detailsTop = top + (events.isEmpty ? 0 : scale.topOf(0));
    final isJoined =
        index >= 0 && scale.lanes[index].$1 == scale.lanes[index].$2 - 1;
    // the block becomes one with the details when they are there
    final blockWidth = ui.lerpDouble(
      DayColumn.width - DayTimeline.hours - 14,
      detailsAt - DayTimeline.hours - 24,
      opening,
    )!;
    final details = ((opening - .35) / .65).clamp(0.0, 1.0);

    return Stack(
      children: [
        if (selected != null)
          Positioned.fill(
            child: Opacity(
              opacity: details,
              child: CustomPaint(
                painter: _JoinedPainter(
                  scroll: _scroll,
                  color: selected.color,
                  details: Rect.fromLTRB(
                    detailsAt,
                    detailsTop,
                    size.width - _bottom,
                    size.height - _bottom,
                  ),
                  block: isJoined
                      ? Rect.fromLTWH(
                          DayTimeline.hours +
                              scale.lanes[index].$1 *
                                  (blockWidth / scale.lanes[index].$2),
                          top + scale.topOf(index),
                          0,
                          scale.heightOf(index),
                        )
                      : null,
                ),
              ),
            ),
          ),
        Positioned(
          left: 0,
          top: top,
          width: detailsAt,
          bottom: 0,
          child: events.isEmpty
              ? Padding(
                  padding: const .fromLTRB(22, 24, 22, 0),
                  child: FreeDay(
                    day: _day,
                    now: now,
                    onNext: (next) => _show(dayOf(next.start), next),
                  ),
                )
              : DayScroll(
                  key: ValueKey(_day),
                  scale: scale,
                  now: now,
                  controller: _scroll,
                  child: Align(
                    alignment: .topLeft,
                    heightFactor: 1,
                    child: SizedBox(
                      width: DayTimeline.hours + blockWidth,
                      child: DayTimeline(
                        scale: scale,
                        now: now,
                        blockWidth: blockWidth,
                        selected: selected,
                        isJoined: isJoined && opening > .35,
                        showsEnds: true,
                        onTap: (event) => _show(_day, event),
                      ),
                    ),
                  ),
                ),
        ),
        Positioned(
          left: 22,
          top: 16,
          right: 0,
          child: SizedBox(
            width: size.width - 22,
            child: Row(
              children: [
                Expanded(child: _title()),
                // they stay at the edge while it opens
                Transform.translate(
                  offset: Offset(math.min(0, width - size.width), 0),
                  child: Opacity(
                    opacity: details,
                    child: Row(children: _buttons()),
                  ),
                ),
                const SizedBox(width: 10),
              ],
            ),
          ),
        ),
        for (final (i, event) in events.whole.take(2).indexed)
          Positioned(
            left: 0,
            right: 0,
            top: _header - 12 + 28.0 * i,
            child: WholeDay(event),
          ),
        Positioned(
          left: detailsAt,
          top: detailsTop,
          right: _bottom,
          bottom: _bottom,
          child: IgnorePointer(
            ignoring: details < 1,
            child: Opacity(
              opacity: details,
              child: selected == null
                  ? _dayTodos(now)
                  : EventDetails(
                      key: ValueKey(selected.id),
                      event: selected,
                      now: now,
                    ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _dayTodos(DateTime now) {
    final todos = _accueil.todos
        .where((todo) => todo.due != null && daysUntil(todo.due!, _day) == 0)
        .toList();
    if (todos.isEmpty) return const SizedBox.shrink();
    return ListView(
      padding: const .fromLTRB(20, 16, 20, 16),
      children: [
        for (final todo in todos)
          TodoRow(
            key: ValueKey(todo.id),
            todo: todo,
            now: now,
            onTap: () => todo.source == null
                ? TodoActions.rename(context, todo)
                : TodoActions.open(context, todo),
          ),
      ],
    );
  }

  /// The whole screen of a phone: the day, then the details over it.
  Widget _narrow(DayEvents events, DateTime now) {
    final scale = DayScale(events, 0);
    return FadeTransition(
      opacity: widget.opening,
      child: AnnotatedRegion<SystemUiOverlayStyle>(
        value: ArdoiseTheme.systemBar(.dark),
        child: Scaffold(
          backgroundColor: ArdoiseTheme.slate,
          body: SafeArea(
            child: Column(
              crossAxisAlignment: .stretch,
              children: [
                Padding(
                  padding: const .fromLTRB(22, 12, 6, 0),
                  child: _title(),
                ),
                Padding(
                  padding: const .only(left: 10, right: 6, bottom: 8),
                  child: Row(
                    children: [
                      ..._buttons().take(2),
                      const Spacer(),
                      ..._buttons().skip(2),
                    ],
                  ),
                ),
                for (final event in events.whole) WholeDay(event),
                Expanded(
                  child: LayoutBuilder(
                    builder: (context, room) => events.isEmpty
                        ? ListView(
                            padding: const .fromLTRB(22, 16, 22, 16),
                            children: [
                              FreeDay(
                                day: _day,
                                now: now,
                                onNext: (next) =>
                                    _show(dayOf(next.start), next),
                              ),
                              SizedBox(height: 300, child: _dayTodos(now)),
                            ],
                          )
                        : DayScroll(
                            key: ValueKey(_day),
                            scale: scale,
                            now: now,
                            controller: _scroll,
                            child: DayTimeline(
                              scale: scale,
                              now: now,
                              blockWidth:
                                  room.maxWidth - DayTimeline.hours - 16,
                              showsEnds: true,
                              onTap: (event) => _showDetails(event, now),
                            ),
                          ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _showDetails(CalendarEvent event, DateTime now) =>
      showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        backgroundColor: event.color,
        builder: (context) => Theme(
          data: ArdoiseTheme.slateTheme(Theme.of(context).platform),
          child: SizedBox(
            height: math.min(560, MediaQuery.sizeOf(context).height * .8),
            child: EventDetails(
              event: event,
              now: now,
              onRemoved: () => Navigator.of(context).maybePop(),
            ),
          ),
        ),
      );
}

/// The colour of an event, from its block to its details, of one piece.
class _JoinedPainter extends CustomPainter {
  const new({
    required this.scroll,
    required this.color,
    required this.details,
    required this.block,
  }) : super(repaint: scroll);

  final ScrollController scroll;
  final Color color;
  final Rect details;

  /// The place of the block before the day was scrolled; it goes as far as the
  /// details whatever its width.
  final Rect? block;

  static const _corner = Radius.circular(16);

  @override
  void paint(Canvas canvas, Size size) {
    var shape = Path()..addRRect(RRect.fromRectAndRadius(details, _corner));
    if (block case final block?) {
      // when the day changes, the one that leaves is still there for a moment
      final position = scroll.positions.lastOrNull;
      final offset = position != null && position.hasPixels
          ? position.pixels
          : 0.0;
      final top = math.max(block.top - offset, details.top);
      final bottom = math.min(block.bottom - offset, details.bottom);
      if (bottom - top > 12) shape = _joined(shape, block.left, top, bottom);
    }
    canvas.drawPath(shape, Paint()..color = color);
  }

  Path _joined(Path details, double left, double top, double bottom) {
    final edge = this.details.left;
    var shape = Path.combine(
      .union,
      details,
      Path()..addRRect(
        RRect.fromLTRBAndCorners(
          left,
          top,
          edge + 20,
          bottom,
          topLeft: const .circular(10),
          bottomLeft: const .circular(10),
        ),
      ),
    );
    // soft inside too, where the block meets the details
    const r = 14.0;
    void soften(double y, {required bool isAbove}) {
      final way = isAbove ? -1 : 1;
      shape = Path.combine(
        .union,
        shape,
        Path()
          ..moveTo(edge + 1, y)
          ..lineTo(edge - r, y)
          ..arcToPoint(
            Offset(edge, y + way * r),
            radius: const .circular(r),
            clockwise: !isAbove,
          )
          ..lineTo(edge + 1, y + way * r)
          ..close(),
      );
    }

    // no room to be soft next to a corner of the details
    if (this.details.bottom - bottom > r + 16) soften(bottom, isAbove: false);
    if (top - this.details.top > r + 16) soften(top, isAbove: true);
    // where it's level with the details, their corner would leave a hole
    if (top - this.details.top < 16) {
      shape = Path.combine(
        .union,
        shape,
        Path()..addRect(Rect.fromLTRB(edge - 1, top, edge + 17, top + 17)),
      );
    }
    if (this.details.bottom - bottom < 16) {
      shape = Path.combine(
        .union,
        shape,
        Path()
          ..addRect(Rect.fromLTRB(edge - 1, bottom - 17, edge + 17, bottom)),
      );
    }
    return shape;
  }

  @override
  bool shouldRepaint(_JoinedPainter old) =>
      old.color != color || old.details != details || old.block != block;
}

/// What there is to know about an event, and to do for it.
class const EventDetails({
  super.key,
  required final CalendarEvent event,
  required final DateTime now,

  /// The user took this planned event away.
  final VoidCallback? onRemoved,
}) extends StatefulWidget {
  @override
  State<EventDetails> createState() => _EventDetailsState();
}

class _EventDetailsState extends State<EventDetails> {
  CalendarEvent get event => widget.event;

  String? _problem;

  /// The sheet of a course goes on from one lesson to the next: an old lesson
  /// is found again at its place.
  String _placeOf(String note, bool exists) => !exists
      ? RoutePaths.editNewCanvas(note)
      : event.kind == .course && daysUntil(event.start, widget.now) < 0
      ? RoutePaths.editOn(note, event.start)
      : RoutePaths.editFilePath(note);

  String _noteLabel(bool exists) => switch (event.kind) {
    .course => exists ? 'Ouvrir mes notes' : 'Commencer mes notes',
    .exam => exists ? 'Ouvrir ma synthèse' : 'Écrire ma synthèse',
    _ => exists ? 'Ouvrir la séance' : 'Écrire la séance',
  };

  /// The day stays under the page that opens: it's there again afterwards.
  Future<void> _leaveFor(String location) async {
    await GoRouter.of(context).push(location);
    // the notes may exist now
    if (mounted) setState(() {});
  }

  Future<void> _remove() async {
    try {
      await Accueil.instance.removePlanned(event);
      if (mounted) widget.onRemoved?.call();
    } on ArdoiseException catch (e) {
      // said here: a message at the bottom would be under this sheet
      if (mounted) setState(() => _problem = e.message);
    }
  }

  Future<void> _chooseCourse() async {
    final folder = await pickFolder(
      context,
      '« ${event.title} », c’est quel cours ?',
      current: '',
    );
    if (folder == null || folder == '/') return;
    CourseMatch.choose(event.title, folder);
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final folder = event.folder;
    final last = folder == null ? null : Folders.instance.at(folder)?.newest;
    final todos = [
      for (final todo in Accueil.instance.todos)
        if (!todo.isDone &&
            folder != null &&
            ((todo.source?.path.startsWith('$folder/') ?? false) ||
                todo.source == null &&
                    plainText(todo.text).contains(plainText(event.name))))
          todo,
    ];
    final isStudy = event.kind == .study;
    final note = folder == null || isStudy
        ? null
        : CourseFolders.noteFor(event, folder);
    final hasNote = note != null && CourseFolders.exists(note);
    const dim = TextStyle(
      color: CourseColor.dimOnCover,
      fontSize: 16,
      height: 1.5,
    );

    return Theme(
      // chalk everywhere: the course has its own colour behind
      data: Theme.of(context).copyWith(
        colorScheme: ArdoiseTheme.slateColors.copyWith(
          onSurface: ArdoiseTheme.chalk,
          onSurfaceVariant: CourseColor.dimOnCover,
          outline: CourseColor.dimOnCover,
          error: ArdoiseTheme.chalk,
        ),
      ),
      child: Material(
        type: .transparency,
        child: Padding(
          padding: const .fromLTRB(24, 22, 24, 20),
          child: Column(
            crossAxisAlignment: .stretch,
            children: [
              Row(
                crossAxisAlignment: .start,
                spacing: 10,
                children: [
                  if (event.icon case final icon?)
                    Padding(
                      padding: const .only(top: 4),
                      child: Icon(icon, size: 24, color: ArdoiseTheme.chalk),
                    ),
                  Expanded(
                    child: Text(
                      event.kindName.isEmpty ? event.title : event.kindName,
                      maxLines: 2,
                      overflow: .ellipsis,
                      style: slateTitle,
                    ),
                  ),
                  if (event.place.length < 9)
                    Text(event.place, style: slateTitle),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                '${clockTime(event.start)} à ${clockTime(event.end)}, '
                '${event.when(widget.now)}',
                style: dim,
              ),
              if (event.place.length >= 9) Text(event.place, style: dim),
              if (event.name != event.title || isStudy)
                Text(event.title, style: dim),
              const SizedBox(height: 14),
              Expanded(
                child: LayoutBuilder(
                  builder: (context, room) => ListView(
                    children: [
                      if (event.progress case (final done, final total)?) ...[
                        ClipRRect(
                          borderRadius: const .all(.circular(4)),
                          child: LinearProgressIndicator(
                            value: done / total,
                            minHeight: 8,
                            color: ArdoiseTheme.chalk,
                            backgroundColor: const Color(0x40000000),
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text('$done points maîtrisés sur $total', style: dim),
                        const SizedBox(height: 16),
                      ],
                      if (last != null) ...[
                        SizedBox(
                          height: math.min(236, math.max(150, room.maxHeight)),
                          child: NotePaper(
                            note: last,
                            detail: _lastTime(last),
                            onTap: () =>
                                _leaveFor(RoutePaths.editFilePath(last)),
                          ),
                        ),
                        const SizedBox(height: 12),
                      ],
                      for (final todo in todos.take(5))
                        TodoRow(
                          key: ValueKey(todo.id),
                          todo: todo,
                          now: widget.now,
                          showsSource: false,
                          onTap: () => todo.source == null
                              ? TodoActions.rename(context, todo)
                              : _leaveFor(
                                  RoutePaths.editAt(
                                    todo.source!.path,
                                    todo.source!.strokeId,
                                  ),
                                ),
                        ),
                      if (event.notes.isNotEmpty) Text(event.notes, style: dim),
                      if (_problem case final problem?)
                        Text(problem, style: dim),
                    ],
                  ),
                ),
              ),
              if (note != null)
                Padding(
                  padding: const .only(top: 14),
                  child: Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      FilledButton.icon(
                        onPressed: () => _leaveFor(_placeOf(note, hasNote)),
                        icon: const Icon(Icons.edit_outlined, size: 18),
                        label: Text(_noteLabel(hasNote)),
                      ),
                      TextButton(
                        onPressed: () => _leaveFor(RoutePaths.course(folder!)),
                        child: const Text('Tout le cours'),
                      ),
                    ],
                  ),
                )
              else if (isStudy)
                Padding(
                  padding: const .only(top: 14),
                  child: Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      if (folder != null)
                        FilledButton.icon(
                          onPressed: () => _leaveFor(RoutePaths.course(folder)),
                          icon: const Icon(Icons.folder_outlined, size: 18),
                          label: const Text('Ouvrir le cours'),
                        ),
                      TextButton(
                        onPressed: _remove,
                        child: const Text('Retirer'),
                      ),
                    ],
                  ),
                )
              else if (event.isFromSchool)
                Padding(
                  padding: const .only(top: 14),
                  child: Align(
                    alignment: .centerLeft,
                    child: FilledButton.icon(
                      onPressed: _chooseCourse,
                      icon: const Icon(Icons.folder_outlined, size: 18),
                      label: const Text('Choisir le cours'),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  static String _lastTime(String note) => lastTouched(
    FileManager.lastModified(note + Editor.extension),
    DateTime.now(),
  );
}
