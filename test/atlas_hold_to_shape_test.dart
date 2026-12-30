import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:golden_screenshot/golden_screenshot.dart';
import 'package:saber/atlas/shapes/hold_to_shape.dart';
import 'package:saber/data/file_manager/file_manager.dart';
import 'package:saber/data/flavor_config.dart';
import 'package:saber/data/prefs.dart';
import 'package:saber/data/tools/pen.dart';
import 'package:saber/i18n/strings.g.dart';
import 'package:saber/pages/editor/editor.dart';

import 'utils/test_mock_channel_handlers.dart';

void main() {
  setupMockPathProvider();
  setupMockPrinting();
  FlavorConfig.setup();

  Future<EditorState> open(WidgetTester tester) async {
    Pen.currentPen = Pen.fountainPen();
    stows.editorFingerDrawing.value = true;
    await tester.runAsync(FileManager.init);
    await tester.pumpWidget(
      TranslationProvider(
        child: ScreenshotApp(
          device: GoldenScreenshotDevices.androidPhone.device,
          home: Editor(),
        ),
      ),
    );
    final editor = tester.state<EditorState>(find.byType(Editor));
    addTearDown(editor.cancelAutosaveAndMarkSaved);
    // The page is only laid out a few frames later.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    return editor;
  }

  /// Three sides of a square, then back to the start.
  Future<TestGesture> drawSquare(WidgetTester tester) async {
    final start = tester.getCenter(find.byType(Editor));
    final pen = await tester.startGesture(start);
    var at = Offset.zero;
    for (final side in const [
      Offset(60, 2),
      Offset(-1, 59),
      Offset(-60, 1),
      Offset(2, -58),
    ]) {
      for (var i = 0; i < 20; i++) {
        at += side / 20;
        await pen.moveTo(start + at);
        await tester.pump(const Duration(milliseconds: 5));
      }
    }
    return pen;
  }

  testGoldens('keeping the pen still makes a shape, undo gives it back', (
    tester,
  ) async {
    final editor = await open(tester);
    final pen = await drawSquare(tester);
    await tester.pump(
      HoldToShape.holdDuration + const Duration(milliseconds: 9),
    );
    await pen.up();
    await tester.pump();

    final strokes = editor.coreInfo.pages.first.strokes;
    expect(strokes, hasLength(1));
    final shape = strokes.single;
    // Every point is on one of four sides, level or upright.
    final bounds = shape.path.fold(
      shape.path.first & Size.zero,
      (box, p) => box.expandToInclude(p & Size.zero),
    );
    for (final p in shape.path) {
      final toSide = [
        p.dx - bounds.left,
        bounds.right - p.dx,
        p.dy - bounds.top,
        bounds.bottom - p.dy,
      ].reduce((a, b) => a < b ? a : b);
      expect(toSide, lessThan(0.01));
    }

    editor.undo();
    await tester.pump();
    expect(strokes.single, isNot(same(shape)), reason: 'the drawing is back');
    editor.undo();
    await tester.pump();
    expect(strokes, isEmpty);
    editor
      ..redo()
      ..redo();
    await tester.pump();
    expect(strokes.single, same(shape));
  });

  testGoldens('a stroke lifted at once is left alone', (tester) async {
    final editor = await open(tester);
    final pen = await drawSquare(tester);
    await tester.pump(const Duration(milliseconds: 200));
    await pen.up();
    await tester.pump(const Duration(seconds: 1));
    final stroke = editor.coreInfo.pages.first.strokes.single;
    expect(stroke.path.length, greaterThan(60));
    editor.undo();
    expect(editor.coreInfo.pages.first.strokes, isEmpty);
  });

  testGoldens('can be turned off', (tester) async {
    addTearDown(() => stows.atlasHoldToShape.value = true);
    final editor = await open(tester);
    stows.atlasHoldToShape.value = false;
    final pen = await drawSquare(tester);
    await tester.pump(const Duration(seconds: 1));
    await pen.up();
    await tester.pump();
    editor.undo();
    expect(editor.coreInfo.pages.first.strokes, isEmpty);
  });
}
