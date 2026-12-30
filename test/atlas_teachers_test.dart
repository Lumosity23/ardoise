import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:saber/atlas/atelier/host/host_teacher.dart';
import 'package:saber/atlas/engine/board_server.dart';
import 'package:saber/atlas/engine/board_store.dart';
import 'package:saber/atlas/hall/ardoise_hall.dart';
import 'package:saber/atlas/harness/backstage.dart';
import 'package:saber/atlas/harness/board_script.dart';
import 'package:saber/atlas/harness/chatgpt.dart';
import 'package:saber/atlas/harness/course_documents.dart';
import 'package:saber/atlas/harness/hidden_page.dart';
import 'package:saber/atlas/harness/model.dart';
import 'package:saber/atlas/harness/provider.dart';
import 'package:saber/atlas/harness/student.dart';
import 'package:saber/atlas/harness/teacher_choice.dart';
import 'package:saber/atlas/harness/teacher_guide.dart';
import 'package:saber/atlas/harness/teachers.dart';
import 'package:saber/atlas/prof/teacher_page.dart';
import 'package:saber/atlas/signs/questions.dart';
import 'package:saber/data/flavor_config.dart';
import 'package:saber/data/prefs.dart';

import 'utils/test_mock_channel_handlers.dart';

const _scene = BoardScene(board: 'b', journal: [], steps: {});

/// What a system answers to the hidden page.
class _System {
  final calls = <String>[];
  Object? Function(MethodCall call)? answer;

  void listen() {
    const channel = MethodChannel('ardoise/coulisse');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      if (answer?.call(call) case final Future<Object?> later) return later;
      return switch (call.method) {
        'appel' => answer?.call(call) ?? 'true',
        'photo' => Uint8List(3),
        _ => null,
      };
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
  }
}

class _NoStage implements Backstage {
  @override
  Future<T> use<T>(
    BoardScene scene,
    Future<T> Function(BackstagePage page) work,
  ) => throw const BackstageProblem('pas de page ici');
  @override
  Future<void> close() async {}
}

http.Response _says(String text) => http.Response.bytes(
  utf8.encode(
    'data: ${jsonEncode({
      'choices': [
        {
          'delta': {'content': text},
          'finish_reason': 'stop',
        },
      ],
    })}\n\n',
  ),
  200,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final safe = <String, String>{};

  setUp(() {
    setupMockPathProvider();
    FlavorConfig.setup();
    safe.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.it_nomads.com/flutter_secure_storage'),
          (call) async {
            final key = call.arguments['key'] as String?;
            switch (call.method) {
              case 'read':
                return safe[key];
              case 'write':
                safe[key!] = call.arguments['value'] as String;
              case 'delete':
                safe.remove(key);
            }
            return null;
          },
        );
    TeacherChoice.current = null;
  });

  group('the hidden page', () {
    test('opens a new page for each script, one at a time', () async {
      final system = _System()..listen();
      system.answer = (call) => call.method == 'appel'
          ? '{"r": "${(call.arguments['code'] as String).length}"}'
          : null;
      final page = HiddenPage(() async => Uri.parse('http://127.0.0.1:1/'));
      await Future.wait([
        for (var i = 0; i < 2; i++)
          page.use(_scene, (page) async {
            await page.resize(10, 10);
            expect(await page.shoot(), hasLength(3));
          }),
      ]);
      const one = ['taille', 'ouvrir', 'appel', 'appel', 'taille', 'photo'];
      expect(system.calls, [...one, ...one]);
      await page.close();
    });

    test('what a script says is for the teacher', () async {
      final system = _System()..listen();
      system.answer = (call) => '${call.arguments}'.contains('repeter')
          ? throw PlatformException(code: 'js', message: 'x is not defined')
          : null;
      final page = HiddenPage(() async => Uri.parse('http://127.0.0.1:1/'));
      await expectLater(
        page.use(_scene, (page) => page.call('repeter')),
        throwsA(
          isA<ScriptError>().having((e) => '$e', 'said', contains('not defi')),
        ),
      );
      // and the next one can still use it
      system.answer = null;
      expect(await page.use(_scene, (page) async => 1), 1);
      await page.close();
    });

    test('a page that never gets ready is not the fault of a script', () async {
      final system = _System()..listen();
      system.answer = (call) => call.method == 'appel'
          ? throw PlatformException(code: 'js', message: 'no coulisse')
          : null;
      final page = HiddenPage(() async => Uri.parse('http://127.0.0.1:1/'));
      await expectLater(
        page.use(_scene, (page) async => 1),
        throwsA(isA<BackstageProblem>()),
      );
      await page.close();
    });

    test('a script that never ends is stopped', () async {
      final system = _System()..listen();
      system.answer = (call) =>
          call.method == 'appel' ? Completer<Object?>().future : null;
      final page = HiddenPage(
        () async => Uri.parse('http://127.0.0.1:1/'),
        patience: const Duration(milliseconds: 50),
      );
      await expectLater(
        page.use(_scene, (page) async => 1),
        throwsA(isA<BackstageProblem>()),
      );
      expect(system.calls.last, 'fermer');
    });

    test('a system without it says so', () async {
      final page = HiddenPage(() async => Uri.parse('http://127.0.0.1:1/'));
      await expectLater(
        page.use(_scene, (page) async => 1),
        throwsA(isA<BackstageProblem>()),
      );
    });
  });

  test('two notes of the same name have ids that stay', () {
    final ids = idsOf([
      '/C/Théorie/Cours',
      '/C/Labos/Cours',
      '/C/Alcools',
      '/C/数学',
    ]);
    expect(ids['/C/Alcools'], 'alcools');
    expect(ids.values.toSet(), hasLength(4));
    expect(ids['/C/Labos/Cours'], startsWith('cours-'));
    final other = idsOf(['/C/Labos/Cours', '/C/A', '/C/Théorie/Cours']);
    expect(other['/C/Labos/Cours'], ids['/C/Labos/Cours']);
  });

  test('a choice is kept without its key', () {
    final choice = TeacherChoice(
      provider: Provider.byId('ollama')!.at('http://chez-moi:1/v1'),
      model: 'qwen',
      seesImages: false,
      longest: 100000,
    );
    TeacherChoice.current = choice;
    expect(TeacherChoice.current, choice);
    expect(TeacherChoice.current!.provider.url, 'http://chez-moi:1/v1');
    expect(TeacherChoice.current!.open().isBlind, isTrue);
    stows.atlasTeacher.value = '{"provider":"disparu"}';
    expect(TeacherChoice.current, isNull);
  });

  test(
    'the teacher comes when the student sends, once one is chosen',
    () async {
      final folder = Directory.systemTemp.createTempSync('profs');
      final server = BoardServer(
        store: BoardStore(folder),
        asset: (_) async => null,
        preferredPort: 0,
      );
      var asked = 0;
      final teachers = Teachers(
        server: server,
        backstage: _NoStage(),
        student: Student(Directory('${folder.path}/.eleve')),
        drawing: const DrawingTools({}),
        guide: TeacherGuide(''),
        open: (choice) => Model(
          ProviderClient(
            choice.provider,
            pass: () async => const {},
            client: MockClient((_) async {
              asked++;
              return _says('.');
            }),
          ),
          choice.model,
        ),
      );
      addTearDown(() {
        teachers.dispose();
        folder.deleteSync(recursive: true);
      });
      final board = server.store.create('Alcools');
      server.onSent!(board);
      expect(teachers.of(board.id), isNull);

      TeacherChoice.current = TeacherChoice(
        provider: Provider.byId('openrouter')!,
        model: 'm',
      );
      await teachers.call(board.id);
      expect(asked, 1);
      expect(teachers.of(board.id)!.problem, isNull);

      // the page can't be read: it's said, and nothing hangs
      board.receive([
        {'t': 'envoi'},
      ]);
      server.onSent!(board);
      await teachers.of(board.id)!.call();
      expect(teachers.of(board.id)!.problem, 'pas de page ici');
      expect(server.phrase, 'pas de page ici');

      // another board: this teacher goes
      server.onOpened!(server.store.create('Autre'));
      expect(teachers.of(board.id), isNull);
    },
  );

  test('the teacher of this computer is there for another device', () async {
    final folder = Directory.systemTemp.createTempSync('profs');
    final server = BoardServer(
      store: BoardStore(folder),
      asset: (_) async => null,
      preferredPort: 0,
    );
    Model open(TeacherChoice choice) => Model(
      ProviderClient(
        choice.provider,
        pass: () async => const {},
        client: MockClient((_) async => _says('Un alcool.')),
      ),
      choice.model,
    );
    final teachers = Teachers(
      server: server,
      backstage: _NoStage(),
      student: Student(Directory('${folder.path}/.eleve')),
      drawing: const DrawingTools({}),
      guide: TeacherGuide(''),
      open: open,
    );
    Questions.open = open;
    addTearDown(() {
      Questions.open = null;
      teachers.dispose();
      folder.deleteSync(recursive: true);
    });
    final host = HostTeacher(server, teachers: () async => teachers);
    final refused = throwsA(isA<BoardRefusal>());
    // as the other device reads it
    Future<ClaudeStatus> status() async => .fromJson(
      jsonDecode(jsonEncode(await host.answer('sessions', const {}))),
    );

    final board = server.store.create('Alcools');
    TeacherChoice.current = null;
    expect((await status()).isSignedIn, isFalse);
    await expectLater(host.answer('lancer', const {}), refused);
    await expectLater(
      host.answer('question', const {'id': 'a', 'texte': 'Quoi ?'}),
      refused,
    );

    TeacherChoice.current = TeacherChoice(
      provider: Provider.byId('openrouter')!,
      model: 'm',
    );
    await host.answer('question', const {'id': 'a', 'texte': 'Quoi ?'});
    Object? reply;
    for (var i = 0; i < 50; i++) {
      reply = await host.answer('reponse', const {'id': 'a'});
      if ((reply! as Map)['etat'] != 'attend') break;
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    expect(reply, {'etat': 'pret', 'texte': 'Un alcool.'});
    expect(
      await host.answer('reponse', const {'id': 'b'}),
      containsPair('etat', 'perdu'),
    );
    await expectLater(host.answer('question', const {'id': 'c'}), refused);

    await host.answer('lancer', const {});
    final running = (await status()).running!;
    expect(running.boardId, board.id);
    expect(running.since, isNotNull);
    expect((await status()).presence.teacher, 'Le prof');
    await host.answer('fermer', const {});
    expect((await status()).running, isNull);

    final soul = await host.soul(null) as Map;
    await host.soul({'texte': 'Des schémas.', 'version': soul['version']});
    expect((await host.soul(null) as Map)['texte'], contains('Des schémas.'));
    await expectLater(
      host.soul({'texte': 'x', 'version': soul['version']}),
      refused,
    );
  });

  test('without a server, the chosen teacher answers the notes', () async {
    final folder = Directory.systemTemp.createTempSync('questions');
    addTearDown(() {
      Questions.open = null;
      folder.deleteSync(recursive: true);
    });
    final url = stows.ardoiseUrl.value;
    final hall = ArdoiseHall.instance;
    stows.ardoiseUrl.value = '';
    ArdoiseHall.instance = ArdoiseHall();
    addTearDown(() {
      ArdoiseHall.instance = hall;
      stows.ardoiseUrl.value = url;
    });
    final questions = Questions(directory: folder);
    await expectLater(
      questions.ask('a', 'Quoi ?', note: 'Chimie'),
      throwsA(isA<ArdoiseException>()),
    );
    var status = 200;
    String? sent;
    Questions.open = (choice) => Model(
      ProviderClient(
        choice.provider,
        pass: () async => const {},
        client: MockClient((request) async {
          sent = request.body;
          return status == 200
              ? _says('Un alcool.')
              : http.Response('{"error":{"message":"plus de crédit"}}', status);
        }),
      ),
      choice.model,
      seesImages: choice.seesImages,
    );
    TeacherChoice.current = TeacherChoice(
      provider: Provider.byId('openrouter')!,
      model: 'm',
      seesImages: true,
    );
    await questions.ask('a', '', image: Uint8List(3), note: 'Chimie');
    expect(sent, contains('data:image/png'));
    expect(questions['a']!.answer, 'Un alcool.');
    status = 402;
    await questions.ask('b', 'Et là ?', note: 'Chimie');
    expect(questions['b']!.problem, startsWith('OpenRouter : plus de cr'));

    // it's kept
    await questions.saving;
    final again = Questions(directory: folder);
    await again.load();
    expect(again['a']!.answer, 'Un alcool.');
    expect(again['b'], isNull);

    TeacherChoice.current = TeacherChoice(
      provider: Provider.byId('openrouter')!,
      model: 'm',
      seesImages: false,
    );
    await expectLater(
      questions.ask('c', '', image: Uint8List(3), note: 'Chimie'),
      throwsA(isA<ArdoiseException>()),
    );
  });

  testWidgets('a ChatGPT account without a plan', (tester) async {
    tester.view
      ..physicalSize = const Size(400, 800)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final before = TeacherChoice.chatGpt;
    addTearDown(() => TeacherChoice.chatGpt = before);
    const account = {'client': 'c', 'subject': 's', 'email': 'zoe@exemple.be'};
    TeacherChoice.chatGpt = ChatGpt(
      read: () async => jsonEncode({
        'accounts': [account],
        'session': {
          'client': 'c',
          'access': 'a',
          'refresh': 'r',
          'until': DateTime(2100).millisecondsSinceEpoch,
        },
      }),
      write: (_) async {},
    );
    TeacherChoice.current = TeacherChoice(
      provider: Provider.byId('chatgpt')!,
      model: 'gpt',
      seesImages: true,
    );
    var models = <Object>[];
    final client = MockClient(
      (request) async => request.method == 'GET'
          ? http.Response(jsonEncode({'models': models}), 200)
          : http.Response('{"detail":"Not allowed."}', 403),
    );
    await tester.pumpWidget(
      MaterialApp.router(
        routerConfig: GoRouter(
          routes: [
            GoRoute(
              path: '/',
              builder: (context, state) => TeacherPage(client: client),
            ),
          ],
        ),
      ),
    );
    final said = find.textContaining('Tu n’as pas d’abonnement ChatGPT');

    // it has no model
    await tester.tap(find.text('Changer de modèle'));
    await tester.pumpAndSettle();
    expect(said, findsOneWidget);
    expect(find.text('Voir les abonnements'), findsOneWidget);
    await tester.tap(find.text('Ajouter une clé d’API'));
    await tester.pumpAndSettle();
    expect(find.text('OpenRouter'), findsOneWidget);
    expect(said, findsNothing);

    // it shows some, and refuses the first question
    await tester.pumpWidget(const SizedBox());
    models = [
      {
        'slug': 'autre',
        'display_name': 'Autre',
        'visibility': 'list',
        'input_modalities': ['text', 'image'],
      },
    ];
    await tester.pumpWidget(
      MaterialApp.router(
        routerConfig: GoRouter(
          routes: [
            GoRoute(
              path: '/',
              builder: (context, state) => TeacherPage(client: client),
            ),
          ],
        ),
      ),
    );
    await tester.tap(find.text('Changer de modèle'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Autre').first);
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 300)),
    );
    await tester.pumpAndSettle();
    expect(said, findsOneWidget);
    expect(find.text('Voir les abonnements'), findsOneWidget);
    expect(TeacherChoice.current!.model, 'gpt', reason: 'nothing changed');
  });

  testWidgets('choosing: provider, key, model', (tester) async {
    tester.view
      ..physicalSize = const Size(400, 800)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final asked = <http.Request>[];
    final client = MockClient((request) async {
      asked.add(request);
      if (request.headers['authorization'] != 'Bearer bonne') {
        return http.Response('{"error":{"message":"no"}}', 401);
      }
      if (request.method == 'POST') return _says('Chimie');
      return http.Response(
        jsonEncode({
          'data': [
            {
              'id': 'muet',
              'supported_parameters': ['stop'],
            },
            {
              'id': 'aveugle',
              'created': 5,
              'architecture': {
                'input_modalities': ['text'],
              },
              'pricing': {'prompt': '0.0000001', 'completion': '0.000002'},
            },
            {'id': 'inconnu', 'created': 9},
            {'id': 'inconnu:batch', 'created': 10},
          ],
        }),
        200,
      );
    });
    await tester.pumpWidget(
      MaterialApp.router(
        routerConfig: GoRouter(
          routes: [
            GoRoute(
              path: '/',
              builder: (context, state) => TeacherPage(client: client),
            ),
          ],
        ),
      ),
    );
    await tester.tap(find.text('J’ai une clé d’API'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('OpenRouter'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'mauvaise');
    await tester.tap(find.text('Continuer'));
    await tester.pumpAndSettle();
    expect(find.textContaining('ne reconnaît pas cette clé'), findsOneWidget);
    expect(safe, isEmpty);

    await tester.enterText(find.byType(TextField), ' bonne ');
    await tester.tap(find.text('Continuer'));
    await tester.pumpAndSettle();
    expect(safe, {'ardoise-prof-openrouter': 'bonne'});
    expect(find.text('inconnu:batch'), findsNothing);
    expect(
      tester.getTopLeft(find.text('inconnu')).dy,
      lessThan(tester.getTopLeft(find.text('aveugle')).dy),
      reason: 'the newest first',
    );
    expect(find.textContaining('0,1 \$ lu, 2 \$ écrit'), findsOneWidget);
    expect(find.textContaining('Ne voit pas ton écriture'), findsOneWidget);
    await tester.tap(find.text('muet'));
    await tester.pumpAndSettle();
    expect(TeacherChoice.current, isNull);

    // nobody says whether it sees: it's shown a word
    await tester.runAsync(() async {
      await tester.tap(find.text('inconnu'));
      await Future<void>.delayed(const Duration(milliseconds: 500));
    });
    await tester.pumpAndSettle();
    expect(asked.last.body, contains('data:image/png'));
    expect(TeacherChoice.current!.model, 'inconnu');
    expect(TeacherChoice.current!.seesImages, isTrue);
    expect(stows.atlasTeacher.value, isNot(contains('bonne')));
    expect(find.text('Ton prof'), findsOneWidget);

    Future<void> show(String text) => tester.dragUntilVisible(
      find.text(text),
      find.byType(ListView),
      const Offset(0, -100),
    );
    await show('Longue');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Longue'));
    await tester.pumpAndSettle();
    expect(TeacherChoice.current!.longest, 400000);

    await show('Oublier ce prof et sa clé');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Oublier ce prof et sa clé'));
    await tester.pumpAndSettle();
    expect(safe, isEmpty);
    expect(TeacherChoice.current, isNull);
    expect(tester.takeException(), isNull);
  });
}
