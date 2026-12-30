import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:saber/atlas/engine/board_engine.dart';
import 'package:saber/atlas/engine/board_server.dart';
import 'package:saber/atlas/engine/board_store.dart';
import 'package:saber/atlas/hall/ardoise_hall.dart';
import 'package:saber/data/file_manager/file_manager.dart';
import 'package:saber/data/flavor_config.dart';

import 'utils/test_mock_channel_handlers.dart';

void main() {
  late Directory folder;
  var now = DateTime(2027, 1, 4, 9);

  setUp(() {
    now = DateTime(2027, 1, 4, 9);
    folder = Directory.systemTemp.createTempSync('ardoises');
    addTearDown(() => folder.deleteSync(recursive: true));
  });
  BoardStore read() => BoardStore(folder, clock: () => now);

  group('the boards on this device', () {
    test('are the same after the app was closed', () {
      final store = read();
      final maths = store.create('Équations du 2e degré');
      expect(maths.id, 'equations-du-2e-degre');
      maths.receive([
        {'t': 'trait', 'id': 'a'},
        {'t': 'trait', 'id': 'b'},
        {
          't': 'gomme',
          'ids': ['a'],
        },
      ], from: 'x');

      final again = read();
      expect(again.open?.id, maths.id);
      expect(again.open?.name, 'Équations du 2e degré');
      expect(again.open?.journal.map((e) => e['t']), [
        'trait',
        'trait',
        'gomme',
      ]);
      expect(again.open?.lastWorked, now.millisecondsSinceEpoch);
    });

    test('keep a stroke sent twice once, and only what a student does', () {
      final board = read().create('Ohm');
      const stroke = {'t': 'trait', 'id': 'a'};
      expect(board.receive([stroke, stroke]), hasLength(1));
      expect(board.receive([stroke]), isEmpty);
      expect(
        board.receive([
          {'t': 'code', 'id': 's1', 'code': 'alert(1)'},
          'nothing',
        ]),
        isEmpty,
      );
      expect(
        board.receive([
          {
            't': 'gomme',
            'ids': ['a'],
          },
          stroke, // undone: it comes back
        ]),
        hasLength(2),
      );
    });

    test('survive a line that was cut', () {
      final board = read().create('Ohm');
      board.receive([
        {'t': 'trait', 'id': 'a'},
      ]);
      File('${board.folder.path}/journal.jsonl')
          .writeAsStringSync('{"t":"trait","i', mode: .append);

      read().open!.receive([
        {'t': 'trait', 'id': 'b'},
      ]);
      expect(read().open!.journal.map((e) => e['id']), ['a', 'b']);
    });

    test('names: twice the same, none, and other alphabets', () {
      final store = read()..create('Ohm');
      expect(() => store.create('ohm'), throwsA(isA<BoardRefusal>()));
      expect(() => store.create('  '), throwsA(isA<BoardRefusal>()));
      final greek = store.create('Ω'), chinese = store.create('数学');
      expect(greek.id, isNot(chinese.id));
      expect(read().ids, hasLength(3));
      for (final id in ['..', '../x', '.hall', 'a/b', '', null, 3]) {
        expect(store.exists(id), isFalse, reason: '$id');
      }
    });

    test('folders: a board moves, and goes up when its folder goes', () {
      final store = read();
      void act(Map<String, dynamic> what) => store.act(what);
      String folderId(String name) =>
          (store.hall()['dossiers']! as List).firstWhere(
                (folder) => folder['nom'] == name,
              )['id']
              as String;
      Object? placeOf(String id) => (store.hall()['ardoises']! as List)
          .firstWhere((board) => board['id'] == id)['dans'];

      act({'quoi': 'dossier', 'nom': 'Maths', 'dans': null});
      final maths = folderId('Maths');
      act({'quoi': 'dossier', 'nom': 'Analyse', 'dans': maths});
      final analysis = folderId('Analyse');
      store.create('Limites', folder: analysis);
      expect(placeOf('limites'), analysis);
      expect(store.courseOf('limites').course, 'Maths');
      expect(
        () => act({
          'quoi': 'ranger',
          'type': 'dossier',
          'id': maths,
          'dans': analysis,
        }),
        throwsA(isA<BoardRefusal>()),
      );
      act({'quoi': 'defaire', 'id': analysis});
      expect(placeOf('limites'), maths);
      act({'quoi': 'renommer', 'type': 'ardoise', 'id': 'limites', 'nom': 'L'});
      expect(read().courseOf('limites').name, 'L');
    });

    test('count the time worked, not the breaks', () {
      final store = read()..create('Ohm');
      for (final seconds in [0, 20, 20, 3600, 20]) {
        now = now.add(Duration(seconds: seconds));
        store.beat();
      }
      expect(read().times()['s'], 60);
    });
  });

  group('the page', () {
    late BoardServer server;
    late http.Client client;
    late BoardStore store;

    setUp(() async {
      store = read();
      server = BoardServer(
        store: store,
        preferredPort: 0,
        asset: (path) async =>
            path == 'web/index.html' ? Uint8List.fromList([60]) : null,
      );
      await server.start();
      client = http.Client();
      addTearDown(() async {
        client.close();
        await server.stop();
      });
    });

    Uri at(String path, [Map<String, String> query = const {}]) =>
        server.address.replace(
          path: path,
          queryParameters: {'cle': server.boardKey, ...query},
        );
    Future<http.Response> act(Map<String, Object?> what) => client.post(
      server.address.replace(path: '/hall/action'),
      headers: {'x-ardoise-cle': server.hallKey},
      body: jsonEncode(what),
    );

    test('is only for this app', () async {
      Future<int> get(Uri uri, [Map<String, String>? headers]) async =>
          (await client.get(uri, headers: headers)).statusCode;
      expect(await get(at('/')), 200);
      expect(await get(at('/', {'cle': 'x'})), 403);
      expect(await get(server.address.replace(path: '/')), 403);
      expect(await get(at('/'), {'host': 'evil.example'}), 403);
      expect(await get(at('/'), {'origin': 'https://evil.example'}), 403);
      // a script on a board has the key of the board only
      expect(await get(at('/hall/donnees')), 403);
      expect(
        await get(at('/hall/donnees'), {'x-ardoise-cle': server.boardKey}),
        403,
      );
      expect(
        await get(at('/hall/donnees'), {'x-ardoise-cle': server.hallKey}),
        200,
      );
      final page = await client.get(at('/'));
      expect(
        page.headers['content-security-policy'],
        allOf(contains('/eleve'), isNot(contains('/hall'))),
      );
    });

    test('says why something is refused', () async {
      final response = await act({'quoi': 'ouvrir', 'id': 'rien'});
      expect(response.statusCode, 422);
      expect(utf8.decode(response.bodyBytes), 'Cette Ardoise n’existe plus.');
    });

    test('gives the pictures of a board, and no other file', () async {
      final board = store.create('Ohm');
      File('${board.folder.path}/fichiers/a.png').writeAsBytesSync([1, 2]);
      expect((await client.get(at('/fichiers/a.png'))).bodyBytes, [1, 2]);
      for (final path in ['/fichiers/..%2Fetat.json', '/fichiers/b.png']) {
        final uri = Uri.parse('${server.address}$path?cle=${server.boardKey}');
        expect((await client.get(uri)).statusCode, 404, reason: path);
      }
    });

    test('hears what is written on another screen', () async {
      await act({'quoi': 'nouvelle', 'nom': 'Ohm', 'dans': null});
      final stream = await client.send(http.Request('GET', at('/flux')));
      final events = StreamIterator(
        stream.stream
            .transform(utf8.decoder)
            .transform(const LineSplitter())
            .where((line) => line.startsWith('data: '))
            .map((line) => jsonDecode(line.substring(6)) as Map),
      );
      await events.moveNext();
      expect(events.current['id'], 'ohm');
      expect(events.current['journal'], isEmpty);

      await client.post(
        at('/eleve'),
        body: jsonEncode({
          'cid': 'x',
          'seance': 'ohm',
          'entrees': [
            {'t': 'trait', 'id': 'a'},
          ],
        }),
      );
      await events.moveNext();
      expect(events.current, containsPair('id', 'a'));
      expect(events.current, containsPair('cid', 'x'));
      await events.cancel();
    });

    test('a stroke goes to its own board when another one opens', () async {
      await act({'quoi': 'nouvelle', 'nom': 'Ohm'});
      await act({'quoi': 'nouvelle', 'nom': 'Volt'});
      await client.post(
        at('/eleve'),
        body: jsonEncode({
          'seance': 'ohm',
          'entrees': [
            {'t': 'trait', 'id': 'a'},
          ],
        }),
      );
      expect(store.board('ohm').journal, hasLength(1));
      expect(store.board('volt').journal, isEmpty);
    });
  });

  group('the app without a server', () {
    test('has its boards among the notes, and nothing of a server', () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      setupMockPathProvider();
      FlavorConfig.setup();
      // the tests of pages may not use the network, this one has to
      final before = HttpOverrides.current;
      HttpOverrides.global = null;
      addTearDown(() => HttpOverrides.global = before);
      FileManager.documentsDirectory = '${folder.path}/notes';
      Directory(FileManager.documentsDirectory).createSync();

      final engine = BoardEngine.instance;
      addTearDown(() async {
        await (await BoardEngine.instance.server).stop();
        BoardEngine.instance = engine;
      });
      BoardEngine.instance = BoardEngine(
        folder: () async => Directory('${folder.path}/ardoises'),
      );
      final hall = ArdoiseHall();
      expect(hall.hasServer, isFalse);
      final id = await hall.create('Loi d’Ohm', '/Physique');
      expect(id, 'loi-d-ohm');
      expect(hall.state, ArdoiseHallState.ready);
      expect(hall.boardsIn('/Physique').single.name, 'Loi d’Ohm');
      expect(hall.isPaired, isFalse, reason: 'the notes have no copy');
      expect(
        () => hall.call('/accueil/donnees'),
        throwsA(isA<ArdoiseNotPaired>()),
      );
      expect(
        () => hall.create('Loi d’Ohm', null),
        throwsA(isA<ArdoiseException>()),
      );

      final page = await BoardEngine.instance.page(id);
      expect(page.host, '127.0.0.1');
      expect(page.queryParameters['a'], id);
      final client = HttpClient();
      final answer = await (await client.getUrl(page)).close();
      expect(answer.statusCode, 200);
      expect(await utf8.decodeStream(answer), contains('/web/tableau.js'));
      client.close();
    });
  });
}
