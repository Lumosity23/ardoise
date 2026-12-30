import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:keybinder/keybinder.dart';
import 'package:perfect_freehand/perfect_freehand.dart';
import 'package:saber/atlas/canvas/tile.dart';
import 'package:saber/atlas/files/file_card.dart';
import 'package:saber/atlas/places.dart';
import 'package:saber/atlas/stroke_journal.dart';
import 'package:saber/atlas/tabs/note_pane.dart';
import 'package:saber/atlas/tabs/notes_page.dart';
import 'package:saber/atlas/tabs/open_notes.dart';
import 'package:saber/atlas/ui/ardoise_theme.dart';
import 'package:saber/components/canvas/_stroke.dart';
import 'package:saber/components/canvas/canvas_gesture_detector.dart';
import 'package:saber/components/canvas/interactive_canvas.dart';
import 'package:saber/components/theming/dynamic_material_app.dart';
import 'package:saber/data/editor/editor_core_info.dart';
import 'package:saber/data/editor/page.dart';
import 'package:saber/data/file_manager/file_manager.dart';
import 'package:saber/data/flavor_config.dart';
import 'package:saber/data/prefs.dart';
import 'package:saber/data/routes.dart';
import 'package:saber/data/tools/stroke_properties.dart';
import 'package:saber/i18n/strings.g.dart';
import 'package:saber/pages/editor/editor.dart';

import 'utils/test_mock_channel_handlers.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setupMockPathProvider();
  setupMockPrinting();
  setupMockWindowManager();
  FlavorConfig.setup();
  late Directory notes, memory;
  setUpAll(() async {
    notes = Directory.systemTemp.createTempSync('atlas-endroits-');
    memory = Directory.systemTemp.createTempSync('atlas-memoire-');
    await FileManager.init(
      documentsDirectory: notes.path,
      shouldWatchRootDirectory: false,
    );
    StrokeOptionsExtension.setDefaults();
  });
  tearDownAll(() {
    notes.deleteSync(recursive: true);
    memory.deleteSync(recursive: true);
  });
  setUp(() {
    Keybinder.dispose(); // the keyboard is another one in each test
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockStreamHandler(
          const EventChannel('ardoise/stylet'),
          MockStreamHandler.inline(onListen: (_, _) {}),
        );
    stows.atlasOpenNotes.value = [];
    stows.atlasNotePair.value = [];
    stows.lastTool.value = .fountainPen;
    stows.autosaveDelay.value = -1;
    stows.lastZoomLock.value = false;
    for (final file in memory.listSync()) file.deleteSync();
    Places.instance = Places(directory: memory);
  });

  group('what is remembered', () {
    Place place(double top, [DateTime? time]) => Place(
      scale: 1.25,
      left: -12.5,
      top: top,
      width: 800,
      time: time ?? DateTime(2027, 2, 3),
    );
    File file() => File('${memory.path}/endroits.json');

    test('is found again by another start of the app', () async {
      final before = Places(directory: memory, delay: Duration.zero)
        ..keep('a', place(-300))
        ..keep('b', place(-40));
      await before.flush();
      final after = Places(directory: memory);
      expect(after['a'], isNull);
      await after.load();
      expect(after['a']!.transform, place(-300).transform);
      expect(after['a']!.width, 800);
      expect(after['a']!.time, DateTime(2027, 2, 3));
      expect(after['b']!.top, -40);
    });

    test('is written by itself, but not at every step', () async {
      final places = Places(
        directory: memory,
        delay: const Duration(milliseconds: 700),
      );
      for (var i = 0; i < 50; i++) places.keep('a', place(-i.toDouble()));
      expect(file().existsSync(), isFalse);
      for (var i = 0; i < 100 && !file().existsSync(); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
      expect((jsonDecode(file().readAsStringSync()) as Map)['a'][2], -49);
    });

    test('is not without end', () async {
      final places = Places(directory: memory);
      for (var i = 0; i <= Places.most; i++) places.keep('$i', place(0));
      places.keep('1', place(-1));
      for (var i = 0; i < 5; i++) places.keep('new$i', place(0));
      await places.flush();
      expect(places['0'], isNull);
      expect(places['1'], isNotNull, reason: 'it was used a moment ago');
      expect(jsonDecode(file().readAsStringSync()), hasLength(Places.most));
    });

    test('a broken file bothers nobody', () async {
      for (final text in ['', '{"a":', '[1]', '{"a":[0,1,2,3,4],"b":"?"}']) {
        file().writeAsStringSync(text);
        final places = Places(directory: memory);
        await places.load();
        expect(places['a'], isNull, reason: text);
        places.keep('c', place(-7));
        await places.flush();
        final again = Places(directory: memory);
        await again.load();
        expect(again['c']!.top, -7);
      }
    });
  });

  // ------------------------------------------------------------------- notes

  Future<void> settle(WidgetTester tester, bool Function() isReady) async {
    const moment = Duration(milliseconds: 20);
    for (var i = 0; i < 400; i++) {
      await tester.runAsync(() => Future<void>.delayed(moment));
      await tester.pump(moment);
      if (!isReady()) continue;
      await tester.pumpAndSettle();
      return;
    }
    fail('It never came');
  }

  EditorState editor(WidgetTester tester, String path) => tester
      .stateList<EditorState>(find.byType(Editor, skipOffstage: false))
      .singleWhere((state) => state.path == path);
  bool isRead(WidgetTester tester, String path) => tester
      .stateList<EditorState>(find.byType(Editor, skipOffstage: false))
      .any((state) => state.path == path);
  TransformationController viewOf(WidgetTester tester, String path) => tester
      .widget<InteractiveCanvasViewer>(
        find.descendant(
          of: find.byWidget(editor(tester, path).widget),
          matching: find.byType(InteractiveCanvasViewer),
        ),
      )
      .transformationController!;

  Stroke strokeOn(EditorCoreInfo note, int index, Offset at) => Stroke(
    color: Colors.black,
    pressureEnabled: false,
    options: StrokeOptions(size: 2),
    pageIndex: index,
    page: note.pages[index],
    toolId: .fountainPen,
  )..addPoints([for (var i = 0; i < 5; i++) at + Offset(i * 4, i * 2)]);

  /// Six pages with a line on each, or a sheet with one line. The [others] are
  /// lines another device wrote: the page, where on it, and when.
  Future<void> write(
    WidgetTester tester,
    String path, {
    NoteLayout layout = .pages,
    List<(int, Offset, DateTime)> others = const [],
    EditorCoreInfo? note,
  }) => tester
      .runAsync(() async {
        final written = note ?? EditorCoreInfo(filePath: path, layout: layout);
        final ops = <JournalOp>[];
        void add(int index, Offset at, DateTime when) {
          final stroke = strokeOn(written, index, at);
          written.pages[index].insertStroke(stroke);
          ops.add(
            JournalOp(
              id: newAtlasId(),
              timestamp: when.millisecondsSinceEpoch,
              device: 'another',
              kind: .add,
              strokeId: stroke.id,
              pageIndex: index,
            ),
          );
        }

        if (layout == .pages) {
          written.pages.addAll([for (var i = 0; i < 6; i++) EditorPage()]);
        }
        for (var i = 0; i < written.pages.length; i++) {
          add(i, const Offset(100, 100), DateTime(2020));
        }
        for (final (index, at, time) in others) add(index, at, time);
        written.atlas.load(
          pages: written.pages,
          savedJournal: StrokeJournal(ops),
          erased: const [],
          baseline: false,
        );
        final (bytes, _) = written.saveToBinary(currentPageIndex: 0);
        await FileManager.writeFile('$path.sbn2', bytes, awaitWrite: true);
      })
      .then((_) {});

  void screen(WidgetTester tester, Size size) {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
  }

  Future<void> open(WidgetTester tester, String path, {String? at}) async {
    await tester.pumpWidget(
      TranslationProvider(
        child: MaterialApp(
          theme: ArdoiseTheme.of(.light, .android),
          home: NotesPage(key: UniqueKey(), path: path, at: at),
        ),
      ),
    );
    await settle(tester, () => isRead(tester, path));
  }

  /// Leaves the note. With [closesApp], nothing stays but what is on the disk.
  Future<void> leave(WidgetTester tester, {bool closesApp = false}) async {
    await tester.pumpWidget(const SizedBox());
    // the note is saved, and its place written
    var isWritten = false;
    unawaited(Places.instance.flush().then((_) => isWritten = true));
    for (var i = 0; i < 12 || !isWritten; i++) {
      if (i == 3000) fail('It was never written'); // the disk may be busy
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
    }
    if (!closesApp) return;
    Places.instance = Places(directory: memory);
    await tester.runAsync(Places.instance.load);
  }

  Matrix4 moved(double left, double top, double scale) => Matrix4.identity()
    ..setTranslationRaw(left, top, 0)
    ..scaleByDouble(scale, scale, scale, 1);

  Matcher isPlace(Matrix4 wanted) => isA<Matrix4>()
      .having((m) => m.entry(0, 0), 'zoom', closeTo(wanted.entry(0, 0), .001))
      .having((m) => m.entry(0, 3), 'left', closeTo(wanted.entry(0, 3), .5))
      .having((m) => m.entry(1, 3), 'top', closeTo(wanted.entry(1, 3), .5));

  for (final layout in NoteLayout.values) {
    testWidgets('a note opens where it was left, ${layout.name}', (
      tester,
    ) async {
      screen(tester, const Size(800, 1000));
      final path = '/Note ${layout.name}';
      await write(tester, path, layout: layout);
      await open(tester, path);
      final place = moved(-120, -2300, 1.4);
      viewOf(tester, path).value = place;
      await tester.pumpAndSettle();

      await leave(tester);
      await open(tester, path);
      expect(viewOf(tester, path).value, isPlace(place));

      await leave(tester, closesApp: true);
      await open(tester, path);
      expect(viewOf(tester, path).value, isPlace(place));

      // with another name, in another folder
      await leave(tester, closesApp: true);
      await tester.runAsync(
        () => FileManager.moveFile('$path.sbn2', '/Cours/Autre $layout.sbn2'),
      );
      await open(tester, '/Cours/Autre $layout');
      expect(viewOf(tester, '/Cours/Autre $layout').value, isPlace(place));
      await leave(tester);
    });

    testWidgets('it goes on where another device wrote, ${layout.name}', (
      tester,
    ) async {
      screen(tester, const Size(800, 1000));
      final path = '/Ailleurs ${layout.name}';
      await write(tester, path, layout: layout);
      await open(tester, path);
      viewOf(tester, path).value = moved(0, -30, 1);
      await tester.pumpAndSettle();
      final id = editor(tester, path).coreInfo.noteId;
      await leave(tester, closesApp: true);

      final note = EditorCoreInfo(filePath: path, layout: layout)..noteId = id;
      final far = layout == .pages
          ? (4, const Offset(200, 700))
          : (note.tileIndexAt(const TileCoord(0, 3)), const Offset(200, 700));
      await write(
        tester,
        path,
        layout: layout,
        note: note,
        others: [
          (far.$1, far.$2, DateTime.now().add(const Duration(hours: 1))),
        ],
      );
      await open(tester, path);
      final detector = tester.state<CanvasGestureDetectorState>(
        find.byType(CanvasGestureDetector),
      );
      final seen = Rect.fromPoints(
        viewOf(tester, path).toScene(.zero),
        viewOf(
          tester,
          path,
        ).toScene(detector.containerBounds.biggest.bottomRight(.zero)),
      );
      final width = detector.containerBounds.maxWidth;
      final line = layout == .pages
          ? CanvasGestureDetector.getTopOfPage(
                  pageIndex: 4,
                  pages: note.pages,
                  screenWidth: width,
                ) +
                700 * width / EditorPage.defaultWidth
          : const TileCoord(0, 3).origin.dy + 700;
      expect(line, inInclusiveRange(seen.top + 50, seen.bottom - 100));
      await leave(tester);
    });
  }

  testWidgets('a note with fewer pages than before still shows one', (
    tester,
  ) async {
    screen(tester, const Size(800, 1000));
    await write(tester, '/Courte');
    await open(tester, '/Courte');
    viewOf(tester, '/Courte').value = moved(0, -5000, 1);
    await tester.pumpAndSettle();
    final id = editor(tester, '/Courte').coreInfo.noteId;
    await leave(tester, closesApp: true);
    final note = EditorCoreInfo(filePath: '/Courte')..noteId = id;
    note.pages.add(EditorPage());
    await tester.runAsync(() async {
      final (bytes, _) = note.saveToBinary(currentPageIndex: 0);
      await FileManager.writeFile('/Courte.sbn2', bytes, awaitWrite: true);
    });
    await open(tester, '/Courte');
    expect(viewOf(tester, '/Courte').value.entry(1, 3), greaterThan(-100));
    await leave(tester);
  });

  testWidgets('the tablet is turned: the same line stays on the screen', (
    tester,
  ) async {
    screen(tester, const Size(1280, 800));
    await write(tester, '/Tourne');
    await open(tester, '/Tourne');
    final detector = tester.state<CanvasGestureDetectorState>(
      find.byType(CanvasGestureDetector),
    );
    // which page is at the top, and how much of it is above
    double inPages() {
      final width = detector.containerBounds.maxWidth;
      final pages = editor(tester, '/Tourne').coreInfo.pages;
      double top(int i) => CanvasGestureDetector.getTopOfPage(
        pageIndex: i,
        pages: pages,
        screenWidth: width,
      );
      final view = viewOf(tester, '/Tourne').value;
      return 3 +
          (-view.entry(1, 3) / view.entry(0, 0) - top(3)) / (top(4) - top(3));
    }

    viewOf(tester, '/Tourne').value = moved(
      0,
      -CanvasGestureDetector.getTopOfPage(
            pageIndex: 3,
            pages: editor(tester, '/Tourne').coreInfo.pages,
            screenWidth: detector.containerBounds.maxWidth,
          ) -
          400,
      1,
    );
    await tester.pumpAndSettle();
    final before = inPages();
    expect(before, inExclusiveRange(3.1, 3.9));

    tester.view.physicalSize = const Size(800, 1280);
    await tester.pump();
    expect(inPages(), closeTo(before, .002));
    double drawnAt() => tester
        .getTopLeft(
          find.byKey(
            editor(tester, '/Tourne').coreInfo.pages[3].innerCanvasKey,
          ),
        )
        .dy;
    final atOnce = drawnAt();
    await tester.pumpAndSettle();
    expect(inPages(), closeTo(before, .002));
    expect(atOnce, drawnAt(), reason: 'not one frame later');

    // left upright, opened again lying down
    await leave(tester, closesApp: true);
    tester.view.physicalSize = const Size(1280, 800);
    await open(tester, '/Tourne');
    final again = tester.state<CanvasGestureDetectorState>(
      find.byType(CanvasGestureDetector),
    );
    final top = CanvasGestureDetector.getTopOfPage(
      pageIndex: 3,
      pages: editor(tester, '/Tourne').coreInfo.pages,
      screenWidth: again.containerBounds.maxWidth,
    );
    expect(-viewOf(tester, '/Tourne').value.entry(1, 3) - top, closeTo(400, 5));
    await leave(tester);
  });

  group('two notes side by side', () {
    NotesPageState page(WidgetTester tester) =>
        tester.state<NotesPageState>(find.byType(NotesPage));

    Future<void> openTwo(WidgetTester tester) async {
      screen(tester, const Size(1200, 800));
      await write(tester, '/A');
      await write(tester, '/B');
      await open(tester, '/A');
      await page(tester).openBeside('/B');
      await settle(tester, () => isRead(tester, '/B'));
    }

    testWidgets('come back together, whichever is opened', (tester) async {
      await openTwo(tester);
      final width = tester.getSize(find.byType(NoteFrame).last);
      page(tester).use(.left);
      await tester.pumpAndSettle();
      await leave(tester, closesApp: true);

      for (final path in ['/B', '/A']) {
        await open(tester, path);
        await settle(
          tester,
          () => isRead(tester, '/A') && isRead(tester, '/B'),
        );
        expect(tester.takeException(), isNull);
        expect(page(tester).isSplit, isTrue);
        expect(page(tester).beside, path == '/A' ? '/B' : '/A');
        expect(tester.getSize(find.byType(NoteFrame).last), width);
        await leave(tester, closesApp: true);
      }
    });

    testWidgets('but not when one was put away, or is gone', (tester) async {
      await openTwo(tester);
      await page(tester).showAlone('/A');
      await tester.pumpAndSettle();
      await leave(tester);
      await open(tester, '/A');
      expect(page(tester).isSplit, isFalse);
      await leave(tester);

      await openTwo(tester);
      await leave(tester);
      await tester.runAsync(() => FileManager.deleteFile('/B.sbn2'));
      await open(tester, '/A');
      expect(page(tester).isSplit, isFalse);
      await leave(tester);
    });

    testWidgets('a phone shows the one that was asked for', (tester) async {
      await openTwo(tester);
      await leave(tester);
      screen(tester, const Size(400, 800));
      await open(tester, '/B');
      expect(page(tester).isSplit, isFalse);
      expect(OpenNotes.pair, isNotNull, reason: 'for when it is turned');
      await leave(tester);
    });

    test('follow their names', () {
      OpenNotes.pair = (
        left: '/A',
        right: '/B',
        used: .right,
        leftShare: .6,
        rightShare: .5,
      );
      OpenNotes.renamed('/B', '/Cours/C');
      expect(OpenNotes.pair!.right, '/Cours/C');
      expect(OpenNotes.pair!.left, '/A');
      expect(OpenNotes.pair!.used, NoteSide.right);
      expect(OpenNotes.pair!.leftShare, .6);
    });
  });

  group('the phone closes the app to make room', () {
    Future<void> start(
      WidgetTester tester, {
      Widget home = const Text('hall'),
    }) => tester.pumpWidget(
      _App(
        router: () => GoRouter(
          restorationScopeId: 'pages',
          initialLocation: '/',
          routes: [
            GoRoute(
              path: '/',
              builder: (context, state) => Scaffold(body: home),
            ),
            GoRoute(
              path: RoutePaths.home,
              builder: (context, state) =>
                  const Scaffold(body: Text('accueil')),
            ),
            GoRoute(
              path: RoutePaths.edit,
              builder: (context, state) => NotesPage(
                path: state.uri.queryParameters['path'],
                at: state.uri.queryParameters['at'],
              ),
            ),
          ],
        ),
      ),
    );

    testWidgets('the note in use is there again, where it was', (tester) async {
      screen(tester, const Size(800, 1000));
      await write(tester, '/Une');
      await write(tester, '/Deux');
      await start(tester);
      unawaited(
        GoRouter.of(tester.element(find.text('hall')))
            .push(RoutePaths.editFilePath('/Une')),
      );
      await settle(tester, () => isRead(tester, '/Une'));
      // the address of the page still says the first one
      await tester
          .state<NotesPageState>(find.byType(NotesPage))
          .openTab('/Deux');
      await settle(tester, () => isRead(tester, '/Deux'));
      final place = moved(0, -2300, 1);
      viewOf(tester, '/Deux').value = place;
      await tester.pumpAndSettle();

      await tester.restartAndRestore();
      await settle(tester, () => isRead(tester, '/Deux'));
      expect(isRead(tester, '/Une'), isFalse);
      expect(viewOf(tester, '/Deux').value, isPlace(place));
      // and the way back is the same
      Navigator.of(tester.element(find.byType(NotesPage))).pop();
      await settle(tester, () => find.text('hall').evaluate().isNotEmpty);
      await leave(tester);
    });

    testWidgets('even a note that was opened from its card', (tester) async {
      screen(tester, const Size(800, 1000));
      await write(tester, '/Une');
      final selection = FileSelection();
      addTearDown(selection.dispose);
      await start(
        tester,
        home: Align(
          alignment: .topLeft,
          child: SizedBox(
            width: 200,
            height: 300,
            child: NoteCard(note: '/Une', selection: selection),
          ),
        ),
      );
      final card = find.byType(NoteCard);
      await settle(tester, () => card.evaluate().isNotEmpty);
      Future<void> touch() async {
        await tester.tapAt(tester.getRect(card).topLeft + const Offset(60, 60));
        await settle(tester, () => isRead(tester, '/Une'));
      }

      await touch();
      final place = moved(0, -1500, 1);
      viewOf(tester, '/Une').value = place;
      await tester.pumpAndSettle();
      // twice: the second time it's on a page with an address
      for (var i = 0; i < 2; i++) {
        await tester.restartAndRestore();
        await settle(tester, () => isRead(tester, '/Une'));
        expect(find.byType(NotesPage), findsOneWidget);
        expect(viewOf(tester, '/Une').value, isPlace(place));
      }
      Navigator.of(tester.element(find.byType(NotesPage))).pop();
      await settle(tester, () => find.byType(NotesPage).evaluate().isEmpty);

      // one that was put away stays there
      await touch();
      Navigator.of(tester.element(find.byType(NotesPage))).pop();
      await settle(tester, () => find.byType(NotesPage).evaluate().isEmpty);
      await tester.restartAndRestore();
      await settle(tester, () => true);
      expect(card, findsOneWidget);
      expect(find.byType(NotesPage), findsNothing);
      await leave(tester);
    });

    testWidgets('a note that is gone is not made again', (tester) async {
      screen(tester, const Size(800, 1000));
      await write(tester, '/Partie');
      await start(tester);
      unawaited(
        GoRouter.of(tester.element(find.text('hall')))
            .push(RoutePaths.editFilePath('/Partie')),
      );
      await settle(tester, () => isRead(tester, '/Partie'));
      await tester.runAsync(() => FileManager.deleteFile('/Partie.sbn2'));
      await tester.restartAndRestore();
      await settle(tester, () => find.text('accueil').evaluate().isNotEmpty);
      await leave(tester);
      expect(FileManager.doesFileExist('/Partie.sbn2'), isFalse);
    });
  });
}

/// As in the app: the router is made once for each start.
class const _App({required final GoRouter Function() router})
    extends StatefulWidget {
  @override
  State<_App> createState() => _AppState();
}

class _AppState extends State<_App> {
  late final _router = widget.router();

  @override
  void dispose() {
    _router.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => TranslationProvider(
    child: ExplicitlyThemedApp(
      title: 'Ardoise',
      router: _router,
      themeMode: .light,
      theme: ArdoiseTheme.of(.light, .android),
      darkTheme: null,
    ),
  );
}
