import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:saber/atlas/accueil/accueil.dart';
import 'package:saber/atlas/accueil/agendas_page.dart';
import 'package:saber/atlas/accueil/ics.dart';
import 'package:saber/atlas/hall/ardoise_hall.dart';
import 'package:saber/data/flavor_config.dart';
import 'package:saber/data/prefs.dart';

import 'utils/test_mock_channel_handlers.dart';

/// Thursday 28 January 2027, 9:00 in Brussels, as in the server's tests.
final _now = DateTime.utc(2027, 1, 28, 8);

String _calendar(List<List<String>> events) => [
  'BEGIN:VCALENDAR',
  'VERSION:2.0',
  for (final lines in events) ...['BEGIN:VEVENT', ...lines, 'END:VEVENT'],
  'END:VCALENDAR',
  '',
].join('\r\n');

List<CalendarEvent> _read(
  List<List<String>> events, {
  int days = 60,
  String kind = '',
}) => readIcs(
  _calendar(events),
  from: _now,
  to: _now.add(Duration(days: days)),
  kind: kind,
);

String _utc(DateTime time) => time.toUtc().toIso8601String().substring(0, 16);
List<String> _starts(List<CalendarEvent> events) => [
  for (final event in events) _utc(event.start),
];

void main() {
  FlavorConfig.setup();
  setupMockPathProvider();

  group('a calendar', () {
    test('has local, universal, unknown and whole-day times', () {
      final events = _read([
        [
          'UID:1',
          'DTSTART;TZID=Europe/Brussels:20270129T083000',
          'DTEND;TZID=Europe/Brussels:20270129T103000',
          'SUMMARY:Labo électronique\\, salle ',
          ' 12',
          'LOCATION:C03',
        ],
        ['UID:2', 'DTSTART:20270129T083000Z', 'DURATION:PT1H30M', 'SUMMARY:B'],
        [
          'UID:3',
          'DTSTART;TZID=Romance Standard Time:20270130T080000',
          'SUMMARY:Outlook',
        ],
        ['UID:4', 'DTSTART;VALUE=DATE:20270201', 'SUMMARY:Férié'],
      ]);
      expect(_starts(events).take(2), ['2027-01-29T07:30', '2027-01-29T08:30']);
      expect(events[0].title, 'Labo électronique, salle 12');
      expect(events[0].place, 'C03');
      expect(events[0].kind, EventKind.lab);
      expect(events[0].end.difference(events[0].start).inHours, 2);
      expect(events[1].end.difference(events[1].start).inMinutes, 90);
      expect(events[2].start, DateTime(2027, 1, 30, 8), reason: 'as here');
      expect(events[3].allDay, isTrue);
      expect(events[3].start, DateTime(2027, 2));
      expect(events[3].end, DateTime(2027, 2, 2));
    });

    test('a weekly course keeps its hour in summer', () {
      final starts = _starts(
        _read(days: 90, [
          [
            'UID:c',
            'DTSTART;TZID=Europe/Brussels:20270201T083000',
            'DTEND;TZID=Europe/Brussels:20270201T103000',
            'RRULE:FREQ=WEEKLY;BYDAY=MO,WE;UNTIL=20270407T220000Z',
            'EXDATE;TZID=Europe/Brussels:20270203T083000',
            'SUMMARY:Analyse',
          ],
          [
            'UID:c',
            'RECURRENCE-ID;TZID=Europe/Brussels:20270208T083000',
            'DTSTART;TZID=Europe/Brussels:20270209T140000',
            'SUMMARY:Analyse (déplacé)',
          ],
        ]),
      );
      expect(starts.first, '2027-02-01T07:30');
      expect(starts, isNot(contains('2027-02-03T07:30')), reason: 'removed');
      expect(starts, isNot(contains('2027-02-08T07:30')), reason: 'moved');
      expect(starts, contains('2027-02-09T13:00'));
      expect(starts, contains('2027-03-24T07:30'));
      expect(starts, contains('2027-03-29T06:30'), reason: 'summer time');
      expect(starts.last, '2027-04-07T06:30');
    });

    test('has the other repetitions', () {
      List<String> repeated(String start, String rule) => _starts(
        _read([
          ['UID:a', 'DTSTART:$start', 'RRULE:$rule', 'SUMMARY:x'],
        ]),
      );
      expect(repeated('20270201T100000Z', 'FREQ=DAILY;INTERVAL=2;COUNT=3'), [
        '2027-02-01T10:00',
        '2027-02-03T10:00',
        '2027-02-05T10:00',
      ]);
      expect(repeated('20260106T100000Z', 'FREQ=MONTHLY;BYDAY=1TU'), [
        '2027-02-02T10:00',
        '2027-03-02T10:00',
      ]);
      expect(repeated('20260130T100000Z', 'FREQ=MONTHLY;BYMONTHDAY=-1'), [
        '2027-01-31T10:00',
        '2027-02-28T10:00',
      ]);
      expect(
        repeated(
          '20260130T100000Z',
          'FREQ=MONTHLY;BYDAY=MO,TU,WE,TH,FR;BYSETPOS=-1',
        ),
        ['2027-01-29T10:00', '2027-02-26T10:00'],
      );
      expect(repeated('20270121T100000Z', 'FREQ=WEEKLY;INTERVAL=2;COUNT=3'), [
        '2027-02-04T10:00',
        '2027-02-18T10:00',
      ]);
      final [birthday] = _read([
        [
          'UID:z',
          'DTSTART;VALUE=DATE:20040214',
          'RRULE:FREQ=YEARLY',
          'SUMMARY:Anniversaire de Zoé',
        ],
      ]);
      expect(birthday.start, DateTime(2027, 2, 14));
      expect(birthday.kind, EventKind.birthday);
    });

    test('leaves out what is cancelled, and alarms', () {
      const start = 'DTSTART:20270201T100000Z';
      expect(
        _read([
          ['UID:d', start, 'STATUS:CANCELLED', 'SUMMARY:x'],
        ]),
        isEmpty,
      );
      final [event] = _read([
        [
          'UID:e',
          start,
          'SUMMARY:x',
          'BEGIN:VALARM',
          'DESCRIPTION:bruit',
          'END:VALARM',
        ],
      ]);
      expect(event.notes, '');
      expect(
        () => readIcs('<html>', from: _now, to: _now),
        throwsA(isA<NotACalendar>()),
      );
    });

    test('says what things are', () {
      for (final (title, calendar, kind) in [
        ('Examen Analyse', 'cours', EventKind.exam),
        ('Interro électronique', 'perso', EventKind.exam),
        ('Labo de physique', 'cours', EventKind.lab),
        ('Séance d’exercices méca', 'cours', EventKind.exercises),
        ('Analyse 2', 'cours', EventKind.course),
        ('Resto', 'perso', EventKind.other),
        ('Zoé', 'anniversaires', EventKind.birthday),
        ('Collaboration', 'cours', EventKind.course),
        ('Exposé', 'cours', EventKind.course),
      ]) {
        expect(kindOf(title, calendar), kind, reason: title);
      }
      final [lab, exam] = _read([
        [
          'UID:1',
          'DTSTART:20270201T100000Z',
          'SUMMARY:®-PH1L-L2-1BA-A',
          'LOCATION:A12;B07',
          'DESCRIPTION:Act:Laboratoire de physique\\nGroupe:1BA',
        ],
        [
          'UID:2',
          'DTSTART:20270202T100000Z',
          'SUMMARY:CH1T:Chimie 1',
          'DESCRIPTION:CH1T:Chimie 1[ECRIT]\\nEns:XYZ',
        ],
      ]);
      expect(lab.title, 'Laboratoire de physique');
      expect(lab.place, 'A12, B07');
      expect(lab.kind, EventKind.lab);
      expect((exam.title, exam.notes), ('Chimie 1', 'Écrit'));
      expect(exam.kind, EventKind.exam);
    });
  });

  group('without a server', () {
    late Directory directory;
    late DateTime now;
    late List<Uri> asked;
    late http.Response Function(Uri link) answer;
    http.Response calendar(List<List<String>> events) =>
        .bytes(utf8.encode(_calendar(events)), 200);

    Accueil device() => Accueil(
      directoryOverride: directory,
      clock: () => now,
      calendarClient: MockClient((request) async {
        asked.add(request.url);
        return answer(request.url);
      }),
    );

    setUp(() {
      directory = Directory.systemTemp.createTempSync('agendas-');
      now = _now;
      asked = [];
      answer = (_) => calendar([
        ['UID:1', 'DTSTART:20270129T083000Z', 'SUMMARY:Labo élec'],
      ]);
      final hall = ArdoiseHall.instance, url = stows.ardoiseUrl.value;
      stows.ardoiseUrl.value = '';
      ArdoiseHall.instance = ArdoiseHall();
      addTearDown(() {
        ArdoiseHall.instance = hall;
        stows.ardoiseUrl.value = url;
        directory.deleteSync(recursive: true);
      });
    });

    test('a calendar is read here, and kept when it does not answer', () async {
      final accueil = device();
      await accueil.addCalendar(
        'École',
        'webcal://exemple.be/SECRET.ics',
        'cours',
      );
      expect(asked.single, Uri.parse('https://exemple.be/SECRET.ics'));
      expect(accueil.events.single.title, 'Labo élec');
      expect(accueil.events.single.kind, EventKind.lab);
      expect(accueil.calendars.single.host, 'exemple.be');

      // nothing is asked again so soon
      final again = device();
      await again.refresh();
      expect(asked, hasLength(1));
      expect(again.events.single.title, 'Labo élec');

      now = now.add(const Duration(minutes: 40));
      answer = (link) => throw http.ClientException('panne', link);
      await again.refresh();
      expect(asked, hasLength(2));
      expect(again.events.single.title, 'Labo élec');
      expect(again.calendars.single.problem, 'Ce lien ne répond pas.');

      answer = (_) => calendar([
        ['UID:1', 'DTSTART:20270129T093000Z', 'SUMMARY:Labo élec, plus tard'],
      ]);
      await again.refresh(fresh: true);
      expect(again.events.single.title, 'Labo élec, plus tard');
      expect(again.calendars.single.problem, isNull);

      await again.removeCalendar(again.calendars.single.id);
      expect(again.events, isEmpty);
      final last = device();
      await last.load();
      expect(last.calendars, isEmpty);
    });

    test('a bad link is refused, and says why', () async {
      final accueil = device();
      Future<void> refused(String link, String why) => expectLater(
        accueil.addCalendar('x', link, 'cours'),
        throwsA(
          isA<ArdoiseException>().having(
            (e) => e.message,
            'message',
            allOf(contains(why), isNot(contains('SECRET'))),
          ),
        ),
      );
      for (final link in ['rien', '', 'file:///etc/passwd', 'https://x']) {
        await refused(link, 'pas un lien');
      }
      expect(asked, isEmpty);
      answer = (_) => http.Response('<html>', 200);
      await refused('https://exemple.be/SECRET', 'iCal');
      answer = (_) => http.Response('', 403);
      await refused('https://exemple.be/SECRET', 'privé');
      answer = (_) => http.Response('', 302, headers: {'location': '/SECRET'});
      await refused('https://exemple.be/SECRET', 'tourne en rond');
      answer = (link) => throw http.ClientException('non', link);
      await refused('https://exemple.be/SECRET', 'ne répond pas');
      expect(accueil.calendars, isEmpty);
    });

    test('the same thing in two calendars is there once', () async {
      final accueil = device();
      await accueil.addCalendar('A', 'https://exemple.be/a', 'cours');
      await accueil.addCalendar('B', 'https://exemple.be/b', 'perso');
      expect(accueil.calendars, hasLength(2));
      expect(accueil.events, hasLength(1));
      await expectLater(
        accueil.addCalendar('C', 'https://exemple.be/a', 'cours'),
        throwsA(isA<ArdoiseException>()),
      );
    });

    testWidgets('the page adds one', (tester) async {
      final before = Accueil.instance;
      addTearDown(() => Accueil.instance = before);
      Accueil.instance = device();
      await tester.pumpWidget(const MaterialApp(home: AgendasPage()));
      await tester.pump();
      expect(find.textContaining('reste sur cet appareil'), findsOneWidget);
      expect(find.text('Claude prépare ma journée'), findsNothing);
      await tester.tap(find.text('Où trouver ce lien ?'));
      await tester.pumpAndSettle();
      expect(find.text('Google Agenda'), findsOneWidget);
      await tester.tap(find.text('Où trouver ce lien ?'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byType(TextField).first,
        'https://exemple.be/SECRET.ics',
      );
      await tester.enterText(find.byType(TextField).last, 'Mon école');
      await tester.tap(find.text('Ajouter'));
      final done = find.text('Agenda ajouté.');
      for (var i = 0; i < 200 && done.evaluate().isEmpty; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump();
      }
      await tester.pumpAndSettle();
      expect(find.text('Mon école'), findsOneWidget);
      expect(done, findsOneWidget);
      expect(find.textContaining('SECRET'), findsNothing);
    });
  });
}
