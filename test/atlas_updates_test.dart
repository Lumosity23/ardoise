import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:saber/atlas/hall/ardoise_hall.dart';
import 'package:saber/atlas/updates/app_update_card.dart';
import 'package:saber/atlas/updates/app_updates.dart';
import 'package:saber/atlas/updates/update_source.dart';
import 'package:saber/data/flavor_config.dart';
import 'package:saber/data/prefs.dart';

import 'utils/test_mock_channel_handlers.dart';

/// The rules of `app.js`, in short.
class _Server {
  final apk = [for (var i = 0; i < 300000; i++) i * 7 % 256];
  late var hash = '${sha256.convert(apk)}';
  var newest = 30;
  var isOnline = true;

  /// The network stops after that many bytes, this many times.
  var cuts = 0;
  static const cutAfter = 100000;
  final ranges = <String?>[];

  Future<http.StreamedResponse> answer(
    http.BaseRequest request,
    http.ByteStream _,
  ) async {
    if (!isOnline) throw const SocketException('offline');
    if (request.url.path == '/app/version') {
      final body = utf8.encode(
        jsonEncode({
          'numero': newest,
          'date': DateTime(2026, 12, 25).millisecondsSinceEpoch,
          'taille': apk.length,
          'sha256': hash,
          'nouveautes': [
            for (final number in [30, 20, 10])
              {
                'numero': number,
                'date': 0,
                'textes': ['Nouveauté $number'],
              },
          ],
        }),
      );
      return http.StreamedResponse(.value(body), 200);
    }
    expect(request.url.path, '/app/apk/$newest');
    final range = request.headers['range'];
    ranges.add(range);
    final from = range == null ? 0 : int.parse(range.split(RegExp('[=-]'))[1]);
    Stream<List<int>> bytes() async* {
      final end = cuts > 0 ? min(from + cutAfter, apk.length) : apk.length;
      for (var i = from; i < end; i += 10000) {
        yield apk.sublist(i, min(i + 10000, end));
      }
      if (cuts > 0) {
        cuts--;
        throw const SocketException('cut');
      }
    }

    return http.StreamedResponse(bytes(), from == 0 ? 200 : 206);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setupMockPathProvider();
  FlavorConfig.setup();

  late _Server server;
  late List<File> installed;
  late (ArdoiseHall, AppUpdates) before;
  AppUpdates updates({int? version = 10}) => AppUpdates.instance = AppUpdates(
    source: const ServerUpdates(),
    readInstalled: () async => version,
    install: (apk) async {
      installed.add(apk);
      return null;
    },
  );

  setUp(() async {
    before = (ArdoiseHall.instance, AppUpdates.instance);
    stows.atlasUpdateLater.value = 0;
    installed = [];
    server = _Server();
    ArdoiseHall.instance = ArdoiseHall(
      client: MockClient.streaming(server.answer),
      readCookie: () async => 'k=1',
    );
  });
  tearDown(() async {
    // nothing is offered any more: the files of this test go away
    server
      ..isOnline = true
      ..newest = 0;
    await updates().check(now: true);
    ArdoiseHall.instance = before.$1;
    AppUpdates.instance = before.$2;
  });

  test('says what changed since the version of this device', () async {
    final app = updates();
    await app.check();
    expect(app.update?.number, 30);
    expect(app.update?.news, ['Nouveauté 30', 'Nouveauté 20']);

    final same = updates(version: 30);
    await same.check();
    expect(same.update, isNull);
    expect(same.isKnown, isTrue);

    final notAndroid = updates(version: null);
    await notAndroid.check();
    expect(notAndroid.update, isNull);
  });

  test('everybody has those of the project’s page', () async {
    final file = [for (var i = 0; i < 5000; i++) i % 256];
    final asked = <String>[];
    var status = 200;
    AppUpdates on(String system) => AppUpdates.instance = AppUpdates(
      readInstalled: () async => 1001,
      install: (file) async {
        installed.add(file);
        return null;
      },
      source: GitHubUpdates(
        system: system,
        page: 'https://exemple.org/releases',
        client: MockClient.streaming((request, _) async {
          asked.add(request.url.path);
          if (!request.url.path.endsWith('/version.json')) {
            return http.StreamedResponse(.value(file), 200);
          }
          final json = jsonEncode({
            'numero': 1003,
            'nom': '0.1.0-alpha.3',
            'date': 0,
            'nouveautes': [
              for (final number in [1003, 1002, 1001])
                {
                  'numero': number,
                  'textes': ['Nouveauté $number'],
                },
            ],
            'fichiers': {
              'windows': {
                'fichier': 'Ardoise-Windows.exe',
                'taille': file.length,
                'sha256': '${sha256.convert(file)}',
              },
            },
          });
          return http.StreamedResponse(.value(utf8.encode(json)), status);
        }),
      ),
    );

    final app = on('windows');
    await app.check();
    expect(app.update?.news, ['Nouveauté 1003', 'Nouveauté 1002']);
    await app.start();
    expect(app.problem, isNull);
    expect(installed.single.readAsBytesSync(), file);
    expect(asked, [
      '/releases/latest/download/version.json',
      '/releases/download/v0.1.0-alpha.3/Ardoise-Windows.exe',
    ]);

    // nothing was made for this one
    final linux = on('linux');
    await linux.check();
    expect(linux.update, isNull);
    expect(linux.isKnown, isTrue);

    // there is no version yet
    status = 404;
    final early = on('windows');
    await early.check(now: true);
    expect(early.update, isNull);
    expect(early.isKnown, isFalse);
  });

  test('without a network, says nothing and asks again', () async {
    server.isOnline = false;
    final app = updates();
    await app.check();
    expect(app.update, isNull);
    server.isOnline = true;
    await app.check();
    expect(app.update, isNotNull);
  });

  test(
    'goes on where the network stopped, and installs the same file',
    () async {
      server.cuts = 2;
      final app = updates();
      await app.check();
      await app.start();
      expect(app.problem, isNull);
      expect(server.ranges, [null, 'bytes=100000-', 'bytes=200000-']);
      expect(installed.single.readAsBytesSync(), server.apk);
      expect(app.step, AppUpdateStep.ready);

      // Android was told no: the file is still there
      await app.start();
      expect(server.ranges, hasLength(3));
      expect(installed, hasLength(2));
    },
  );

  test('a damaged file is never installed', () async {
    server.hash = 'other';
    final app = updates();
    await app.check();
    await app.start();
    expect(installed, isEmpty);
    expect(app.problem, 'Le fichier est arrivé abîmé');
    expect(app.step, AppUpdateStep.waiting);
  });

  test('a network that is gone stops the download, then it goes on', () async {
    final app = updates();
    await app.check();
    server.isOnline = false;
    await app.start();
    expect(app.problem, isNotNull);
    server.isOnline = true;
    await app.start();
    expect(app.problem, isNull);
    expect(installed, hasLength(1));
  });

  test('once it is installed, its file goes away', () async {
    final app = updates();
    await app.check();
    await app.start();
    final apk = installed.single;
    expect(apk.existsSync(), isTrue);
    await updates(version: 30).check();
    expect(apk.existsSync(), isFalse);
  });

  /// The home, or what stands for it.
  Future<void> showHome(WidgetTester tester) => tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => Column(
            children: [
              const AppUpdateTile(),
              TextButton(
                onPressed: () => showAppUpdate(context),
                child: const Text('Accueil'),
              ),
            ],
          ),
        ),
      ),
    ),
  );

  testWidgets('a little window says it once, then the settings have it', (
    tester,
  ) async {
    final app = updates();
    await tester.runAsync(app.check);
    expect(app.isAnnounced, isTrue);
    await showHome(tester);
    await tester.tap(find.text('Accueil'));
    await tester.pumpAndSettle();
    expect(find.text('Ardoise a du nouveau'), findsOneWidget);
    expect(find.text('Nouveauté 30'), findsOneWidget);
    expect(find.text('Nouveauté 20'), findsOneWidget);
    expect(find.text('Nouveauté 10'), findsNothing);
    await tester.tap(find.text('Plus tard'));
    await tester.pumpAndSettle();
    expect(app.isAnnounced, isFalse);

    expect(find.text('Nouvelle version du ven. 25 déc.'), findsOneWidget);
    await tester.tap(find.text('Mises à jour'));
    await tester.pumpAndSettle();
    expect(find.text('Ardoise a du nouveau'), findsOneWidget);
  });

  testWidgets('one touch downloads, then Android’s own window comes', (
    tester,
  ) async {
    final app = updates();
    await tester.runAsync(app.check);
    await showHome(tester);
    await tester.tap(find.text('Accueil'));
    await tester.pumpAndSettle();

    Future<void> touch(String button) async {
      await tester.tap(find.textContaining(button));
      // frames go by meanwhile, as on a device
      for (var i = 0; i < 2000; i++) {
        await tester.pump(const Duration(milliseconds: 1));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 1)),
        );
        if (i > 20 && app.step == .ready) break;
      }
      await tester.pumpAndSettle();
    }

    await touch('Mettre à jour (');
    expect(installed, hasLength(1));
    // Android was told no
    await touch('Installer');
    expect(installed, hasLength(2));
    await tester.tap(find.text('Plus tard'));
    await tester.pumpAndSettle();
    expect(app.isAnnounced, isFalse);
  });

  test('done while the user does something else: it waits for them', () async {
    final app = updates();
    await app.check();
    app.later();
    await app.start(mayInstall: () => false);
    expect(installed, isEmpty);
    expect(app.isAnnounced, isTrue);
    app.later();
    expect(app.isAnnounced, isFalse);
    await app.start();
    expect(installed, hasLength(1));
  });
}
