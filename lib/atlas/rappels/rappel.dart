import 'package:saber/atlas/accueil/accueil.dart';
import 'package:saber/atlas/accueil/day_events.dart';
import 'package:saber/atlas/accueil/french_dates.dart';

/// What a reminder can be about. The user can turn each one off.
enum RappelKind {
  sessions('seances', 'Les séances du lendemain'),
  prepare('preparer', 'Un labo à préparer'),
  todos('taches', 'Les tâches avec une date, tant qu’elles sont à faire'),
  exams('examens', 'Les examens, 7 jours avant et la veille');

  new(this.id, this.label);
  final String id, label;
}

/// One message on the screen of the phone.
class const Rappel({
  required final DateTime at,
  required final String title,
  required final String body,

  /// The day that opens when it's touched.
  required final DateTime day,
});

/// Decides what is worth a message. It knows nothing of the phone, the
/// network or the disk.
///
/// In doubt, there is no message: an evening with nothing planned is silent.
class const RappelRules({
  required final List<CalendarEvent> events,
  required final List<Todo> todos,
  final Set<RappelKind> kinds = const {...RappelKind.values},

  /// The hour of the evening message.
  final int hour = 19,

  /// How the app calls the course of an event.
  final String Function(String title) nameOf = _same,
}) {
  static String _same(String title) => title;

  /// Whoever opens the app from then on has seen what the message would say.
  DateTime eveningStart(DateTime day) =>
      DateTime(day.year, day.month, day.day, hour - 2);

  /// Whether an evening message on [day] is useless as the app was open at
  /// [seen].
  bool isSeen(DateTime day, DateTime? seen) =>
      seen != null &&
      daysUntil(seen, day) == 0 &&
      !seen.isBefore(eveningStart(day));

  /// The message of the evening of [day], or null when there's nothing to say.
  Rappel? evening(DateTime day) {
    DateTime after(int days) => DateTime(day.year, day.month, day.day + days);
    final tomorrow = after(1);
    final planned = [
      for (final event in _schoolOn(tomorrow))
        if (switch (event.kind) {
          .exam => kinds.contains(RappelKind.exams),
          .lab =>
            kinds.contains(RappelKind.sessions) ||
                kinds.contains(RappelKind.prepare),
          _ => kinds.contains(RappelKind.sessions),
        })
          event,
    ];

    final titles = <String>[], lines = <String>[];
    if (planned.isNotEmpty) {
      final time = clockTime(planned.first.start);
      titles.add(switch (planned) {
        _ when planned.any((event) => event.kind == .exam) => 'Examen demain',
        [_] => 'Demain à $time',
        _ => 'Demain : ${planned.length} séances, dès $time',
      });
      for (final event in planned) {
        lines.add(
          [
            clockTime(event.start),
            _what(event),
            if (event.shortPlace.isNotEmpty) event.shortPlace,
          ].join(' · '),
        );
      }
    }

    if (kinds.contains(RappelKind.prepare)) {
      for (final event in _schoolOn(after(2))) {
        if (event.kind != .lab) continue;
        titles.add('Un labo à préparer');
        lines.add('Après-demain : ${_what(event)}, à préparer');
      }
    }

    if (kinds.contains(RappelKind.exams)) {
      for (final event in _schoolOn(after(7))) {
        if (event.kind != .exam) continue;
        titles.add('Examen dans 7 jours');
        lines.add('Dans 7 jours : ${_what(event)}');
      }
    }

    var opens = tomorrow, mustRing = lines.isNotEmpty;
    if (kinds.contains(RappelKind.todos)) {
      final left = [
        for (final todo in todos)
          if (!todo.isDone && todo.text.trim().isNotEmpty)
            if (todo.due case final due?)
              (text: todo.text.trim(), due: due, days: daysUntil(due, day)),
      ]..sort((a, b) => a.days.compareTo(b.days));
      for (final (title, start, some) in [
        ('Toujours à faire', 'En retard', left.where((it) => it.days < 0)),
        (
          'Encore à faire aujourd’hui',
          'Encore aujourd’hui',
          left.where((it) => it.days == 0),
        ),
        (
          'À faire pour demain',
          'Pour demain',
          left.where((it) => it.days == 1),
        ),
      ]) {
        if (some.isEmpty) continue;
        // the day where it can be ticked
        if (titles.isEmpty) opens = dayOf(some.first.due);
        titles.add(title);
        lines.add('$start : ${_some([for (final it in some) it.text])}');
        mustRing |= some.any((it) => _isTodoDue(it.days));
      }
    }

    if (!mustRing) return null;
    return Rappel(
      at: DateTime(day.year, day.month, day.day, hour),
      title: titles.first,
      body: lines.join('\n'),
      day: opens,
    );
  }

  /// A thing to do comes back each evening until it's ticked. After a week it
  /// only comes once a week by itself, or nobody would read it any more.
  static bool _isTodoDue(int days) => days >= -7 || days % 7 == 0;

  List<CalendarEvent> _schoolOn(DateTime day) => [
    for (final event in DayEvents.of(events, day).timed)
      if (event.isFromSchool && daysUntil(event.start, day) == 0) event,
  ];

  String _what(CalendarEvent event) =>
      '${event.kindName} · ${nameOf(event.title)}';

  static String _some(List<String> all) => switch (all.length) {
    <= 4 => all.join(', '),
    final count => '${all.take(3).join(', ')} et ${count - 3} autres',
  };
}
