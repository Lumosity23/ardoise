import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keybinder/keybinder.dart';
import 'package:perfect_freehand/perfect_freehand.dart';
import 'package:saber/atlas/accueil/accueil.dart';
import 'package:saber/atlas/canvas/sheet_days.dart';
import 'package:saber/atlas/canvas/tile.dart';
import 'package:saber/atlas/files/course_folders.dart';
import 'package:saber/atlas/places.dart';
import 'package:saber/atlas/stroke_journal.dart';
import 'package:saber/atlas/tabs/notes_page.dart';
import 'package:saber/atlas/ui/ardoise_theme.dart';
import 'package:saber/components/canvas/_stroke.dart';
import 'package:saber/components/canvas/canvas_gesture_detector.dart';
import 'package:saber/components/canvas/interactive_canvas.dart';
import 'package:saber/data/editor/editor_core_info.dart';
import 'package:saber/data/editor/page.dart';
import 'package:saber/data/file_manager/file_manager.dart';
import 'package:saber/data/flavor_config.dart';
import 'package:saber/data/prefs.dart';
import 'package:saber/data/routes.dart';
import 'package:saber/data/tools/stroke_properties.dart';
import 'package:saber/i18n/strings.g.dart';
import 'package:saber/pages/editor/editor.dart';
import 'package:sbn/has_size.dart';

import 'utils/test_mock_channel_handlers.dart';

/// Writes on an infinite sheet, on the days one wants.
class _Writer {
  new(String path) : note = EditorCoreInfo(filePath: path, layout: .canvas);
  final EditorCoreInfo note;
  final ops = <JournalOp>[];

  void stroke(Offset at, DateTime when, [List<Offset>? shape]) {
    final tile = TileCoord.containing(at);
    final page = note.pages.firstWhere(
      (page) => page.tile == tile,
      orElse: () {
        final page = EditorPage(tile: tile);
        note.pages.add(page);
        return page;
      },
    );
    final stroke =
        Stroke(
          color: Colors.black,
          pressureEnabled: false,
          options: StrokeOptions(size: 2),
          pageIndex: note.pages.indexOf(page),
          page: HasSize(page.size),
          toolId: .fountainPen,
        )..addPoints([
          for (final point
              in shape ??
                  [
                    for (var i = 0; i < 5; i++)
                      Offset(i * 4, i.isEven ? 0 : 14),
                  ])
            at - tile.origin + point,
        ]);
    page.insertStroke(stroke);
    ops.add(op(stroke.id, when, .add));
  }

  JournalOp op(String stroke, DateTime when, JournalOpKind kind) => JournalOp(
    id: newAtlasId(),
    timestamp: when.millisecondsSinceEpoch,
    device: 'pc',
    kind: kind,
    strokeId: stroke,
    pageIndex: 0,
  );

  /// Ten lines of ten words, from [corner].
  void lesson(Offset corner, DateTime when, {int lines = 10}) {
    for (var line = 0; line < lines; line++) {
      for (var word = 0; word < 10; word++) {
        stroke(
          corner + Offset(word * 40, line * 60),
          when.add(Duration(minutes: line, seconds: word)),
        );
      }
    }
  }

  /// `# ` and a few letters.
  void title(Offset at, DateTime when) {
    List<Offset> line(double x0, double y0, double x1, double y1) => [
      for (var i = 0; i <= 8; i++)
        Offset.lerp(Offset(x0, y0), Offset(x1, y1), i / 8)!,
    ];
    for (final shape in [
      line(10, 0, 6, 30),
      line(22, 0, 18, 30),
      line(0, 10, 30, 10),
      line(-2, 20, 28, 20),
      for (var letter = 0; letter < 6; letter++)
        line(60.0 + letter * 17, 0, 62.0 + letter * 17, 28),
    ]) {
      stroke(at, when, shape);
    }
  }

  SheetDays read() => SheetDays(StrokeJournal(ops), note.pages);

  Future<void> save() async {
    note.atlas.load(
      pages: note.pages,
      savedJournal: StrokeJournal(ops),
      erased: const [],
      baseline: false,
    );
    final (bytes, _) = note.saveToBinary(currentPageIndex: 0);
    await FileManager.writeFile(
      note.filePath + Editor.extension,
      bytes,
      awaitWrite: true,
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setupMockPathProvider();
  setupMockPrinting();
  setupMockWindowManager();
  FlavorConfig.setup();
  late Directory notes;
  setUpAll(() async {
    notes = Directory.systemTemp.createTempSync('atlas-jours-');
    await FileManager.init(
      documentsDirectory: notes.path,
      shouldWatchRootDirectory: false,
    );
    StrokeOptionsExtension.setDefaults();
  });
  tearDownAll(() => notes.deleteSync(recursive: true));
  setUp(() {
    Keybinder.dispose();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockStreamHandler(
          const EventChannel('ardoise/stylet'),
          MockStreamHandler.inline(onListen: (_, _) {}),
        );
    stows.atlasOpenNotes.value = [];
    stows.autosaveDelay.value = -1;
    stows.lastTool.value = .fountainPen;
    Places.instance = Places();
  });

  final monday = DateTime(2027, 2, 1, 8, 30);
  final thursday = DateTime(2027, 2, 4, 10, 45);

  group('the days of a sheet', () {
    test('are found without anyone marking them', () {
      final writer = _Writer('/A')
        ..lesson(const Offset(100, 100), monday)
        ..lesson(const Offset(100, 3000), thursday);
      final days = writer.read().days();
      expect(
        [for (final day in days) day.day],
        [DateTime(2027, 2), DateTime(2027, 2, 4)],
      );
      expect(days.last.place.dx, closeTo(100, 6));
      expect(days.last.place.dy, closeTo(3000, 6));
      expect(writer.read().beginningOf(thursday), days.last.place);
      expect(writer.read().beginningOf(DateTime(2027, 2, 2)), isNull);
    });

    test('are not made by a word added in an old lesson', () {
      final writer = _Writer('/A')
        ..lesson(const Offset(100, 100), monday)
        ..stroke(const Offset(300, 200), DateTime(2027, 2, 2, 20))
        ..lesson(const Offset(100, 3000), thursday);
      expect(writer.read().days(), hasLength(2));
    });

    test('stay the same when a lesson is moved', () {
      final writer = _Writer('/A')..lesson(const Offset(100, 100), monday);
      final before = [...writer.ops];
      // what the journal says of a selection that is dragged
      final later = DateTime(2027, 3, 1, 12);
      final moved = _Writer('/B')..lesson(const Offset(900, 5000), later);
      moved.ops
        ..clear()
        ..addAll(before)
        ..addAll([
          for (final old in before) writer.op(old.strokeId, later, .erase),
        ])
        ..addAll([
          for (final page in moved.note.pages)
            for (final stroke in page.strokes)
              writer.op(stroke.id, later, .add),
        ]);
      final days = moved.read().days();
      expect([for (final day in days) day.day], [DateTime(2027, 2)]);
      expect(days.single.place.dy, closeTo(5000, 6));
    });

    test('have the titles written on them', () async {
      final writer = _Writer('/A')
        ..title(const Offset(100, 100), monday)
        ..lesson(const Offset(100, 200), monday)
        ..title(const Offset(100, 3000), thursday);
      final sheet = writer.read();
      final titles = await sheet.findTitles();
      expect([for (final day in sheet.days(titles)) day.titles.length], [1, 1]);
      expect(sheet.days(titles).last.titles.single.sign.top, closeTo(3000, 6));
    });

    test('an empty sheet has none', () {
      final sheet = _Writer('/A').read();
      expect(sheet.days(), isEmpty);
      expect(sheet.whereToGoOn(const Size(800, 600)), isNull);
    });
  });

  group('a large sheet', () {
    Future<void> settle(WidgetTester tester, bool Function() isReady) async {
      const moment = Duration(milliseconds: 20);
      for (var i = 0; i < 100; i++) {
        await tester.runAsync(() => Future<void>.delayed(moment));
        await tester.pump(moment);
        if (!isReady()) continue;
        return tester.pumpAndSettle().then((_) {});
      }
      fail('It never came');
    }

    /// What is on the screen, in the coordinates of the plane.
    Rect seen(WidgetTester tester) {
      final sheet = find.byType(CanvasGestureDetector);
      final view = tester
          .widget<InteractiveCanvasViewer>(find.byType(InteractiveCanvasViewer))
          .transformationController!;
      return Rect.fromPoints(
        view.toScene(Offset.zero),
        view.toScene(tester.getSize(sheet).bottomRight(Offset.zero)),
      );
    }

    Future<void> open(WidgetTester tester, String path, {String? at}) async {
      tester.view.physicalSize = const Size(1200, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.runAsync(
        () =>
            (_Writer(path)
                  ..lesson(const Offset(100, 100), monday)
                  ..lesson(const Offset(100, 4000), thursday))
                .save(),
      );
      await tester.pumpWidget(
        TranslationProvider(
          child: MaterialApp(
            theme: ArdoiseTheme.of(.light, .linux),
            home: NotesPage(path: path, at: at),
          ),
        ),
      );
      await settle(
        tester,
        () => tester
            .stateList<EditorState>(find.byType(Editor))
            .any((state) => state.path == path && state.coreInfo.isNotEmpty),
      );
    }

    testWidgets('opens where the writing stopped', (tester) async {
      await open(tester, '/Suite');
      const last = Offset(100 + 9 * 40, 4000 + 9 * 60);
      expect(seen(tester).contains(last), isTrue, reason: '${seen(tester)}');
      expect(seen(tester).contains(const Offset(100, 4540)), isTrue);
      expect(seen(tester).bottom - last.dy, greaterThan(150));
    });

    testWidgets('opens at the lesson of a day', (tester) async {
      await open(
        tester,
        '/Jour',
        at: Uri.parse(RoutePaths.editOn('/Jour', monday)).queryParameters['at'],
      );
      expect(seen(tester).contains(const Offset(100, 100)), isTrue);
      expect(seen(tester).contains(const Offset(100, 4000)), isFalse);
    });

    testWidgets('has its days in a list, to go back to one', (tester) async {
      await open(tester, '/Liste');
      await tester.tap(find.byTooltip('Les jours et les titres'));
      await tester.pumpAndSettle();
      expect(find.text('Lundi 1 février 2027'), findsOneWidget);
      final rows = [
        for (final day in ['Jeudi 4 février 2027', 'Lundi 1 février 2027'])
          tester.getTopLeft(find.text(day)).dy,
      ];
      expect(rows.first, lessThan(rows.last), reason: 'the last one first');
      expect(tester.takeException(), isNull);

      await tester.tap(find.text('Lundi 1 février 2027'));
      await tester.pumpAndSettle();
      expect(find.text('Lundi 1 février 2027'), findsNothing);
      expect(seen(tester).contains(const Offset(100, 100)), isTrue);
    });
  });

  group('the folders of a course', () {
    CalendarEvent event(EventKind kind) => CalendarEvent(
      id: '$kind',
      title: 'Électricité',
      start: thursday,
      end: thursday.add(const Duration(hours: 2)),
      kind: kind,
    );

    test('are the same for each', () {
      expect(
        [
          for (final kind in <EventKind>[.course, .exercises, .lab, .exam])
            CourseFolders.noteFor(event(kind), '/Électricité'),
        ],
        [
          '/Électricité/Théorie/Notes - Électricité',
          '/Électricité/Exercices/Séance du 4 février',
          '/Électricité/Labos/Labo du 4 février',
          '/Électricité/Examen/Ma synthèse',
        ],
      );
      expect(CourseFolders.forBoard('/Chimie'), '/Chimie/Théorie');
      expect(CourseFolders.forBoard('/Chimie/Labos'), '/Chimie/Labos');
      expect(CourseFolders.forBoard(null), isNull);
    });

    test('are always in the same order', () async {
      for (final name in ['Labos', 'Examen', 'Zoo', 'Théorie', 'Exercices']) {
        await FileManager.createFolder('/Ordre/$name');
      }
      final children = await FileManager.getChildrenOfDirectory('/Ordre/');
      expect(children!.directories, [...CourseFolders.all, 'Zoo']);
    });
  });
}
