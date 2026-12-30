import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:saber/atlas/files/file_card.dart';
import 'package:saber/atlas/hall/ardoise_hall.dart';
import 'package:saber/data/file_manager/file_manager.dart';
import 'package:saber/data/flavor_config.dart';

/// The folder rules of `hall.js`, in short.
class _Server {
  final folders = <Map<String, Object?>>[
    {'id': 'd1', 'nom': 'Maths', 'dans': null},
    {'id': 'd2', 'nom': 'Analyse', 'dans': 'd1'},
    {'id': 'd3', 'nom': '../piège', 'dans': null},
  ];
  final boards = <Map<String, Object?>>[
    {'id': 'limites', 'nom': 'Limites', 'dans': 'd2', 'fin': 1700000000000},
    {'id': 'tableau', 'nom': 'Tableau', 'dans': null, 'fin': null},
  ];
  var online = true, paired = true;

  Future<http.Response> answer(http.Request request) async {
    if (!online) throw const SocketException('offline');
    if (!paired) return http.Response('non', 403);
    expect(request.headers['cookie'], 'k=1');
    if (request.url.path == '/hall/miniature') return http.Response('', 404);
    if (request.method == 'POST') {
      final q = jsonDecode(request.body) as Map;
      Map<String, Object?> find(List<Map<String, Object?>> list) =>
          list.firstWhere((item) => item['id'] == q['id']);
      switch (q['quoi']) {
        case 'dossier':
          folders.add({
            'id': 'n${folders.length}',
            'nom': q['nom'],
            'dans': q['dans'],
          });
        case 'nouvelle':
          boards.add({
            'id': 'nouvelle',
            'nom': q['nom'],
            'dans': q['dans'],
            'ici': true,
          });
        case 'ranger':
          find(boards)['dans'] = q['dans'];
        case 'renommer':
          find(q['type'] == 'dossier' ? folders : boards)['nom'] = q['nom'];
        case 'defaire':
          final up = find(folders)['dans'];
          for (final item in [...folders, ...boards]) {
            if (item['dans'] == q['id']) item['dans'] = up;
          }
          folders.removeWhere((folder) => folder['id'] == q['id']);
      }
    }
    return http.Response.bytes(
      utf8.encode(jsonEncode({'dossiers': folders, 'ardoises': boards})),
      200,
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  FlavorConfig.setup();

  late _Server server;
  late ArdoiseHall hall;
  late Directory notes;

  ArdoiseHall newHall() => ArdoiseHall(
    client: MockClient(server.answer),
    readCookie: () async => 'k=1',
  );
  bool exists(String path) => Directory('${notes.path}$path').existsSync();

  setUp(() {
    notes = Directory.systemTemp.createTempSync('hall');
    addTearDown(() => notes.deleteSync(recursive: true));
    FileManager.documentsDirectory = notes.path;
    final support = Directory.systemTemp.createTempSync('hall-support');
    addTearDown(() => support.deleteSync(recursive: true));
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (_) async => support.path,
        );
    server = _Server();
    hall = newHall();
  });

  test('boards are in the same folders as the notes', () async {
    await hall.refresh();
    expect(hall.state, ArdoiseHallState.ready);
    expect(hall.boardsIn('/Maths/Analyse').single.name, 'Limites');
    expect(hall.boardsIn(null).single.name, 'Tableau');
    expect(exists('/Maths/Analyse'), isTrue);
    expect(exists('/..-piège'), isTrue, reason: 'stays inside the notes');
  });

  test('a folder of the app is created there when a board goes in', () async {
    await FileManager.createFolder('/Physique/Labo');
    await hall.refresh();
    await hall.move(hall.boardsIn('/').single, '/Physique/Labo');
    expect(hall.boardsIn('/Physique/Labo').single.id, 'tableau');
    expect(await hall.create('RC', '/Physique'), 'nouvelle');
    expect(hall.boardsIn('/Physique').single.name, 'RC');
    expect(server.folders.where((f) => f['nom'] == 'Physique'), hasLength(1));
  });

  test('renaming and deleting a folder keep its boards', () async {
    await hall.refresh();
    File('${notes.path}/Maths/note.sbn2').writeAsStringSync('');
    await hall.renameFolder('/Maths', 'Math');
    await hall.refresh();
    expect(hall.boardsIn('/Math/Analyse'), hasLength(1));
    expect(File('${notes.path}/Math/note.sbn2').existsSync(), isTrue);
    expect(exists('/Maths'), isFalse);

    await hall.deleteFolder('/Math/Analyse');
    await hall.refresh();
    expect(hall.boardsIn('/Math').single.id, 'limites');
    expect(exists('/Math/Analyse'), isFalse);
  });

  test('a folder removed elsewhere goes only if it has no notes', () async {
    await hall.refresh();
    File('${notes.path}/Maths/note.sbn2').writeAsStringSync('');
    server.folders.clear();
    await hall.refresh();
    expect(exists('/Maths/Analyse'), isFalse);
    expect(File('${notes.path}/Maths/note.sbn2').existsSync(), isTrue);
  });

  test('without a network, boards stay listed and nothing changes', () async {
    await hall.refresh();
    server.online = false;
    hall = newHall();
    await hall.refresh();
    expect(hall.state, ArdoiseHallState.offline);
    expect(hall.boardsIn('/Maths/Analyse'), hasLength(1));
    await expectLater(
      hall.renameFolder('/Maths', 'Math'),
      throwsA(isA<ArdoiseOffline>()),
    );
    expect(exists('/Maths'), isTrue);
    await FileManager.createFolder('/Perso');
    await hall.renameFolder('/Perso', 'Privé'); // only here: no network needed
    expect(exists('/Privé'), isTrue);
  });

  test('a device that is not authorised only has its notes', () async {
    server.paired = false;
    await hall.refresh();
    expect(hall.state, ArdoiseHallState.notPaired);
    expect(hall.boards, isEmpty);
  });

  testWidgets('boards are cards among the notes', (tester) async {
    const board = Ardoise(id: 'limites', name: 'Limites', folder: '/');
    ArdoiseHall.instance = hall;
    await tester.pumpWidget(
      MaterialApp(
        home: CustomScrollView(
          slivers: [
            FileGrid(
              notes: const ['/a', '/b'],
              boards: const [(1, board)],
              selection: FileSelection(),
            ),
          ],
        ),
      ),
    );
    await tester.pump();
    final x = [
      for (final name in ['a', 'Limites', 'b'])
        tester.getCenter(find.text(name)).dx,
    ];
    expect(x, orderedEquals([...x]..sort()));
    expect(find.byType(BoardCard), findsOneWidget);
  });
}
