import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saber/atlas/pen/pen_inputs.dart';
import 'package:saber/components/canvas/inner_canvas.dart';
import 'package:saber/data/file_manager/file_manager.dart';
import 'package:saber/data/flavor_config.dart';
import 'package:saber/data/prefs.dart';
import 'package:saber/data/tools/eraser.dart';
import 'package:saber/data/tools/select.dart';
import 'package:saber/pages/editor/editor.dart';

import 'utils/test_mock_channel_handlers.dart';

void main() {
  group('Stylus', () {
    FlavorConfig.setup();
    FileManager.documentsDirectory =
        '$tmpDir/stylus_test/'
        '${FileManager.appRootDirectoryPrefix}';
    stows.editorFingerDrawing.value = false;

    // If you quickly draw, sometimes there's no hover event before the pointer down event
    for (final withHover in [true, false]) {
      testWidgets('Normal input should draw a stroke', (tester) async {
        final editorState = await tester._pumpEditor();
        await tester.pump();
        final page = editorState.coreInfo.pages.first;
        expect(page.strokes, isEmpty);
        await tester._stylusDrag(editorState, withHover);
        expect(page.strokes, hasLength(1));
      });

      // Styluses like the S Pen use a button to trigger the eraser.
      testWidgets('Pressing the stylus button should erase', (tester) async {
        final editorState = await tester._pumpEditor();
        await tester.pump();
        final page = editorState.coreInfo.pages.first;
        await tester._stylusDrag(editorState, withHover);
        expect(page.strokes, hasLength(1));
        await tester._stylusDrag(
          editorState,
          withHover,
          buttons: kSecondaryButton,
        );
        expect(page.strokes, hasLength(0));
      });

      // Atlas: the other button of a graphics tablet's pen.
      testWidgets('The second stylus button should move the page', (
        tester,
      ) async {
        final editorState = await tester._pumpEditor();
        await tester.pump();
        final before = tester.getTopLeft(find.byType(InnerCanvas).first);
        await tester._stylusDrag(
          editorState,
          withHover,
          buttons: kSecondaryStylusButton,
          direction: -1, // the top of the page can't go further down
        );
        await tester.pump();
        expect(editorState.coreInfo.pages.first.strokes, isEmpty);
        expect(
          tester.getTopLeft(find.byType(InnerCanvas).first).dy,
          isNot(before.dy),
        );
      });

      // Styluses like the Noris Digital Jumbo have an eraser on the bottom.
      testWidgets('Inverse stylus should erase', (tester) async {
        final editorState = await tester._pumpEditor();
        await tester.pump();
        final page = editorState.coreInfo.pages.first;
        await tester._stylusDrag(editorState, withHover);
        expect(page.strokes, hasLength(1));
        await tester._stylusDrag(editorState, withHover, kind: .invertedStylus);
        expect(page.strokes, hasLength(0));
      });
    }

    // Atlas
    testWidgets('The double tap does what was chosen', (tester) async {
      final action = stows.atlasPen[PenInput.doubleTap]!;
      addTearDown(() => action.value = .eraser);
      final editorState = await tester._pumpEditor();
      await tester.pump();
      final tool = editorState.currentTool;
      final pen = PenInputs.instance;
      pen.onSignal('doubleTap');
      expect(editorState.currentTool, isA<Eraser>());
      pen.onSignal('doubleTap');
      expect(editorState.currentTool, tool);

      await tester._stylusDrag(editorState, false);
      final page = editorState.coreInfo.pages.first;
      expect(page.strokes, hasLength(1));
      action.value = .undo;
      pen.onSignal('doubleTap');
      expect(page.strokes, isEmpty);
      action.value = .redo;
      pen.onSignal('doubleTap');
      expect(page.strokes, hasLength(1));
    });

    testWidgets('A button that comes as a key acts while it is held', (
      tester,
    ) async {
      final action = stows.atlasPen[PenInput.button1]!;
      addTearDown(() => action.value = .eraser);
      final editorState = await tester._pumpEditor();
      await tester.pump();
      final page = editorState.coreInfo.pages.first;
      final tool = editorState.currentTool;
      final pen = PenInputs.instance;
      await tester._stylusDrag(editorState, false);
      expect(page.strokes, hasLength(1));

      pen.onSignal('+button1');
      await tester._stylusDrag(editorState, false);
      expect(page.strokes, isEmpty);
      expect(editorState.currentTool, isA<Eraser>());
      pen.onSignal('-button1');
      expect(editorState.currentTool, tool);

      // the lasso stays when it took something: it's to be moved
      await tester._stylusDrag(editorState, false);
      action.value = .select;
      pen.onSignal('+button1');
      expect(editorState.currentTool, isA<Select>());
      pen.onSignal('-button1');
      expect(editorState.currentTool, tool);

      // undoing is done once, however long it's held
      action.value = .undo;
      pen.onSignal('+button1');
      expect(page.strokes, isEmpty);
      pen.onSignal('-button1');
      expect(editorState.currentTool, tool);
    });

    testWidgets('A button let go in the middle of a stroke', (tester) async {
      final editorState = await tester._pumpEditor();
      await tester.pump();
      final page = editorState.coreInfo.pages.first;
      final tool = editorState.currentTool;
      final center = tester.getCenter(find.byType(Editor));
      final gesture = await tester.createGesture(kind: .stylus);
      await gesture.down(center);
      await gesture.moveBy(const Offset(20, 20));
      PenInputs.instance.onSignal('+button1');
      expect(editorState.currentTool, tool, reason: 'the stroke goes on');
      await gesture.moveBy(const Offset(20, 20));
      PenInputs.instance.onSignal('-button1');
      await gesture.up();
      expect(page.strokes, hasLength(1));
      expect(editorState.currentTool, tool);
    });
  });
}

extension on WidgetTester {
  Future<EditorState> _pumpEditor() async {
    await pumpWidget(MaterialApp(home: Editor(path: '/stylus-test')));
    return state<EditorState>(find.byType(Editor));
  }

  /// Similar to [timedDragFrom] but with support for [PointerDeviceKind].
  // TODO(adil192): Submit PRs to Flutter:
  //                - Add [PointerDeviceKind] to [timedDragFrom]
  //                - Add [buttons] to [TestPointer.hover]
  Future<void> _stylusDrag(
    EditorState editorState,
    bool withHover, {
    PointerDeviceKind kind = .stylus,
    int buttons = kPrimaryButton,
    double direction = 1,
  }) async {
    final center = getCenter(find.byType(Editor));
    final gesture = await createGesture(kind: kind, buttons: buttons);

    if (withHover) {
      await gesture.moveTo(center);
      if (buttons == kSecondaryButton) {
        // Right now, [TestPointer.hover] doesn't pass through [buttons],
        // so fake it until that gets fixed in Flutter.
        PenInputs.instance.onPointer(
          PointerHoverEvent(kind: kind, position: center, buttons: buttons),
        );
      }
    }

    await gesture.down(center);
    for (var i = 0; i < 10; ++i) {
      await gesture.moveBy(
        Offset(i / 2, i / 2) * direction,
        timeStamp: Duration(seconds: i),
      );
    }
    await gesture.up(timeStamp: const Duration(seconds: 10));
  }
}
