import 'package:saber/atlas/accueil/accueil.dart';
import 'package:saber/atlas/ui/plain_text.dart';
import 'package:timezone/data/latest_10y.dart' as tz;
import 'package:timezone/timezone.dart' as tz;

/// Reads iCal calendars (a school's timetable, Google, Outlook): only what's
/// needed to know what is coming. The server's `agenda.js` has the same rules.
///
/// Times are first read as on a clock, written as if it were UTC: something
/// at 8:30 every week stays at 8:30 when summer time starts.
typedef _Time = ({DateTime clock, bool allDay, tz.Location? zone});

class _Event {
  String? uid, rule;
  var title = '', place = '', notes = '';
  _Time? start, end, replaces;
  Duration? duration;
  final except = <_Time>[];
}

/// What isn't a calendar.
class const NotACalendar() implements Exception;

const _day = Duration(days: 1);

/// What happens between two moments, repetitions included, in order. [kind]
/// is what the user says the calendar is for.
List<CalendarEvent> readIcs(
  String ics, {
  required DateTime from,
  required DateTime to,
  String kind = '',
}) {
  if (!ics.contains('BEGIN:VCALENDAR')) throw const NotACalendar();
  if (tz.timeZoneDatabase.locations.isEmpty) tz.initializeTimeZones();

  final events = _events(ics);
  final moved = {
    for (final event in events)
      if (event.replaces case final time?) (event.uid, _moment(time)),
  };
  final found = <CalendarEvent>[];
  for (final event in events) {
    final start = event.start!;
    // a whole day has 23 or 25 hours when the time changes
    final days = start.allDay
        ? event.duration ??
              (event.end == null
                  ? _day
                  : event.end!.clock.difference(start.clock))
        : null;
    final length =
        event.duration ??
        (event.end == null
            ? Duration.zero
            : _moment(event.end!).difference(_moment(start)));
    final except = {for (final time in event.except) _moment(time)};
    final clocks = switch (event.rule) {
      final rule? when event.replaces == null => _repeat(
        rule,
        start,
        _clockAt(to, start.zone),
      ),
      _ => [start.clock],
    };
    for (final clock in clocks) {
      final begins = _moment(start, clock);
      final ends = days == null
          ? begins.add(length)
          : _moment(start, clock.add(days));
      if (!begins.isBefore(to) || !ends.isAfter(from)) continue;
      if (except.contains(begins)) continue;
      if (event.replaces == null && moved.contains((event.uid, begins))) {
        continue;
      }
      final read = _coded(event) ?? _plain(event, kind);
      found.add(
        CalendarEvent(
          id: '${event.uid ?? event.title}@${begins.millisecondsSinceEpoch}',
          title: read.title,
          place: read.place,
          notes: read.notes,
          kind: read.kind,
          start: begins,
          end: ends,
          allDay: start.allDay,
        ),
      );
    }
  }
  return found..sort((a, b) => a.start.compareTo(b.start));
}

// ---------------------------------------------------------------------- lines

final _line = RegExp(
  r'^([A-Z0-9-]+)((?:;(?:"[^"]*"|[^":])*)?):(.*)$',
  dotAll: true,
);

List<_Event> _events(String ics) {
  final events = <_Event>[];
  _Event? event;
  var isCancelled = false;
  var depth = 0; // an alarm has a description too
  final lines = ics
      .replaceAll(RegExp(r'\r?\n[ \t]'), '')
      .split(RegExp(r'\r?\n'));
  for (final line in lines) {
    if (line == 'BEGIN:VEVENT') {
      event = _Event();
      isCancelled = false;
      depth = 0;
    } else if (event == null) {
      continue;
    } else if (line == 'END:VEVENT') {
      if (event.start != null && !isCancelled) events.add(event);
      event = null;
    } else if (line.startsWith('BEGIN:')) {
      depth++;
    } else if (line.startsWith('END:')) {
      depth--;
    } else if (depth == 0) {
      final match = _line.firstMatch(line);
      if (match == null) continue;
      final parameters = match[2]!, value = match[3]!;
      switch (match[1]) {
        case 'DTSTART':
          event.start = _time(value, parameters);
        case 'DTEND':
          event.end = _time(value, parameters);
        case 'DURATION':
          event.duration = _duration(value);
        case 'SUMMARY':
          event.title = _text(value);
        case 'LOCATION':
          event.place = _text(value);
        case 'DESCRIPTION':
          final notes = _text(value);
          event.notes = notes.length > 600 ? notes.substring(0, 600) : notes;
        case 'UID':
          event.uid = value;
        case 'RRULE':
          event.rule = value;
        case 'STATUS':
          isCancelled = value == 'CANCELLED';
        case 'RECURRENCE-ID':
          event.replaces = _time(value, parameters);
        case 'EXDATE':
          for (final date in value.split(',')) {
            if (_time(date, parameters) case final time?) {
              event.except.add(time);
            }
          }
      }
    }
  }
  return events;
}

String _text(String value) => value
    .replaceAllMapped(
      RegExp(r'\\(.)', dotAll: true),
      (match) => switch (match[1]) {
        'n' || 'N' => '\n',
        ',' || ';' || r'\' => match[1]!,
        _ => match[0]!,
      },
    )
    .trim();

// ---------------------------------------------------------------------- times

final _date = RegExp(
  r'^(\d{4})(\d{2})(\d{2})(?:T(\d{2})(\d{2})(\d{2})?(Z)?)?$',
);
final _zoneId = RegExp('TZID="?([^":;]+)');

_Time? _time(String value, String parameters) {
  final match = _date.firstMatch(value.trim());
  if (match == null) return null;
  int part(int index) => int.parse(match[index] ?? '0');
  final allDay = match[4] == null;
  return (
    clock: DateTime.utc(part(1), part(2), part(3), part(4), part(5), part(6)),
    allDay: allDay,
    // Outlook has its own names of zones: the time is then the one of here,
    // which is right for the timetable of a school one goes to
    zone: allDay
        ? null
        : match[7] != null
        ? tz.UTC
        : tz.timeZoneDatabase.locations[_zoneId.firstMatch(parameters)?[1]],
  );
}

/// When the clocks there show the time of [time], or [clock].
DateTime _moment(_Time time, [DateTime? clock]) {
  final DateTime(:year, :month, :day, :hour, :minute, :second) =
      clock ?? time.clock;
  final moment = switch (time.zone) {
    null => DateTime(year, month, day, hour, minute, second),
    final zone => tz.TZDateTime(zone, year, month, day, hour, minute, second),
  };
  return .fromMillisecondsSinceEpoch(moment.millisecondsSinceEpoch);
}

/// What the clocks there show at [moment].
DateTime _clockAt(DateTime moment, tz.Location? zone) {
  final DateTime(:year, :month, :day, :hour, :minute, :second) = zone == null
      ? moment.toLocal()
      : tz.TZDateTime.from(moment, zone);
  return .utc(year, month, day, hour, minute, second);
}

final _durationParts = RegExp(
  r'^\+?P(?:(\d+)W)?(?:(\d+)D)?(?:T(?:(\d+)H)?(?:(\d+)M)?(?:(\d+)S)?)?$',
);

Duration _duration(String value) {
  final match = _durationParts.firstMatch(value);
  int part(int index) => int.parse(match?[index] ?? '0');
  return Duration(
    days: part(1) * 7 + part(2),
    hours: part(3),
    minutes: part(4),
    seconds: part(5),
  );
}

// ---------------------------------------------------------------- repetitions

const _weekdays = ['MO', 'TU', 'WE', 'TH', 'FR', 'SA', 'SU'];

/// Which times on a clock a [rule] falls on, in order, up to [until].
Iterable<DateTime> _repeat(String rule, _Time start, DateTime until) sync* {
  final parts = {
    for (final part in rule.split(';'))
      if (part.split('=') case [final name, final value]) name: value,
  };
  List<int>? numbers(String name) => switch (parts[name]) {
    final value? => [for (final item in value.split(',')) ?int.tryParse(item)],
    null => null,
  };
  final step = switch (int.tryParse(parts['INTERVAL'] ?? '')) {
    final step? when step > 0 => step,
    _ => 1,
  };
  final count = int.tryParse(parts['COUNT'] ?? '');
  final first = start.clock;
  final midnight = DateTime.utc(first.year, first.month, first.day);
  final hour = first.difference(midnight);

  var limit = until;
  if (parts['UNTIL'] case final value?) {
    if (_time(value, '') case final time?) {
      final last = time.allDay
          ? time.clock.add(_day - const Duration(seconds: 1))
          : time.zone == tz.UTC
          ? _clockAt(_moment(time), start.zone)
          : time.clock;
      if (last.isBefore(limit)) limit = last;
    }
  }

  final byDay = [
    for (final item in parts['BYDAY']?.split(',') ?? const <String>[])
      if (RegExp(r'^([+-]?\d+)?([A-Z]{2})$').firstMatch(item) case final match?)
        (
          nth: int.parse(match[1] ?? '0'),
          day: _weekdays.indexOf(match[2]!) + 1,
        ),
  ];
  final byDate = numbers('BYMONTHDAY'), byMonth = numbers('BYMONTH');
  final positions = numbers('BYSETPOS');

  List<DateTime> inMonth(int year, int month) {
    final length = DateTime.utc(year, month + 1, 0).day;
    bool fits(int day) {
      final weekday = DateTime.utc(year, month, day).weekday;
      if (byDate != null) {
        return byDate.any((x) => (x > 0 ? x : length + 1 + x) == day) &&
            (byDay.isEmpty || byDay.any((x) => x.day == weekday));
      }
      if (byDay.isEmpty) return day == first.day;
      return byDay.any(
        (x) =>
            x.day == weekday &&
            switch (x.nth) {
              0 => true,
              > 0 => (day / 7).ceil() == x.nth,
              _ => ((length - day + 1) / 7).ceil() == -x.nth,
            },
      );
    }

    final days = [
      for (var day = 1; day <= length; day++)
        if (fits(day)) DateTime.utc(year, month, day).add(hour),
    ];
    if (positions == null) return days;
    return [
      for (final (index, day) in days.indexed)
        if (positions.contains(index + 1) ||
            positions.contains(index - days.length))
          day,
    ];
  }

  var found = 0;
  for (var turn = 0; turn < 20000; turn++) {
    final List<DateTime> days;
    final DateTime begins; // of this turn: nothing of it is before
    switch (parts['FREQ']) {
      case 'DAILY':
        begins = first.add(_day * (turn * step));
        days = [
          if ((byDay.isEmpty || byDay.any((x) => x.day == begins.weekday)) &&
              (byMonth == null || byMonth.contains(begins.month)))
            begins,
        ];
      case 'WEEKLY':
        begins = midnight.add(_day * (turn * step * 7 + 1 - first.weekday));
        final weekdays = byDay.isEmpty
            ? [first.weekday]
            : ([for (final x in byDay) x.day]..sort());
        days = [
          for (final day in weekdays) begins.add(_day * (day - 1) + hour),
        ];
      case 'MONTHLY':
        begins = DateTime.utc(first.year, first.month + turn * step);
        days = byMonth == null || byMonth.contains(begins.month)
            ? inMonth(begins.year, begins.month)
            : const [];
      case 'YEARLY':
        begins = DateTime.utc(first.year + turn * step);
        days = [
          for (final month in byMonth ?? [first.month])
            ...inMonth(begins.year, month),
        ];
      default:
        yield first;
        return;
    }
    if (begins.isAfter(limit)) return;
    for (final day in days) {
      if (day.isBefore(first)) continue;
      if (day.isAfter(limit) || (count != null && ++found > count)) return;
      yield day;
    }
  }
}

// -------------------------------------------------------------------- meaning

typedef _Read = ({String title, String place, String notes, EventKind kind});

_Read _plain(_Event event, String kind) => (
  title: event.title.isEmpty ? 'Sans titre' : event.title,
  place: event.place,
  notes: event.notes,
  kind: kindOf(event.title, kind),
);

/// What something is, from its title: a reminder of an exam must not depend on
/// an AI.
EventKind kindOf(String title, String calendar) {
  final text = plainText(title);
  bool says(String words) => RegExp('\\b($words)\\b').hasMatch(text);
  if (calendar == 'anniversaires' ||
      RegExp(r'\banniv|\bbirthday|\bbday\b').hasMatch(text)) {
    return .birthday;
  }
  if (says(
    'examens?|exam|interros?|interrogations?|partiels?|tests?|evaluations?|'
    'controle ecrit|defense|jury',
  )) {
    return .exam;
  }
  if (says('labos?|laboratoires?|lab|tp|travaux pratiques|manips?')) {
    return .lab;
  }
  if (says('exercices?|exos?|td|travaux diriges|remediation')) {
    return .exercises;
  }
  return calendar == 'cours' ? .course : .other;
}

final _codedCourse = RegExp(r'^(?:®-)?[A-Z]{2}\d[A-Z]-([TXL])\d*-');
final _codedExam = RegExp(r'^[A-Z]{2}\d[A-Z]:(.+)$');

/// Some schools' timetables speak in codes, as « MA1T-L2-1BA »: the real name
/// is in the description.
_Read? _coded(_Event event) {
  String? inNotes(String name) => RegExp(
    '^$name:(.+)\$',
    multiLine: true,
  ).firstMatch(event.notes)?[1]?.trim();
  final place = event.place.replaceAll(RegExp(r'\s*;\s*'), ', ');
  if (_codedCourse.firstMatch(event.title) case final match?) {
    return (
      title: inNotes('Act') ?? event.title,
      place: place,
      notes: inNotes('Rem') ?? '',
      kind: switch (match[1]) {
        'T' => .course,
        'X' => .exercises,
        _ => .lab,
      },
    );
  }
  if (_codedExam.firstMatch(event.title) case final match?
      when RegExp(r'\[(ECRIT|ORAL)\]').hasMatch(event.notes)) {
    return (
      title: match[1]!.trim(),
      place: place,
      notes: event.notes.contains('[ORAL]') ? 'Oral' : 'Écrit',
      kind: .exam,
    );
  }
  return null;
}
