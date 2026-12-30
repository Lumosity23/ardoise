// The user's own server: which links are good, joining it, leaving it.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:saber/atlas/accueil/accueil.dart';
import 'package:saber/atlas/atelier/atelier.dart';
import 'package:saber/atlas/atelier/atelier_page.dart';
import 'package:saber/atlas/atelier/scan.dart';
import 'package:saber/atlas/cards/cards.dart';
import 'package:saber/atlas/hall/ardoise_hall.dart';
import 'package:saber/atlas/prof/teacher_page.dart';
import 'package:saber/atlas/sync/atlas_sync_service.dart';
import 'package:saber/data/flavor_config.dart';
import 'package:saber/data/prefs.dart';
import 'package:saber/data/routes.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final support = Directory.systemTemp.createTempSync('atelier');
  tearDownAll(() => support.deleteSync(recursive: true));
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'),
        (call) async => support.path,
      );
  FlavorConfig.setup();

  test('only a link that authorises a device, and never in the clear', () {
    String? link(String text) => Atelier.linkOf(text)?.toString();
    const good = 'https://ardoise.tail1.ts.net/entrer#aB3_-xyz';
    expect(link(' $good\n'), good);
    expect(link('https://ardoise.exemple.com:8443/entrer#aB3xyz'), isNotNull);
    expect(link('http://localhost:7420/entrer#aB3xyz'), isNotNull);
    for (final bad in [
      '',
      'aB3xyz',
      'https://ardoise.tail1.ts.net',
      'https://ardoise.tail1.ts.net/entrer',
      'https://ardoise.tail1.ts.net/hall#aB3xyz',
      'http://ardoise.tail1.ts.net/entrer#aB3xyz',
      'https://quelquun@ardoise.tail1.ts.net/entrer#aB3xyz',
      'ardoise://x/entrer#aB3xyz',
      'https://x/entrer#a b',
    ]) {
      expect(link(bad), isNull, reason: bad);
    }
  });

  group('the page', () {
    late ArdoiseHall hall;
    late bool isUp, isAuthorised, agrees;
    late List<String> opened;
    const link = 'https://ardoise.tail1.ts.net/entrer#aB3xyz';

    setUp(() {
      isUp = true;
      isAuthorised = agrees = false;
      opened = [];
      final before = ArdoiseHall.instance;
      final client = MockClient((request) async {
        if (!isUp) throw const SocketException('nobody');
        return switch (request.url.path) {
          '/web/style.css' => http.Response('', 200),
          _ when !isAuthorised => http.Response('non', 403),
          '/hall/donnees' => http.Response(
            '{"dossiers":[],"ardoises":[]}',
            200,
          ),
          _ => http.Response('{}', 404),
        };
      });
      // what the last test left unfinished never ends
      Accueil.instance = Accueil();
      Cards.instance = Cards();
      hall = ArdoiseHall.instance = ArdoiseHall(
        client: client,
        readCookie: () async => 'k=1',
      );
      stows.ardoiseUrl.value = '';
      addTearDown(() {
        ArdoiseHall.instance = before;
        stows.ardoiseUrl.value = '';
        AtlasSyncService.instance.forgetQueue();
      });
    });

    Future<void> open(
      WidgetTester tester,
      String location, {
      bool? canHost,
    }) async {
      tester.view
        ..physicalSize = const Size(800, 1000)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final client = MockClient((request) async {
        if (!isUp) throw const SocketException('nobody');
        return http.Response('', 200);
      });
      await tester.pumpWidget(
        MaterialApp.router(
          routerConfig: GoRouter(
            initialLocation: location,
            routes: [
              GoRoute(
                path: RoutePaths.atelierRoute,
                builder: (context, state) => AtelierPage(
                  link: state.uri.queryParameters['lien'],
                  client: client,
                  canHost: canHost,
                ),
              ),
              GoRoute(
                path: RoutePaths.teacherRoute,
                builder: (context, state) => const TeacherPage(),
              ),
              GoRoute(
                path: RoutePaths.boardRoute,
                // stands for the server's page, where the user agrees or not
                builder: (context, state) => TextButton(
                  onPressed: () {
                    opened.add(
                      '${stows.ardoiseUrl.value} '
                      '${state.uri.queryParameters['code']}',
                    );
                    isAuthorised = agrees;
                    context.pop();
                  },
                  child: const Text('la page du serveur'),
                ),
              ),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    /// The files of the app are touched for real.
    Future<void> settle(WidgetTester tester, [Finder? until]) async {
      for (var i = 0; i < (until == null ? 30 : 500); i++) {
        if (until != null && until.evaluate().isNotEmpty) return;
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    testWidgets('nothing leaves before the user agrees', (tester) async {
      await open(tester, RoutePaths.atelier(link));
      expect(find.text(link), findsOneWidget);
      expect(
        find.text('Tes notes seront copiées sur ardoise.tail1.ts.net.'),
        findsOneWidget,
      );
      expect(stows.ardoiseUrl.value, isEmpty);
      expect(opened, isEmpty);
    });

    testWidgets('a bad link, or a server that is off', (tester) async {
      await open(tester, RoutePaths.atelier());
      await tester.enterText(find.byType(TextField), 'https://x.fr/entrer');
      await tester.pump();
      await tester.tap(find.text('Relier cet appareil'));
      await settle(tester);
      expect(find.textContaining('Ce n’est pas le bon lien'), findsOneWidget);

      isUp = false;
      await tester.enterText(find.byType(TextField), link);
      await tester.pump();
      await tester.tap(find.text('Relier cet appareil'));
      await settle(tester);
      expect(find.textContaining('ne répond pas'), findsOneWidget);
      expect(stows.ardoiseUrl.value, isEmpty);
      expect(opened, isEmpty);
    });

    testWidgets('refused: this device is as it was', (tester) async {
      await open(tester, RoutePaths.atelier(link));
      await tester.tap(find.text('Relier cet appareil'));
      await settle(tester, find.text('la page du serveur'));
      await tester.tap(find.text('la page du serveur'));
      await settle(tester, find.textContaining('n’a pas été autorisé'));
      expect(opened, ['https://ardoise.tail1.ts.net aB3xyz']);
      expect(stows.ardoiseUrl.value, isEmpty);
      expect(find.textContaining('n’a pas été autorisé'), findsOneWidget);
    });

    testWidgets('joins, then leaves', (tester) async {
      agrees = true;
      final known = File('${support.path}/atlas_sync/note.json')
        ..createSync(recursive: true);
      await open(tester, RoutePaths.atelier(link));
      await tester.tap(find.text('Relier cet appareil'));
      await settle(tester, find.text('la page du serveur'));
      expect(
        known.existsSync(),
        isFalse,
        reason: 'what another server had says nothing about this one',
      );
      await tester.tap(find.text('la page du serveur'));
      await settle(tester, find.text('ardoise.tail1.ts.net'));
      expect(stows.ardoiseUrl.value, 'https://ardoise.tail1.ts.net');
      expect(hall.state, ArdoiseHallState.ready);
      expect(find.text('ardoise.tail1.ts.net'), findsOneWidget);

      await tester.tap(find.text('Quitter cet atelier'));
      await tester.pumpAndSettle();
      isAuthorised = false;
      await tester.tap(find.widgetWithText(FilledButton, 'Quitter'));
      await settle(tester, find.text('Relier cet appareil'));
      expect(stows.ardoiseUrl.value, isEmpty);
      expect(find.text('Relier cet appareil'), findsOneWidget);
    });

    group('with the camera', () {
      Object? seen;
      setUp(() {
        QrScan.isPossibleOverride = true;
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(const MethodChannel('ardoise/scan'), (
              call,
            ) async {
              expect(call.method, 'scanner');
              if (seen case final PlatformException e) throw e;
              return seen;
            });
      });
      tearDown(() => QrScan.isPossibleOverride = null);

      testWidgets('the code joins at once', (tester) async {
        seen = link;
        agrees = true;
        await open(tester, RoutePaths.atelier(), canHost: false);
        expect(find.byType(TextField), findsNothing);
        await tester.ensureVisible(find.text('Scanner le code'));
        await tester.tap(find.text('Scanner le code'));
        await settle(tester, find.text('la page du serveur'));
        await tester.tap(find.text('la page du serveur'));
        await settle(tester, find.text('ardoise.tail1.ts.net'));
        expect(opened, ['https://ardoise.tail1.ts.net aB3xyz']);
        expect(stows.ardoiseUrl.value, 'https://ardoise.tail1.ts.net');
      });

      testWidgets('another code, no camera, or a change of mind', (
        tester,
      ) async {
        await open(tester, RoutePaths.atelier(), canHost: false);
        Future<void> scan(Object? what) async {
          seen = what;
          await tester.ensureVisible(find.text('Scanner le code'));
          await tester.tap(find.text('Scanner le code'));
          await tester.pumpAndSettle();
        }

        await scan(null);
        expect(find.byType(TextField), findsNothing, reason: 'just closed');
        await scan('https://example.com/menu');
        expect(find.textContaining('pas le code d’Ardoise'), findsOneWidget);
        await scan(PlatformException(code: 'camera'));
        expect(find.textContaining('n’a pas le droit'), findsOneWidget);
        expect(find.byType(TextField), findsOneWidget);
        expect(stows.ardoiseUrl.value, isEmpty);
        expect(opened, isEmpty);
      });
    });

    testWidgets('the two Claude Code are told apart', (tester) async {
      stows.atlasTeacher.value = '';
      await open(tester, RoutePaths.teacher());
      await tester.tap(find.text('Continuer avec Claude Agent'));
      await settle(tester);
      expect(find.text('Claude Agent sur cet ordinateur'), findsOneWidget);
      await tester.ensureVisible(find.text('Plutôt sur ton serveur ?'));
      await tester.tap(find.text('Plutôt sur ton serveur ?'));
      await tester.pumpAndSettle();
      expect(find.text('Relier cet appareil'), findsOneWidget);
    });
  });
}
