import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:golden_screenshot/golden_screenshot.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:keybinder/keybinder.dart';
import 'package:saber/atlas/accueil/accueil.dart';
import 'package:saber/atlas/accueil/day_page.dart';
import 'package:saber/atlas/canvas/tile.dart';
import 'package:saber/atlas/files/file_card.dart';
import 'package:saber/atlas/files/note_bin.dart';
import 'package:saber/atlas/hall/ardoise_hall.dart';
import 'package:saber/atlas/hall/folders.dart';
import 'package:saber/atlas/hall/search_dialog.dart';
import 'package:saber/atlas/places.dart';
import 'package:saber/atlas/tabs/notes_page.dart';
import 'package:saber/atlas/cards/cards.dart';
import 'package:saber/atlas/updates/app_updates.dart';
import 'package:saber/atlas/updates/update_source.dart';
import 'package:saber/data/editor/editor_core_info.dart';
import 'package:saber/data/editor/page.dart';
import 'package:saber/data/file_manager/file_manager.dart';
import 'package:saber/data/flavor_config.dart';
import 'package:saber/data/prefs.dart';
import 'package:saber/data/routes.dart';
import 'package:saber/data/sentry/sentry_init.dart';
import 'package:saber/data/tools/stroke_properties.dart';
import 'package:saber/i18n/strings.g.dart';
import 'package:saber/main.dart';
import 'package:saber/pages/editor/editor.dart';
import 'package:saber/pages/home/home.dart';

import 'utils/test_mock_channel_handlers.dart';

/// Every page of the app, on every screen it may be used on: nothing goes over
/// an edge. With `FORMATS=<folder>`, a picture of each is left there.
const _screens = <(String, Size, double)>[
  ('phone', Size(360, 740), 1),
  ('phone lying down', Size(780, 360), 1),
  ('phone with large letters', Size(400, 860), 1.3),
  ('half a tablet', Size(620, 800), 1),
  ('tablet', Size(800, 1280), 1),
  ('tablet lying down', Size(1280, 800), 1),
  ('tablet with large letters', Size(820, 1180), 1.3),
];

final _day = DateTime(2027, 2, 2);
int _at(double hour, [int days = 0]) => _day
    .add(Duration(days: days, minutes: (hour * 60).round()))
    .millisecondsSinceEpoch;

Map<String, Object?> _event(
  String kind,
  String title,
  double from,
  double to, [
  int days = 0,
  Map<String, int>? progress,
]) => {
  'id': '$title$days',
  'titre': title,
  'lieu': 'A12',
  'debut': _at(from, days),
  'fin': _at(to, days),
  'jour': false,
  'genre': kind,
  'progres': ?progress,
};

/// What the server says.
Object? _answer(String path) => switch (path) {
  '/app/version' => {
    'numero': 1370172,
    'date': _at(18, -1),
    'taille': 86900000,
    'sha256': '',
    'nouveautes': [
      {
        'numero': 1370172,
        'date': _at(18, -1),
        'textes': [
          'L’app se met à jour toute seule, sans câble',
          'Les gros PDF partent même avec un réseau lent',
          'Le tableau blanc d’un autre appareil n’est plus recopié sans fin',
        ],
      },
    ],
  },
  '/hall/donnees' => {
    'dossiers': [
      {'id': 'chimie', 'nom': 'Chimie organique', 'dans': null},
    ],
    'ardoises': [
      {
        'id': 'nomenclature',
        'nom': 'Nomenclature des alcanes et des alcènes',
        'dans': 'chimie',
        'fin': _at(18, -1),
      },
    ],
  },
  '/accueil/donnees' => {
    'evenements': [
      _event('cours', 'Électronique', 8.5, 10.5),
      _event('labo', 'Laboratoire de chimie organique', 10.75, 12.75),
      _event('cours', 'Chimie organique', 13.75, 15.75),
      _event('exercices', 'Exercices de mathématiques', 14, 16.5),
      _event('examen', 'Chimie organique', 13.5, 15.5, 5, {
        'faits': 5,
        'total': 57,
      }),
      _event('examen', 'Électromagnétisme', 9, 12, 16),
      _event('examen', 'Mathématiques', 9, 12, 18),
      _event('anniversaire', 'Anniversaire de Zoé', 0, 24),
    ],
    'agendas': [
      {
        'id': '1', 'nom': 'Horaire de cours', 'sorte': 'cours', //
        'chez': '', 'bon': 1, 'nombre': 5,
      },
    ],
    'todo': [
      for (final (i, text) in [
        'Rendre le rapport du laboratoire de chimie organique',
        'Exercices 7 et 8',
        'Relire le chapitre 3',
      ].indexed)
        {
          'id': 't$i', 'maj': 1, 'texte': text, 'fait': i == 2, //
          'etoile': i == 0, 'par': 'moi', 'cree': 1,
          'pour': i == 1 ? null : '2027-02-02',
        },
    ],
    'blocs': [
      for (final (i, type) in BlockType.values.indexed)
        if (type != .text)
          {'id': type.id, 'type': type.id, 'rang': i * 10, 'maj': 1},
    ],
    'pensees': [
      {'jour': '2027-02-01', 'texte': 'je bloque sur Thévenin #élec'},
    ],
    'roadbooks': [
      {
        'id': 'elec',
        'cours': 'Électronique',
        'texte':
            '# Électronique\n## Où on en est\n- Les diodes\n'
            '## La suite\nLes transistors, et \$U = R \\cdot I\$.',
        'maj': 1,
      },
    ],
    'temps': {
      'semaine': {'Électronique': 7300, 'Chimie organique': 3000},
    },
    'matin': {'actif': true, 'heure': 6},
  },
  '/claude/sessions' => {
    'presence': {'etat': 'attend', 'seance': 'Nomenclature', 'id': 'nom'},
    'branche': true,
    'connecte': true,
    'sessions': [
      {
        'cours': 'nomenclature', 'marche': true, 'depuis': _at(7), //
        'vu': _at(8), 'utilise': 60400, 'taille': 200000,
        'modele': 'Opus 5.6',
      },
    ],
  },
  '/cartes/donnees' => {
    'cours': [
      {
        'id': 'chimie',
        'nom': 'Chimie organique',
        'cartes': [
          {'id': 'c1', 'q': 'Formule du méthane ?', 'r': r'$CH_4$'},
        ],
      },
    ],
    'essais': <Object>[],
  },
  '/claude/consignes' => [
    {'nom': 'Le prof', 'quand': 'Au début.', 'texte': 'Tu es **le prof**'},
  ],
  '/soul' => {
    'texte': 'J’aime les exemples.\n' * 12,
    'version': '1',
    'max': 4000,
  },
  _ => null,
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setupMockPathProvider();
  setupMockPrinting();
  setupMockWindowManager();
  FlavorConfig.setup();
  stows.sentryConsent.value = .granted;
  disableSentryForTesting();
  final pictures = Platform.environment['FORMATS'];
  late Directory notes, memory;

  setUpAll(() async {
    await LocaleSettings.setLocaleRaw('fr');
    StrokeOptionsExtension.setDefaults();
    notes = Directory.systemTemp.createTempSync('atlas-formats-');
    memory = Directory.systemTemp.createTempSync('atlas-formats-m-');
    await FileManager.init(
      documentsDirectory: notes.path,
      shouldWatchRootDirectory: false,
    );
    for (final name in [
      for (final part in ['Théorie', 'Exercices', 'Labos', 'Examen'])
        'Chimie organique/$part',
      'Électronique', 'Électromagnétisme', 'Mathématiques', //
    ]) {
      Directory('${notes.path}/$name').createSync(recursive: true);
    }
    for (final (path, layout) in [
      ('/Chimie organique/Théorie/Notes - Chimie organique', NoteLayout.canvas),
      ('/Chimie organique/Le rapport du laboratoire', NoteLayout.pages),
      ('/Chimie organique/Réactions de substitution', NoteLayout.pages),
      ('/Brouillon', NoteLayout.pages),
    ]) {
      final note = EditorCoreInfo(filePath: path, layout: layout);
      if (layout == .pages) note.pages.addAll([EditorPage(), EditorPage()]);
      final (bytes, _) = note.saveToBinary(currentPageIndex: 0);
      await FileManager.writeFile('$path.sbn2', bytes, awaitWrite: true);
    }
  });
  tearDownAll(() {
    notes.deleteSync(recursive: true);
    memory.deleteSync(recursive: true);
  });
  setUp(() {
    Keybinder.dispose();
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockStreamHandler(
      const EventChannel('ardoise/stylet'),
      MockStreamHandler.inline(onListen: (_, _) {}),
    );
    stows.atlasOpenNotes.value = [];
    stows.atlasNotePair.value = [];
    stows.autosaveDelay.value = -1;
    SamePlace.forgetAll();
    Places.instance = Places(directory: memory);
    ArdoiseHall.instance = ArdoiseHall(
      readCookie: () async => 'k=1',
      client: MockClient(
        (request) async => switch (_answer(request.url.path)) {
          null => http.Response('', 404),
          final answer => http.Response.bytes(
            utf8.encode(
              request.url.path.endsWith('/flux')
                  ? 'data: ${jsonEncode(answer)}\n\n'
                  : jsonEncode(answer),
            ),
            200,
          ),
        },
      ),
    );
    Accueil.instance = Accueil(
      directoryOverride: memory,
      clock: () => _day.add(const Duration(hours: 9, minutes: 20)),
    );
    AppUpdates.instance = AppUpdates(
      source: const ServerUpdates(),
      readInstalled: () async => 1370162,
    );
    stows.atlasUpdateLater.value = 0;
    Cards.instance = Cards(directory: memory);
    NoteBin.instance = NoteBin(directoryOverride: memory);
  });

  for (final (name, size, letters) in _screens) {
    testWidgets('nothing goes over the edge, $name', (tester) async {
      tester.view
        ..physicalSize = size
        ..devicePixelRatio = 1
        ..padding = const FakeViewPadding(top: 28, bottom: 20)
        ..viewPadding = const FakeViewPadding(top: 28, bottom: 20);
      tester.platformDispatcher.textScaleFactorTestValue = letters;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearAllTestValues);
      debugDisableShadows = pictures == null;
      final problems = <String>[];
      var shown = 0;

      Future<void> settle() async {
        for (var i = 0; i < 10; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 5)),
          );
          await tester.pump(const Duration(milliseconds: 60));
        }
      }

      Future<void> look(String what) async {
        await settle();
        for (Object? e; (e = tester.takeException()) != null;) {
          final where = RegExp(r'atlas/lib/\S+').firstMatch('$e')?[0];
          problems.add('$what: ${'$e'.split('\n').first} $where');
        }
        shown++;
        if (pictures == null) return;
        final layer =
            tester.binding.renderViews.first.debugLayer! as OffsetLayer;
        await tester.runAsync(() async {
          final image = await layer.toImage(Offset.zero & size);
          final png = await image.toByteData(format: ui.ImageByteFormat.png);
          File('$pictures/$name/${'$shown'.padLeft(2, '0')} $what.png')
            ..parent.createSync(recursive: true)
            ..writeAsBytesSync(png!.buffer.asUint8List());
        });
      }

      await tester.runAsync(() async {
        await Folders.instance.read();
        await ArdoiseHall.instance.refresh();
        await Accueil.instance.refresh();
        await Cards.instance.load();
        await Cards.instance.refresh();
      });
      await tester.pumpWidget(TranslationProvider(child: const App()));
      await tester.loadAssets();
      await settle();
      final home = tester.element(find.byType(HomePage));
      final router = GoRouter.of(home)..go(HomeRoutes.routes.first.path);
      final navigator = Navigator.of(home, rootNavigator: true);
      ScrollPosition list() => tester
          .stateList<ScrollableState>(find.byType(Scrollable).hitTestable())
          .map((list) => list.position)
          .where((position) => position.axis == .vertical)
          .reduce((a, b) => a.maxScrollExtent > b.maxScrollExtent ? a : b);
      Future<void> down(String what) async {
        for (var i = 1; i < 12; i++) {
          final position = list();
          if (position.pixels >= position.maxScrollExtent - 1) return;
          position.jumpTo(
            (position.pixels + size.height * .7).clamp(
              0,
              position.maxScrollExtent,
            ),
          );
          await look('$what, plus bas $i');
        }
      }

      // ------------------------------------------------------------ the home
      // it comes by itself, once
      final news = find.text('Ardoise a du nouveau');
      for (var i = 0; i < 100 && news.evaluate().isEmpty; i++) {
        await settle(); // slower when several tests run at once
      }
      await look('du nouveau');
      expect(news, findsOneWidget);
      await tester.tap(find.text('Plus tard'));
      await look('accueil');
      await down('accueil');
      unawaited(showDay(home, _day, from: null));
      await look('journée');
      final lesson = find.text('Chimie organique').hitTestable();
      await tester.tapAt(tester.getCenter(lesson.last));
      await look('un cours de la journée');
      navigator.popUntil((route) => route.isFirst);
      await settle();
      unawaited(showFileSearch(home));
      await settle();
      await tester.enterText(find.byType(TextField).last, 'chimie');
      final found = find.descendant(
        of: find.byType(Dialog),
        matching: find.byType(ListTile),
      );
      for (var i = 0; i < 30 && found.evaluate().isEmpty; i++) {
        await settle();
      }
      expect(found, findsWidgets);
      await look('chercher');
      navigator.popUntil((route) => route.isFirst);

      for (final (what, location) in [
        ('mes cours', HomeRoutes.browseFilePath(null)),
        ('un cours', HomeRoutes.browseFilePath('/Chimie organique')),
      ]) {
        router.go(location);
        await look(what);
        await down(what);
      }
      final card = find.byType(NoteCard).hitTestable();
      if (card.evaluate().isNotEmpty) {
        await tester.longPress(card.first);
        await look('le menu d’une note');
        navigator.popUntil((route) => route.isFirst);
        await settle();
      }
      router.go(HomeRoutes.routes.last.path);
      await look('réglages');
      await down('réglages');
      router.go(HomeRoutes.whiteboard);
      await look('tableau blanc');
      router.go(HomeRoutes.routes.first.path);
      await settle();

      // ------------------------------------------------------- the other pages
      for (final (what, location) in [
        ('fiche du cours', RoutePaths.course('/Chimie organique')),
        ('atelier', RoutePaths.atelier()),
        ('choix du prof', RoutePaths.teacher()),
        ('le prof', RoutePaths.claude),
        ('rappels', RoutePaths.rappels),
        ('agendas', RoutePaths.agendas),
        ('cartes', RoutePaths.cards),
        ('réviser', RoutePaths.review()),
        ('corbeille', RoutePaths.bin),
        ('soul', RoutePaths.soul),
        ('consignes', RoutePaths.instructions),
        ('roadbook', RoutePaths.roadbook('elec')),
      ]) {
        unawaited(router.push(location));
        await look(what);
        navigator.popUntil((route) => route.isFirst);
        await settle();
      }

      // ------------------------------------------------------------ the notes
      const pages = '/Chimie organique/Le rapport du laboratoire';
      for (final (what, path) in [
        ('note en pages', pages),
        (
          'grande feuille',
          '/Chimie organique/Théorie/Notes - Chimie organique',
        ),
      ]) {
        unawaited(router.push(RoutePaths.editFilePath(path)));
        await look(what);
        expect(find.byType(Editor), findsOneWidget);
        final page = tester.state<NotesPageState>(find.byType(NotesPage));
        for (final tool in ['Surligneur', 'Gomme', 'Sélection']) {
          final button = find.byTooltip(tool).hitTestable();
          if (button.evaluate().isEmpty) continue;
          await tester.tap(button.first);
          await look('$what, $tool');
        }
        final menu = find.byIcon(Icons.more_vert).hitTestable();
        if (menu.evaluate().isNotEmpty) {
          await tester.tap(menu.last);
          await look('$what, son menu');
          navigator.pop();
          await settle();
        }
        if (page.canSplit && what == 'note en pages') {
          await page.openBeside('/Chimie organique/Réactions de substitution');
          await look('deux notes');
        }
        navigator.popUntil((route) => route.isFirst);
        await settle();
        stows.atlasNotePair.value = [];
      }

      expect(problems, isEmpty, reason: problems.join('\n'));
      expect(shown, greaterThan(20));
      router.go(HomeRoutes.routes.first.path);
      await tester.pumpWidget(const SizedBox());
      await settle();
      // what was closed waits a little before it's sent
      await tester.pump(const Duration(minutes: 1));
      await settle();
      debugDisableShadows = true;
    });
  }
}
