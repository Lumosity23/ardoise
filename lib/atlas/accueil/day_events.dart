import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:saber/atlas/accueil/accueil.dart';
import 'package:saber/atlas/accueil/course_match.dart';
import 'package:saber/atlas/accueil/french_dates.dart';
import 'package:saber/atlas/ui/ardoise_theme.dart';
import 'package:saber/atlas/ui/course_color.dart';

/// How an event is shown: its short name, its colour, what it is.
extension EventLook on CalendarEvent {
  bool get isFromSchool => switch (kind) {
    .course || .exercises || .lab || .exam => true,
    _ => false,
  };

  /// The folder of its course, if it's about one.
  String? get folder =>
      isFromSchool || kind == .study ? CourseMatch.folderOf(title) : null;

  /// The name of its course in the app rather than in the timetable. What is
  /// planned to study says more than the course.
  String get name => switch (folder) {
    _ when kind == .study => title,
    null => title,
    final folder => p.basename(folder),
  };

  Color get color => switch (folder) {
    null when isFromSchool => CourseColor.stone.cover,
    null => ArdoiseTheme.slateColors.surfaceContainerHigh,
    final folder => CourseColor.of(folder).cover,
  };

  String get kindName => switch (kind) {
    .course => 'Théorie',
    .exercises => 'Exercices',
    .lab => 'Labo',
    .exam => 'Examen',
    .birthday => 'Anniversaire',
    .study => 'Révision',
    .other => '',
  };

  IconData? get icon => switch (kind) {
    .course => Icons.book_outlined,
    .exercises => Icons.edit_outlined,
    .lab => Icons.science_outlined,
    .exam => Icons.assignment_outlined,
    .birthday => Icons.cake_outlined,
    .study => Icons.school_outlined,
    .other => null,
  };

  /// Where it is, in few letters.
  String get shortPlace =>
      switch (place.split(RegExp(r'\s*,\s*'))
        ..removeWhere((room) => room.isEmpty)) {
        [] => '',
        [final room] => room,
        [final room, ...final others] => '$room +${others.length}',
      };

  /// `encore 54 min`, `dans 1 h 09`, `terminé`
  String when(DateTime now) => !end.isAfter(now)
      ? 'terminé'
      : !start.isAfter(now)
      ? 'encore ${duration(end.difference(now))}'
      : daysUntil(start, now) == 0
      ? 'dans ${duration(start.difference(now))}'
      : inDays(start, now);
}

/// What there is on one day.
class DayEvents {
  factory of(List<CalendarEvent> all, DateTime day) {
    final start = dayOf(day), end = DateTime(day.year, day.month, day.day + 1);
    final timed = <CalendarEvent>[], whole = <CalendarEvent>[];
    for (final event in all) {
      if (!event.start.isBefore(end) || !event.end.isAfter(start)) {
        // a birthday has no length
        if (daysUntil(event.start, day) != 0) continue;
      }
      if (event.allDay || event.kind == .birthday) {
        whole.add(event);
        continue;
      }
      // the same thing in two calendars
      final twin = timed.indexWhere(
        (other) =>
            other.start == event.start &&
            (other.title == event.title || other.end == event.end) &&
            isAboutCourse(other.title, event.title),
      );
      if (twin < 0) {
        timed.add(event);
      } else if (!timed[twin].isFromSchool) {
        timed[twin] = event;
      }
    }
    timed.sort((a, b) => a.start.compareTo(b.start));
    return DayEvents._(dayOf(day), timed, whole);
  }

  const new _(this.day, this.timed, this.whole);
  final DateTime day;

  /// Those with an hour, in order, and those that last all day.
  final List<CalendarEvent> timed, whole;

  bool get isEmpty => timed.isEmpty;

  /// What's going on at [now], or what comes next.
  CalendarEvent? currentAt(DateTime now) =>
      timed.where((event) => event.end.isAfter(now)).firstOrNull ??
      timed.lastOrNull;
}

/// Where the events of a day are, on a line from morning to evening.
class DayScale {
  factory(DayEvents events, double room) {
    double hour(DateTime time) =>
        time.difference(events.day).inMinutes.clamp(0, 24 * 60) / 60;
    final starts = [for (final event in events.timed) hour(event.start)];
    final ends = [for (final event in events.timed) hour(event.end)];
    final first = starts.isEmpty ? 8.0 : starts.reduce(math.min) - .25;
    final last = ends.isEmpty ? 18.0 : ends.reduce(math.max) + .25;
    // few hours: they don't have to fill the room
    final perHour = (room / (last - first)).clamp(_least, _most);
    final height = perHour * (last - first);

    // those that overlap share the width
    final lanes = List.filled(events.timed.length, (0, 1));
    for (var i = 0; i < events.timed.length;) {
      var end = ends[i], next = i;
      final laneEnds = <double>[];
      final inGroup = <int>[];
      while (next < events.timed.length && (next == i || starts[next] < end)) {
        var lane = laneEnds.indexWhere((end) => end <= starts[next]);
        if (lane < 0) {
          lane = laneEnds.length;
          laneEnds.add(0);
        }
        laneEnds[lane] = ends[next];
        inGroup.add(lane);
        end = math.max(end, ends[next]);
        next++;
      }
      for (var j = i; j < next; j++) {
        lanes[j] = (inGroup[j - i], laneEnds.length);
      }
      i = next;
    }
    return DayScale._(events, first, perHour, height, lanes);
  }

  const new _(this.events, this._first, this._perHour, this.height, this.lanes);
  static const _least = 46.0, _most = 84.0;

  final DayEvents events;
  final double _first, _perHour, height;

  /// The place of each event among those at the same time: which one, of how
  /// many.
  final List<(int, int)> lanes;

  double y(DateTime time) =>
      (time.difference(events.day).inMinutes / 60 - _first) * _perHour;

  double topOf(int index) => y(events.timed[index].start);
  double heightOf(int index) =>
      math.max(30, y(events.timed[index].end) - topOf(index) - 6);

  bool shows(DateTime time) {
    final at = y(time);
    return daysUntil(time, events.day) == 0 && at >= 0 && at <= height;
  }
}
