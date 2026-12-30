import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saber/atlas/canvas/tile.dart';
import 'package:saber/atlas/places.dart';
import 'package:saber/components/canvas/inner_canvas.dart';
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
  setupMockWindowManager();
  setUp(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockStreamHandler(
          const EventChannel('ardoise/stylet'),
          MockStreamHandler.inline(onListen: (_, _) {}),
        );
  });
  FlavorConfig.setup();

  for (final layout in NoteLayout.values) {
    testWidgets('a new note that gets a name does not move, $layout', (
      tester,
    ) async {
      // as wide as a tile: an infinite sheet then begins at its very corner
      tester.view
        ..physicalSize = const Size(1400, 900)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final folder = Directory.systemTemp.createTempSync('atlas-renomme-');
      addTearDown(() => folder.deleteSync(recursive: true));
      Places.instance = Places(directory: folder);
      Pen.currentPen = Pen.fountainPen();
      stows.editorFingerDrawing.value = true;
      await tester.runAsync(
        () => FileManager.init(
          documentsDirectory: folder.path,
          shouldWatchRootDirectory: false,
        ),
      );
      await tester.pumpWidget(
        TranslationProvider(
          child: MaterialApp(
            home: Editor(path: '/Sans titre', newNoteLayout: layout),
          ),
        ),
      );
      final editor = tester.state<EditorState>(find.byType(Editor));
      addTearDown(editor.cancelAutosaveAndMarkSaved);
      Future<void> settle([int times = 8]) async {
        for (var i = 0; i < times; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)),
          );
          await tester.pump(const Duration(milliseconds: 60));
        }
      }

      await settle();
      expect(editor.coreInfo.layout, layout);
      editor.filenameTextEditingController.text = 'Acides';
      editor.renameFile();

      final pen = await tester.startGesture(const Offset(400, 300));
      for (var i = 0; i < 10; i++) {
        await pen.moveBy(const Offset(8, 5));
        await tester.pump(const Duration(milliseconds: 10));
      }
      await pen.up();
      await settle();
      expect(
        editor.coreInfo.pages.expand((page) => page.strokes),
        hasLength(1),
      );
      final before = tester.getTopLeft(find.byType(InnerCanvas).first);
      await tester.pump(const Duration(seconds: 6)); // the name is taken
      await settle();
      expect(editor.coreInfo.filePath, '/Acides');
      expect(tester.getTopLeft(find.byType(InnerCanvas).first), before);
    });
  }
}
