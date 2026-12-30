import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:golden_screenshot/golden_screenshot.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:perfect_freehand/perfect_freehand.dart';
import 'package:saber/atlas/accueil/accueil.dart';
import 'package:saber/atlas/accueil/course_match.dart';
import 'package:saber/atlas/accueil/course_page.dart';
import 'package:saber/atlas/accueil/todo_block.dart';
import 'package:saber/atlas/calc/ink_lines.dart';
import 'package:saber/atlas/calc/ink_reader.dart';
import 'package:saber/atlas/calc/ink_scan.dart';
import 'package:saber/atlas/canvas/tile.dart';
import 'package:saber/atlas/hall/ardoise_hall.dart';
import 'package:saber/atlas/signs/ink_image.dart';
import 'package:saber/atlas/signs/ink_signs.dart';
import 'package:saber/atlas/signs/questions.dart';
import 'package:saber/atlas/signs/signs_index.dart';
import 'package:saber/atlas/signs/signs_overlay.dart';
import 'package:saber/atlas/signs/teacher_note.dart';
import 'package:saber/atlas/ui/ardoise_theme.dart';
import 'package:saber/components/canvas/_stroke.dart';
import 'package:saber/components/canvas/canvas_gesture_detector.dart';
import 'package:saber/data/editor/editor_core_info.dart';
import 'package:saber/data/editor/page.dart';
import 'package:saber/data/file_manager/file_manager.dart';
import 'package:saber/data/flavor_config.dart';
import 'package:saber/i18n/strings.g.dart';
import 'package:saber/pages/editor/editor.dart';
import 'package:sbn/tool_id.dart';

import 'atlas_ink_signs_test.dart' show Hand;
import 'utils/test_mock_channel_handlers.dart';

class _Words implements InkReader {
  var text = 'Exo';
  @override
  Future<bool> prepare() async => true;
  @override
  Future<List<String>> read(List<InkStroke> strokes) async => [text];
}

List<Stroke> _write(EditorPage page, Hand hand, {int pageIndex = 0}) => [
  for (final ink in hand.strokes)
    () {
      final stroke = Stroke(
        color: Colors.black,
        pressureEnabled: false,
        options: StrokeOptions(),
        pageIndex: pageIndex,
        page: page,
        toolId: ToolId.fountainPen,
      );
      ink.points.forEach(stroke.addPoint);
      page.strokes.add(stroke);
      return stroke;
    }(),
];

Finder ink(String label) => find.byWidgetPredicate(
  (widget) => widget is InkView && widget.label == label,
);

void main() {
  FlavorConfig.setup();
  setupMockPathProvider();
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory directory;
  final asked = <Map<String, dynamic>>[];
  setUp(() {
    asked.clear();
    directory = Directory.systemTemp.createTempSync('signes-');
    final before = (Accueil.instance, Questions.instance, ArdoiseHall.instance);
    Accueil.instance = Accueil(directoryOverride: directory);
    Questions.instance = Questions(directory: directory);
    ArdoiseHall.instance = ArdoiseHall(
      readCookie: () async => 'k=1',
      client: MockClient((request) async {
        switch (request.url.path) {
          case '/claude/question':
            asked.add(jsonDecode(request.body) as Map<String, dynamic>);
            return http.Response('{}', 200);
          case '/claude/reponse':
            return http.Response(
              jsonEncode({'etat': 'pret', 'texte': 'Parce que.'}),
              200,
            );
          default:
            return http.Response('', 502);
        }
      }),
    );
    addTearDown(() {
      Accueil.instance = before.$1;
      Questions.instance = before.$2;
      ArdoiseHall.instance = before.$3;
      directory.deleteSync(recursive: true);
    });
  });

  Future<void> settle(WidgetTester tester) async {
    await tester.pump(const Duration(seconds: 1));
    for (var i = 0; i < 6; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 15)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  /// Waits for a save that began in the test's own time: it needs both that
  /// time and the disk's to go on.
  Future<void> saved(WidgetTester tester, Future<void> saving) async {
    var isDone = false;
    unawaited(saving.whenComplete(() => isDone = true));
    for (var i = 0; i < 50 && !isDone; i++) {
      await settle(tester);
    }
    expect(isDone, isTrue);
  }

  Future<_Words> show(WidgetTester tester, EditorPage page) async {
    final words = _Words();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 1000,
            height: 1400,
            child: SignsOverlay(
              pages: [page],
              notePath: '/Élec/Ohm',
              noteId: 'note',
              words: words,
            ),
          ),
        ),
      ),
    );
    await settle(tester);
    return words;
  }

  testWidgets('a box and its line follow each other', (tester) async {
    final page = EditorPage();
    final strokes = _write(
      page,
      Hand()
        ..rect(const Rect.fromLTWH(50, 100, 28, 30))
        ..word(95, 100, 5),
    );
    final words = await show(tester, page);
    final accueil = Accueil.instance;
    expect(accueil.todos.single.text, 'Exo');
    expect(accueil.todos.single.source!.path, '/Élec/Ohm');

    // the line goes on
    words.text = 'Exo 7';
    _write(page, Hand()..word(200, 100, 2));
    page.redrawStrokes();
    await settle(tester);
    expect(accueil.todos.single.text, 'Exo 7');

    // ticked with a finger on the note, then from the list
    await tester.tapAt(const Offset(64, 115));
    await tester.pump();
    expect(accueil.todos.single.isDone, isTrue);
    expect(find.byIcon(Icons.check_rounded), findsOneWidget);
    accueil.editTodo(accueil.todos.single, isDone: false);
    await tester.pump();
    expect(find.byIcon(Icons.check_rounded), findsNothing);

    // ticked with the pen
    final [tick] = _write(
      page,
      Hand()..path(const [Offset(56, 112), Offset(63, 122), Offset(76, 104)]),
    );
    page.redrawStrokes();
    await settle(tester);
    expect(accueil.todos.single.isDone, isTrue);
    page.strokes.remove(tick);
    page.redrawStrokes();
    await settle(tester);
    expect(accueil.todos.single.isDone, isFalse);

    // the user's own words stay
    accueil.editTodo(accueil.todos.single, text: 'Exercice 7 page 12');
    words.text = 'Exo 7 b';
    _write(page, Hand()..word(250, 100, 2));
    page.redrawStrokes();
    await settle(tester);
    expect(accueil.todos.single.text, 'Exercice 7 page 12');

    // erased, then undone
    page.strokes.remove(strokes.first);
    page.redrawStrokes();
    await settle(tester);
    expect(accueil.todos, isEmpty);
    page.strokes.add(strokes.first);
    page.redrawStrokes();
    await settle(tester);
    expect(accueil.todos, hasLength(1));

    // removed from the list: the box alone doesn't bring it back
    accueil.deleteTodo(accueil.todos.single);
    _write(page, Hand()..word(300, 100, 2));
    page.redrawStrokes();
    await settle(tester);
    expect(accueil.todos, isEmpty);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('the list shows the line as it was written', (tester) async {
    final page = EditorPage();
    final words = await show(tester, page);
    words.text = '';
    _write(
      page,
      Hand()
        ..rect(const Rect.fromLTWH(50, 100, 28, 30))
        ..word(95, 100, 5),
    );
    page.redrawStrokes();
    await settle(tester);
    // the page says that it's on the list, for a moment
    expect(find.text('Dans « À faire »'), findsOneWidget);
    await tester.pump(const Duration(seconds: 7));
    expect(find.text('Dans « À faire »'), findsNothing);

    final accueil = Accueil.instance;
    expect(accueil.todos.single.isUnread, isTrue);
    // it goes to the server and comes back with its ink
    final sent = Todo.fromJson(jsonDecode(jsonEncode(accueil.todos.single)));
    expect(sent.source!.hasSameInk(accueil.todos.single.source!.ink), isTrue);

    // a reading is only its label; typed words are shown
    accueil.editTodo(
      sent,
      text: 'Lir chap',
      source: TodoSource(
        path: '/Élec/Ohm',
        read: 'Lir chap',
        ink: sent.source!.ink,
      ),
    );
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: TodoBlock())),
    );
    expect(ink('Lir chap'), findsOneWidget);
    expect(find.text('Lir chap'), findsNothing);
    accueil.editTodo(accueil.todos.single, text: 'Lire le chapitre 2');
    await tester.pump();
    expect(find.text('Lire le chapitre 2'), findsOneWidget);
    expect(find.byType(InkView), findsNothing);

    // opened again: nothing new to announce
    await show(tester, page);
    expect(find.text('Dans « À faire »'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 30));
  });

  testWidgets('a new question can be asked, or ignored', (tester) async {
    final page = EditorPage();
    _write(
      page,
      Hand()
        ..word(50, 100, 6)
        ..question(165, 96),
    );
    await show(tester, page);
    expect(find.text('Demander'), findsNothing, reason: 'it was there before');

    _write(
      page,
      Hand()
        ..word(50, 300, 6)
        ..question(165, 296)
        ..question(188, 296),
    );
    page.redrawStrokes();
    await settle(tester);
    expect(find.text('Demander'), findsOneWidget);
    await tester.pump(const Duration(seconds: 30));
    expect(find.text('Demander'), findsNothing);

    _write(
      page,
      Hand()
        ..word(50, 500, 6)
        ..question(165, 496),
    );
    page.redrawStrokes();
    await settle(tester);
    await tester.tap(find.text('Demander'));
    await settle(tester);
    expect(find.text('Exo ?'), findsOneWidget);
    await tester.tap(find.text('Demander à Claude'));
    await settle(tester);
    expect(asked.single['texte'], 'Exo ?');
    expect(asked.single['note'], '/Élec/Ohm');
    expect(asked.single['modele'], 'haiku');
    expect(asked.single['image'], startsWith('iVBOR'));
    // the disk may be slow when all the tests run
    for (var i = 0; i < 30 && find.text('Parce que.').evaluate().isEmpty; i++) {
      await settle(tester);
    }
    expect(find.text('Parce que.'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 30));
  });

  testWidgets('a question on a blank page is offered too', (tester) async {
    final page = EditorPage();
    await show(tester, page);
    _write(
      page,
      Hand()
        ..word(50, 300, 6)
        ..question(165, 296),
    );
    page.redrawStrokes();
    await settle(tester);
    expect(find.text('Demander'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 30));
  });

  group('in a note, the button is touched', () {
    setUp(() {
      setupMockWindowManager();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockStreamHandler(
            const EventChannel('ardoise/stylet'),
            MockStreamHandler.inline(onListen: (_, _) {}),
          );
    });
    for (final layout in NoteLayout.values)
      for (final kind in [PointerDeviceKind.touch, PointerDeviceKind.stylus])
        for (final from in const [Offset.zero, Offset(3000, 5000)])
          if (layout == .canvas || from == .zero)
            testWidgets('${layout.name}, ${kind.name}, at $from', (
              tester,
            ) async {
              await tester.runAsync(FileManager.init);
              await tester.pumpWidget(
                TranslationProvider(
                  child: MaterialApp(home: Editor(newNoteLayout: layout)),
                ),
              );
              await settle(tester);
              final editor = tester.state<EditorState>(find.byType(Editor));
              addTearDown(editor.cancelAutosaveAndMarkSaved);
              final note = editor.coreInfo;
              final index = layout == .canvas
                  ? note.tileIndexAt(TileCoord.containing(from))
                  : 0;
              _write(
                note.pages[index],
                Hand()
                  ..word(150, 300, 6)
                  ..question(265, 296),
                pageIndex: index,
              );
              tester
                  .state<CanvasGestureDetectorState>(
                    find.byType(CanvasGestureDetector),
                  )
                  .lookAt(from, .7);
              // ignore: invalid_use_of_protected_member
              editor.setState(() {});
              note.pages[index].redrawStrokes();
              // a tile that was just made is looked at from the next frame on
              await settle(tester);
              await settle(tester);
              await tester.tap(find.text('Demander'), kind: kind);
              await tester.pumpAndSettle();
              expect(find.text('Poser cette question'), findsOneWidget);
              expect(note.pages[index].strokes, hasLength(7 + 1));
              await tester.pumpWidget(const SizedBox());
              await tester.pump(const Duration(seconds: 30));
            });
  });

  testWidgets('the answer lies on the page, moves, and comes back', (
    tester,
  ) async {
    final page = EditorPage();
    final hand = Hand()
      ..word(50, 300, 6)
      ..question(165, 296);
    final strokes = _write(page, hand);
    final id = findInkSigns(handwritingOf([page])).single.id;
    File('${directory.path}/questions.json').writeAsStringSync(
      jsonEncode({
        id: {'q': 'Pourquoi ?', 'r': r'Parce que $U=RI$.'},
      }),
    );
    await show(tester, page);
    expect(find.byType(TeacherNote), findsNothing);
    final questions = Questions.instance;
    questions.place(id, const Offset(-100, 20));
    await settle(tester);
    final before = tester.getTopLeft(find.byType(TeacherNote));

    await tester.drag(find.text('Claude'), const Offset(60, 40));
    await settle(tester);
    final moved = tester.getTopLeft(find.byType(TeacherNote)) - before;
    expect(moved.dx, closeTo(60, 1));
    expect(moved.dy, closeTo(40, 1));
    expect(page.strokes, strokes, reason: 'the note stays as it was');

    final again = Questions(directory: directory);
    await saved(tester, questions.saving);
    await tester.runAsync(again.load);
    expect(again.spotOf(id), questions.spotOf(id));

    await tester.tap(find.byTooltip('Retirer de la page'));
    await settle(tester);
    expect(find.byType(TeacherNote), findsNothing);
    expect(questions[id]!.answer, isNotNull);
  });

  testWidgets('the summary of a course builds itself', (tester) async {
    tester.view.physicalSize = const Size(2200, 1300);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    final index = SignsIndex.instance;
    SignsIndex.instance = SignsIndex(directory: directory);
    addTearDown(() => SignsIndex.instance = index);
    await tester.runAsync(() async {
      await FileManager.init(
        documentsDirectory: '${directory.path}/notes',
        shouldWatchRootDirectory: false,
      );
      final note = EditorCoreInfo(filePath: '/Élec/Ohm');
      final page = EditorPage();
      note.pages.add(page);
      _write(
        page,
        Hand()
          ..hash(50, 100)
          ..word(100, 100, 6)
          ..hash(50, 200)
          ..hash(84, 202)
          ..word(135, 200, 4)
          ..word(100, 400, 6)
          ..rect(const Rect.fromLTWH(80, 385, 150, 60)),
      );
      final (bson, _) = note.saveToBinary(currentPageIndex: 0);
      await FileManager.writeFile('/Élec/Ohm.sbn2', bson, awaitWrite: true);
    });
    await tester.pumpWidget(
      TranslationProvider(
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: ArdoiseTheme.of(.light, .android),
          home: const CoursePage(path: '/Élec'),
        ),
      ),
    );
    await tester.loadAssets();
    for (
      var i = 0;
      i < 80 && ink('Titre de niveau 1').evaluate().isEmpty;
      i++
    ) {
      await settle(tester);
    }
    if (Platform.environment['COURS_IMAGE'] case final path?) {
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile(Uri.file(path)),
      );
    }
    expect(ink('Titre de niveau 1'), findsOneWidget);
    expect(ink('Titre de niveau 2'), findsOneWidget);
    expect(ink('Formule encadrée'), findsOneWidget);
    await tester.tap(find.byTooltip('Retirer de la fiche'));
    await settle(tester);
    expect(ink('Formule encadrée'), findsNothing);
    await saved(tester, SignsIndex.instance.saving);
    final again = (await tester.runAsync(
      () => SignsIndex(directory: directory).read('/Élec').toList(),
    ))!;
    expect(again.single.titles, hasLength(2));
    expect(again.single.frames, isEmpty);
  });

  test('which events are about a course', () {
    expect(isAboutCourse('Laboratoire d’électronique', 'Électronique'), isTrue);
    expect(isAboutCourse('Électromagnétisme 2', 'Électronique'), isFalse);
    expect(isAboutCourse('Chimie organique et du vivant', 'Chimie'), isTrue);
  });
}
