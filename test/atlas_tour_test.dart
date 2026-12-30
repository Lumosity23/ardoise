import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:saber/atlas/accueil/tour_page.dart';
import 'package:saber/atlas/accueil/tour_scenes.dart';
import 'package:saber/atlas/calc/calculator.dart';
import 'package:saber/atlas/harness/claude_code.dart';
import 'package:saber/atlas/harness/provider.dart';
import 'package:saber/atlas/harness/teacher_choice.dart';
import 'package:saber/atlas/prof/model_advice.dart';
import 'package:saber/atlas/prof/model_choice.dart';
import 'package:saber/atlas/prof/model_facts.dart';
import 'package:saber/atlas/prof/teacher_doors.dart';
import 'package:saber/data/file_manager/file_manager.dart';
import 'package:saber/data/flavor_config.dart';
import 'package:saber/data/prefs.dart';
import 'package:saber/data/routes.dart';

import 'utils/test_mock_channel_handlers.dart';

Provider _provider(String id) => Provider.byId(id)!;

late ModelFacts _facts;

List<String> _advised(String provider, List<String> ids) => [
  for (final advice in adviceOn(_provider(provider), [
    for (final id in ids) ModelInfo(id: id),
  ], _facts))
    '${advice.tag}: ${advice.model.id}${advice.isBest ? ' *' : ''}',
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    setupMockPathProvider();
    await FileManager.init(shouldWatchRootDirectory: false);
    _facts = ModelFacts.parse(File('assets/modeles.json').readAsStringSync());
  });
  setUp(() {
    setupMockPathProvider();
    FlavorConfig.setup();
    TeacherChoice.current = null;
    stows.atlasTourSeen.value = false;
    stows.recentFiles.value = [];
  });

  group('the models shown first', () {
    test('are the newest of each line, by price, whoever makes them', () {
      expect(
        _advised('anthropic', [
          'claude-opus-5', 'claude-haiku-5-5', 'claude-sonnet-5-5', //
          'claude-opus-5-6', 'claude-fable-5-2', 'claude-sonnet-5-6',
        ]),
        [
          'Petit prix: claude-haiku-5-5',
          'Prix moyen: claude-sonnet-5-6 *',
          'Prix moyen: claude-opus-5-6',
          'Prix fort: claude-fable-5-2',
        ],
      );
      // their names say nothing of what they are
      expect(
        _advised('openai', [
          'gpt-6-luna-healthcare', 'gpt-6-luna', 'gpt-6.1-terra', //
          'gpt-6.3-astra', 'gpt-6.3-astra-healthcare', 'gpt-5.5-pro',
          'gpt-6.2-sol',
          'gpt-5.5', 'text-embedding-3-large',
        ]),
        [
          'Petit prix: gpt-6-luna',
          'Prix moyen: gpt-6.1-terra *',
          'Prix moyen: gpt-6.2-sol',
          'Prix fort: gpt-6.3-astra',
        ],
      );
    });

    test('are one of each maker behind OpenRouter', () {
      final ids = [
        for (final advice in adviceOn(_provider('openrouter'), [
          for (final id in _facts.idsOf('openrouter')) ModelInfo(id: id),
        ], _facts))
          advice.model.id.split('/').first,
      ];
      expect(ids, containsAll(['anthropic', 'openai', 'google']));
      expect(ids.toSet(), hasLength(ids.length));
    });

    test('are none when nothing is known of them', () {
      expect(_advised('groq', ['llama-9-huge', 'inconnu-mini']), isEmpty);
      expect(_advised('ollama', ['gemma', 'qwen']), isEmpty);
      expect(_advised('custom', ['claude-opus-5-6', 'gpt-6-luna']), isEmpty);
    });

    test('are none without the catalogue', () {
      expect(
        adviceOn(_provider('anthropic'), const [
          ModelInfo(id: 'claude-opus-5-6'),
          ModelInfo(id: 'claude-haiku-5-5'),
        ], ModelFacts.none),
        isEmpty,
      );
    });

    test('believe what the provider says first', () {
      final fact = _facts.of(
        _provider('anthropic'),
        const ModelInfo(
          id: 'claude-opus-5-6',
          title: 'Un autre nom',
          seesImages: false,
          price: (1, 2),
        ),
      );
      expect(fact.name, 'Un autre nom');
      expect(fact.seesImages, isFalse);
      expect(fact.price, (1, 2));
    });

    test('of a ChatGPT plan are all there, in the order of OpenAI', () {
      expect(
        _advised('chatgpt', [
          'gpt-6.3-astra', 'gpt-tout-neuf', 'gpt-6.2-sol', 'gpt-6-luna', //
        ]),
        [
          'Puissant: gpt-6.3-astra',
          'null: gpt-tout-neuf',
          'Moyen: gpt-6.2-sol',
          'Léger: gpt-6-luna',
        ],
      );
    });

    test('begin with the usual one of a Claude plan', () {
      final advice = adviceOn(
        _provider('claude-code'),
        ClaudeCode.models,
        _facts,
      );
      expect(advice.map((one) => one.title), [
        'Automatique', 'Sonnet', 'Opus', 'Haiku', //
      ]);
      expect(advice.where((one) => one.isBest).single.model.id, '');
    });

    test('have a name one can say', () {
      expect(
        modelName(const ModelInfo(id: 'mistral-large-latest')),
        'Mistral Large',
      );
      expect(modelName(const ModelInfo(id: 'openai/gpt-5.5')), 'GPT-5.5');
      expect(modelName(const ModelInfo(id: 'gpt-5-mini')), 'GPT-5 Mini');
      expect(
        modelName(const ModelInfo(id: 'x', title: 'Google: Gemini 3 Flash')),
        'Gemini 3 Flash',
      );
    });
  });

  testWidgets('the others are behind one line', (tester) async {
    ModelInfo? chosen;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ModelChoice(
            provider: _provider('anthropic'),
            models: const [
              ModelInfo(id: 'claude-opus-5-6'),
              ModelInfo(id: 'claude-haiku-5-5'),
              ModelInfo(id: 'inconnu'),
            ],
            onChosen: (model) => chosen = model,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Claude Haiku 5.5'), findsOneWidget);
    expect(find.textContaining('Prix au '), findsOneWidget);
    expect(find.text('inconnu'), findsNothing);
    expect(find.byType(TextField), findsNothing);
    await tester.tap(find.text('Voir les 3 modèles'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('inconnu'));
    await tester.tap(find.text('inconnu'));
    expect(chosen!.id, 'inconnu');
  });

  group('the tour', () {
    Future<List<Uri>> open(WidgetTester tester, Size size) async {
      tester.view
        ..physicalSize = size
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final opened = <Uri>[];
      Widget elsewhere(BuildContext context, GoRouterState state) {
        opened.add(state.uri);
        return const Text('ailleurs');
      }

      await tester.pumpWidget(
        MaterialApp.router(
          routerConfig: GoRouter(
            initialLocation: HomeRoutes.routes.first.path,
            routes: [
              GoRoute(
                path: RoutePaths.home,
                redirect: (_, _) => TourPage.isDue ? RoutePaths.tour : null,
                builder: (_, _) => const Text('accueil'),
              ),
              GoRoute(
                path: RoutePaths.tour,
                builder: (_, _) => const TourPage(),
              ),
              GoRoute(path: RoutePaths.teacherRoute, builder: elsewhere),
              GoRoute(path: RoutePaths.edit, builder: elsewhere),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();
      return opened;
    }

    Future<void> next(WidgetTester tester) async {
      await tester.tap(find.byType(FilledButton).last);
      await tester.pumpAndSettle();
    }

    for (final size in const [
      Size(360, 640), Size(800, 1280), Size(1280, 800), Size(844, 390), //
    ]) {
      testWidgets('goes to the end at $size', (tester) async {
        final opened = await open(tester, size);
        expect(find.text('Bienvenue dans Ardoise'), findsOneWidget);
        for (var i = 0; i < 5; i++) {
          await next(tester);
          expect(tester.takeException(), isNull);
        }
        expect(find.text('Et ton prof ?'), findsOneWidget);
        await tester.ensureVisible(find.byType(ChatGptButton));
        await tester.pumpAndSettle();
        await tester.tap(find.byType(ChatGptButton));
        await tester.pumpAndSettle();
        expect(opened.last.queryParameters, {'par': 'chatGpt'});
        expect(stows.atlasTourSeen.value, isFalse);
      });
    }

    testWidgets('can be skipped, and does not come back', (tester) async {
      await open(tester, const Size(800, 1280));
      await tester.tap(find.text('Passer'));
      await tester.pumpAndSettle();
      expect(find.text('accueil'), findsOneWidget);
      expect(TourPage.isDue, isFalse);
    });

    testWidgets('says who teaches, and ends in a note', (tester) async {
      TeacherChoice.current = TeacherChoice(
        provider: _provider('mistral'),
        model: 'mistral-large-latest',
      );
      final opened = await open(tester, const Size(800, 1280));
      for (var i = 0; i < 5; i++) await next(tester);
      expect(find.text('Ton prof est prêt'), findsOneWidget);
      expect(find.byType(TeacherDoors), findsNothing);
      await tester.runAsync(() async {
        await tester.tap(find.text('Créer ma première note'));
        await Future<void>.delayed(const Duration(milliseconds: 300));
      });
      await tester.pumpAndSettle();
      expect(opened.last.path, RoutePaths.edit);
      expect(stows.atlasTourSeen.value, isTrue);
    });

    test('is not for somebody who has notes', () {
      stows.recentFiles.value = ['/Chimie/Acides'];
      expect(TourPage.isDue, isFalse);
    });

    testWidgets('shows sums the calculator does', (tester) async {
      final opened = await open(tester, const Size(800, 1280));
      expect(opened, isEmpty);
      for (var i = 0; i < 4; i++) await next(tester);
      final sheet = tester.widget<TourSheet>(find.byType(TourSheet));
      final results = Calculator.evaluateAll([
        for (final line in sheet.lines) line.ink,
      ]);
      for (final (index, line) in sheet.lines.indexed) {
        if (line.isInline) expect(results[index].written.$1, line.result);
      }
    });
  });
}
