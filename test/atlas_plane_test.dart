import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:golden_screenshot/golden_screenshot.dart';
import 'package:saber/atlas/canvas/plane.dart';
import 'package:saber/atlas/canvas/tile.dart';
import 'package:saber/components/canvas/canvas_gesture_detector.dart';
import 'package:saber/data/editor/editor_core_info.dart';
import 'package:saber/data/file_manager/file_manager.dart';
import 'package:saber/data/flavor_config.dart';
import 'package:saber/data/tools/eraser.dart';
import 'package:saber/data/tools/pen.dart';
import 'package:saber/data/tools/select.dart';
import 'package:saber/i18n/strings.g.dart';
import 'package:saber/pages/editor/editor.dart';

import 'utils/test_mock_channel_handlers.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setupMockPathProvider();
  setupMockPrinting();
  FlavorConfig.setup();
  setUpAll(FileManager.init);
  setUp(() => Pen.currentPen = Pen.fountainPen());

  Future<EditorState> open(WidgetTester tester) async {
    await tester.pumpWidget(
      TranslationProvider(
        child: ScreenshotApp(
          device: GoldenScreenshotDevices.androidTablet.device,
          home: Editor(newNoteLayout: .canvas),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final state = tester.state<EditorState>(find.byType(Editor));
    addTearDown(state.cancelAutosaveAndMarkSaved);
    expect(state.coreInfo.isCanvas, isTrue);
    state.currentTool = Pen.currentPen;
    return state;
  }

  /// Moves the view: afterwards the plane's [topLeft] is at the top left.
  Future<void> look(WidgetTester tester, Offset topLeft, [double k = 1]) async {
    tester
        .state<CanvasGestureDetectorState>(find.byType(CanvasGestureDetector))
        .lookAt(topLeft, k);
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 6)); // the zoom level fades out
  }

  Offset onScreen(WidgetTester tester, Offset point) {
    final box = tester.renderObject<RenderBox>(find.byType(PlaneView));
    return box.localToGlobal(point);
  }

  /// Draws through [points] of the plane.
  Future<void> drag(WidgetTester tester, List<Offset> points) async {
    final gesture = await tester.startGesture(
      onScreen(tester, points.first),
      kind: PointerDeviceKind.stylus,
    );
    var last = points.first;
    for (final point in points.skip(1)) {
      for (var i = 1; i <= 8; i++) {
        await gesture.moveTo(
          onScreen(tester, Offset.lerp(last, point, i / 8)!),
        );
        await tester.pump(const Duration(milliseconds: 8));
      }
      last = point;
    }
    await gesture.up();
    await tester.pump(const Duration(milliseconds: 20));
  }

  Map<TileCoord, int> ink(EditorCoreInfo core) => {
    for (final page in core.pages)
      if (page.isNotEmpty) page.tile!: page.strokes.length,
  };

  testWidgets('one writes anywhere, even above and left of the start', (
    tester,
  ) async {
    final state = await open(tester);
    await look(tester, const Offset(-200, -200));
    await drag(tester, const [Offset(50, 60), Offset(120, 60)]);
    await drag(tester, const [Offset(-100, -50), Offset(-30, -50)]);
    await drag(tester, const [Offset(-50, 100), Offset(60, 100)]);
    expect(ink(state.coreInfo), {
      const TileCoord(0, 0): 1,
      const TileCoord(-1, -1): 1,
      const TileCoord(-1, 0): 1,
    });
    // in its tile the stroke is where the pen was
    final stroke = state.coreInfo.pages
        .firstWhere((p) => p.tile == const TileCoord(-1, -1))
        .strokes
        .single;
    expect(stroke.points.first.dx, closeTo(900, 2));
    expect(stroke.points.first.dy, closeTo(950, 2));
  });

  testWidgets('a long way off nothing is limited', (tester) async {
    final state = await open(tester);
    await look(tester, const Offset(50000, -30000));
    await drag(tester, const [Offset(50100, -29900), Offset(50200, -29900)]);
    expect(ink(state.coreInfo), {const TileCoord(50, -30): 1});
  });

  testWidgets('a stroke that leaves its tile is seen from the other side', (
    tester,
  ) async {
    final state = await open(tester);
    await look(tester, const Offset(700, 0), .6);
    await drag(tester, const [Offset(950, 100), Offset(1700, 100)]);
    final page = state.coreInfo.pages[0];
    expect(page.strokes, hasLength(1));
    await look(tester, const Offset(1200, 0));
    expect(page.isRendered, isTrue);
    await look(tester, const Offset(5000, 0));
    expect(page.isRendered, isFalse);
  });

  testWidgets('the eraser and undo work across tiles', (tester) async {
    final state = await open(tester);
    await look(tester, const Offset(700, 0), .6);
    await drag(tester, const [Offset(950, 100), Offset(1500, 100)]);
    await drag(tester, const [Offset(1300, 200), Offset(1400, 200)]);
    state.currentTool = Eraser();
    await drag(tester, const [Offset(1300, 60), Offset(1300, 140)]);
    expect(ink(state.coreInfo), {const TileCoord(1, 0): 1});
    state.undo();
    await tester.pump();
    expect(ink(state.coreInfo), {
      const TileCoord(0, 0): 1,
      const TileCoord(1, 0): 1,
    });
  });

  testWidgets('a selection over several tiles moves, and comes back', (
    tester,
  ) async {
    final state = await open(tester);
    await look(tester, const Offset(600, 600));
    const starts = [
      Offset(940, 940),
      Offset(1020, 940),
      Offset(940, 1040),
      Offset(1020, 1040),
    ];
    for (final start in starts) {
      await drag(tester, [start, start + const Offset(30, 0)]);
    }
    expect(ink(state.coreInfo), hasLength(4));
    List<Offset> places() => [
      for (final page in state.coreInfo.pages)
        for (final stroke in page.strokes)
          stroke.points.first + page.tile!.origin,
    ];
    final before = places();

    state.currentTool = Select.currentSelect;
    await drag(tester, const [
      Offset(900, 900),
      Offset(1100, 900),
      Offset(1100, 1100),
      Offset(900, 1100),
      Offset(900, 905),
    ]);
    expect(Select.currentSelect.selectResult.strokes, hasLength(4));

    // taken by a corner that is on another tile than where it was drawn from
    await drag(tester, const [Offset(1060, 1060), Offset(1160, 1090)]);
    final after = places();
    for (var i = 0; i < 4; i++) {
      final moved = after[i] - before[i];
      expect(moved.dx, closeTo(100, 1));
      expect(moved.dy, closeTo(30, 1));
    }
    state.undo();
    for (var i = 0; i < 4; i++) {
      expect((places()[i] - before[i]).distance, lessThan(.01));
    }
    state.redo();
    await tester.pump();
    expect((places()[0] - before[0]).dx, closeTo(100, 1));
    Select.currentSelect.unselect();
  });

  testWidgets('saved and opened again, everything is in its place', (
    tester,
  ) async {
    final state = await open(tester);
    await look(tester, const Offset(-200, -200));
    await drag(tester, const [Offset(-100, -50), Offset(-30, -50)]);
    await drag(tester, const [Offset(200, 300), Offset(260, 300)]);
    final (bson, _) = state.coreInfo.saveToBinary(currentPageIndex: 0);
    final again = (await tester.runAsync(
      () => EditorCoreInfo.loadFromFileContents(
        bsonBytes: bson,
        path: '/feuille',
        onlyFirstPage: false,
      ),
    ))!;
    expect(again.isCanvas, isTrue);
    expect(ink(again), ink(state.coreInfo));
  });

  testWidgets('the whole sheet can be brought on the screen', (tester) async {
    await open(tester);
    await look(tester, .zero);
    await drag(tester, const [Offset(100, 100), Offset(200, 100)]);
    await look(tester, const Offset(4000, 3000));
    await drag(tester, const [Offset(4100, 3100), Offset(4200, 3100)]);
    await tester.tap(find.byTooltip('Voir toute la feuille'));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 6));
    final view = tester.getRect(find.byType(CanvasGestureDetector));
    expect(view.contains(onScreen(tester, const Offset(100, 100))), isTrue);
    expect(view.contains(onScreen(tester, const Offset(4200, 3100))), isTrue);
    final scale = tester.widget<PlaneView>(find.byType(PlaneView)).scale;
    expect(scale, inInclusiveRange(CanvasGestureDetector.kMinPlaneScale, 1));
  });
}
