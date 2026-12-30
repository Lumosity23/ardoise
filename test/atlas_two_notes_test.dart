import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keybinder/keybinder.dart';
import 'package:saber/atlas/canvas/tile.dart';
import 'package:saber/atlas/places.dart';
import 'package:saber/atlas/tabs/note_pane.dart';
import 'package:saber/atlas/tabs/notes_page.dart';
import 'package:saber/atlas/tabs/open_notes.dart';
import 'package:saber/atlas/ui/ardoise_theme.dart';
import 'package:saber/components/canvas/canvas_gesture_detector.dart';
import 'package:saber/components/canvas/interactive_canvas.dart';
import 'package:saber/components/toolbar/toolbar.dart';
import 'package:saber/data/editor/editor_core_info.dart';
import 'package:saber/data/editor/page.dart';
import 'package:saber/data/file_manager/file_manager.dart';
import 'package:saber/data/flavor_config.dart';
import 'package:saber/data/prefs.dart';
import 'package:saber/data/tools/eraser.dart';
import 'package:saber/data/tools/pen.dart';
import 'package:saber/i18n/strings.g.dart';
import 'package:saber/pages/editor/editor.dart';

import 'utils/test_mock_channel_handlers.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setupMockPathProvider();
  setupMockPrinting();
  setupMockWindowManager();
  FlavorConfig.setup();
  // its own folder: the suite may run in several parts at once
  late Directory notes;
  setUpAll(() async {
    notes = Directory.systemTemp.createTempSync('atlas-deux-notes-');
    await FileManager.init(
      documentsDirectory: notes.path,
      shouldWatchRootDirectory: false,
    );
  });
  tearDownAll(() => notes.deleteSync(recursive: true));
  setUp(() {
    Keybinder.dispose(); // the keyboard is another one in each test
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockStreamHandler(
          const EventChannel('ardoise/stylet'),
          MockStreamHandler.inline(onListen: (_, _) {}),
        );
    stows.atlasOpenNotes.value = [];
    stows.atlasNotePair.value = [];
    stows.editorToolbarAlignment.value = .left;
    stows.atlasToolbarPlace.value = 0;
    stows.lastTool.value = .fountainPen;
    stows.editorFingerDrawing.value = false;
    stows.autosaveDelay.value = -1;
    Places.instance = Places();
  });

  EditorState editor(WidgetTester tester, String path) => tester
      .stateList<EditorState>(find.byType(Editor, skipOffstage: false))
      .singleWhere((state) => state.path == path);
  NotesPageState page(WidgetTester tester) =>
      tester.state<NotesPageState>(find.byType(NotesPage));

  Finder sheetOf(WidgetTester tester, String path) => find.descendant(
    of: find.byWidget(editor(tester, path).widget),
    matching: find.byType(CanvasGestureDetector),
  );
  TransformationController viewOf(WidgetTester tester, String path) => tester
      .widget<InteractiveCanvasViewer>(
        find.descendant(
          of: sheetOf(tester, path),
          matching: find.byType(InteractiveCanvasViewer),
        ),
      )
      .transformationController!;
  Rect placeOf(WidgetTester tester, String path) =>
      tester.getRect(sheetOf(tester, path));
  int strokesOf(WidgetTester tester, String path) => editor(
    tester,
    path,
  ).coreInfo.pages.fold(0, (sum, page) => sum + page.strokes.length);

  Future<void> settle(WidgetTester tester, bool Function() isReady) async {
    const moment = Duration(milliseconds: 20);
    for (var i = 0; i < 100; i++) {
      await tester.runAsync(() => Future<void>.delayed(moment));
      await tester.pump(moment);
      if (!isReady()) continue;
      await tester.pumpAndSettle();
      return;
    }
    fail('It never came');
  }

  bool isRead(WidgetTester tester, String path) => tester
      .stateList<EditorState>(find.byType(Editor, skipOffstage: false))
      .any((state) => state.path == path);

  /// Opens the notes: the first one in the window, the second one beside it.
  Future<void> open(
    WidgetTester tester,
    List<String> paths, {
    Size size = const Size(1200, 800),
    NoteLayout layout = .canvas,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.runAsync(() async {
      for (final path in paths) {
        final note = EditorCoreInfo(filePath: path, layout: layout);
        if (layout == .pages) {
          note.pages.addAll([for (var i = 0; i < 6; i++) EditorPage()]);
        }
        final (bytes, _) = note.saveToBinary(currentPageIndex: 0);
        await FileManager.writeFile('$path.sbn2', bytes, awaitWrite: true);
      }
    });
    stows.atlasOpenNotes.value = paths;
    await tester.pumpWidget(
      TranslationProvider(
        child: MaterialApp(
          theme: ArdoiseTheme.of(.light, .linux),
          home: NotesPage(path: paths.first),
        ),
      ),
    );
    await settle(tester, () => isRead(tester, paths.first));
  }

  Future<void> openTwo(
    WidgetTester tester, {
    NoteLayout layout = .canvas,
  }) async {
    await open(tester, ['/A', '/B'], layout: layout);
    await page(tester).openBeside('/B');
    await settle(tester, () => isRead(tester, '/B'));
  }

  Future<void> pull(WidgetTester tester, double by, {bool lets = true}) async {
    final edge = tester.widget<PaneEdge>(find.byType(PaneEdge));
    final box = tester.getRect(find.byType(PaneEdge));
    final x = edge.side == .left
        ? box.left + PaneEdge.inside
        : box.right - PaneEdge.inside;
    final gesture = await tester.startGesture(
      Offset(x + (edge.side == .left ? 4 : -4), 420),
    );
    for (var i = 0; i < 10; i++) {
      await gesture.moveBy(Offset(by / 10, 0));
      await tester.pump(const Duration(milliseconds: 16));
    }
    if (lets) {
      await gesture.up();
      await tester.pumpAndSettle();
    }
  }

  testWidgets('the note in use is over the other, which stays', (tester) async {
    await openTwo(tester);
    expect(tester.takeException(), isNull);
    expect(page(tester).beside, '/A');
    // B is in use, at the right
    expect(placeOf(tester, '/B').right, 1200);
    expect(placeOf(tester, '/B').width, closeTo(672, 1));
    final before = placeOf(tester, '/A');
    expect(before.left, 0);
    expect(find.byType(Toolbar), findsOneWidget, reason: 'one set of tools');

    await pull(tester, -120);
    expect(placeOf(tester, '/B').width, closeTo(792, 1));
    expect(placeOf(tester, '/A'), before, reason: 'only covered');

    await pull(tester, 400);
    expect(placeOf(tester, '/B').width, closeTo(392, 1));
    expect(
      placeOf(tester, '/A').right,
      greaterThan(placeOf(tester, '/B').left),
      reason: 'no gap between them',
    );
  });

  testWidgets('what is read stays where it is when an edge is pulled', (
    tester,
  ) async {
    await openTwo(tester);
    Offset inPlane(String path, Offset global) {
      final sheet = sheetOf(tester, path);
      final view = viewOf(tester, path);
      return view.toScene(global - tester.getTopLeft(sheet));
    }

    const right = Offset(1100, 400), left = Offset(100, 400);
    final wasRight = inPlane('/B', right), wasLeft = inPlane('/A', left);
    await pull(tester, -150);
    await pull(tester, 300);
    expect(inPlane('/B', right), offsetMoreOrLessEquals(wasRight, epsilon: .1));
    expect(inPlane('/A', left), offsetMoreOrLessEquals(wasLeft, epsilon: .1));
  });

  testWidgets('pages stay at the same place when they shrink', (tester) async {
    await openTwo(tester, layout: .pages);
    final sheet = tester.state<CanvasGestureDetectorState>(
      sheetOf(tester, '/B'),
    );
    final view = viewOf(tester, '/B');
    double inPage() {
      final width = sheet.containerBounds.maxWidth;
      final pages = editor(tester, '/B').coreInfo.pages;
      final y = -view.value.getTranslation().y;
      double top(int i) => CanvasGestureDetector.getTopOfPage(
        pageIndex: i,
        pages: pages,
        screenWidth: width,
      );
      return 3 + (y - top(3)) / (top(4) - top(3));
    }

    view.value = Matrix4.translationValues(
      0,
      -CanvasGestureDetector.getTopOfPage(
            pageIndex: 3,
            pages: editor(tester, '/B').coreInfo.pages,
            screenWidth: sheet.containerBounds.maxWidth,
          ) -
          200,
      0,
    );
    await tester.pumpAndSettle();
    final before = inPage();
    await pull(tester, 250);
    expect(inPage(), closeTo(before, .001));
    await pull(tester, -400);
    expect(inPage(), closeTo(before, .001));
  });

  testWidgets('a pen writes at once on the other note, which comes over', (
    tester,
  ) async {
    await openTwo(tester);
    editor(tester, '/B').currentTool = Pen.currentPen;
    final pen = await tester.startGesture(
      const Offset(200, 300),
      kind: PointerDeviceKind.stylus,
    );
    for (var i = 0; i < 20; i++) {
      await pen.moveBy(const Offset(6, 3));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await pen.up();
    await tester.pumpAndSettle();
    expect(page(tester).beside, '/B');
    expect(strokesOf(tester, '/A'), 1);
    expect(strokesOf(tester, '/B'), 0);
    final tools = tester.getRect(find.byKey(const ValueKey('sheet')).last);
    expect(tools.left, 0);
    expect(
      Toolbar.sideIn(tester.element(find.byType(Toolbar))),
      AxisDirection.left,
    );
    editor(tester, '/A').cancelAutosaveAndMarkSaved();
  });

  testWidgets('the tool goes from a note to the other, with the shortcuts', (
    tester,
  ) async {
    await openTwo(tester);
    editor(tester, '/B').currentTool = Eraser();
    await tester.tap(find.text('A'));
    await tester.pumpAndSettle();
    expect(page(tester).beside, '/B');
    expect(editor(tester, '/A').currentTool, isA<Eraser>());

    final before = strokesOf(tester, '/A');
    editor(tester, '/A').currentTool = Pen.currentPen;
    for (final x in [120.0, 1000.0]) {
      final pen = await tester.startGesture(
        Offset(x, 300),
        kind: PointerDeviceKind.stylus,
      );
      for (var i = 0; i < 12; i++) {
        await pen.moveBy(const Offset(6, 4));
        await tester.pump(const Duration(milliseconds: 16));
      }
      await pen.up();
      await tester.pumpAndSettle();
    }
    expect(strokesOf(tester, '/A'), before + 1);
    expect(strokesOf(tester, '/B'), 1);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyZ);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    expect(strokesOf(tester, '/A'), before + 1, reason: 'not in use');
    expect(strokesOf(tester, '/B'), 0);
    for (final path in ['/A', '/B']) {
      editor(tester, path).cancelAutosaveAndMarkSaved();
    }
  });

  testWidgets('the hand that rests on the other note chooses nothing', (
    tester,
  ) async {
    await openTwo(tester);
    final palm = await tester.startGesture(const Offset(300, 500));
    await tester.pump(const Duration(milliseconds: 100));
    final pen = await tester.startGesture(
      const Offset(800, 300),
      kind: PointerDeviceKind.stylus,
      pointer: 20,
    );
    final view = viewOf(tester, '/A');
    final before = view.value.clone();
    for (var i = 0; i < 20; i++) {
      await pen.moveBy(const Offset(5, 2));
      await palm.moveBy(const Offset(3, 1));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await pen.up();
    await palm.up();
    await tester.pumpAndSettle();
    expect(page(tester).beside, '/A');
    expect(view.value, before);
    expect(strokesOf(tester, '/B'), 1);

    // but a tap does
    await tester.tapAt(const Offset(300, 500));
    await tester.pumpAndSettle();
    expect(page(tester).beside, '/B');
    editor(tester, '/B').cancelAutosaveAndMarkSaved();
  });

  testWidgets('a note leaves when it is pulled away', (tester) async {
    await openTwo(tester);
    await pull(tester, 560);
    await settle(tester, () => !page(tester).isSplit);
    expect(isRead(tester, '/A'), isTrue);
    expect(isRead(tester, '/B'), isFalse);
    expect(placeOf(tester, '/A').width, 1200);
    expect(OpenNotes.paths, ['/A', '/B'], reason: 'its tab stays');

    await page(tester).openBeside('/B', .left);
    await settle(tester, () => isRead(tester, '/B'));
    expect(placeOf(tester, '/B').left, 0);
    await pull(tester, 540);
    await settle(tester, () => !page(tester).isSplit);
    expect(isRead(tester, '/B'), isTrue);
    expect(isRead(tester, '/A'), isFalse);
  });

  testWidgets('closing a tab gives the window to the other note', (
    tester,
  ) async {
    await openTwo(tester);
    await tester.tap(find.byTooltip('Fermer l’onglet'));
    await settle(tester, () => !page(tester).isSplit);
    expect(OpenNotes.paths, ['/A']);
    expect(placeOf(tester, '/A').width, 1200);
    expect(find.byType(PaneEdge), findsNothing);
  });

  testWidgets('a tab is dragged among the others, and onto the sheet', (
    tester,
  ) async {
    await open(tester, ['/A', '/B', '/C']);
    final mouse = await tester.startGesture(
      tester.getCenter(find.text('C')),
      kind: PointerDeviceKind.mouse,
    );
    await mouse.moveBy(const Offset(-30, 0));
    await tester.pump();
    await mouse.moveTo(tester.getCenter(find.text('A')) - const Offset(20, 0));
    await tester.pump();
    await tester.pump();
    expect(OpenNotes.paths, ['/C', '/A', '/B']);
    expect(find.byType(DropSides), findsOneWidget);

    await mouse.moveTo(const Offset(200, 500));
    await tester.pump(const Duration(milliseconds: 200));
    await mouse.up();
    await settle(tester, () => isRead(tester, '/C'));
    expect(page(tester).beside, '/A');
    expect(placeOf(tester, '/C').left, 0);
    expect(placeOf(tester, '/A').right, 1200);
    expect(find.byType(DropSides), findsNothing);
  });

  testWidgets('a finger that stays on a tab gets its menu', (tester) async {
    await open(tester, ['/A', '/B']);
    final finger = await tester.startGesture(tester.getCenter(find.text('B')));
    await tester.pump(const Duration(milliseconds: 400));
    await finger.up();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ouvrir à côté'));
    await settle(tester, () => isRead(tester, '/B'));
    expect(page(tester).isSplit, isTrue);

    await tester.tap(find.text('A'), buttons: kSecondaryButton);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Voir seulement cette note'));
    await settle(tester, () => !page(tester).isSplit);
    expect(isRead(tester, '/A'), isTrue);
    expect(isRead(tester, '/B'), isFalse);
  });

  testWidgets('a narrow window shows the one in use', (tester) async {
    await openTwo(tester);
    tester.view.physicalSize = const Size(500, 800);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(placeOf(tester, '/B').width, 500);
    expect(find.byType(PaneEdge), findsNothing);
    await tester.tap(find.text('A').last);
    await tester.pumpAndSettle();
    expect(page(tester).beside, '/B');
    tester.view.physicalSize = const Size(1200, 800);
    await tester.pumpAndSettle();
    expect(find.byType(PaneEdge), findsOneWidget);
  });
}
