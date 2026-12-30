import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saber/atlas/canvas/tile.dart';
import 'package:saber/atlas/ui/ardoise_theme.dart';
import 'package:saber/components/canvas/canvas_gesture_detector.dart';
import 'package:saber/components/canvas/interactive_canvas.dart';
import 'package:saber/data/editor/editor_core_info.dart';
import 'package:saber/data/extensions/matrix4_extensions.dart';
import 'package:saber/data/file_manager/file_manager.dart';
import 'package:saber/data/flavor_config.dart';
import 'package:saber/data/prefs.dart';
import 'package:saber/data/tools/eraser.dart';
import 'package:saber/i18n/strings.g.dart';
import 'package:saber/pages/editor/editor.dart';

import 'utils/test_mock_channel_handlers.dart';

/// Hands as they are: the fingers of a pinch neither land nor leave together,
/// and a palm rests on the screen while the pen writes.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setupMockPathProvider();
  setupMockPrinting();
  setupMockWindowManager();
  FlavorConfig.setup();
  setUpAll(FileManager.init);
  setUp(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockStreamHandler(
          const EventChannel('ardoise/stylet'),
          MockStreamHandler.inline(onListen: (_, _) {}),
        );
    stows.editorFingerDrawing.value = true;
    stows.lastZoomLock.value = false;
  });

  const phone = Size(400, 860), tablet = Size(1280, 800);

  /// How often a screen says where the fingers are.
  const frame = Duration(milliseconds: 16);

  /// The time of the hand: speeds are computed from it.
  var now = Duration.zero;
  Future<void> wait(WidgetTester tester, Duration duration) {
    now += duration;
    return tester.pump(duration);
  }

  Future<TestGesture> down(
    WidgetTester tester,
    Offset at,
    int pointer,
    PointerDeviceKind kind,
  ) async {
    final gesture = await tester.createGesture(pointer: pointer, kind: kind);
    await gesture.down(at, timeStamp: now);
    await wait(tester, frame);
    return gesture;
  }

  var notes = 0;
  Future<EditorState> open(
    WidgetTester tester,
    Size size, {
    NoteLayout layout = .canvas,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final path = '/pincement${notes++}';
    await tester.runAsync(() async {
      final (bytes, _) = EditorCoreInfo(
        filePath: path,
        layout: layout,
      ).saveToBinary(currentPageIndex: 0);
      await FileManager.writeFile('$path.sbn2', bytes, awaitWrite: true);
    });
    await tester.pumpWidget(
      TranslationProvider(
        child: MaterialApp(
          theme: ArdoiseTheme.of(
            .light,
            .android,
          ).copyWith(splashFactory: NoSplash.splashFactory),
          home: Editor(path: path),
        ),
      ),
    );
    final state = tester.state<EditorState>(find.byType(Editor));
    for (var i = 0; i < 100 && state.coreInfo.filePath != path; i++) {
      await tester.runAsync(() => Future<void>.delayed(frame));
      await tester.pump(frame);
    }
    expect(state.coreInfo.filePath, path);
    await tester.pumpAndSettle();
    addTearDown(state.cancelAutosaveAndMarkSaved);
    return state;
  }

  int strokes(EditorState state) =>
      state.coreInfo.pages.fold(0, (sum, page) => sum + page.strokes.length);

  Matrix4 view(WidgetTester tester) => tester
      .widget<InteractiveCanvasViewer>(find.byType(InteractiveCanvasViewer))
      .transformationController!
      .value;
  double scale(WidgetTester tester) => view(tester).approxScale;
  Offset origin(WidgetTester tester) {
    final translation = view(tester).getTranslation();
    return Offset(translation.x, translation.y);
  }

  Future<void> move(
    WidgetTester tester,
    TestGesture pointer,
    Offset by, {
    int steps = 6,
  }) async {
    for (var i = 0; i < steps; i++) {
      await pointer.moveBy(by / steps.toDouble(), timeStamp: now);
      await wait(tester, frame);
    }
  }

  /// Lets everything stop, but the autosave: here, nothing gets written.
  Future<void> rest(WidgetTester tester) async {
    for (var i = 0; i < 20; i++) {
      await wait(tester, const Duration(milliseconds: 50));
    }
    tester.state<EditorState>(find.byType(Editor)).cancelAutosaveAndMarkSaved();
    await wait(tester, const Duration(seconds: 6)); // the zoom's buttons
    await wait(tester, const Duration(seconds: 1));
  }

  Future<void> writeWith(
    WidgetTester tester,
    PointerDeviceKind kind,
    Offset from,
  ) async {
    final pen = await down(tester, from, 50, kind);
    await move(tester, pen, const Offset(90, 30));
    await pen.up(timeStamp: now);
    await rest(tester);
  }

  /// One finger after the other, as a hand does.
  Future<void> pinch(
    WidgetTester tester,
    Offset center, {
    double from = 40,
    double to = 120,
    double wander = 0,
    double linger = 6,
  }) async {
    final first = await down(tester, center - Offset(from, 0), 100, .touch);
    if (wander > 0) await move(tester, first, Offset(0, wander), steps: 3);
    final second = await down(tester, center + Offset(from, 0), 101, .touch);
    const steps = 10;
    for (var i = 0; i < steps; i++) {
      await move(tester, first, Offset((from - to) / steps, 0), steps: 1);
      await move(tester, second, Offset((to - from) / steps, 0), steps: 1);
    }
    await wait(tester, frame * 6);
    await first.up(timeStamp: now);
    await wait(tester, frame * 2);
    if (linger > 0) await move(tester, second, Offset(linger, linger));
    await wait(tester, frame * 6);
    await second.up(timeStamp: now);
    await rest(tester);
  }

  for (final (name, size) in [('phone', phone), ('tablet', tablet)]) {
    final center = size.center(.zero) + const Offset(30, 0);
    for (final layout in NoteLayout.values) {
      group('$name, ${layout.name}:', () {
        for (final draws in [true, false]) {
          testWidgets('a pinch zooms where the fingers are and writes nothing, '
              'fingers ${draws ? 'draw' : 'only move'}', (tester) async {
            final state = await open(tester, size, layout: layout);
            await writeWith(tester, .touch, center - const Offset(60, 150));
            expect(strokes(state), 1);
            stows.editorFingerDrawing.value = draws;
            final before = scale(tester);
            await pinch(tester, center, wander: 30);
            expect(scale(tester), greaterThan(before * 1.8));
            expect(strokes(state), 1, reason: 'no more, no less ink');
            await pinch(tester, center, from: 150, to: 40);
            expect(scale(tester), lessThan(before * 1.5));
            expect(strokes(state), 1, reason: 'no more, no less ink');
            expect(tester.takeException(), isNull);
          });
        }

        testWidgets('the palm neither moves the sheet nor cuts the pen', (
          tester,
        ) async {
          final state = await open(tester, size, layout: layout);
          await writeWith(tester, .stylus, center - const Offset(60, 150));
          expect(strokes(state), 1);
          expect(stows.editorFingerDrawing.value, isFalse);
          final before = view(tester).clone();

          // the palm lands while the pen writes
          final pen = await down(
            tester,
            center - const Offset(60, 60),
            60,
            .stylus,
          );
          await move(tester, pen, const Offset(40, 10));
          final palm = await down(
            tester,
            center + const Offset(80, 90),
            61,
            .touch,
          );
          final wrist = await down(
            tester,
            center + const Offset(80, 150),
            62,
            .touch,
          );
          for (var i = 0; i < 6; i++) {
            await move(tester, pen, const Offset(8, 2), steps: 1);
            await move(tester, palm, const Offset(1, 1), steps: 1);
          }
          await pen.up(timeStamp: now);
          await wait(tester, frame);
          expect(strokes(state), 2);

          // and it is still there for the next word
          final next = await down(
            tester,
            center - const Offset(60, 20),
            63,
            .stylus,
          );
          await move(tester, next, const Offset(60, 10));
          await next.up(timeStamp: now);
          await palm.up(timeStamp: now);
          await wrist.up(timeStamp: now);
          await rest(tester);
          expect(strokes(state), 3);
          expect(view(tester), before);
          expect(tester.takeException(), isNull);
        });

        testWidgets('the palm may land before the pen', (tester) async {
          final state = await open(tester, size, layout: layout);
          await writeWith(tester, .stylus, center - const Offset(60, 150));
          final before = view(tester).clone();
          final palm = await down(
            tester,
            center + const Offset(80, 90),
            61,
            .touch,
          );
          final wrist = await down(
            tester,
            center + const Offset(80, 150),
            62,
            .touch,
          );
          await move(tester, palm, const Offset(3, 3));
          await writeWith(tester, .stylus, center - const Offset(60, 60));
          expect(strokes(state), 2);
          expect(view(tester), before);
          await palm.up(timeStamp: now);
          await wrist.up(timeStamp: now);
          await rest(tester);

          // then the hand zooms again
          await pinch(tester, center);
          expect(scale(tester), greaterThan(before.approxScale * 1.8));
          expect(strokes(state), 2);
          expect(tester.takeException(), isNull);
        });
      });
    }

    testWidgets('$name: the point between the fingers stays there', (
      tester,
    ) async {
      await open(tester, size);
      stows.editorFingerDrawing.value = false;
      final area = tester.getTopLeft(find.byType(CanvasGestureDetector));
      final here = center - area;
      final before = (here - origin(tester)) / scale(tester);
      await pinch(tester, center, linger: 0);
      final after = (here - origin(tester)) / scale(tester);
      expect((after - before).distance * scale(tester), lessThan(16));
    });

    testWidgets('$name: the zoom has ends, and can be locked', (tester) async {
      await open(tester, size);
      stows.editorFingerDrawing.value = false;
      for (var i = 0; i < 6; i++) {
        await pinch(tester, center, from: 20, to: 150);
      }
      expect(scale(tester), closeTo(CanvasGestureDetector.kMaxScale, .01));
      for (var i = 0; i < 6; i++) {
        await pinch(tester, center, from: 150, to: 20);
      }
      expect(scale(tester), closeTo(CanvasGestureDetector.kMinPlaneScale, .01));
      stows.lastZoomLock.value = true;
      await tester.pumpWidget(const SizedBox());
      await open(tester, size);
      final locked = scale(tester);
      await pinch(tester, center);
      expect(scale(tester), closeTo(locked, .001));
    });
  }

  testWidgets('what one finger wrote before a second one touches the screen '
      'is kept, and redo too', (tester) async {
    final state = await open(tester, phone);
    final finger = await down(tester, const Offset(120, 300), 70, .touch);
    await move(tester, finger, const Offset(150, 60), steps: 40);
    final other = await down(tester, const Offset(300, 700), 71, .touch);
    await move(tester, other, const Offset(0, 30));
    await finger.up(timeStamp: now);
    await other.up(timeStamp: now);
    await rest(tester);
    expect(strokes(state), 1);

    state.undo();
    await rest(tester);
    expect(strokes(state), 0);
    await pinch(tester, const Offset(200, 500), wander: 30);
    expect(state.history.canRedo, isTrue);
    state.redo();
    await rest(tester);
    expect(strokes(state), 1);
  });

  testWidgets('a pinch erases nothing', (tester) async {
    final state = await open(tester, phone);
    const ink = Offset(120, 400);
    await writeWith(tester, .touch, ink);
    expect(strokes(state), 1);
    state.currentTool = Eraser();
    await tester.pump();
    // the first finger goes over the ink
    await pinch(tester, ink + const Offset(90, 0), from: 60, wander: 40);
    expect(strokes(state), 1);
    // whereas one finger alone does
    final finger = await down(tester, const Offset(20, 500), 80, .touch);
    await finger.up(timeStamp: now);
    expect(state.history.canUndo, isTrue);
  });
}
