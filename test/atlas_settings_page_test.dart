// The settings: those of every day first, the others behind one line.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:saber/atlas/hall/ardoise_hall.dart';
import 'package:saber/atlas/places.dart';
import 'package:saber/atlas/ui/ardoise_theme.dart';
import 'package:saber/components/settings/settings_group.dart';
import 'package:saber/data/file_manager/file_manager.dart';
import 'package:saber/data/flavor_config.dart';
import 'package:saber/data/prefs.dart';
import 'package:saber/data/routes.dart';
import 'package:saber/data/sentry/sentry_init.dart';
import 'package:saber/i18n/strings.g.dart';
import 'package:saber/pages/home/more_settings.dart';
import 'package:saber/pages/home/settings.dart';

import 'utils/test_mock_channel_handlers.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late List<String> opened;

  setUpAll(() async {
    setupMockPathProvider();
    await FileManager.init(shouldWatchRootDirectory: false);
    await LocaleSettings.setLocaleRaw('fr');
  });
  setUp(() {
    FlavorConfig.setup();
    disableSentryForTesting();
    opened = [];
    SamePlace.forgetAll();
    stows.ardoiseUrl.value = '';
    final before = ArdoiseHall.instance;
    ArdoiseHall.instance = ArdoiseHall(); // a device without a server
    addTearDown(() => ArdoiseHall.instance = before);
  });

  Future<void> open(WidgetTester tester, Size size, {double text = 1}) async {
    tester.view
      ..physicalSize = size
      ..devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = text;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpWidget(
      MaterialApp.router(
        theme: ArdoiseTheme.of(.light, .android),
        routerConfig: GoRouter(
          routes: [
            GoRoute(path: '/', builder: (_, _) => const SettingsPage()),
            for (final path in [
              RoutePaths.teacherRoute,
              RoutePaths.atelierRoute,
              RoutePaths.agendas,
              RoutePaths.pen,
              RoutePaths.cards,
              RoutePaths.rappels,
              RoutePaths.tour,
            ])
              GoRoute(
                path: path,
                builder: (_, state) {
                  opened.add(state.uri.path);
                  return const Scaffold(body: Text('ailleurs'));
                },
              ),
          ],
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, String text) async {
    if (find.text(text).hitTestable().evaluate().isEmpty) {
      await tester.ensureVisible(find.text(text));
    }
    await tester.pumpAndSettle();
    await tester.tap(find.text(text));
    await tester.pumpAndSettle();
  }

  for (final (size, text) in const [
    (Size(360, 640), 1.0),
    (Size(360, 640), 1.6),
    (Size(800, 1280), 1.0),
    (Size(1280, 800), 1.0),
  ]) {
    testWidgets('all fit at $size, letters × $text', (tester) async {
      await open(tester, size, text: text);
      expect(tester.takeException(), isNull);
      expect(find.byType(SettingsGroup), findsNWidgets(5));
      await tap(tester, 'Plus de réglages');
      expect(find.byType(MoreSettingsPage), findsOneWidget);
      expect(find.byType(SettingsGroup), findsNWidgets(4));
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('each line leads where it says', (tester) async {
    await open(tester, const Size(800, 1280));
    for (final (title, path) in [
      ('Ton atelier', RoutePaths.atelierRoute),
      ('Ton prof', RoutePaths.teacherRoute),
      ('Agendas', RoutePaths.agendas),
      ('Stylet', RoutePaths.pen),
      ('Cartes de révision', RoutePaths.cards),
      ('Rappels', RoutePaths.rappels),
      ('Revoir la visite', RoutePaths.tour),
    ]) {
      await tap(tester, title);
      expect(opened.last, path);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
    }
  });

  testWidgets('a switch changes what it says', (tester) async {
    addTearDown(
      () => stows.atlasCalculator.value = stows.atlasCalculator.defaultValue,
    );
    await open(tester, const Size(800, 1280));
    await tap(tester, 'Calculatrice');
    expect(stows.atlasCalculator.value, isFalse);
  });
}
