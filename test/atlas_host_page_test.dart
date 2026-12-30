// « Ce PC, ton atelier »: what the user is told before it's on, then what is
// asked of them, following the state of the engine.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:saber/atlas/atelier/atelier_page.dart';
import 'package:saber/atlas/atelier/host/atelier_host.dart';
import 'package:saber/atlas/atelier/host/devices.dart';
import 'package:saber/atlas/atelier/host/host_page.dart';
import 'package:saber/atlas/atelier/host/host_scenes.dart';
import 'package:saber/atlas/atelier/host/share_choice.dart';
import 'package:saber/atlas/atelier/host/tailscale.dart';
import 'package:saber/atlas/harness/provider.dart';
import 'package:saber/atlas/harness/teacher_choice.dart';
import 'package:saber/atlas/prof/teacher_doors.dart';
import 'package:saber/data/flavor_config.dart';
import 'package:saber/data/prefs.dart';
import 'package:saber/data/routes.dart';

import 'utils/test_mock_channel_handlers.dart';

/// The engine, without a computer around it.
class _Host() extends AtelierHost {
  final done = <String>[];
  final all = <HostDevice>[];
  var _state = HostState.off, _isOn = false, _starts = false, _links = 0;
  TailscaleState? _tailscale;
  Uri? _page, signIn = Uri.parse('https://login.tailscale.com/a/1');
  String? _problem;
  Object? breaks;

  void become(
    HostState state, {
    TailscaleState? tailscale,
    Uri? page,
    String? problem,
  }) {
    _isOn = state != .off;
    _state = state;
    _tailscale = tailscale;
    _page = page;
    _problem = problem;
    notifyListeners();
  }

  void come(String name) {
    all.add(
      HostDevice(
        id: '${all.length}',
        name: name,
        added: DateTime.now(),
        lastSeen: DateTime.now(),
      ),
    );
    notifyListeners();
  }

  @override
  HostState get state => _state;
  @override
  bool get isOn => _isOn;
  @override
  TailscaleState? get tailscale => _tailscale;
  @override
  Uri? get page => _page;
  @override
  String? get problem => _problem;
  @override
  List<HostDevice> get devices => all;
  @override
  HostDevice? get newcomer => all.lastOrNull;
  @override
  bool get startsWithComputer => _starts;
  @override
  Future<void> setStartsWithComputer(bool value) async {
    done.add('starts $value');
    _starts = value;
    notifyListeners();
  }

  @override
  Future<void> turnOn() async {
    done.add('on');
    if (breaks case final problem?) throw problem;
    become(.starting);
  }

  @override
  Future<void> turnOff() async {
    done.add('off');
    become(.off);
  }

  @override
  Future<void> look() async => done.add('look');
  @override
  Future<Uri?> signInPage() async => signIn;
  @override
  Uri newLink() {
    if (_state != .ready) throw StateError('not ready');
    return Uri.parse('https://pc.tail1.ts.net/entrer#code${++_links}');
  }

  @override
  void removeDevice(String id) {
    all.removeWhere((one) => one.id == id);
    notifyListeners();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _Host host;
  late List<Uri> launched, opened;

  setUp(() {
    setupMockPathProvider();
    FlavorConfig.setup();
    stows.ardoiseUrl.value = '';
    TeacherChoice.current = null;
    stows.atlasNotShared.value = [];
    launched = [];
    opened = [];
    final before = AtelierHost.instance;
    AtelierHost.instance = host = _Host();
    addTearDown(() => AtelierHost.instance = before);
  });

  Future<void> open(
    WidgetTester tester, {
    String at = HostPage.path,
    Size size = const Size(1280, 800),
    TargetPlatform platform = .windows,
    bool canHost = true,
  }) async {
    tester.view
      ..physicalSize = size
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp.router(
        theme: ThemeData(platform: platform),
        routerConfig: GoRouter(
          initialLocation: at,
          routes: [
            GoRoute(
              path: RoutePaths.atelierRoute,
              builder: (_, _) => AtelierPage(canHost: canHost),
            ),
            GoRoute(
              path: HostPage.path,
              builder: (_, _) => HostPage(
                launch: (page) async {
                  launched.add(page);
                  return true;
                },
              ),
            ),
            GoRoute(
              path: RoutePaths.teacherRoute,
              builder: (_, state) {
                opened.add(state.uri);
                return const Text('le prof');
              },
            ),
            GoRoute(
              path: RoutePaths.home,
              builder: (_, _) => const Text('nid'),
            ),
          ],
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, Finder what) async {
    await tester.ensureVisible(what);
    await tester.pumpAndSettle();
    await tester.tap(what);
    // something may turn for as long as the computer works
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }

  Future<void> next(WidgetTester tester) => tap(tester, find.text('Suivant'));

  /// The engine says something new.
  Future<void> then(WidgetTester tester, VoidCallback what) async {
    what();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }

  group('before it is on', () {
    for (final size in const [
      Size(1280, 800), Size(700, 900), Size(480, 560), //
    ]) {
      testWidgets('all is said at $size', (tester) async {
        TeacherChoice.current = TeacherChoice(
          provider: Provider.byId('mistral')!,
          model: 'mistral-large-latest',
        );
        await open(tester, size: size);
        expect(find.text('Ce PC, ton atelier'), findsOneWidget);
        await next(tester);
        expect(find.text('« À faire »'), findsOneWidget);
        await next(tester);
        expect(
          find.textContaining('tant que ton PC est allumé, même si tu fermes'),
          findsOneWidget,
        );
        expect(find.text('Démarrer Ardoise avec le PC'), findsOneWidget);
        await next(tester);
        expect(find.text('Le prof ne répond pas'), findsOneWidget);
        await next(tester);
        expect(find.text('mistral-large-latest'), findsOneWidget);
        expect(find.textContaining('Claude'), findsNothing);
        expect(tester.takeException(), isNull);
        expect(host.done, isEmpty, reason: 'nothing before the user agrees');
        await tap(tester, find.text('Activer sur ce PC'));
        expect(host.done, ['on']);
      });
    }

    testWidgets('starting with the computer is the choice of the user', (
      tester,
    ) async {
      await open(tester);
      await next(tester);
      await next(tester);
      final box = find.byType(Checkbox);
      expect(tester.widget<Checkbox>(box).value, isFalse);
      await tap(tester, box);
      expect(tester.widget<Checkbox>(box).value, isTrue);
      await next(tester);
      await next(tester);
      expect(host.done, isEmpty, reason: 'one may still leave');
      await tap(tester, find.text('Activer sans prof pour l’instant'));
      expect(host.done, ['starts true', 'on']);
    });

    testWidgets('a teacher can be chosen on the way', (tester) async {
      await open(tester);
      for (var i = 0; i < 4; i++) {
        await next(tester);
      }
      await tap(tester, find.byType(ClaudeButton));
      await tester.pumpAndSettle();
      expect(opened.single.queryParameters, {'par': 'claude'});
    });

    testWidgets('one goes back, then out', (tester) async {
      await open(tester, at: RoutePaths.atelier());
      await tap(tester, find.text('Voir comment ça marche'));
      await tester.pumpAndSettle();
      await next(tester);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('Ce PC, ton atelier'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('Utiliser ce PC'), findsOneWidget);
      expect(host.done, isEmpty);
    });

    testWidgets('it says so when the computer refuses', (tester) async {
      host.breaks = const FormatException('no');
      await open(tester);
      for (var i = 0; i < 4; i++) {
        await next(tester);
      }
      await tap(tester, find.text('Activer sans prof pour l’instant'));
      expect(find.textContaining('Ça n’a pas marché'), findsOneWidget);
      expect(host.isOn, isFalse);
    });

    testWidgets('it speaks of what is there on each computer', (tester) async {
      for (final (platform, words) in const [
        (TargetPlatform.windows, 'près de l’heure'),
        (TargetPlatform.macOS, 'dans la barre du haut'),
        (TargetPlatform.linux, 'ouvre Ardoise comme d’habitude'),
      ]) {
        await tester.pumpWidget(const SizedBox());
        await open(tester, platform: platform);
        await next(tester);
        await next(tester);
        expect(find.textContaining(words), findsOneWidget);
        expect(
          find.text(
            'Démarrer Ardoise avec le ${platform == .macOS ? 'Mac' : 'PC'}',
          ),
          findsOneWidget,
        );
      }
    });
  });

  testWidgets('Tailscale, step by step, then the code, then the device', (
    tester,
  ) async {
    host.become(.needsTailscale, tailscale: .missing);
    await open(tester);
    await tap(tester, find.text('Télécharger Tailscale'));
    expect(launched, [Tailscale.downloadPage]);

    await then(
      tester,
      () => host.become(.needsTailscale, tailscale: .signedOut),
    );
    await tap(tester, find.text('Me connecter'));
    expect(launched.last, host.signIn);
    host.signIn = null;
    await tap(tester, find.text('Me connecter'));
    expect(
      find.text('Ouvre Tailscale sur ton PC, et connecte-toi dedans.'),
      findsOneWidget,
    );

    await then(tester, () => host.become(.needsTailscale, tailscale: .stopped));
    expect(find.text('Allume Tailscale'), findsOneWidget);
    await tap(tester, find.text('Regarder de nouveau'));
    expect(host.done.last, 'look');

    final page = Uri.parse('https://login.tailscale.com/f/serve?node=1');
    await then(
      tester,
      () => host.become(.needsHttps, tailscale: .ready, page: page),
    );
    expect(find.textContaining('liste publique'), findsOneWidget);
    await tap(tester, find.text('Ouvrir la page'));
    expect(launched.last, page);

    await then(tester, () => host.become(.starting, tailscale: .ready));
    expect(find.text('Je prépare ton PC'), findsOneWidget);

    await then(tester, () => host.become(.ready, tailscale: .ready));
    QrView code() => tester.widget(find.byType(QrView));
    expect(code().data, 'https://pc.tail1.ts.net/entrer#code1');
    // the one on the screen is always good
    await tester.pump(HostDevices.codeLife);
    expect(code().data, endsWith('#code2'));

    await then(tester, () => host.come('Tablette'));
    expect(find.text('Ta tablette est reliée'), findsOneWidget);
    await tap(tester, find.text('Relier un autre appareil'));
    expect(code().data, endsWith('#code3'));
    await then(tester, () => host.come('Téléphone'));
    expect(find.text('Ton téléphone est relié'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('what the user unchecks is kept, and said', (tester) async {
    TeacherChoice.current = TeacherChoice(
      provider: Provider.byId('mistral')!,
      model: 'mistral-large-latest',
    );
    await open(tester);
    await next(tester);
    await tap(tester, find.text('Ton prof'));
    expect(host.shares(.teacher), isFalse);
    await next(tester);
    await next(tester);
    expect(find.text('Le prof ne répond pas'), findsNothing);
    await next(tester);
    expect(find.text('Ton prof reste ici'), findsOneWidget);
    await tap(tester, find.text('Activer sur ce PC'));
    await then(tester, () => host.become(.ready, tailscale: .ready));
    await then(tester, () => host.come('Tablette'));
    expect(find.textContaining('Ton prof y répond'), findsNothing);
  });

  testWidgets('the choice can change afterwards', (tester) async {
    host.become(.ready, tailscale: .ready);
    await open(tester, at: RoutePaths.atelier());
    expect(find.text('Tout'), findsOneWidget);
    await tap(tester, find.text('Tout'));
    await tester.pumpAndSettle();
    await tap(
      tester,
      find.descendant(
        of: find.byType(ShareChoice),
        matching: find.text('Tes agendas'),
      ),
    );
    expect(host.shares(.calendars), isFalse);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('6 choses sur 7'), findsOneWidget);
  });

  testWidgets('what goes wrong is said, and tried again', (tester) async {
    host.become(.stuck, tailscale: .ready, problem: 'Tailscale a refusé.');
    await open(tester);
    expect(find.text('Tailscale a refusé.'), findsOneWidget);
    await tap(tester, find.text('Réessayer'));
    expect(host.done, ['look']);
  });

  group('the page of the atelier', () {
    testWidgets('offers both ways on a computer', (tester) async {
      await open(tester, at: RoutePaths.atelier());
      expect(find.text('Utiliser ce PC'), findsOneWidget);
      expect(find.text('J’ai déjà un atelier'), findsOneWidget);
      expect(find.byType(TextField), findsOneWidget);
      expect(find.textContaining('curl'), findsNothing);
      await tap(tester, find.text('J’ai un serveur Linux'));
      expect(find.textContaining('curl'), findsOneWidget);
    });

    for (final size in const [Size(360, 640), Size(800, 1280)]) {
      testWidgets('says what to do on the computer at $size', (tester) async {
        await open(
          tester,
          at: RoutePaths.atelier(),
          size: size,
          platform: .android,
          canHost: false,
        );
        expect(find.text('1. Sur ton ordinateur'), findsOneWidget);
        expect(find.text('Voir comment ça marche'), findsNothing);
        expect(find.byType(TextField, skipOffstage: false), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('says how it goes, once it is on', (tester) async {
      host
        ..become(.ready, tailscale: .ready)
        ..come('Tablette');
      await open(tester, at: RoutePaths.atelier());
      expect(find.text('Ton atelier marche'), findsOneWidget);
      expect(find.textContaining('Relié aujourd’hui'), findsOneWidget);

      await tap(tester, find.byTooltip('Retirer'));
      await tap(tester, find.widgetWithText(FilledButton, 'Retirer'));
      await tester.pumpAndSettle();
      expect(host.all, isEmpty);
      expect(find.text('Aucun pour l’instant.'), findsOneWidget);

      await tap(tester, find.byType(Switch));
      expect(host.startsWithComputer, isTrue);

      await tap(tester, find.text('Arrêter l’atelier'));
      await tap(tester, find.widgetWithText(FilledButton, 'Arrêter'));
      await tester.pumpAndSettle();
      expect(host.done.last, 'off');
      expect(find.text('Utiliser ce PC'), findsOneWidget);
    });

    testWidgets('leads back to what is still to do', (tester) async {
      host.become(.needsTailscale, tailscale: .signedOut);
      await open(tester, at: RoutePaths.atelier());
      await tap(tester, find.text('Continuer'));
      await tester.pumpAndSettle();
      expect(find.text('Connecte-toi à Tailscale'), findsOneWidget);
    });
  });
}
