import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:golden_screenshot/golden_screenshot.dart';
import 'package:saber/atlas/files/bin_page.dart';
import 'package:saber/atlas/files/note_bin.dart';
import 'package:saber/atlas/sync/atlas_sync_service.dart';
import 'package:saber/atlas/sync/sync_transport.dart';
import 'package:saber/atlas/ui/ardoise_theme.dart';
import 'package:saber/atlas/ui/course_color.dart';
import 'package:saber/data/editor/editor_core_info.dart';
import 'package:saber/data/file_manager/file_manager.dart';
import 'package:saber/data/flavor_config.dart';
import 'package:saber/data/prefs.dart';
import 'package:saber/data/routes.dart';

import 'utils/fake_sync_server.dart';
import 'utils/test_mock_channel_handlers.dart';

final _now = DateTime(2026, 12, 24, 15);

/// One white pixel.
final _picture = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8/5+hHgAHggJ/'
  'PchI7wAAAABJRU5ErkJggg==',
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setupMockPathProvider();
  FlavorConfig.setup();

  final service = AtlasSyncService.instance;
  late Directory folder;
  late FakeSyncServer server;
  setUp(() async {
    folder = Directory.systemTemp.createTempSync('atlas-corbeille-');
    await FileManager.init(
      documentsDirectory: '${folder.path}/notes',
      shouldWatchRootDirectory: false,
    );
    NoteBin.instance = NoteBin(
      directoryOverride: Directory('${folder.path}/corbeille'),
    );
    server = FakeSyncServer();
    service
      ..forgetQueue()
      ..transportOverride = server
      ..stateDirectoryOverride = Directory('${folder.path}/etat')
      ..clock = () => _now;
    stows.atlasCourseColors.value = [];
    CourseColor.choose('/Électricité', .rose);
    CourseColor.choose('/Physique', .lilac);
  });
  tearDown(() {
    service
      ..transportOverride = null
      ..stateDirectoryOverride = null
      ..clock = DateTime.now;
    NoteBin.instance = NoteBin();
    folder.deleteSync(recursive: true);
  });

  bool isThere(String path) =>
      File('${folder.path}/notes$path.sbn2').existsSync();

  /// A note deleted on this device, [ago] before now.
  Future<void> delete(String path, Duration ago, {bool isSeen = false}) async {
    NoteBin.instance.clock = () => _now.subtract(ago);
    final (bytes, _) = EditorCoreInfo(filePath: path)
        .saveToBinary(currentPageIndex: 0);
    await FileManager.writeFile('$path.sbn2', bytes, awaitWrite: true);
    final file = FileManager.getFile('$path.sbn2');
    if (isSeen) File('${file.path}.p').writeAsBytesSync(_picture);
    await NoteBin.instance.keep('$path.sbn2');
    await FileManager.deleteFile('$path.sbn2', alsoUpload: false);
    NoteBin.instance.clock = () => _now;
  }

  /// A note another device deleted.
  Future<void> deleteElsewhere(String id, String path, Duration ago) {
    final time = _now.subtract(ago).millisecondsSinceEpoch;
    final cut = path.lastIndexOf('/');
    return server.push(
      id,
      PushBatch(
        meta: {
          'title': MetaField(path.substring(cut + 1), time - 9),
          'folder': MetaField(path.substring(0, cut), time - 9),
          'deleted': MetaField(true, time),
        },
      ),
    );
  }

  /// The files are read and written for real: waits for what is expected.
  Future<void> real(WidgetTester tester, [bool Function()? isDone]) async {
    // The disk takes its time when several tests run at once.
    for (var i = 0; i < 1500; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 6)),
      );
      await tester.pump(const Duration(milliseconds: 50));
      if (i >= 30 && (isDone?.call() ?? true)) return;
    }
  }

  Future<void> says(WidgetTester tester, String text) async {
    final finder = find.textContaining(text);
    await real(tester, () => finder.evaluate().isNotEmpty);
    expect(finder, findsOneWidget);
  }

  Future<void> show(
    WidgetTester tester, {
    Size size = const Size(1000, 780),
    Brightness brightness = .light,
  }) async {
    tester.view
      ..physicalSize = size * 2
      ..devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    final router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          builder: (context, state) => BinPage(clock: () => _now),
        ),
        GoRoute(
          path: RoutePaths.edit,
          builder: (context, state) =>
              Text('ouverte : ${state.uri.queryParameters['path']}'),
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      MaterialApp.router(
        key: UniqueKey(),
        debugShowCheckedModeBanner: false,
        theme: ArdoiseTheme.of(brightness, .linux),
        routerConfig: router,
      ),
    );
    await tester.loadAssets();
    await real(tester);
  }

  Future<void> picture(WidgetTester tester, String name) async {
    if (Platform.environment['CORBEILLE_IMAGES'] case final folder?) {
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile(Uri.file('$folder/$name.png')),
      );
    }
  }

  Future<void> fill(WidgetTester tester) => tester.runAsync(() async {
    const day = Duration(days: 1);
    await delete('/Électricité/Théorie/Lenz-Faraday', day * 1, isSeen: true);
    await delete('/Brouillon', const Duration(hours: 2), isSeen: true);
    await delete('/Physique/Labos/Labo 1 - Transformateur', day * 1);
    await deleteElsewhere(
      'aaaaaaaa-0000-4000-8000-000000000000',
      '/Physique/Exercices/Séance 3 - Circuits',
      day * 29,
    );
    await deleteElsewhere(
      'bbbbbbbb-0000-4000-8000-000000000000',
      '/Physique/Trop vieille',
      day * 31,
    );
  });

  testWidgets('the notes are there by day, and come back', (tester) async {
    await fill(tester);
    await show(tester);
    expect(find.text('Aujourd’hui'), findsOneWidget);
    expect(find.text('Hier'), findsOneWidget);
    expect(find.text('Mercredi 25 novembre'), findsOneWidget);
    expect(find.text('Physique › Exercices'), findsOneWidget);
    expect(find.text('encore 1 jour'), findsOneWidget);
    expect(find.text('encore 29 jours'), findsNWidgets(2));
    expect(find.text('Trop vieille'), findsNothing);
    await picture(tester, 'page');

    await tester.tap(find.text('Remettre').first);
    await says(tester, '« Brouillon » est revenue');
    expect(isThere('/Brouillon'), isTrue);
    await real(tester);
    expect(find.text('Aujourd’hui'), findsNothing);
    await picture(tester, 'revenue');

    await tester.tap(find.text('Tout remettre'));
    await says(tester, '2 notes sont revenues');
    expect(isThere('/Électricité/Théorie/Lenz-Faraday'), isTrue);
    expect(isThere('/Physique/Labos/Labo 1 - Transformateur'), isTrue);

    await tester.tap(find.text('Remettre'));
    await says(tester, '« Séance 3 - Circuits » est revenue');
    expect(isThere('/Physique/Exercices/Séance 3 - Circuits'), isTrue);
    await says(tester, 'La corbeille est vide');
    await tester.tap(find.text('Ouvrir'));
    await says(tester, 'ouverte : /Physique/Exercices/Séance 3 - Circuits');
  });

  testWidgets('without the server, those of this device', (tester) async {
    await fill(tester);
    server.offline = true;
    await show(tester, size: const Size(390, 780), brightness: .dark);
    expect(find.textContaining('Le serveur ne répond pas'), findsOneWidget);
    expect(find.text('Brouillon'), findsOneWidget);
    expect(find.text('Séance 3 - Circuits'), findsNothing);
    await picture(tester, 'telephone');
    await tester.tap(find.text('Remettre').first);
    await says(tester, 'est revenue');
    expect(isThere('/Brouillon'), isTrue);
  });

  testWidgets('the server stops answering: nothing is lost', (tester) async {
    await tester.runAsync(
      () => deleteElsewhere(
        'aaaaaaaa-0000-4000-8000-000000000000',
        '/Physique/Séance 3',
        const Duration(days: 2),
      ),
    );
    await show(tester);
    server.offline = true;
    await tester.tap(find.text('Remettre'));
    await says(tester, '1 note n’a pas pu revenir : le serveur ne répond pas');
    server.offline = false;
    await show(tester);
    expect(find.text('Séance 3'), findsOneWidget);
  });

  testWidgets('it can be empty', (tester) async {
    await show(tester);
    expect(find.textContaining('La corbeille est vide'), findsOneWidget);
    await picture(tester, 'vide');
  });
}
