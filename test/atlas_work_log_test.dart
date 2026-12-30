import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:saber/atlas/engine/board_server.dart';
import 'package:saber/atlas/engine/board_store.dart';
import 'package:saber/atlas/harness/agent.dart';
import 'package:saber/atlas/harness/backstage.dart';
import 'package:saber/atlas/harness/board_script.dart';
import 'package:saber/atlas/harness/board_teacher.dart';
import 'package:saber/atlas/harness/claude_code.dart';
import 'package:saber/atlas/harness/claude_setup.dart';
import 'package:saber/atlas/harness/model.dart';
import 'package:saber/atlas/harness/provider.dart';
import 'package:saber/atlas/harness/student.dart';
import 'package:saber/atlas/harness/teacher_choice.dart';
import 'package:saber/atlas/harness/teacher_guide.dart';
import 'package:saber/atlas/harness/work_log.dart';
import 'package:saber/atlas/prof/teacher_page.dart';
import 'package:saber/atlas/prof/work_page.dart';
import 'package:saber/data/flavor_config.dart';
import 'package:saber/data/prefs.dart';
import 'package:saber/data/routes.dart';

import 'utils/test_mock_channel_handlers.dart';

/// Does what a test tells it to.
class _Mind implements Mind {
  new(this.tools, this.act);
  final List<Tool> tools;
  final Future<String> Function(_Mind mind) act;
  final stopped = Completer<void>();

  @override
  void Function(String kind, String text)? onNews;
  @override
  Usage spent = const Usage();
  @override
  bool get isBlind => false;
  @override
  void stop() => stopped.complete();
  @override
  Future<String> answer(String text, {List<List<int>> images = const []}) =>
      act(this);

  Future<ToolResult> use(String name, Map<String, dynamic> asked) =>
      runTool(tools, name, () => asked);
}

class _NoStage implements Backstage {
  @override
  Future<T> use<T>(BoardScene scene, Future<T> Function(BackstagePage) work) =>
      throw const BackstageProblem('pas de page ici');
  @override
  Future<void> close() async {}
}

/// As if it were on a tablet, without any program.
class _Setup extends ClaudeSetup {
  new({super.isOurs}) : super(find: () async => null);
  @override
  Future<void> look() async {}
  void say() => notifyListeners();
  @override
  bool get isKnown => true;
  var isStopped = false;
  @override
  void stop() => isStopped = true;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  FlavorConfig.setup();
  setupMockPathProvider();
  setupMockFlutterSecureStorage();

  late Directory folder;
  late WorkLog log;
  var now = DateTime(2026, 12, 29, 14);

  setUp(() {
    folder = Directory.systemTemp.createTempSync('work-log');
    log = WorkLog.instance = WorkLog(
      folder: () async => folder,
      clock: () => now = now.add(const Duration(seconds: 1)),
    );
  });
  tearDown(() => folder.deleteSync(recursive: true));

  WorkTurn begin(String session, {void Function()? stop}) => log.begin(
    session: session,
    who: 'Opus',
    where: 'Claude Code',
    asked: 'Et là ?',
    images: 1,
    stop: stop,
  );

  test('a turn is there while it lasts, and afterwards', () async {
    final turn = begin('chimie');
    expect(log.running, [turn]);
    final step = log.step(turn, 'cours', sent: '{"cherche":"alcool"}');
    expect(step.isOver, false);
    expect(step.title, 'Cherche dans tes documents : alcool');
    log.done(step, received: 'p. 3', images: 2);
    await log.end(
      turn,
      answer: 'Voilà.',
      usage: const Usage(input: 1000, cached: 900, output: 50),
    );
    expect(log.running, isEmpty);

    // another start of the app
    final again = WorkLog(folder: () async => folder);
    final kept = (await again.sessions()).single;
    expect(kept.id, 'chimie');
    final read = kept.turns.single;
    expect((read.asked, read.images, read.answer), ('Et là ?', 1, 'Voilà.'));
    expect(read.steps.single.received, 'p. 3');
    expect(read.steps.single.images, 2);
    expect((kept.usage.input, kept.usage.cached), (1000, 900));
    await again.forget('chimie');
    expect(await again.sessions(), isEmpty);
  });

  test('a turn the app was closed in is still said', () async {
    begin('chimie');
    final again = WorkLog(folder: () async => folder);
    await log.session('chimie'); // written
    File('${folder.path}/chimie.jsonl')
        .writeAsStringSync('{"debut":12', mode: .append);
    final read = (await again.session('chimie')).turns.single;
    expect((read.end, read.asked), (null, 'Et là ?'));
  });

  test('without a folder nothing breaks', () async {
    final lost = WorkLog(folder: () async => throw Exception('no folder'));
    final turn = lost.begin(session: 'a', who: '', where: '', asked: '');
    await lost.end(turn);
    expect(lost.running, isEmpty);
  });

  test(
    'the limit of a plan is kept, and one that makes no sense is not',
    () async {
      await log.keepLimit(
        PlanLimit.parse({
          'status': 'allowed_warning',
          'rateLimitType': 'five_hour',
          'resetsAt': 1798560000,
          'utilization': .82,
        }),
      );
      await log.keepLimit(PlanLimit.parse({'other': 1}));
      final limit = (await log.limit)!;
      expect(
        (limit.window, limit.used, limit.isReached),
        ('five_hour', .82, false),
      );
      expect(limit.resets!.millisecondsSinceEpoch, 1798560000000);
    },
  );

  group('the teacher of a board', () {
    late BoardServer server;

    BoardTeacher teacher(Future<String> Function(_Mind mind) act) {
      final root = Directory('${folder.path}/boards')..createSync();
      final store = BoardStore(root);
      server = BoardServer(store: store, asset: (_) async => null);
      final board = store.create('Acides');
      return BoardTeacher(
        server: server,
        board: board.id,
        backstage: _NoStage(),
        student: Student(Directory('${folder.path}/eleve')),
        drawing: DrawingTools(const {}),
        guide: TeacherGuide(File('assets/ardoise/GUIDE.md').readAsStringSync()),
        log: log,
        who: 'Opus',
        where: 'Claude Code',
        mind: ({required system, required tools, required folder}) =>
            _Mind(tools, act),
      );
    }

    test('hides nothing: tools, words, mistakes, tokens', () async {
      final one = teacher((mind) async {
        mind.onNews!(WorkStep.word, 'Je note.');
        await mind.use('retiens', {'ou': 'sait', 'texte': 'aime les schémas'});
        await mind.use('voir', {});
        mind.spent = const Usage(input: 500, output: 20);
        return 'Fini.';
      });
      await one.call();
      final turn = (await log.session('acides')).turns.single;
      expect(turn.asked, 'Tu appelles le prof.');
      expect(turn.steps.map((step) => step.kind), [
        WorkStep.word,
        'retiens',
        'voir',
      ]);
      expect(turn.steps[1].title, 'Retient : aime les schémas');
      expect(turn.steps[2].received, startsWith('Erreur'));
      expect((turn.usage.input, turn.answer), (500, 'Fini.'));
    });

    test('is stopped from the log, and what went wrong is there', () async {
      final one = teacher((mind) async {
        await mind.stopped.future;
        throw const TurnStopped();
      });
      final call = one.call();
      log.running.single.stop!();
      await call;
      expect((await log.session('acides')).turns.single.isStopped, true);

      final other = BoardTeacher(
        server: server,
        board: 'acides',
        backstage: _NoStage(),
        student: Student(Directory('${folder.path}/eleve')),
        drawing: DrawingTools(const {}),
        guide: TeacherGuide(File('assets/ardoise/GUIDE.md').readAsStringSync()),
        log: log,
        mind: ({required system, required tools, required folder}) => _Mind(
          tools,
          (_) async => throw const ProviderRefusal('Plus de crédit.'),
        ),
      );
      await other.call();
      final turns = (await log.session('acides')).turns;
      expect(turns.first.problem, 'Plus de crédit.');
      expect(log.running, isEmpty);
    });
  });

  group('on the page', () {
    late _Setup setup;

    Future<void> open(WidgetTester tester, {bool isOurs = true}) async {
      tester.view
        ..physicalSize = const Size(500, 1800)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final before = ClaudeSetup.instance;
      setup = ClaudeSetup.instance = _Setup(isOurs: isOurs);
      TeacherChoice.current = TeacherChoice(
        provider: Provider.all.firstWhere((o) => o.access == .claudeCode),
        model: 'opus',
        title: 'Opus',
        seesImages: true,
      );
      addTearDown(() {
        TeacherChoice.current = null;
        ClaudeSetup.instance = before;
        stows.atlasTeacherAnswers.value = true;
      });
      await tester.pumpWidget(
        MaterialApp.router(
          routerConfig: GoRouter(
            initialLocation: RoutePaths.teacherRoute,
            routes: [
              GoRoute(
                path: RoutePaths.teacherRoute,
                builder: (_, _) => const TeacherPage(),
              ),
              GoRoute(
                path: RoutePaths.workRoute,
                builder: (_, state) =>
                    WorkPage(session: state.uri.queryParameters['session']),
              ),
            ],
          ),
        ),
      );
      await settle(tester);
    }

    testWidgets('one sees it work, and stops it', (tester) async {
      await open(tester);
      expect(find.text('Rien ne tourne'), findsOneWidget);
      var isStopped = false;
      late WorkTurn turn;
      await tester.runAsync(
        () async => turn = begin('acides', stop: () => isStopped = true),
      );
      await tester.pump();
      expect(find.text('Rien ne tourne'), findsNothing);
      expect(find.text('Réfléchit…'), findsOneWidget);
      log.add(turn, WorkStep.word, 'Je regarde.');
      await tester.pump();
      expect(find.text('« Je regarde. »'), findsOneWidget);
      final step = log.step(turn, 'joue', sent: '{"code":"t.titre()"}');
      await tester.pump();
      expect(find.text('Écrit au tableau'), findsOneWidget);
      expect(find.text('Réfléchit…'), findsNothing);
      log.done(step, received: 's1 joué.');
      await tester.tap(find.text('Arrêter'));
      expect(isStopped, true);
      await tester.runAsync(() => log.end(turn, isStopped: true));
      await settle(tester);
      expect(find.text('Rien ne tourne'), findsOneWidget);

      // and reads it again
      await tester.tap(find.textContaining('acides'));
      await settle(tester);
      expect(find.textContaining('Tu l’as arrêté'), findsOneWidget);
      await tester.tap(find.text('Écrit au tableau'));
      await tester.pumpAndSettle();
      expect(find.text('{"code":"t.titre()"}'), findsOneWidget);
      expect(find.text('s1 joué.'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Claude Code: from nothing to an account', (tester) async {
      await open(tester);
      expect(find.text('Installer'), findsOneWidget);
      setup
        ..job = .installing
        ..progress = .42
        ..say();
      await tester.pump();
      expect(find.text('S’installe : 42 %'), findsOneWidget);
      await tester.tap(find.text('Annuler').first);
      expect(setup.isStopped, true);
      setup
        ..job = null
        ..version = '2.1.352'
        ..size = 351000000
        ..say();
      await tester.pump();
      expect(find.text('Me connecter'), findsOneWidget);
      await tester.tap(find.text('Autre façon de se connecter'));
      await tester.pumpAndSettle();
      expect(find.text('Compte Anthropic Console'), findsOneWidget);
      await tester.tapAt(const Offset(5, 5));
      await tester.pumpAndSettle();
      setup
        ..plan = 'pro'
        ..newer = '2.1.360'
        ..say();
      await tester.pump();
      for (final text in [
        'Abonnement Claude Pro',
        'Déconnecter',
        'Claude Code 2.1.352',
        'Sur cet appareil, 351 Mo',
        'Version 2.1.360 disponible',
        'Enlever',
      ]) {
        expect(find.text(text), findsOneWidget, reason: text);
      }
      await tester.tap(find.text('Répondre dès que j’envoie'));
      await tester.pump();
      expect(stows.atlasTeacherAnswers.value, false);
      expect(tester.takeException(), isNull);
    });

    testWidgets('on a computer, the app removes nothing', (tester) async {
      await open(tester, isOurs: false);
      setup
        ..version = '2.1.358'
        ..plan = 'max'
        ..say();
      await tester.pump();
      expect(find.text('Sur cet ordinateur, installé par toi'), findsOneWidget);
      expect(find.text('Enlever'), findsNothing);
      expect(find.text('Déconnecter'), findsNothing);
      expect(ClaudeCode.running.value, 0);
    });
  });
}

/// The files are read for real.
Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 14; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 15)),
    );
    await tester.pump(const Duration(milliseconds: 100));
  }
}
