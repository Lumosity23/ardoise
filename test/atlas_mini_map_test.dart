import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:golden_screenshot/golden_screenshot.dart';
import 'package:saber/atlas/canvas/mini_map.dart';
import 'package:saber/atlas/canvas/plane.dart';
import 'package:saber/components/canvas/canvas_gesture_detector.dart';
import 'package:saber/data/extensions/matrix4_extensions.dart';
import 'package:saber/data/file_manager/file_manager.dart';
import 'package:saber/data/flavor_config.dart';
import 'package:saber/data/prefs.dart';
import 'package:saber/data/tools/pen.dart';
import 'package:saber/i18n/strings.g.dart';
import 'package:saber/pages/editor/editor.dart';

import 'utils/test_mock_channel_handlers.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setupMockPathProvider();
  setupMockPrinting();
  FlavorConfig.setup();
  setUpAll(FileManager.init);
  setUp(() {
    Pen.currentPen = Pen.fountainPen();
    stows.atlasMiniMap.value = true;
  });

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
    state.currentTool = Pen.currentPen;
    return state;
  }

  Future<void> look(WidgetTester tester, Offset topLeft, [double k = 1]) async {
    tester
        .state<CanvasGestureDetectorState>(find.byType(CanvasGestureDetector))
        .lookAt(topLeft, k);
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 6)); // the zoom level fades out
  }

  Future<TestGesture> write(WidgetTester tester, Offset from, Offset to) async {
    final box = tester.renderObject<RenderBox>(find.byType(PlaneView));
    final gesture = await tester.startGesture(
      box.localToGlobal(from),
      kind: PointerDeviceKind.stylus,
    );
    for (var i = 1; i <= 8; i++) {
      await gesture.moveTo(box.localToGlobal(Offset.lerp(from, to, i / 8)!));
      await tester.pump(const Duration(milliseconds: 8));
    }
    return gesture;
  }

  /// Two words, a long way from each other.
  Future<EditorState> openWide(WidgetTester tester) async {
    final state = await open(tester);
    await look(tester, Offset.zero);
    await (await write(
      tester,
      const Offset(100, 100),
      const Offset(200, 100),
    )).up();
    await look(tester, const Offset(6000, 3000));
    await (await write(
      tester,
      const Offset(6100, 3100),
      const Offset(6300, 3100),
    )).up();
    await tester.pump(MiniMap.patience);
    await tester.pumpAndSettle();
    return state;
  }

  final map = find.byType(MiniMap);
  double opacity(WidgetTester tester) => tester
      .widget<AnimatedOpacity>(
        find.descendant(of: map, matching: find.byType(AnimatedOpacity)),
      )
      .opacity;
  RenderBox box(WidgetTester tester) => tester.renderObject<RenderBox>(
    find.descendant(of: map, matching: find.byType(ClipRRect)),
  );
  Rect seen(WidgetTester tester) => tester.state<MiniMapState>(map).seen;
  MapPlace place(WidgetTester tester, EditorState state) =>
      MapPlace.fit(TileBounds.ofPlane(state.coreInfo.pages)!, box(tester).size);

  testWidgets('it is there only when some of the ink is out of sight', (
    tester,
  ) async {
    final state = await open(tester);
    expect(
      find.descendant(of: map, matching: find.byType(AnimatedOpacity)),
      findsNothing,
    );
    await look(tester, Offset.zero);
    await (await write(
      tester,
      const Offset(100, 100),
      const Offset(200, 100),
    )).up();
    await tester.pump(MiniMap.patience);
    await tester.pumpAndSettle();
    expect(opacity(tester), 0);
    await look(tester, const Offset(4000, 0));
    expect(opacity(tester), 1);
    stows.atlasMiniMap.value = false;
    await tester.pump();
    expect(
      find.descendant(of: map, matching: find.byType(AnimatedOpacity)),
      findsNothing,
    );
    expect(state.coreInfo.isCanvas, isTrue);
  });

  testWidgets('one touches a place to go there', (tester) async {
    final state = await openWide(tester);
    final where = place(tester, state);
    const target = Offset(150, 100);
    await tester.tapAt(
      box(tester).localToGlobal(target * where.scale + where.shift),
    );
    await tester.pumpAndSettle();
    expect((seen(tester).center - target).distance, lessThan(80));
    expect(
      state.coreInfo.pages.expand((p) => p.strokes),
      hasLength(2),
      reason: 'touching the map draws nothing',
    );
    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets('the frame is dragged without jumping', (tester) async {
    final state = await openWide(tester);
    final where = place(tester, state);
    final before = seen(tester);
    final frame = where.frame(before);
    // not by its middle
    final from = frame.center + const Offset(4, 3);
    final gesture = await tester.startGesture(box(tester).localToGlobal(from));
    for (var i = 1; i <= 10; i++) {
      await gesture.moveTo(
        box(tester).localToGlobal(from + const Offset(-6, -3) * i.toDouble()),
      );
      await tester.pump(const Duration(milliseconds: 16));
    }
    await gesture.up();
    await tester.pumpAndSettle();
    final moved = seen(tester).center - before.center;
    expect(moved.dx, closeTo(-60 / where.scale, 80));
    expect(moved.dy, closeTo(-30 / where.scale, 80));
    expect(state.coreInfo.pages.expand((p) => p.strokes), hasLength(2));
    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets('it leaves while one writes, and comes back', (tester) async {
    await openWide(tester);
    expect(opacity(tester), 1);
    final pen = await write(
      tester,
      const Offset(6100, 3200),
      const Offset(6300, 3200),
    );
    expect(opacity(tester), 0);
    await pen.up();
    await tester.pump(const Duration(milliseconds: 400));
    expect(opacity(tester), 0, reason: 'between two words it stays away');
    await tester.pump(MiniMap.patience);
    await tester.pumpAndSettle();
    expect(opacity(tester), 1);
  });

  testWidgets('its drawing follows the ink', (tester) async {
    final state = await openWide(tester);
    final page = state.coreInfo.pages.firstWhere((p) => p.isNotEmpty);
    final before = TileDrawing.of(page)!;
    expect(identical(TileDrawing.of(page), before), isTrue, reason: 'kept');
    state.undo();
    state.undo();
    await tester.pump();
    expect(TileBounds.ofPlane(state.coreInfo.pages), isNull);
    expect(TileDrawing.of(page), isNull);
    state.redo();
    await tester.pump();
    expect(TileDrawing.of(page), isNotNull);
    expect(state.widget.newNoteLayout.name, 'canvas');
  });

  test('the frame stays on the map and can be caught', () {
    const size = Size(224, 118);
    final place = MapPlace.fit(const Rect.fromLTRB(0, 0, 8000, 3000), size);
    for (final seen in const [
      Rect.fromLTWH(-90000, 50, 1200, 800),
      Rect.fromLTWH(3000, 90000, 1200, 800),
      Rect.fromLTWH(0, 0, 60000, 40000),
      Rect.fromLTWH(4000, 1000, 10, 10),
    ]) {
      final frame = place.frame(seen);
      expect((Offset.zero & size).expandToInclude(frame), Offset.zero & size);
      expect(frame.width, greaterThanOrEqualTo(18));
      expect(frame.height, greaterThanOrEqualTo(14));
    }
    // what is touched is what was drawn there
    const point = Offset(1234, 567);
    expect(
      (place.toPlane(point * place.scale + place.shift) - point).distance,
      lessThan(.01),
    );
    expect(Matrix4.identity().approxScale, 1);
  });
}
