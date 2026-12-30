import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:saber/atlas/calc/inktex/ink_features.dart';
import 'package:saber/atlas/calc/inktex/inktex.dart';
import 'package:saber/atlas/calc/inktex/local_reader.dart';
import 'package:saber/atlas/calc/latex_text.dart';
import 'package:saber/atlas/engine/board_engine.dart';
import 'package:saber/atlas/harness/provider.dart';
import 'package:saber/atlas/harness/teacher_choice.dart';
import 'package:saber/atlas/harness/teachers.dart';
import 'package:saber/atlas/prof/ardoise_window.dart';
import 'package:saber/data/flavor_config.dart';
import 'package:saber/data/prefs.dart';
import 'package:window_manager/window_manager.dart';

/// A lesson on this system, with its own web views and a teacher that recites:
/// nothing is paid and nothing leaves the computer. Then a calculation written by
/// hand is read here too.
///
/// `flutter test integration_test -d windows`, and the same with macos or
/// linux. `ARDOISE_PHOTOS=<folder>` keeps what the teacher sees.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  final photos = Platform.environment['ARDOISE_PHOTOS'];

  testWidgets('a lesson', (tester) async {
    FlavorConfig.setup();
    final folder = Directory.systemTemp.createTempSync('lesson');
    final heard = <String>[], pictures = <Uint8List>[];
    final reciter = await _recite(
      [
        "t.titre('Raté'); t.nexistepas(3)",
        "t.titre('Les alcools'); t.ecrire(L`Un groupe {rouge|OH}, comme \$C_2H_5OH\$.`); "
            "t.question('Son nom ?', { id: 'rep-1' })",
        null, // it waits for the student
        null,
        "t.ecrire('Un éthanol, oui.')",
      ],
      heard,
      pictures,
    );
    addTearDown(() => reciter.close(force: true));

    Teachers.prepare();
    BoardEngine.instance = BoardEngine(folder: () async => folder);
    final server = await BoardEngine.instance.server;
    final teachers = (await Teachers.ready)!;
    final board = server.store.create('Les alcools');
    TeacherChoice.current = TeacherChoice(
      provider: Provider.byId('ollama')!.at('http://127.0.0.1:${reciter.port}'),
      model: 'reciter',
      seesImages: true,
    );
    addTearDown(() => TeacherChoice.current = null);

    // the board on the screen, in the web view of the system
    var problem = '';
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ArdoiseWindowView(
            url: await BoardEngine.instance.page(board.id),
            onHall: () {},
            onClaude: () {},
            onFailed: (status) => problem = 'status $status',
            onMissing: () => problem = 'no web view',
            waiting: const Text('waiting'),
          ),
        ),
      ),
    );
    await _until(tester, () => problem.isNotEmpty || !_isWaiting(tester));
    expect(problem, isEmpty);
    expect(_isWaiting(tester), isFalse, reason: 'the board opens');

    // the teacher makes a mistake, is told so, and does better
    await tester.runAsync(() => teachers.call(board.id));
    expect(teachers.of(board.id)!.problem, isNull);
    printOnFailure(heard.join('\n---\n'));
    expect(heard, contains(contains('nexistepas')));
    expect(heard, contains(contains('s1 joué')));
    expect(board.journal.where((entry) => entry['t'] == 'code'), hasLength(1));

    // the screen plays it: it tells the server how far it is
    await _until(tester, () => (board.steps['s1']?['n'] as int? ?? 0) > 0);
    expect(board.steps['s1'], isNotNull, reason: 'the visible board plays');
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(seconds: 3)),
    );
    if (photos != null) {
      File('$photos/ecran-pret').writeAsStringSync('');
      // the time to take it, with the screen still being drawn
      final since = DateTime.now();
      await _until(
        tester,
        () => DateTime.now().difference(since) > const Duration(seconds: 3),
      );
    }

    // the student writes, and the teacher sees it
    board.receive([
      {
        't': 'trait',
        'id': 'k1',
        'e': 4,
        'pts': [
          for (var i = 0; i < 40; i++) [60 + i * 4, 420 + (i % 10) * 3, .5],
        ],
      },
      {'t': 'envoi'},
    ]);
    await tester.runAsync(() => teachers.call(board.id));
    expect(teachers.of(board.id)!.problem, isNull);
    expect(heard.last, contains('à la main'));
    expect(pictures, isNotEmpty);
    if (photos != null) {
      File('$photos/prof.png').writeAsBytesSync(pictures.last);
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(seconds: 6)),
      );
    }
    final ink = await tester.runAsync(() => _blueIn(pictures.last));
    expect(ink, greaterThan(100), reason: 'the ink is in the picture');

    // the window is closed, and the teacher goes on for the other devices
    await tester.runAsync(windowManager.ensureInitialized);
    await tester.runAsync(windowManager.hide);
    bool? isVisible = true;
    for (var i = 0; i < 50 && isVisible!; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      isVisible = await tester.runAsync(windowManager.isVisible);
    }
    expect(isVisible, isFalse);
    board.receive([
      {'t': 'envoi'},
    ]);
    pictures.clear();
    await tester.runAsync(
      () => teachers.call(board.id).timeout(const Duration(seconds: 60)),
    );
    expect(teachers.of(board.id)!.problem, isNull);
    expect(board.journal.where((entry) => entry['t'] == 'code'), hasLength(2));
    if (pictures.isNotEmpty) {
      final again = await tester.runAsync(() => _blueIn(pictures.last));
      expect(again, greaterThan(100), reason: 'it still draws');
    }
    await tester.runAsync(windowManager.show);
  });

  // The only thing that is fetched: what reads handwriting, from its authors.
  testWidgets('a calculation written by hand', (tester) async {
    FlavorConfig.setup();
    stows.atlasLocalReader.value = true;
    final folder = Directory.systemTemp.createTempSync('reader');
    addTearDown(() => folder.deleteSync(recursive: true));
    final files = InkTexFiles(directory: Directory('${folder.path}/é'));
    final reading = await tester.runAsync(() async {
      await files.fetch();
      expect(files.problem, isNull);
      final worker = InkTexWorker('${folder.path}/é');
      try {
        return await worker.read(_handwritten);
      } finally {
        worker.stop();
        // Windows doesn't delete what is still open
        await Future<void>.delayed(const Duration(seconds: 2));
      }
    });
    printOnFailure('$reading');
    expect(calculationFromLatex(reading!.latex), '7+4=');
    expect(reading.confidence, greaterThan(.5));
  }, timeout: const Timeout(Duration(minutes: 8)));
}

/// `7 + 4 =`, a stroke after the other.
final _handwritten = [
  for (final corners in const [
    [(0, 0), (30, 0), (12, 52)],
    [(58, 28), (92, 28)],
    [(75, 11), (75, 45)],
    [(136, 0), (116, 34), (154, 34)],
    [(142, 18), (142, 54)],
    [(182, 20), (214, 20)],
    [(182, 36), (214, 36)],
  ])
    Xy.fromList([
      for (final (index, (x, y)) in corners.indexed)
        if (index == 0) ...[
          x * 1.0,
          y * 1.0,
        ] else
          for (var i = 1; i <= 12; i++) ...[
            corners[index - 1].$1 + (x - corners[index - 1].$1) * i / 12,
            corners[index - 1].$2 + (y - corners[index - 1].$2) * i / 12,
          ],
    ]),
];

bool _isWaiting(WidgetTester tester) =>
    find.text('waiting').evaluate().isNotEmpty;

Future<void> _until(WidgetTester tester, bool Function() isDone) async {
  final since = DateTime.now();
  while (!isDone() &&
      DateTime.now().difference(since) < const Duration(seconds: 40)) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await tester.pump();
  }
}

/// How many pixels are of the ink of the student.
Future<int> _blueIn(Uint8List png) async {
  final image = (await (await ui.instantiateImageCodec(
    png,
  )).getNextFrame()).image;
  final pixels = (await image.toByteData())!;
  var count = 0;
  for (var i = 0; i < pixels.lengthInBytes; i += 4) {
    final red = pixels.getUint8(i), blue = pixels.getUint8(i + 2);
    if (blue > red + 60) count++;
  }
  return count;
}

/// A model that plays [scripts] one after the other, and hears what it's told.
Future<HttpServer> _recite(
  List<String?> scripts,
  List<String> heard,
  List<Uint8List> pictures,
) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  var turn = 0;
  server.listen((request) async {
    final body = jsonDecode(await utf8.decoder.bind(request).join()) as Map;
    final last = (body['messages'] as List).last as Map;
    final parts = last['content'] is List
        ? last['content'] as List
        : [
            {'text': last['content']},
          ];
    for (final part in parts) {
      if (part['image_url'] case final Map image) {
        pictures.add(UriData.parse(image['url'] as String).contentAsBytes());
      } else {
        heard.add('${part['text']}');
      }
    }
    final script = scripts.elementAtOrNull(turn++);
    final event = {
      'choices': [
        {
          'delta': script == null
              ? {'content': '.'}
              : {
                  'tool_calls': [
                    {
                      'index': 0,
                      'id': 'c$turn',
                      'function': {
                        'name': 'joue',
                        'arguments': jsonEncode({'code': script}),
                      },
                    },
                  ],
                },
          'finish_reason': 'stop',
        },
      ],
    };
    request.response
      ..headers.contentType = ContentType(
        'text',
        'event-stream',
        charset: 'utf-8',
      )
      ..write('data: ${jsonEncode(event)}\n\n');
    await request.response.close();
  });
  return server;
}
