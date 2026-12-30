import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:golden_screenshot/golden_screenshot.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:saber/atlas/accueil/accueil.dart';
import 'package:saber/atlas/accueil/day_page.dart';
import 'package:saber/atlas/hall/ardoise_hall.dart';
import 'package:saber/atlas/hall/folders.dart';
import 'package:saber/atlas/places.dart';
import 'package:saber/atlas/prof/ardoise_page.dart';
import 'package:saber/atlas/prof/claude_sessions_page.dart';
import 'package:saber/atlas/cards/cards_page.dart';
import 'package:saber/atlas/cards/review_page.dart';
import 'package:saber/atlas/ui/ardoise_theme.dart';
import 'package:saber/data/file_manager/file_manager.dart';
import 'package:saber/data/flavor_config.dart';
import 'package:saber/data/prefs.dart';
import 'package:saber/data/routes.dart';
import 'package:saber/i18n/strings.g.dart';
import 'package:saber/pages/home/browse.dart';
import 'package:saber/pages/home/home.dart';

import 'utils/test_mock_channel_handlers.dart';

/// Whatever takes the user away from something brings them back to it.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setupMockPathProvider();
  FlavorConfig.setup();
  stows.sentryConsent.value = .granted;

  late Directory notes;
  setUpAll(() async {
    notes = Directory.systemTemp.createTempSync('atlas-retours-');
    await FileManager.init(
      documentsDirectory: notes.path,
      shouldWatchRootDirectory: false,
    );
    for (final name in [
      'Chimie/Théorie/Chapitre 1',
      for (var i = 0; i < 30; i++) 'Physique/Dossier $i',
      for (var i = 0; i < 24; i++) 'Cours $i',
    ]) {
      Directory('${notes.path}/$name').createSync(recursive: true);
    }
  });
  tearDownAll(() => notes.deleteSync(recursive: true));
  setUp(() {
    SamePlace.forgetAll();
    Drafts.forgetAll();
    BrowsePage.overrideChildren = null;
  });

  Future<void> settle(WidgetTester tester, [bool Function()? isDone]) async {
    for (var i = 0; i < 300; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 6)),
      );
      await tester.pump(const Duration(milliseconds: 50));
      if (i >= 12 && (isDone?.call() ?? true)) return;
    }
    fail('It never came');
  }

  Future<GoRouter> open(
    WidgetTester tester,
    String at, {
    Size size = const Size(400, 700),
  }) async {
    tester.view
      ..physicalSize = size
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final router = GoRouter(
      initialLocation: at,
      routes: [
        GoRoute(
          path: RoutePaths.home,
          builder: (context, state) => HomePage(
            subpage: state.pathParameters['subpage']!,
            path: state.uri.queryParameters['path'],
          ),
        ),
        GoRoute(
          path: RoutePaths.edit,
          builder: (context, state) => Scaffold(
            appBar: AppBar(),
            body: Text('note ${state.uri.queryParameters['path']}'),
          ),
        ),
        GoRoute(
          path: RoutePaths.boardRoute,
          builder: (context, state) => ArdoisePage(
            key: ValueKey(state.uri),
            id: state.uri.queryParameters['id'],
          ),
        ),
        GoRoute(
          path: RoutePaths.claude,
          builder: (context, state) =>
              ClaudeSessionsPage(boardId: state.uri.queryParameters['tableau']),
        ),
        GoRoute(
          path: RoutePaths.cards,
          builder: (context, state) => const CardsPage(),
        ),
        GoRoute(
          path: RoutePaths.reviewRoute,
          builder: (context, state) =>
              ReviewPage(courseId: state.uri.queryParameters['cours']),
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.runAsync(Folders.instance.read);
    await tester.pumpWidget(
      TranslationProvider(
        child: MaterialApp.router(
          theme: ArdoiseTheme.of(.light, .android),
          routerConfig: router,
        ),
      ),
    );
    await tester.loadAssets(); // the letters have their size
    await settle(tester);
    return router;
  }

  String where(GoRouter router) => Uri.decodeFull(router.state.uri.toString());

  /// The button of the phone. False when the app would have been left.
  Future<bool> back(WidgetTester tester) async {
    var leaves = false;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'SystemNavigator.pop') leaves = true;
        return null;
      },
    );
    await tester.binding.handlePopRoute();
    await settle(tester);
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      null,
    );
    return !leaves;
  }

  ScrollPosition listOf(WidgetTester tester) => tester
      .stateList<ScrollableState>(find.byType(Scrollable))
      .firstWhere((list) => list.position.axis == .vertical)
      .position;

  testWidgets('the back button goes up the folders, then home', (tester) async {
    final router = await open(
      tester,
      HomeRoutes.browseFilePath('/Chimie/Théorie/Chapitre 1'),
    );
    for (final place in [
      '/home/browse?path=/Chimie/Théorie',
      '/home/browse?path=/Chimie',
      '/home/browse',
      '/home/recent',
    ]) {
      expect(await back(tester), isTrue, reason: 'stays in the app');
      expect(where(router), place);
    }
    expect(await back(tester), isFalse, reason: 'nothing is above the home');

    router.go(HomeRoutes.routes.last.path);
    await settle(tester);
    expect(await back(tester), isTrue);
    expect(where(router), '/home/recent');
  });

  testWidgets('a folder is found again where it was scrolled', (tester) async {
    final router = await open(tester, HomeRoutes.browseFilePath(null));
    expect(listOf(tester).maxScrollExtent, greaterThan(900));
    listOf(tester).jumpTo(620);
    await settle(tester);

    router.go(HomeRoutes.browseFilePath('/Physique'));
    await settle(tester);
    expect(listOf(tester).pixels, 0, reason: 'another folder');
    listOf(tester).jumpTo(90);
    await settle(tester);

    expect(await back(tester), isTrue);
    expect(listOf(tester).pixels, 620);
    // from another page of the home, at the very first frame
    router.go(HomeRoutes.routes.last.path);
    await settle(tester);
    router.go(HomeRoutes.browseFilePath(null));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 220));
    expect(listOf(tester).pixels, 620);
    await settle(tester);
    expect(listOf(tester).pixels, 620);
    router.go(HomeRoutes.browseFilePath('/Physique'));
    await settle(tester);
    expect(listOf(tester).pixels, 90);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a list that is still being read waits for its length', (
    tester,
  ) async {
    final length = ValueNotifier(40);
    Widget list() => MaterialApp(
      home: SamePlace(
        name: 'liste',
        builder: (context, controller) => ValueListenableBuilder(
          valueListenable: length,
          builder: (context, length, _) => ListView(
            controller: controller,
            children: [
              for (var i = 0; i < length; i++)
                SizedBox(height: 100, child: Text('$i')),
            ],
          ),
        ),
      ),
    );
    await tester.pumpWidget(list());
    listOf(tester).jumpTo(2000);
    await tester.pumpWidget(const SizedBox());
    length.value = 0;
    await tester.pumpWidget(list());
    await tester.pump();
    expect(listOf(tester).pixels, 0);
    length.value = 15;
    await tester.pumpAndSettle();
    expect(listOf(tester).pixels, 900);
    length.value = 40;
    await tester.pumpAndSettle();
    expect(listOf(tester).pixels, 2000);

    // whoever scrolls in the meantime knows better
    await tester.pumpWidget(const SizedBox());
    length.value = 15;
    await tester.pumpWidget(list());
    await tester.pumpAndSettle();
    await tester.drag(find.byType(ListView), const Offset(0, 300));
    await tester.pumpAndSettle();
    final chosen = listOf(tester).pixels;
    length.value = 40;
    await tester.pumpAndSettle();
    expect(listOf(tester).pixels, chosen);
  });

  for (final (name, size) in const [
    ('phone', Size(400, 700)),
    ('tablet', Size(1280, 800)),
  ]) {
    testWidgets('the day is there again after its note, $name', (tester) async {
      final day = DateTime(2027, 2, 3);
      final lesson = CalendarEvent(
        id: 'c',
        title: 'Chimie',
        start: day.add(const Duration(hours: 9)),
        end: day.add(const Duration(hours: 11)),
        kind: .course,
      );
      final router = await open(
        tester,
        HomeRoutes.routes.first.path,
        size: size,
      );
      // after the calendar was read, which takes the place of what was there
      final before = Accueil.instance.events;
      addTearDown(() => Accueil.instance.events = before);
      Accueil.instance.events = [lesson];
      final home = tester.element(find.byType(HomePage));
      unawaited(showDay(home, day, from: null, event: lesson));
      final course = find.text('Chimie').hitTestable();
      await settle(tester, () => course.evaluate().isNotEmpty);
      final button = find.text('Commencer mes notes');
      if (name == 'phone') {
        await tester.tap(course.last);
        await settle(tester, () => button.hitTestable().evaluate().isNotEmpty);
      }
      await tester.tap(button);
      await settle(tester);
      expect(find.textContaining('note /Chimie').hitTestable(), findsOneWidget);
      expect(button.hitTestable(), findsNothing);

      expect(await back(tester), isTrue);
      expect(find.textContaining('note /Chimie'), findsNothing);
      expect(button.hitTestable(), findsOneWidget, reason: 'the same lesson');
      for (var i = name == 'phone' ? 2 : 1; i > 0; i--) {
        expect(await back(tester), isTrue);
      }
      expect(find.byTooltip('Le jour d’après'), findsNothing);
      expect(where(router), '/home/recent');
    });
  }

  testWidgets('from a card one goes back to the cards', (tester) async {
    final router = await open(tester, HomeRoutes.routes.first.path);
    unawaited(router.push(RoutePaths.cards));
    await settle(tester);
    unawaited(router.push(RoutePaths.review()));
    await settle(tester);
    expect(find.byType(ReviewPage), findsOneWidget);
    expect(await back(tester), isTrue);
    expect(find.byType(CardsPage), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  group('a board', () {
    final calls = <String>[], opened = <String>[];
    late ArdoiseHall before;
    setUp(() {
      calls.clear();
      opened.clear();
      before = ArdoiseHall.instance;
      ArdoiseHall.instance = ArdoiseHall(
        readCookie: () async => 'k=1',
        client: MockClient((request) async {
          if (request.url.path == '/hall/action') {
            opened.add(RegExp('"id":"([^"]*)').firstMatch(request.body)![1]!);
          }
          if (request.url.path == '/claude/sessions') {
            return http.Response(
              '{"presence":{"etat":"attend","seance":"Ohm","id":"ohm"},'
              '"branche":true,"connecte":true,'
              '"sessions":[{"cours":"ohm","marche":true,"depuis":1},'
              '{"cours":"optique","marche":false,"depuis":1}]}',
              200,
            );
          }
          return http.Response('{"dossiers":[],"ardoises":[]}', 200);
        }),
      );
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(const MethodChannel('ardoise/web'), (
            call,
          ) async {
            calls.add(call.method);
            return null;
          });
    });
    tearDown(() => ArdoiseHall.instance = before);

    Future<void> says(WidgetTester tester, String what, [Object? with_]) async {
      await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
        'ardoise/web',
        const StandardMethodCodec().encodeMethodCall(MethodCall(what, with_)),
        (_) {},
      );
      await settle(tester);
    }

    testWidgets('stays under the teacher’s sessions', (tester) async {
      if (defaultTargetPlatform != .android) return;
      final router = await open(tester, HomeRoutes.routes.first.path);
      unawaited(router.push(RoutePaths.board('ohm')));
      await settle(tester, () => calls.contains('load'));
      await says(tester, 'loaded', {'status': 200, 'path': '/'});
      expect(calls, ['load', 'show', 'show']);
      expect(opened, ['ohm']);
      calls.clear();

      await says(tester, 'claude');
      expect(find.byType(ClaudeSessionsPage), findsOneWidget);
      expect(calls, ['hide'], reason: 'it is over everything otherwise');
      calls.clear();
      expect(await back(tester), isTrue);
      expect(find.byType(ClaudeSessionsPage), findsNothing);
      expect(calls.toSet(), {'show'}, reason: 'as it was: not loaded again');
      expect(find.byType(ArdoisePage), findsOneWidget);
      expect(opened.last, 'ohm');

      // another one chosen there takes its place
      await says(tester, 'claude');
      calls.clear();
      router.pop('optique');
      await settle(tester, () => opened.last == 'optique');
      await settle(tester);
      expect(where(router), contains('optique'));
      expect(calls, contains('load'));
      expect(await back(tester), isTrue);
      expect(where(router), '/home/recent', reason: 'one step, not two');
      await tester.pumpWidget(const SizedBox());
    });
  });
}
