import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:golden_screenshot/golden_screenshot.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:saber/atlas/accueil/accueil.dart';
import 'package:saber/atlas/accueil/day_events.dart';
import 'package:saber/atlas/accueil/day_page.dart';
import 'package:saber/atlas/accueil/day_timeline.dart';
import 'package:saber/atlas/accueil/exam_line.dart';
import 'package:saber/atlas/accueil/french_dates.dart';
import 'package:saber/atlas/accueil/today_page.dart';
import 'package:saber/atlas/accueil/todo_slate.dart';
import 'package:saber/atlas/hall/ardoise_hall.dart';
import 'package:saber/atlas/cards/cards.dart';
import 'package:saber/atlas/ui/ardoise_theme.dart';
import 'package:saber/atlas/ui/course_color.dart';
import 'package:saber/data/flavor_config.dart';
import 'package:saber/data/prefs.dart';
import 'package:saber/i18n/strings.g.dart';

import 'utils/test_mock_channel_handlers.dart';

/// A server like `accueil.js`: of two versions of an item the latest wins.
class _Server {
  var isOffline = false;
  final todos = <String, Map<String, dynamic>>{};
  final blocks = <String, Map<String, dynamic>>{
    for (final (i, type) in BlockType.values.indexed)
      if (type != .text)
        type.id: {'id': type.id, 'type': type.id, 'rang': i * 10, 'maj': 1},
  };
  final colors = <String, Map<String, dynamic>>{};
  final now = DateTime(2027, 1, 5, 9);

  /// What the teacher put in the day.
  final planned = <String, Map<String, dynamic>>{};

  Map<String, Object?> _event(
    String kind,
    String title,
    DateTime start, [
    int hours = 2,
    Map<String, int>? progress,
  ]) => {
    'id': title,
    'titre': title,
    'lieu': 'A12',
    'debut': start.millisecondsSinceEpoch,
    'fin': start.add(Duration(hours: hours)).millisecondsSinceEpoch,
    'jour': false,
    'genre': kind,
    'progres': ?progress,
  };

  http.Response _json(Object? json) =>
      http.Response.bytes(utf8.encode(jsonEncode(json)), 200);

  late final client = MockClient((request) async {
    if (isOffline) throw http.ClientException('offline');
    final sent = request.method == 'POST' ? jsonDecode(request.body) : null;
    List<Object?> merge(Map<String, Map<String, dynamic>> all) {
      for (final item in (sent['elements'] as List).cast<Map>()) {
        final known = all[item['id']];
        if (known == null || (item['maj'] as num) > (known['maj'] as num)) {
          all[item['id'] as String] = item.cast();
        }
      }
      return all.values.toList();
    }

    return switch (request.url.path) {
      '/hall/donnees' => _json({'dossiers': [], 'ardoises': []}),
      '/accueil/todo' => _json(merge(todos)),
      '/accueil/blocs' => _json(merge(blocks)),
      '/accueil/couleurs' => _json(merge(colors)),
      '/accueil/plan' => _json(merge(planned)),
      '/accueil/donnees' => _json({
        'evenements': [
          _event(
            'labo',
            'Laboratoire d’électronique',
            DateTime(2027, 1, 5, 11),
          ),
          _event('exercices', 'Exercices de physique', DateTime(2027, 1, 6, 8)),
          _event(
            'examen',
            'Chimie organique',
            DateTime(2027, 1, 7, 13, 30),
            2,
            {'faits': 5, 'total': 57},
          ),
          _event('anniversaire', 'Anniversaire de Zoé', DateTime(2027, 1, 6)),
          _event('examen', 'Très loin', DateTime(2027, 6, 7, 13)),
          for (final item in planned.values)
            if (item['efface'] != true)
              {
                ...item,
                'id': 'plan:${item['id']}',
                'genre': 'revision',
                'jour': false,
                'notes': item['note'],
              },
        ],
        'agendas': [],
        'todo': todos.values.toList(),
        'blocs': blocks.values.toList(),
        'couleurs': colors.values.toList(),
        'roadbooks': [
          {
            'id': 'elec',
            'cours': 'Électronique',
            'texte': '# Électronique\n## Où on en est\n- un',
            'maj': 1,
          },
        ],
        'temps': {
          'semaine': {'Électronique': 7300, 'Chimie': 3000},
        },
        'matin': {'actif': false, 'heure': 6},
      }),
      _ => http.Response('', 502),
    };
  });
}

void main() {
  FlavorConfig.setup();
  setupMockPathProvider();
  late _Server server;
  late Directory directory;
  late ArdoiseHall hall;

  Accueil device([String name = 'a']) => Accueil(
    directoryOverride: Directory('${directory.path}/$name')..createSync(),
    clock: () => server.now,
  );

  setUp(() {
    server = _Server();
    directory = Directory.systemTemp.createTempSync('accueil-');
    hall = ArdoiseHall.instance;
    ArdoiseHall.instance = ArdoiseHall(
      client: server.client,
      readCookie: () async => 'k=1',
    );
    // It's asked too: each test has its own, or a failure of one shows up
    // in another.
    Cards.instance = Cards(directory: directory);
  });
  tearDown(() {
    ArdoiseHall.instance = hall;
    directory.deleteSync(recursive: true);
  });

  test('what is added offline is kept, then sent', () async {
    await ArdoiseHall.instance.refresh();
    server.isOffline = true;
    var tablet = device();
    await tablet.refresh();
    tablet.addTodo('Prépa labo', due: DateTime(2027, 1, 6), isStarred: true);
    await tablet.sendChanges();
    expect(server.todos, isEmpty);

    // the app is closed and opened again
    tablet = device();
    await tablet.load();
    expect(tablet.todos.single.text, 'Prépa labo');
    server.isOffline = false;
    await tablet.refresh();
    expect(server.todos.values.single['pour'], '2027-01-06');

    final phone = device('b');
    await phone.refresh();
    expect(phone.todos.single.isStarred, isTrue);
    phone.editTodo(phone.todos.single, isDone: true);
    await phone.sendChanges();
    await tablet.refresh();
    expect(tablet.todos.single.isDone, isTrue);

    tablet.deleteTodo(tablet.todos.single);
    await tablet.sendChanges();
    await phone.refresh();
    expect(phone.todos, isEmpty);
  });

  test('a course has the same colour on every device', () async {
    addTearDown(() => stows.atlasCourseColors.value = []);
    await ArdoiseHall.instance.refresh();
    // chosen when the colours stayed on their device
    stows.atlasCourseColors.value = ['Chimie\trose'];
    final tablet = device();
    await tablet.refresh();
    expect(server.colors.values.single['couleur'], 'rose');

    stows.atlasCourseColors.value = [];
    final phone = device('b');
    await phone.refresh();
    expect(CourseColor.of('/Chimie/Théorie'), CourseColor.rose);
    phone.chooseColor('/Chimie', .lilac);
    phone.renameCourse('/Chimie', '/Chimie organique');
    await phone.sendChanges();

    stows.atlasCourseColors.value = ['Chimie\trose'];
    await tablet.refresh();
    expect(CourseColor.of('/Chimie'), CourseColor.lilac);
    expect(CourseColor.of('/Chimie organique'), CourseColor.lilac);
  });

  test('writing before the file is read loses nothing', () async {
    final first = device()..addTodo('un');
    await first.sendChanges();
    final again = device()..addTodo('deux');
    await again.sendChanges();
    final last = device();
    await last.load();
    expect(last.todos.map((t) => t.text), unorderedEquals(['un', 'deux']));
  });

  test('blocks move between two others', () async {
    final accueil = device();
    await accueil.refresh();
    final before = accueil.blocks.map((b) => b.id).toList();
    accueil.moveBlock(3, 0);
    accueil.moveBlock(1, 4);
    final expected = [...before]..insert(0, before.removeAt(3));
    expected.removeAt(4);
    expected.insert(4, expected.removeAt(1));
    expect(accueil.blocks.map((b) => b.id), expected);
    await accueil.sendChanges();
  });

  test('blocks are there without a server, and stay hidden', () async {
    server.isOffline = true;
    final accueil = device();
    await accueil.load();
    expect(accueil.arrangeable, hasLength(BlockType.values.length - 1));
    expect(accueil.shows(.todo), isTrue);
    accueil.editBlock(
      accueil.blocks.firstWhere((block) => block.type == .todo),
      isHidden: true,
    );
    await accueil.sendChanges();
    final again = device();
    await again.load();
    expect(again.shows(.todo), isFalse);

    // those that only a server fills aren't offered
    final hall = ArdoiseHall.instance, url = stows.ardoiseUrl.value;
    stows.ardoiseUrl.value = '';
    ArdoiseHall.instance = ArdoiseHall();
    addTearDown(() {
      ArdoiseHall.instance = hall;
      stows.ardoiseUrl.value = url;
    });
    expect(again.arrangeable.map((block) => block.type), [
      BlockType.next,
      BlockType.todo,
    ]);
  });

  testWidgets('what the teacher planned can be taken away', (tester) async {
    final start = DateTime(2027, 1, 5, 16);
    server.planned['p1'] = {
      'id': 'p1',
      'titre': 'Chimie : isomères',
      'note': 'Points 6 à 8',
      'debut': start.millisecondsSinceEpoch,
      'fin': start.add(const Duration(minutes: 90)).millisecondsSinceEpoch,
      'maj': 1,
    };
    final before = Accueil.instance;
    addTearDown(() => Accueil.instance = before);
    await tester.runAsync(() async {
      Accueil.instance = device();
      await ArdoiseHall.instance.refresh();
      await Accueil.instance.refresh();
    });
    CalendarEvent? study() => Accueil.instance.events
        .where((event) => event.kind == .study)
        .firstOrNull;
    final event = study()!;
    expect((event.name, event.kindName), ('Chimie : isomères', 'Révision'));
    expect(event.isFromSchool, isFalse, reason: 'no reminder, no note of it');

    var isRemoved = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: EventDetails(
            event: event,
            now: server.now,
            onRemoved: () => isRemoved = true,
          ),
        ),
      ),
    );
    expect(find.text('Révision'), findsOneWidget);
    expect(find.text('Points 6 à 8'), findsOneWidget);
    expect(find.text('Choisir le cours'), findsNothing);

    /// Until [isDone]: the calls to the server really take time here.
    Future<void> tapUntil(bool Function() isDone) async {
      await tester.tap(find.text('Retirer'));
      for (var i = 0; i < 200 && !isDone(); i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump();
      }
    }

    final problem = find.text(const ArdoiseOffline().message);
    server.isOffline = true;
    await tapUntil(() => problem.evaluate().isNotEmpty);
    expect(problem, findsOneWidget);
    expect(isRemoved, isFalse, reason: 'no network');
    expect(study(), isNotNull);

    server.isOffline = false;
    await tapUntil(() => isRemoved);
    expect(isRemoved, isTrue);
    expect(study(), isNull);
    expect(server.planned['p1']!['efface'], isTrue);
    expect(server.planned['p1']!['titre'], 'Chimie : isomères');
  });

  test('days are counted by the calendar', () {
    expect(daysUntil(DateTime(2027, 3, 29), DateTime(2027, 3, 27, 23)), 2);
    expect(inDays(DateTime(2027, 1, 6, 1), DateTime(2027, 1, 5, 23)), 'demain');
    expect(shortDay(DateTime(2027, 1, 7)), 'jeu. 7 janv.');
  });

  testWidgets('shows what matters now', (tester) async {
    tester.view.physicalSize = const Size(2200, 1700);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    final before = Accueil.instance;
    addTearDown(() => Accueil.instance = before);
    await tester.runAsync(() async {
      Accueil.instance = device();
      await ArdoiseHall.instance.refresh();
      await Accueil.instance.refresh();
      Accueil.instance
        ..addTodo('Relire le chapitre 3', isStarred: true)
        ..addTodo('Exo 7 et 8', due: DateTime(2027, 1, 7))
        ..addTextBlock(
          'Aujourd’hui',
          '**Labo à 11 h.**\n- Blouse\n- \$U = RI\$',
        );
      await Accueil.instance.sendChanges();
    });
    await tester.pumpWidget(
      TranslationProvider(
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: ArdoiseTheme.of(.light, .android),
          home: const TodayPage(),
        ),
      ),
    );
    await tester.loadAssets();
    await tester.pump(const Duration(milliseconds: 300));
    expect(tester.takeException(), isNull);

    final day = find.byType(DayColumn);
    Finder inDay(String text) =>
        find.descendant(of: day, matching: find.text(text));
    expect(inDay('Laboratoire d’électronique'), findsOneWidget);
    expect(find.text('Préparer : Laboratoire d’électronique'), findsOneWidget);
    expect(find.text('Très loin'), findsNothing);

    // the day opens where it is, with what one needs
    await tester.tap(inDay('Laboratoire d’électronique'));
    await tester.pumpAndSettle();
    expect(find.textContaining('dans 2 h 00'), findsOneWidget);
    expect(find.text('Exercices de physique'), findsNothing);
    await tester.tap(find.byTooltip('Le jour d’après'));
    await tester.pumpAndSettle();
    expect(find.text('Exercices de physique'), findsWidgets);
    expect(find.text('Anniversaire de Zoé'), findsWidgets);
    await tester.tap(find.byTooltip('Fermer'));
    await tester.pumpAndSettle();

    // an exam shows what is known of it
    await tester.tap(find.byType(ExamLine));
    await tester.pumpAndSettle();
    expect(find.text('5 points maîtrisés sur 57'), findsOneWidget);
    await tester.tap(find.byTooltip('Fermer'));
    await tester.pumpAndSettle();

    // a reminder becomes something to do, once
    await tester.tap(find.byTooltip('Ajouter à « À faire »').first);
    await tester.pump();
    expect(find.text('Préparer : Laboratoire d’électronique'), findsNothing);
    expect(
      Accueil.instance.todos.map((todo) => todo.text),
      contains('Préparer : Laboratoire d’électronique (mar. 5 janv.)'),
    );

    // the other blocks are further down
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -900));
    await tester.pumpAndSettle();
    expect(find.text('2 h 51 ces 7 derniers jours'), findsOneWidget);
    await tester.drag(find.byType(CustomScrollView), const Offset(0, 900));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Arranger l’accueil'));
    await tester.pumpAndSettle();
    int place() =>
        Accueil.instance.blocks.indexWhere((block) => block.type == .next);
    await tester.tap(find.byTooltip('Cacher').at(place()));
    await tester.pump();
    expect(Accueil.instance.blocks[place()].isHidden, isTrue);
    await tester.pumpAndSettle();
    expect(day, findsNothing);

    // without « À faire » the slate goes away, with what is on it
    int todo() =>
        Accueil.instance.blocks.indexWhere((block) => block.type == .todo);
    Accueil.instance.editBlock(Accueil.instance.blocks[todo()], isHidden: true);
    await tester.pumpAndSettle();
    expect(find.byType(TodoSlate), findsNothing);
    expect(find.byType(ExamLine), findsNothing);
    expect(find.text('Caché avec « À faire »'), findsNWidgets(2));
    Accueil.instance.editBlock(
      Accueil.instance.blocks[todo()],
      isHidden: false,
    );
    await tester.pumpAndSettle();
    expect(find.byType(TodoSlate), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 3));
  });
}
