import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:saber/atlas/accueil/accueil.dart';
import 'package:saber/atlas/accueil/day_events.dart';
import 'package:saber/atlas/accueil/french_dates.dart';
import 'package:saber/atlas/ui/ardoise_theme.dart';
import 'package:saber/atlas/ui/course_color.dart';
import 'package:saber/atlas/ui/whole_words.dart';
import 'package:saber/data/routes.dart';

/// The events of a day from top to bottom, each as long as it lasts.
class const DayTimeline({
  super.key,
  required final DayScale scale,
  required final DateTime now,
  required final void Function(CalendarEvent event) onTap,
  required final double blockWidth,

  /// The one whose details are beside, and whether they are.
  final CalendarEvent? selected,
  final bool isJoined = false,

  /// Whether each one says when it ends.
  final bool showsEnds = false,
}) extends StatelessWidget {
  /// Where the blocks start: the hours are before.
  static const hours = 68.0;

  @override
  Widget build(BuildContext context) {
    final events = scale.events.timed;
    final hasNow = scale.shows(now);
    final nowAt = scale.y(now);
    final labels = <Widget>[];
    var last = double.negativeInfinity;
    for (final (index, event) in events.indexed) {
      final top = scale.topOf(index);
      if (top - last < 18) continue;
      if (hasNow && (top + 7 - (nowAt - 10)).abs() < 18) continue;
      last = top;
      labels.add(
        Positioned(
          left: 0,
          top: top + 7,
          width: 56,
          child: _Hour(clockTime(event.start), ArdoiseTheme.dimChalk),
        ),
      );
    }
    return SizedBox(
      height: scale.height,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          ...labels,
          for (final (index, event) in events.indexed)
            _positioned(index, event),
          if (hasNow) ...[
            Positioned(
              left: 0,
              top: nowAt - 10,
              width: 56,
              child: _Hour(
                clockTime(now),
                ArdoiseTheme.slateColors.tertiary,
                isStrong: true,
              ),
            ),
            Positioned(
              left: hours - 7,
              top: nowAt - 5,
              child: IgnorePointer(
                child: Container(
                  width: 10,
                  height: 10,
                  decoration: BoxDecoration(
                    shape: .circle,
                    color: ArdoiseTheme.slateColors.tertiary,
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _positioned(int index, CalendarEvent event) {
    final (lane, lanes) = scale.lanes[index];
    final width = (blockWidth - 4 * (lanes - 1)) / lanes;
    return Positioned(
      left: hours + lane * (width + 4),
      top: scale.topOf(index),
      width: width,
      height: scale.heightOf(index),
      child: _Block(
        event: event,
        now: now,
        isSelected: event.id == selected?.id,
        isJoined: isJoined && event.id == selected?.id,
        showsEnd: showsEnds && lanes == 1,
        onTap: () => onTap(event),
      ),
    );
  }
}

class const _Hour(
  final String text,
  final Color color, {
  final bool isStrong = false,
}) extends StatelessWidget {
  @override
  Widget build(BuildContext context) => Text(
    text,
    textAlign: .right,
    style: TextStyle(
      fontSize: 14,
      height: 20 / 14,
      color: color,
      fontWeight: isStrong ? .w600 : null,
    ),
  );
}

class const _Block({
  required final CalendarEvent event,
  required final DateTime now,
  required final bool isSelected,
  required final bool isJoined,
  required final bool showsEnd,
  required final VoidCallback onTap,
}) extends StatelessWidget {
  static const _corners = BorderRadius.all(.circular(10));

  @override
  Widget build(BuildContext context) {
    final isPast = !event.end.isAfter(now);
    final isNow = !isPast && !event.start.isAfter(now);
    final room = event.shortPlace;
    const name = TextStyle(
      color: ArdoiseTheme.chalk,
      fontSize: 16,
      height: 20 / 16,
      fontWeight: .w600,
    );
    const small = TextStyle(
      color: CourseColor.dimOnCover,
      fontSize: 14,
      height: 20 / 14,
    );
    return Semantics(
      button: true,
      selected: isSelected,
      label:
          '${event.name}, ${event.kindName}, ${clockTime(event.start)} à '
          '${clockTime(event.end)}, ${event.place}',
      excludeSemantics: true,
      child: Opacity(
        opacity: isPast && !isSelected ? .55 : 1,
        child: Material(
          // joined, it's drawn with the details
          color: isJoined ? Colors.transparent : event.color,
          shape: RoundedRectangleBorder(
            borderRadius: _corners,
            side: isNow && !isJoined || isSelected && !isJoined
                ? const BorderSide(
                    color: ArdoiseTheme.chalk,
                    width: 2,
                    strokeAlign: BorderSide.strokeAlignOutside,
                  )
                : BorderSide.none,
          ),
          clipBehavior: .antiAlias,
          child: InkWell(
            onTap: onTap,
            child: LayoutBuilder(
              builder: (context, box) {
                final isShort = box.maxHeight < 62;
                final title = WholeWords(
                  event.name,
                  maxLines: box.maxHeight > 92 ? 2 : 1,
                  style: isJoined
                      ? name.copyWith(fontSize: isShort ? 17 : 22, height: 1.25)
                      : name,
                );
                if (isShort) {
                  return Padding(
                    padding: const .symmetric(horizontal: 12),
                    child: Row(
                      spacing: 8,
                      children: [
                        Expanded(child: title),
                        if (box.maxWidth > 130 && room.isNotEmpty && !isJoined)
                          Text(room, style: name.copyWith(fontSize: 14)),
                      ],
                    ),
                  );
                }
                return Padding(
                  padding: .symmetric(
                    // two lessons at once are narrow on the home
                    horizontal: isJoined
                        ? 20
                        : box.maxWidth < 110
                        ? 8
                        : 12,
                    vertical: isJoined ? 14 : 9,
                  ),
                  child: Column(
                    crossAxisAlignment: .stretch,
                    mainAxisAlignment: .spaceBetween,
                    children: [
                      Row(
                        crossAxisAlignment: .start,
                        spacing: 10,
                        children: [
                          Expanded(child: title),
                          if (showsEnd && !isJoined && box.maxWidth > 220)
                            Text(
                              'jusqu’à ${clockTime(event.end)}',
                              style: small,
                            ),
                        ],
                      ),
                      if (!isJoined &&
                          (event.kindName.isNotEmpty || room.isNotEmpty))
                        Row(
                          spacing: 6,
                          children: [
                            if (event.icon case final icon?)
                              Icon(icon, size: 16, color: ArdoiseTheme.chalk),
                            Expanded(
                              child: Text(
                                event.kindName,
                                maxLines: 1,
                                overflow: .ellipsis,
                                style: small.copyWith(
                                  color: ArdoiseTheme.chalk,
                                ),
                              ),
                            ),
                            if (box.maxWidth > 100)
                              Text(room, maxLines: 1, style: name),
                          ],
                        ),
                    ],
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

/// The first widget of the home: the day, from top to bottom. A touch opens it.
class const DayColumn({
  super.key,
  required final DateTime now,

  /// Opens the day, on one of its events or not.
  required final void Function([CalendarEvent? event]) onOpen,
}) extends StatelessWidget {
  static const width = 236.0;

  /// The height of the date.
  static const header = 82.0;

  @override
  Widget build(BuildContext context) {
    final events = DayEvents.of(Accueil.instance.events, now);
    return Material(
      color: ArdoiseTheme.slate,
      borderRadius: const .all(.circular(16)),
      clipBehavior: .antiAlias,
      child: InkWell(
        onTap: onOpen,
        child: Column(
          crossAxisAlignment: .stretch,
          children: [
            SizedBox(
              // its two lines, whatever the size of the letters
              height: MediaQuery.textScalerOf(context).scale(52) + header - 52,
              child: Padding(
                padding: const .fromLTRB(22, 16, 12, 0),
                child: Row(
                  crossAxisAlignment: .start,
                  children: [
                    Expanded(child: DayTitle(now)),
                    IconButton(
                      tooltip: 'Ouvrir ma journée',
                      onPressed: onOpen,
                      iconSize: 20,
                      color: ArdoiseTheme.dimChalk,
                      icon: const Icon(Icons.open_in_full),
                    ),
                  ],
                ),
              ),
            ),
            for (final event in events.whole.take(3)) WholeDay(event),
            Expanded(
              child: events.isEmpty
                  ? Align(
                      alignment: const Alignment(-1, -.4),
                      child: Padding(
                        padding: const .symmetric(horizontal: 22),
                        child: FreeDay(day: now, now: now),
                      ),
                    )
                  : LayoutBuilder(
                      builder: (context, room) {
                        final scale = DayScale(events, room.maxHeight - 18);
                        return DayScroll(
                          scale: scale,
                          now: now,
                          child: DayTimeline(
                            scale: scale,
                            now: now,
                            blockWidth: width - DayTimeline.hours - 14,
                            onTap: onOpen,
                          ),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The same in a list, where the page itself scrolls: what's over isn't shown.
class const DayList({
  super.key,
  required final DateTime now,
  required final void Function([CalendarEvent? event]) onTap,
}) extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final events = DayEvents.of(Accueil.instance.events, now);
    final left = [
      for (final event in events.timed)
        if (event.end.isAfter(now)) event,
    ];
    return Padding(
      padding: const .fromLTRB(0, 12, 0, 16),
      child: Column(
        crossAxisAlignment: .stretch,
        children: [
          Padding(
            padding: const .only(left: 22, right: 8, bottom: 6),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    '${dayName(now)} ${monthName(now)}',
                    maxLines: 1,
                    overflow: .ellipsis,
                    style: slateTitle.copyWith(fontSize: 22),
                  ),
                ),
                IconButton(
                  tooltip: 'Ouvrir ma journée',
                  onPressed: onTap,
                  iconSize: 20,
                  color: ArdoiseTheme.dimChalk,
                  icon: const Icon(Icons.open_in_full),
                ),
              ],
            ),
          ),
          for (final event in events.whole.take(3)) WholeDay(event),
          if (left.isEmpty)
            Padding(
              padding: const .fromLTRB(22, 4, 22, 4),
              child: FreeDay(
                day: now,
                now: now,
                isOver: events.timed.isNotEmpty,
              ),
            ),
          for (final event in left)
            Padding(
              padding: const .fromLTRB(0, 3, 14, 3),
              child: SizedBox(
                height: 52,
                child: Row(
                  crossAxisAlignment: .stretch,
                  children: [
                    Container(
                      width: 56,
                      alignment: .centerRight,
                      child: _Hour(
                        clockTime(event.start),
                        event.start.isAfter(now)
                            ? ArdoiseTheme.dimChalk
                            : ArdoiseTheme.slateColors.tertiary,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: _Block(
                        event: event,
                        now: now,
                        isSelected: false,
                        isJoined: false,
                        showsEnd: false,
                        onTap: () => onTap(event),
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// A day that is longer than the room there is starts at the present.
class const DayScroll({
  super.key,
  required final DayScale scale,
  required final DateTime now,
  required final Widget child,
  final ScrollController? controller,
}) extends StatefulWidget {
  @override
  State<DayScroll> createState() => _DayScrollState();
}

class _DayScrollState extends State<DayScroll> {
  late final _scroll = widget.controller ?? ScrollController();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      final scale = widget.scale;
      if (!scale.shows(widget.now)) return;
      final room = _scroll.position.viewportDimension;
      _scroll.jumpTo(
        (scale.y(widget.now) - room / 3).clamp(
          0,
          _scroll.position.maxScrollExtent,
        ),
      );
    });
  }

  @override
  void dispose() {
    if (widget.controller == null) _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    controller: _scroll,
    padding: const .only(bottom: 18),
    child: widget.child,
  );
}

/// « Mardi 8 », and the month under it.
class const DayTitle(final DateTime day, {super.key}) extends StatelessWidget {
  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: .start,
    children: [
      FittedBox(
        fit: .scaleDown,
        child: Text(dayName(day), maxLines: 1, style: slateTitle),
      ),
      Text(
        monthName(day),
        style: const TextStyle(
          color: ArdoiseTheme.dimChalk,
          fontSize: 16,
          height: 20 / 16,
        ),
      ),
    ],
  );
}

/// How what's most important is written on a slate.
const slateTitle = TextStyle(
  color: ArdoiseTheme.chalk,
  fontSize: 26,
  height: 32 / 26,
  fontWeight: .w600,
);

/// What lasts all day: a birthday, a holiday.
class const WholeDay(final CalendarEvent event, {super.key})
    extends StatelessWidget {
  @override
  Widget build(BuildContext context) => Padding(
    padding: const .fromLTRB(22, 0, 14, 8),
    child: Row(
      spacing: 8,
      children: [
        Icon(
          event.icon ?? Icons.wb_sunny_outlined,
          size: 16,
          color: ArdoiseTheme.dimChalk,
        ),
        Expanded(
          child: Text(
            event.title,
            maxLines: 1,
            overflow: .ellipsis,
            style: const TextStyle(color: ArdoiseTheme.chalk, fontSize: 14),
          ),
        ),
      ],
    ),
  );
}

/// A day with nothing on it: says so, and what comes next.
class const FreeDay({
  super.key,
  required final DateTime day,
  required final DateTime now,
  final void Function(CalendarEvent next)? onNext,

  /// Whether there was something, that is over now.
  final bool isOver = false,
}) extends StatelessWidget {
  static CalendarEvent? nextAfter(DateTime day) {
    final end = DateTime(day.year, day.month, day.day + 1);
    CalendarEvent? next;
    for (final event in Accueil.instance.events) {
      if (event.allDay || event.kind == .birthday) continue;
      if (event.start.isBefore(end)) continue;
      if (next == null || event.start.isBefore(next.start)) next = event;
    }
    return next;
  }

  @override
  Widget build(BuildContext context) {
    final next = nextAfter(day);
    final hasCalendar =
        next != null || isOver || Accueil.instance.calendars.isNotEmpty;
    const dim = TextStyle(
      color: ArdoiseTheme.dimChalk,
      fontSize: 15,
      height: 1.45,
    );
    return Column(
      mainAxisSize: .min,
      crossAxisAlignment: .start,
      spacing: 14,
      children: [
        Text(
          !hasCalendar
              ? 'Pas encore d’agenda'
              : isOver
              ? 'Fini pour aujourd’hui'
              : 'Rien de prévu',
          style: const TextStyle(
            color: ArdoiseTheme.chalk,
            fontSize: 18,
            fontWeight: .w600,
          ),
        ),
        if (!hasCalendar)
          OutlinedButton.icon(
            onPressed: () => context.push(RoutePaths.agendas),
            style: OutlinedButton.styleFrom(
              foregroundColor: ArdoiseTheme.chalk,
              side: const BorderSide(color: ArdoiseTheme.dimChalk),
            ),
            icon: const Icon(Icons.add, size: 18),
            label: const Text('Ajouter mon horaire'),
          ),
        if (next != null)
          InkWell(
            onTap: onNext == null ? null : () => onNext!(next),
            child: Row(
              crossAxisAlignment: .start,
              spacing: 12,
              children: [
                Container(
                  width: 4,
                  height: 44,
                  margin: const .only(top: 3),
                  decoration: BoxDecoration(
                    color: next.folder == null
                        ? ArdoiseTheme.dimChalk
                        : CourseColor.of(next.folder!).onSlate,
                    borderRadius: const .all(.circular(2)),
                  ),
                ),
                Flexible(
                  child: Text.rich(
                    TextSpan(
                      text: [
                        if (next.kind == .exam) 'Examen : ',
                        next.name,
                      ].join(),
                      style: const TextStyle(
                        color: ArdoiseTheme.chalk,
                        fontWeight: .w600,
                      ),
                      children: [
                        TextSpan(
                          text:
                              '\n${shortDay(next.start)} à '
                              '${clockTime(next.start)}'
                              '\n${inDays(next.start, now)}',
                          style: dim,
                        ),
                      ],
                    ),
                    style: dim,
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}
