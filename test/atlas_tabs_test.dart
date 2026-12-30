import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saber/atlas/search/note_search.dart';
import 'package:saber/atlas/tabs/note_strip.dart';
import 'package:saber/atlas/tabs/notes_page.dart';
import 'package:saber/atlas/tabs/open_notes.dart';
import 'package:saber/atlas/ui/ardoise_theme.dart';
import 'package:saber/components/toolbar/toolbar.dart';
import 'package:saber/data/editor/editor_core_info.dart';
import 'package:saber/data/file_manager/file_manager.dart';
import 'package:saber/data/flavor_config.dart';
import 'package:saber/data/prefs.dart';
import 'package:saber/i18n/strings.g.dart';
import 'package:saber/pages/editor/editor.dart';

import 'utils/test_mock_channel_handlers.dart';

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
    stows.atlasOpenNotes.value = [];
    stows.atlasNotePair.value = [];
    stows.editorToolbarAlignment.value = .left;
    stows.atlasToolbarPlace.value = 0;
  });

  group('the list of the open notes', () {
    test('keeps the order, once each, and not too many', () {
      for (final path in ['/a', '/b', '/a']) {
        OpenNotes.add(path);
      }
      expect(OpenNotes.paths, ['/a', '/b']);
      for (var i = 0; i < OpenNotes.most; i++) {
        OpenNotes.add('/$i');
      }
      expect(OpenNotes.paths, hasLength(OpenNotes.most));
      expect(OpenNotes.paths.last, '/${OpenNotes.most - 1}');
    });

    test('follows a note that is renamed', () {
      stows.atlasOpenNotes.value = ['/a', '/b', '/c'];
      OpenNotes.renamed('/b', '/d');
      expect(OpenNotes.paths, ['/a', '/d', '/c']);
      OpenNotes.renamed('/a', '/c');
      expect(OpenNotes.paths, ['/c', '/d']);
    });

    test('knows which one comes next', () {
      stows.atlasOpenNotes.value = ['/a', '/b', '/c'];
      expect(OpenNotes.nextTo('/a'), '/b');
      expect(OpenNotes.nextTo('/c'), '/b');
      stows.atlasOpenNotes.value = ['/a'];
      expect(OpenNotes.nextTo('/a'), isNull);
    });
  });

  Future<void> show(WidgetTester tester, Widget home, {Size? size}) async {
    tester.view.physicalSize = size ?? const Size(1280, 780);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      TranslationProvider(
        child: MaterialApp(theme: ArdoiseTheme.of(.light, .linux), home: home),
      ),
    );
    await tester.pumpAndSettle();
  }

  EditorState editor(WidgetTester tester) =>
      tester.state<EditorState>(find.byType(Editor));

  /// Writes notes on the disk, for real.
  Future<void> write(WidgetTester tester, List<String> paths) =>
      tester.runAsync(() async {
        for (final path in paths) {
          final (bytes, _) = EditorCoreInfo(
            filePath: path,
            layout: .canvas,
          ).saveToBinary(currentPageIndex: 0);
          await FileManager.writeFile('$path.sbn2', bytes, awaitWrite: true);
        }
      });

  /// Waits for the note at [path] to be read.
  Future<void> read(WidgetTester tester, String path) async {
    const moment = Duration(milliseconds: 20);
    for (var i = 0; i < 100; i++) {
      await tester.runAsync(() => Future<void>.delayed(moment));
      await tester.pump(moment);
      if (find.byType(Editor).evaluate().isEmpty) continue;
      if (editor(tester).coreInfo.filePath != path) continue;
      await tester.pumpAndSettle();
      return;
    }
    fail('$path was never read');
  }

  testWidgets('one goes from a note to another, and closes them', (
    tester,
  ) async {
    await write(tester, ['/Un', '/Deux']);
    stows.atlasOpenNotes.value = ['/Deux', '/Perdue'];
    await show(tester, const NotesPage(path: '/Un'));
    await read(tester, '/Un');
    expect(OpenNotes.paths, ['/Deux', '/Un'], reason: 'the lost one is gone');

    await tester.tap(find.text('Deux'));
    await read(tester, '/Deux');
    expect(find.text('Un'), findsOneWidget);

    // the shortcuts are those of the note on the screen
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    expect(find.byType(NoteSearchBar), findsOneWidget);

    await tester.tap(find.byTooltip('Fermer l’onglet'));
    await read(tester, '/Un');
    expect(OpenNotes.paths, ['/Un']);
  });

  testWidgets('a note closed before it is read breaks nothing', (tester) async {
    await write(tester, ['/Lente', '/Autre']);
    await tester.pumpWidget(
      TranslationProvider(
        child: const MaterialApp(home: NotesPage(path: '/Lente')),
      ),
    );
    tester.state<NotesPageState>(find.byType(NotesPage)).show('/Autre');
    await read(tester, '/Autre');
    tester.state<NotesPageState>(find.byType(NotesPage)).show('/Lente');
    await read(tester, '/Lente');
    expect(tester.takeException(), isNull);
  });

  testWidgets('a note alone has no tab to close', (tester) async {
    await show(tester, Editor(path: '/Seule'));
    expect(find.byType(NoteStrip), findsOneWidget);
    expect(find.byTooltip('Fermer l’onglet'), findsNothing);
    expect(OpenNotes.paths, isEmpty);
  });

  testWidgets('a name that is not possible fits in the tab', (tester) async {
    await show(tester, Editor(path: '/Nom'));
    final field = find.byType(TextFormField);
    await tester.enterText(field, 'a/b');
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text(FileManager.validateFilename('a/b')!), findsOneWidget);
    await tester.enterText(field, 'Nom');
    await tester.pumpAndSettle(const Duration(seconds: 6));
  });

  group('the tools', () {
    final grip = find.byTooltip('Déplacer les outils');

    testWidgets('stick to the side they are dragged to', (tester) async {
      await show(tester, Editor(path: '/Outils', newNoteLayout: .canvas));
      final area = tester.getRect(find.byType(Toolbar));
      expect(tester.getCenter(grip).dx, lessThan(area.left + 40));
      for (final (side, to) in [
        (AxisDirection.right, area.centerRight - const Offset(5, 0)),
        (AxisDirection.down, area.bottomCenter - const Offset(0, 5)),
        (AxisDirection.up, area.topCenter + const Offset(0, 5)),
        (AxisDirection.left, area.centerLeft + const Offset(5, 0)),
      ]) {
        final from = tester.getCenter(grip);
        final gesture = await tester.startGesture(from);
        for (var i = 1; i <= 20; i++) {
          await gesture.moveTo(Offset.lerp(from, to, i / 20)!);
          await tester.pump();
        }
        await gesture.up();
        await tester.pumpAndSettle();
        expect(stows.editorToolbarAlignment.value, side);
        expect(area.contains(tester.getCenter(grip)), isTrue);
      }
    });

    for (final side in AxisDirection.values) {
      for (final size in const [Size(1280, 780), Size(400, 700)]) {
        testWidgets('all fit (${side.name}, ${size.width.round()} wide)', (
          tester,
        ) async {
          stows.editorToolbarAlignment.value = side;
          await show(
            tester,
            Editor(path: '/Outils2', newNoteLayout: .canvas),
            size: size,
          );
          final area = Offset.zero & size;
          for (final tooltip in [
            'Autres outils',
            t.editor.toolbar.export,
            t.editor.toolbar.toggleColors,
          ]) {
            await tester.tap(find.byTooltip(tooltip));
            await tester.pumpAndSettle();
            expect(tester.takeException(), isNull);
          }
          for (final button in [
            grip,
            find.byTooltip('Autres outils'),
            find.byIcon(Icons.undo),
          ]) {
            expect(area.contains(tester.getCenter(button)), isTrue);
          }
        });
      }
    }

    testWidgets('open one panel at a time', (tester) async {
      await show(tester, Editor(path: '/Outils3', newNoteLayout: .canvas));
      final photo = find.byTooltip(t.editor.toolbar.photo).hitTestable();
      expect(photo, findsNothing);
      await tester.tap(find.byTooltip('Autres outils'));
      await tester.pumpAndSettle();
      expect(photo, findsOneWidget);
      await tester.tap(find.byTooltip(t.editor.toolbar.toggleColors));
      await tester.pumpAndSettle();
      expect(photo, findsNothing);
      expect(
        find.byTooltip(t.editor.colors.black).hitTestable(),
        findsOneWidget,
      );
    });
  });
}
