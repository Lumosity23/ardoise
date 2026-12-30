import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_quill/flutter_quill.dart'
    show FlutterQuillLocalizations;
import 'package:flutter_test/flutter_test.dart';
import 'package:golden_screenshot/golden_screenshot.dart';
import 'package:saber/atlas/calc/calc_overlay.dart';
import 'package:saber/atlas/calc/samples.dart';
import 'package:saber/components/toolbar/toolbar.dart';
import 'package:saber/data/file_manager/file_manager.dart';
import 'package:saber/data/flavor_config.dart';
import 'package:saber/data/prefs.dart';
import 'package:saber/data/tools/pen.dart';
import 'package:saber/i18n/strings.g.dart';
import 'package:saber/pages/editor/editor.dart';
import 'package:saber/pages/home/whiteboard.dart';

import 'utils/test_mock_channel_handlers.dart';

void main() {
  setupMockPathProvider();
  setupMockPrinting();
  FlavorConfig.setup();
  setUp(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockStreamHandler(
          const EventChannel('ardoise/stylet'),
          MockStreamHandler.inline(onListen: (_, _) {}),
        );
  });

  Future<void> draw(WidgetTester tester, List<Offset> points) async {
    final pen = await tester.startGesture(points.first);
    for (final point in points.skip(1)) {
      final from = points[points.indexOf(point) - 1];
      for (var i = 1; i <= 8; i++) {
        await pen.moveTo(Offset.lerp(from, point, i / 8)!);
        await tester.pump(const Duration(milliseconds: 5));
      }
    }
    await pen.up();
    await tester.pump(const Duration(milliseconds: 60));
  }

  for (final (name, page) in [
    ('a new note', () => Editor()),
    ('a note with a name', () => Editor(path: '/Calculs')),
    ('the whiteboard', () => const Whiteboard()),
  ]) {
    testGoldens('calculations are found in $name', (tester) async {
      Pen.currentPen = Pen.fountainPen();
      stows.editorFingerDrawing.value = true;
      await tester.runAsync(FileManager.init);
      await tester.runAsync(CalcSamples.instance.load);
      await tester.pumpWidget(
        TranslationProvider(
          child: ScreenshotApp(
            device: GoldenScreenshotDevices.androidTablet.device,
            home: page(),
          ),
        ),
      );
      final editor = tester.state<EditorState>(find.byType(Editor));
      addTearDown(editor.cancelAutosaveAndMarkSaved);
      for (var i = 0; i < 6; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 40)),
        );
        await tester.pump(const Duration(milliseconds: 100));
      }
      final at = tester.getCenter(find.byType(Editor));
      // The whole page is on the screen, so this is large on the page.
      Offset to(double x, double y) => at + Offset(x, y);
      await draw(tester, [at, to(28, 0), to(10, 56)]);
      await draw(tester, [to(60, 18), to(106, 18)]);
      await draw(tester, [to(60, 38), to(106, 38)]);
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 300));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 40)),
        );
      }
      expect(
        editor.coreInfo.pages.expand((page) => page.strokes),
        hasLength(3),
      );
      await tester.pump();
      expect(find.byType(CalcOverlay), findsWidgets);
      expect(find.text('?'), findsOneWidget);
    });
  }

  testWidgets('calculations typed on the keyboard have their results', (
    tester,
  ) async {
    await tester.runAsync(FileManager.init);
    await tester.pumpWidget(
      TranslationProvider(
        child: MaterialApp(
          localizationsDelegates: const [
            ...GlobalMaterialLocalizations.delegates,
            FlutterQuillLocalizations.delegate,
          ],
          home: Editor(path: '/Tapés'),
        ),
      ),
    );
    final editor = tester.state<EditorState>(find.byType(Editor));
    addTearDown(editor.cancelAutosaveAndMarkSaved);
    Future<void> settle() async {
      for (var i = 0; i < 8; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 30)),
        );
        await tester.pump(const Duration(milliseconds: 60));
      }
    }

    await settle();
    tester.widget<Toolbar>(find.byType(Toolbar)).toggleTextEditing();
    await settle();
    Future<void> type(String text) async {
      var typed = '';
      for (final letter in text.split('')) {
        typed += letter;
        tester.testTextInput.updateEditingValue(
          TextEditingValue(
            text: '$typed\n',
            selection: .collapsed(offset: typed.length),
          ),
        );
        await tester.pump(const Duration(milliseconds: 30));
      }
      await settle();
    }

    await type('12+5=');
    final page = editor.coreInfo.pages.first;
    expect(page.quill.controller.document.toPlainText(), '12+5=\n');
    expect(find.text('17'), findsOneWidget);
    await type('12+5=\na = 7\na × 3 =');
    expect(find.text('17'), findsOneWidget);
    expect(find.text('21'), findsOneWidget);
    final first = tester.getCenter(find.text('17'));
    expect(tester.getCenter(find.text('21')).dy, greaterThan(first.dy + 20));
  });
}
