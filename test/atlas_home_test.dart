import 'dart:async';
import 'dart:io';
import 'dart:ui' show instantiateImageCodec;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:golden_screenshot/golden_screenshot.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:saber/atlas/accueil/accueil.dart';
import 'package:saber/atlas/accueil/day_timeline.dart';
import 'package:saber/atlas/accueil/today_page.dart';
import 'package:saber/atlas/accueil/todo_slate.dart';
import 'package:saber/atlas/files/cover_note.dart';
import 'package:saber/atlas/files/file_card.dart';
import 'package:saber/atlas/files/note_bin.dart';
import 'package:saber/atlas/files/note_files.dart';
import 'package:saber/atlas/hall/ardoise_hall.dart';
import 'package:saber/atlas/hall/folders.dart';
import 'package:saber/atlas/hall/sidebar.dart';
import 'package:saber/atlas/sync/atlas_sync_service.dart';
import 'package:saber/atlas/tabs/notes_page.dart';
import 'package:saber/atlas/tabs/open_notes.dart';
import 'package:saber/atlas/ui/ardoise_theme.dart';
import 'package:saber/atlas/ui/course_color.dart';
import 'package:saber/atlas/ui/folder_cover.dart';
import 'package:saber/components/canvas/canvas.dart';
import 'package:saber/components/navbar/bottom_navbar.dart';
import 'package:saber/data/editor/editor_core_info.dart';
import 'package:saber/data/file_manager/file_manager.dart';
import 'package:saber/data/flavor_config.dart';
import 'package:saber/data/prefs.dart';
import 'package:saber/data/routes.dart';
import 'package:saber/i18n/strings.g.dart';
import 'package:saber/pages/editor/editor.dart';
import 'package:saber/pages/home/home.dart';

import 'utils/test_mock_channel_handlers.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setupMockPathProvider();
  FlavorConfig.setup();
  stows.sentryConsent.value = .granted;

  late Directory notes;
  setUp(() async {
    stows.atlasCourseColors.value = [];
    stows.recentFiles.value = [];
    stows.atlasOpenNotes.value = [];
    notes = Directory.systemTemp.createTempSync('atlas-accueil-');
    Accueil.instance = Accueil(
      directoryOverride: Directory('${notes.path}-memoire')..createSync(),
    );
    await FileManager.init(
      documentsDirectory: notes.path,
      shouldWatchRootDirectory: false,
    );
    for (final name in ['Chimie/Théorie', 'Physique', 'Maths']) {
      Directory('${notes.path}/$name').createSync(recursive: true);
    }
  });
  tearDown(() {
    notes.deleteSync(recursive: true);
    Directory('${notes.path}-memoire').deleteSync(recursive: true);
  });

  /// The files are read and written for real: waits until it's done, and for
  /// what moves on the screen.
  Future<void> settle(WidgetTester tester, [bool Function()? isDone]) async {
    // The disk takes its time when several tests run at once.
    for (var i = 0; i < 1500; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 6)),
      );
      await tester.pump(const Duration(milliseconds: 50));
      if (i >= 30 && (isDone?.call() ?? true)) return;
    }
  }

  Future<GoRouter> open(
    WidgetTester tester,
    Size size, {
    String? at,
    Brightness brightness = .light,
  }) async {
    tester.view
      ..physicalSize = size
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final router = GoRouter(
      initialLocation: at ?? HomeRoutes.routes.first.path,
      routes: [
        GoRoute(
          path: RoutePaths.home,
          builder: (context, state) => HomePage(
            subpage: state.pathParameters['subpage']!,
            path: state.uri.queryParameters['path'],
          ),
        ),
        GoRoute(
          path: RoutePaths.edit,
          builder: (context, state) =>
              notePageOf(state.uri.queryParameters['path']),
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.runAsync(Folders.instance.read);
    await tester.pumpWidget(
      TranslationProvider(
        child: MaterialApp.router(
          theme: ArdoiseTheme.of(brightness, .linux),
          routerConfig: router,
        ),
      ),
    );
    await tester.loadAssets();
    await tester.pump(const Duration(milliseconds: 300));
    return router;
  }

  testWidgets('the courses are beside the page on a wide screen', (
    tester,
  ) async {
    await open(tester, const Size(1280, 780));
    expect(find.byType(Sidebar), findsOneWidget);
    expect(find.text('Chimie'), findsNWidgets(2), reason: 'and its cover');
  });

  testWidgets('what the server gives has its place in the menu', (
    tester,
  ) async {
    final hall = ArdoiseHall.instance;
    addTearDown(() => ArdoiseHall.instance = hall);
    ArdoiseHall.instance = ArdoiseHall(
      client: MockClient(
        (request) async => request.url.path == '/hall/donnees'
            ? http.Response('{"dossiers":[],"ardoises":[]}', 200)
            : http.Response('', 404),
      ),
      readCookie: () async => 'k=1',
    );
    await tester.runAsync(ArdoiseHall.instance.refresh);
    expect(ArdoiseHall.instance.isPaired, isTrue);
    for (final size in const [Size(1280, 780), Size(820, 700)]) {
      await open(tester, size);
      expect(find.byTooltip('Le prof').hitTestable(), findsOneWidget);
      expect(find.byTooltip('Réglages').hitTestable(), findsOneWidget);
    }
  });

  testWidgets('a rail takes their place on a smaller one', (tester) async {
    await open(tester, const Size(820, 1180));
    expect(find.byType(SideRail), findsOneWidget);
    expect(find.text('Chimie'), findsOneWidget);
    expect(find.byType(DayColumn), findsOneWidget);
  });

  testWidgets('a phone has everything one under the other', (tester) async {
    await open(tester, const Size(390, 844));
    expect(find.byType(DayColumn), findsNothing);
    expect(find.byType(DayCard), findsOneWidget);
    expect(find.byType(BottomNavbar), findsOneWidget);
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -500));
    await tester.pump();
  });

  testWidgets('leads to a folder, to what is in it and back', (tester) async {
    await open(tester, const Size(1280, 780));
    await tester.tap(find.text('Chimie').first);
    await settle(tester);
    expect(find.byTooltip('Mes cours'), findsOneWidget, reason: 'way back');
    expect(find.byType(FolderTile), findsOneWidget);
    expect(
      find.text('Théorie'),
      findsNWidgets(2),
      reason: 'its folder is open beside the page',
    );
    expect(find.text('Pas encore de note ici'), findsOneWidget);

    await tester.tap(find.byType(FolderTile));
    await settle(tester);
    expect(find.byTooltip('Chimie'), findsOneWidget);
    await tester.tap(find.byTooltip('Chimie'));
    await settle(tester);
    await tester.tap(find.text('Aujourd’hui').first);
    await settle(tester);
    expect(find.byType(TodayPage), findsOneWidget);
  });

  testWidgets('a course is made, renamed with its cover, and deleted', (
    tester,
  ) async {
    await open(tester, const Size(1280, 780));

    await tester.tap(find.byType(NewCourseTile));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'Chimie');
    await tester.tap(find.text('Créer'));
    await tester.pump();
    expect(find.text('Un dossier a déjà ce nom'), findsOneWidget);
    await tester.enterText(find.byType(TextField).last, 'Élec');
    await tester.tap(find.text('Créer'));
    final made = find.widgetWithText(CourseCover, 'Élec');
    await settle(tester, () => made.evaluate().isNotEmpty);
    expect(made, findsOneWidget);

    CourseColor.choose('/Élec', .rose);
    final cover = File('${notes.path}/Élec/_couverture.sbn2')
      ..writeAsBytesSync([0]);
    File('${cover.path}.p').writeAsBytesSync([0]);
    await tester.pump();
    await tester.tap(
      find.widgetWithText(CourseCover, 'Élec'),
      buttons: kSecondaryButton,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Renommer'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'Électronique');
    await tester.tap(find.widgetWithText(FilledButton, 'Renommer'));
    final renamed = find.widgetWithText(CourseCover, 'Électronique');
    await settle(tester, () => renamed.evaluate().isNotEmpty);
    expect(find.widgetWithText(CourseCover, 'Élec'), findsNothing);
    expect(renamed, findsOneWidget);
    expect(CourseColor.of('/Électronique'), CourseColor.rose);
    expect(CoverNote.pictureOf('/Électronique'), isNotNull);

    await tester.tap(
      find.widgetWithText(CourseCover, 'Électronique'),
      buttons: kSecondaryButton,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Supprimer'));
    await settle(tester);
    await tester.tap(find.widgetWithText(FilledButton, 'Supprimer'));
    await settle(
      tester,
      () => find.widgetWithText(CourseCover, 'Électronique').evaluate().isEmpty,
    );
    expect(Directory('${notes.path}/Électronique').existsSync(), isFalse);
    expect(find.widgetWithText(CourseCover, 'Électronique'), findsNothing);
  });

  /// A cover like those that stayed on their device.
  Future<void> convertOld(WidgetTester tester) async {
    final old = Directory('${notes.path}-vieux')..createSync();
    addTearDown(() => old.deleteSync(recursive: true));
    File('${old.path}/couvertures.json').writeAsStringSync(
      '{"/Chimie": [[100, 100, 400, 300], [500, 50, 520, 60]], '
      '"/Parti": [[1, 1, 2, 2]]}',
    );
    // not in runAsync: it waits for what the page has begun to read
    unawaited(CoverNote.convertOld(directory: old));
    final before = File('${old.path}/couvertures.json');
    await settle(tester, () => !before.existsSync());
    expect(before.existsSync(), isFalse);
    expect(File('${old.path}/couvertures-avant.json').existsSync(), isTrue);
  }

  testWidgets('an old cover becomes a note that no list shows', (tester) async {
    await open(tester, const Size(1280, 780));
    expect(find.byType(DrawHere), findsNWidgets(3));
    await convertOld(tester);
    final drawn = find.descendant(
      of: find.widgetWithText(CourseCover, 'Chimie'),
      matching: find.byType(Image),
    );
    await settle(tester, () => drawn.evaluate().isNotEmpty);
    expect(drawn, findsOneWidget);
    expect(find.byType(DrawHere), findsNWidgets(2));

    final note = CoverNote.noteOf('/Chimie');
    await tester.runAsync(() async {
      final core = await EditorCoreInfo.loadFromFilePath(note);
      expect(core.pages.single.size, CoverNote.size);
      expect(core.pages.single.strokes, hasLength(2));
      core.dispose();
      final hidden = await FileManager.getChildrenOfDirectory('/Chimie');
      expect(hidden!.files, isEmpty);
      final synced = await FileManager.getChildrenOfDirectory(
        '/Chimie',
        includeCovers: true,
      );
      expect(synced!.files, [CoverNote.name]);
      expect(await FileManager.getRecentlyAccessed(), isEmpty);
      await Folders.instance.read();
      expect(Folders.instance.at('/Chimie')!.count, 0);

      // chalk, and nothing under it: the colour of the course is seen
      final codec = await instantiateImageCodec(
        CoverNote.pictureOf('/Chimie')!.readAsBytesSync(),
      );
      final image = (await codec.getNextFrame()).image;
      final bytes = (await image.toByteData())!;
      expect(image.width / image.height, closeTo(1000 / 506, .01));
      List<int> at(int x, int y) => [
        for (var i = 0; i < 4; i++)
          bytes.getUint8(
            ((y * .72).round() * image.width + (x * .72).round()) * 4 + i,
          ),
      ];
      expect(at(900, 400).last, 0);
      expect(at(250, 200), everyElement(greaterThan(240)));
    });
  });

  testWidgets('a cover is drawn on with the tools of a note', (tester) async {
    setupMockWindowManager();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockStreamHandler(
          const EventChannel('ardoise/stylet'),
          MockStreamHandler.inline(onListen: (_, _) {}),
        );
    stows.editorFingerDrawing.value = true;
    CourseColor.choose('/Chimie', .rose);
    await open(tester, const Size(1280, 780));
    await tester.tap(find.byType(DrawHere).first);
    await tester.pump();
    final editor = find.byType(Editor);
    await settle(tester, () => editor.evaluate().isNotEmpty);
    expect(find.text('Couverture de Chimie'), findsOneWidget);
    final state = tester.state<EditorState>(editor);
    final note = state.coreInfo;
    expect(note.pages.single.size, CoverNote.size);

    final sheet = tester.getTopLeft(find.byType(Canvas)) & const Size(400, 200);
    await tester.dragFrom(sheet.center, const Offset(200, 40));
    await tester.pump();
    expect(note.pages.single.strokes, hasLength(1), reason: 'one page only');

    await tester.tap(find.byTooltip('La couleur du cours'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Prune'));
    await tester.pumpAndSettle();
    expect(CourseColor.of('/Chimie'), CourseColor.lilac);

    await tester.runAsync(state.saveToFile);
    await settle(tester, () => CoverNote.pictureOf('/Chimie') != null);
    expect(OpenNotes.paths, isEmpty, reason: 'it has no tab');
    await tester.tap(find.byIcon(Icons.arrow_back));
    await settle(tester, () => editor.evaluate().isEmpty);
    expect(find.byType(DrawHere), findsNWidgets(2));

    // all erased, it waits for a drawing again
    await tester.runAsync(() async {
      final core = await EditorCoreInfo.loadFromFilePath(note.filePath);
      core.pages.single.strokes.clear();
      core.atlas.reconcile(core.pages);
      await NoteFiles.write(core);
      core.dispose();
    });
    await settle(tester, () => find.byType(DrawHere).evaluate().length == 3);
    expect(find.byType(DrawHere), findsNWidgets(3));
  });

  testWidgets('on a tablet the home is level, and above the keyboard', (
    tester,
  ) async {
    tester.view
      ..padding = const FakeViewPadding(top: 40)
      ..viewPadding = const FakeViewPadding(top: 40);
    addTearDown(tester.view.reset);
    await open(tester, const Size(1280, 800));
    double top(Type type) => tester
        .getTopLeft(
          find
              .descendant(
                of: find.byType(type),
                matching: find.byType(Material),
              )
              .first,
        )
        .dy;
    expect(tester.getTopLeft(find.byType(DayColumn)).dy, 64);
    expect(top(TodoSlate), 64);

    tester.view.viewInsets = const FakeViewPadding(bottom: 370);
    await tester.pump();
    final page = find.descendant(
      of: find.byType(TodayPage),
      matching: find.byType(CustomScrollView),
    );
    expect(tester.getSize(page.first).height, 800 - 370);
    expect(tester.getSize(find.byType(DayColumn)).height, 800 - 370 - 64 - 24);
  });

  group('the files of a folder', () {
    Future<void> write(WidgetTester tester, List<String> paths) =>
        tester.runAsync(() async {
          for (final path in paths) {
            final (bytes, _) = EditorCoreInfo(
              filePath: path,
              layout: .canvas,
            ).saveToBinary(currentPageIndex: 0);
            await FileManager.writeFile('$path.sbn2', bytes, awaitWrite: true);
          }
        });
    bool isThere(String path) => File('${notes.path}$path.sbn2').existsSync();
    Future<void> openFolder(WidgetTester tester, [Size? size]) async {
      await open(
        tester,
        size ?? const Size(1280, 780),
        at: HomeRoutes.browseFilePath('/Maths'),
      );
      await settle(tester);
    }

    Future<void> choose(
      WidgetTester tester,
      String note,
      String action, [
      bool Function()? isDone,
    ]) async {
      await tester.tap(find.text(note), buttons: kSecondaryButton);
      await tester.pumpAndSettle();
      await tester.tap(find.text(action));
      await settle(tester, isDone);
    }

    testWidgets('are renamed, copied and deleted', (tester) async {
      await write(tester, ['/Maths/Suites', '/Maths/Séries']);
      await openFolder(tester);
      expect(find.byType(NoteCard), findsNWidgets(2));
      expect(find.textContaining('Feuille infinie'), findsNWidgets(2));

      await choose(
        tester,
        'Suites',
        'Dupliquer',
        () => find.text('Suites (copie)').evaluate().isNotEmpty,
      );
      expect(find.text('Suites (copie)'), findsOneWidget);
      expect(isThere('/Maths/Suites (copie)'), isTrue);

      await choose(tester, 'Suites (copie)', 'Renommer');
      await tester.enterText(find.byType(TextField).last, 'Séries');
      await tester.tap(find.widgetWithText(FilledButton, 'Renommer'));
      await settle(tester);
      expect(
        find.widgetWithText(FilledButton, 'Renommer'),
        findsOneWidget,
        reason: 'the name is taken',
      );
      await tester.enterText(find.byType(TextField).last, 'Limites');
      await tester.tap(find.widgetWithText(FilledButton, 'Renommer'));
      await settle(tester);
      expect(isThere('/Maths/Limites'), isTrue);
      expect(isThere('/Maths/Suites (copie)'), isFalse);

      await choose(tester, 'Limites', 'Supprimer');
      expect(isThere('/Maths/Limites'), isFalse);
      expect(find.byType(NoteCard), findsNWidgets(2));
    });

    testWidgets('can be brought back during a few seconds', (tester) async {
      await write(tester, ['/Maths/Suites']);
      await openFolder(tester);
      final undo = find.text('Annuler');
      await choose(
        tester,
        'Suites',
        'Supprimer',
        () => undo.evaluate().isNotEmpty,
      );
      await tester.pumpAndSettle(); // its time starts once it's there
      // The button waits a little, and does not stay there for ever.
      await tester.pump(const Duration(seconds: 6));
      await tester.pumpAndSettle();
      expect(undo, findsOneWidget);
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
      expect(undo, findsNothing);
    });

    testWidgets('go to the bin, and come back', (tester) async {
      final bin = Directory.systemTemp.createTempSync('atlas-corbeille-');
      final service = AtlasSyncService.instance
        ..stateDirectoryOverride = bin
        ..start(); // listens to deletions
      NoteBin.instance = NoteBin(directoryOverride: bin);
      addTearDown(() {
        service.stateDirectoryOverride = null;
        FileManager.onNoteDeleted = null;
        NoteBin.instance = NoteBin();
        bin.deleteSync(recursive: true);
      });
      await write(tester, ['/Maths/Un', '/Maths/Deux', '/Maths/Trois']);
      await openFolder(tester);
      await tester.longPress(find.text('Un'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Deux'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Supprimer'));
      await settle(tester, () => find.byType(NoteCard).evaluate().length == 1);
      expect(isThere('/Maths/Un') || isThere('/Maths/Deux'), isFalse);
      expect(find.text('2 notes sont dans la corbeille'), findsOneWidget);

      await tester.tap(find.text('Annuler'));
      final back = find.text('2 notes sont revenues');
      await settle(tester, () => back.evaluate().isNotEmpty);
      expect(isThere('/Maths/Un') && isThere('/Maths/Deux'), isTrue);
      expect(find.byType(NoteCard), findsNWidgets(3));
    });

    testWidgets('are moved together, and brought back', (tester) async {
      await write(tester, ['/Maths/Un', '/Maths/Deux', '/Maths/Trois']);
      await openFolder(tester);
      await tester.longPress(find.text('Un'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Deux'));
      await tester.pumpAndSettle();
      expect(find.byType(SelectionBar), findsOneWidget);
      expect(find.bySemanticsLabel('2 notes choisies'), findsOneWidget);

      await tester.tap(find.byTooltip('Déplacer'));
      await settle(tester);
      await tester.tap(
        find.descendant(
          of: find.byType(Dialog),
          matching: find.text('Physique'),
        ),
      );
      await settle(tester);
      if (find.text('Déplacer ici').evaluate().isNotEmpty) {
        await tester.tap(find.text('Déplacer ici'));
        await settle(tester);
      }
      expect(isThere('/Physique/Un'), isTrue);
      expect(isThere('/Physique/Deux'), isTrue);
      expect(isThere('/Maths/Un'), isFalse);
      expect(find.byType(NoteCard), findsOneWidget);
      expect(find.byTooltip('Arrêter la sélection'), findsNothing);

      await tester.tap(find.text('Annuler'));
      await settle(tester, () => find.byType(NoteCard).evaluate().length == 3);
      expect(isThere('/Maths/Un'), isTrue);
      expect(isThere('/Physique/Deux'), isFalse);
      expect(find.byType(NoteCard), findsNWidgets(3));
    });

    testWidgets('are found by their name from anywhere', (tester) async {
      await write(tester, ['/Maths/Séries de Fourier', '/Physique/Ondes']);
      await openFolder(tester);
      await tester.tap(find.byTooltip('Chercher'));
      await settle(tester);
      await tester.enterText(find.byType(TextField).last, 'series');
      await settle(tester);
      final dialog = find.byType(Dialog);
      expect(
        find.descendant(
          of: dialog,
          matching: find.textContaining('Fourier', findRichText: true),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: dialog,
          matching: find.textContaining('Ondes', findRichText: true),
        ),
        findsNothing,
      );
    });

    testWidgets('fit on a phone', (tester) async {
      await write(tester, [
        '/Maths/Un nom qui est vraiment très long',
        '/Maths/B',
      ]);
      await openFolder(tester, const Size(360, 720));
      expect(tester.takeException(), isNull);
      expect(find.byType(NoteCard), findsNWidgets(2));
      await tester.longPress(find.text('B'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.byType(SelectionBar), findsOneWidget);
    });
  });
}
