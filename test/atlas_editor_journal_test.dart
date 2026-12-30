import 'package:flutter_test/flutter_test.dart';
import 'package:golden_screenshot/golden_screenshot.dart';
import 'package:saber/atlas/stroke_journal.dart';
import 'package:saber/data/file_manager/file_manager.dart';
import 'package:saber/data/flavor_config.dart';
import 'package:saber/i18n/strings.g.dart';
import 'package:saber/pages/editor/editor.dart';

import 'editor_undo_redo_test.dart' show drawOnEditor;
import 'utils/test_mock_channel_handlers.dart';

void main() {
  testGoldens('Atlas: drawing, undoing and redoing are journaled', (
    tester,
  ) async {
    TestWidgetsFlutterBinding.ensureInitialized();
    setupMockPathProvider();
    setupMockPrinting();
    FlavorConfig.setup();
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

    final journal = editor.coreInfo.atlas.journal;
    List<JournalOpKind> kinds() => [for (final op in journal.ops) op.kind];
    Set<String> visible() => {
      for (final stroke in editor.coreInfo.pages.first.strokes) stroke.id,
    };

    await drawOnEditor(tester);
    await tester.pump();
    expect(kinds(), [JournalOpKind.add]);
    expect(journal.replay(), visible());

    editor.undo();
    await tester.pump();
    expect(kinds(), [JournalOpKind.add, JournalOpKind.erase]);
    expect(journal.replay(), isEmpty);
    expect(editor.coreInfo.atlas.erasedStrokes, hasLength(1));

    editor.redo();
    await tester.pump();
    expect(kinds(), [
      JournalOpKind.add,
      JournalOpKind.erase,
      JournalOpKind.restore,
    ]);
    expect(journal.replay(), visible());
    expect(editor.coreInfo.atlas.erasedStrokes, isEmpty);
  });
}
