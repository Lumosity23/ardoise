import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:saber/atlas/atelier/host/background.dart';
import 'package:saber/atlas/atelier/host/devices.dart';
import 'package:saber/atlas/atelier/host/host_door.dart';
import 'package:saber/atlas/atelier/host/note_vault.dart';
import 'package:saber/atlas/atelier/host/only_one.dart';
import 'package:saber/atlas/atelier/host/tailscale.dart';
import 'package:saber/atlas/engine/board_server.dart';
import 'package:saber/atlas/engine/board_store.dart';
import 'package:saber/data/flavor_config.dart';

import 'utils/test_mock_channel_handlers.dart';

const _note = '11111111-1111-4111-8111-111111111111';
const _stroke = '22222222-2222-4222-8222-222222222222';
const _op = '33333333-3333-4333-8333-333333333333';

Map<String, Object> _opOf(String id, String stroke, {String kind = 'add'}) => {
  'id': id,
  'ts': 5,
  'device': 'tablette',
  'kind': kind,
  'stroke_id': stroke,
};

/// Fills the end of an id, to have many.
String _nth(String id, int n) => id.substring(0, 24) + '$n'.padLeft(12, '0');

void main() {
  late Directory folder;
  setUp(() {
    folder = Directory.systemTemp.createTempSync('atelier');
    addTearDown(() => folder.deleteSync(recursive: true));
  });

  group('the notes of all the devices', () {
    NoteVault open() => NoteVault(Directory('${folder.path}/notes'));
    Future<dynamic> push(NoteVault vault, Object body, {int code = 200}) async {
      final response = await vault.exchange(
        'POST',
        '/notes/$_note/sync',
        body: utf8.encode(jsonEncode(body)),
      );
      expect(response.statusCode, code, reason: response.body);
      return jsonDecode(utf8.decode(response.bodyBytes));
    }

    Future<dynamic> pull(NoteVault vault, [int since = 0, int limit = 500]) =>
        vault
            .exchange(
              'GET',
              '/notes/$_note/sync',
              query: {'since': '$since', 'limit': '$limit'},
            )
            .then((response) => jsonDecode(utf8.decode(response.bodyBytes)));

    final batch = {
      'ops': [_opOf(_op, _stroke)],
      'strokes': [
        {'id': _stroke, 'payload': 'AAEC'},
      ],
      'meta': {
        'titre': {'v': 'Été', 't': 5},
      },
    };

    test('are there once, even sent twice, and after a restart', () async {
      final vault = open();
      expect(await push(vault, batch), containsPair('created_ops', 1));
      expect(await push(vault, batch), containsPair('created_ops', 0));

      final again = open();
      final got = await pull(again);
      expect(got['ops'], hasLength(1));
      expect(got['ops'][0]['sync_seq'], 1);
      expect(got['strokes'], {_stroke: 'AAEC'});
      expect(got['cursor'], 1);
      expect(got['has_more'], isFalse);
      final list = await again.exchange('GET', '/notes');
      expect(jsonDecode(utf8.decode(list.bodyBytes)), {
        'notes': [
          {
            'id': _note,
            'meta': {
              'titre': {'v': 'Été', 't': 5},
            },
          },
        ],
      });
    });

    test('come in parts', () async {
      final vault = open();
      await push(vault, {
        'ops': [
          for (var i = 0; i < 5; i++) _opOf(_nth(_op, i), _nth(_stroke, i)),
        ],
        'strokes': [
          for (var i = 0; i < 5; i++)
            {'id': _nth(_stroke, i), 'payload': 'AAEC'},
        ],
      });
      final first = await pull(vault, 0, 3), rest = await pull(vault, 3, 3);
      expect(first['ops'], hasLength(3));
      expect(first['has_more'], isTrue);
      expect(rest['ops'], hasLength(2));
      expect(rest['has_more'], isFalse);
      expect((await pull(vault, 5))['cursor'], 5);
    });

    test('have the newest of each setting', () async {
      final vault = open();
      await push(vault, batch);
      await push(vault, {
        'meta': {
          'titre': {'v': 'vieux', 't': 4},
          'fond': {'v': 'uni', 't': 1},
        },
      });
      expect((await pull(vault))['meta'], {
        'titre': {'v': 'Été', 't': 5},
        'fond': {'v': 'uni', 't': 1},
      });
    });

    test('take nothing of a batch that is wrong', () async {
      final vault = open();
      await push(vault, {
        'ops': [_opOf(_op, _stroke)],
      }, code: 422);
      await push(vault, {
        'strokes': [
          {'id': _stroke, 'payload': '?'},
        ],
      }, code: 422);
      final list = await vault.exchange('GET', '/notes');
      expect(jsonDecode(list.body), {'notes': <Object>[]});
    });

    test('survive a line that was cut', () async {
      await push(open(), batch);
      File('${folder.path}/notes/$_note.jsonl')
          .writeAsStringSync('{"meta":{"ti', mode: .append);
      final vault = open();
      await push(vault, {
        'meta': {
          'fond': {'v': 'uni', 't': 1},
        },
      });
      final got = await pull(open());
      expect(got['ops'], hasLength(1));
      expect((got['meta'] as Map).keys, ['titre', 'fond']);
    });

    test('keep their files, checked', () async {
      final vault = open();
      final bytes = List.generate(1000, (i) => i % 256);
      final sha = '${sha256.convert(bytes)}', path = '/notes/$_note/assets';
      expect(
        (await vault.exchange('PUT', '$path/$sha', body: bytes)).statusCode,
        204,
      );
      expect((await vault.exchange('GET', '$path/$sha')).bodyBytes, bytes);
      expect(
        (await vault.exchange('PUT', '$path/$sha', body: [1])).statusCode,
        422,
      );
      expect((await vault.exchange('GET', '$path/../../x')).statusCode, 404);
    });
  });

  test('a code is good once, and only for ten minutes', () {
    var now = DateTime(2027);
    final file = File('${folder.path}/appareils.json');
    final devices = HostDevices(file, clock: () => now);
    final code = devices.newCode();
    final cookie = devices.enter(code, 'Android')!;
    expect(devices.enter(code, 'Android'), isNull);
    final late = devices.newCode();
    now = now.add(const Duration(minutes: 11));
    expect(devices.enter(late, 'Android'), isNull);
    expect(devices.all.single.name, 'Tablette');

    final given = cookie.split(';').first;
    expect(file.readAsStringSync(), isNot(contains(given.split('=').last)));
    final again = HostDevices(file);
    expect(again.who('a=b; $given'), devices.all.single.id);
    again.remove(devices.all.single.id);
    expect(again.who(given), isNull);
  });

  group('the door', () {
    TestWidgetsFlutterBinding.ensureInitialized();
    FlavorConfig.setup();
    setupMockPathProvider();
    setupMockFlutterSecureStorage();

    const host = 'pc-de-lea.tail1.ts.net:8443';
    late BoardServer boards;
    late HostDevices devices;
    late HostDoor door;
    late HttpClient client;
    var came = 0;
    setUp(() async {
      HttpOverrides.global = null;
      boards = BoardServer(
        store: BoardStore(Directory('${folder.path}/ardoises')),
        preferredPort: 0,
        asset: (path) async {
          final file = File('assets/ardoise/$path');
          return file.existsSync() ? file.readAsBytesSync() : null;
        },
      );
      await boards.start();
      devices = HostDevices(File('${folder.path}/appareils.json'));
      came = 0;
      door = HostDoor(
        boards: boards,
        devices: devices,
        vault: NoteVault(Directory('${folder.path}/notes')),
        onCame: () => came++,
        newLink: () => Uri.parse('https://$host/entrer#x'),
        ports: const [0],
      );
      await door.open();
      door.address = Uri.parse('https://$host');
      client = HttpClient()..autoUncompress = true;
      addTearDown(() async {
        client.close(force: true);
        await door.close();
        await boards.stop();
      });
    });

    Future<http.Response> ask(
      String path, {
      Object? body,
      Map<String, String> headers = const {},
      String as = host,
      String? cookie,
    }) async {
      final request = await client.openUrl(
        body == null ? 'GET' : 'POST',
        Uri.parse('http://127.0.0.1:${door.port}$path'),
      );
      request.headers.set('host', as);
      if (cookie != null) request.headers.set('cookie', cookie);
      headers.forEach(request.headers.set);
      if (body != null) request.write(jsonEncode(body));
      final response = await request.close();
      final bytes = await response.expand((part) => part).toList();
      final given = <String, String>{};
      response.headers.forEach((name, values) => given[name] = values.join());
      return http.Response.bytes(bytes, response.statusCode, headers: given);
    }

    Future<String> enter() async {
      final response = await ask(
        '/entrer',
        body: {'code': devices.newCode()},
        headers: {'origin': 'https://$host'},
      );
      expect(response.statusCode, 200, reason: response.body);
      return response.headers['set-cookie']!.split(';').first;
    }

    test('says that it is one to anybody, and nothing else', () async {
      expect(jsonDecode((await ask('/atelier', as: 'x')).body)['sorte'], 'app');
      for (final path in const [
        '/',
        '/hall/donnees',
        '/presence',
        '/notes',
        '/copies',
        '/copies/liste',
        '/soul',
        '/claude/sessions',
        '/cartes/donnees',
        '/flux',
        '/fichiers/a.png',
      ]) {
        expect((await ask(path)).statusCode, 403, reason: path);
      }
    });

    test('is closed to another name, or another page', () async {
      final cookie = await enter();
      expect((await ask('/hall/donnees', cookie: cookie)).statusCode, 200);
      expect(
        (await ask(
          '/hall/donnees',
          cookie: cookie,
          as: 'evil.test',
        )).statusCode,
        403,
      );
      expect(
        (await ask(
          '/hall/action',
          cookie: cookie,
          body: {'quoi': 'nouvelle', 'nom': 'x'},
          headers: {'origin': 'https://evil.test'},
        )).statusCode,
        403,
      );
      expect(
        (await ask(
          '/entrer',
          body: {'code': devices.newCode()},
          headers: {'origin': 'https://evil.test'},
        )).statusCode,
        403,
      );
    });

    test('brings a new device in, until it is removed', () async {
      final page = await ask('/', headers: {'sec-fetch-mode': 'navigate'});
      expect(page.statusCode, 403);
      expect(page.body, contains('/entrer.js'));

      final cookie = await enter();
      expect(came, 1);
      expect((await ask('/presence', cookie: cookie)).statusCode, 200);
      devices.remove(devices.all.single.id);
      expect((await ask('/presence', cookie: cookie)).statusCode, 403);
    });

    test('has the boards, and what is needed to open them offline', () async {
      final cookie = await enter();
      await ask(
        '/hall/action',
        cookie: cookie,
        body: {'quoi': 'nouvelle', 'nom': 'Ohm', 'dans': null},
      );
      final board = boards.store.open!;
      expect(board.name, 'Ohm');

      final page = await ask('/', cookie: cookie);
      final file = RegExp(r'"(/web/v-[0-9a-f]{12}/[^"]+\.js)"')
          .firstMatch(page.body)![1]!;
      expect(page.headers['content-security-policy'], contains(host));
      expect((await ask(file)).headers['cache-control'], contains('immutable'));

      final sent = await ask(
        '/eleve',
        cookie: cookie,
        body: {
          'cid': 'c',
          'seance': board.id,
          'entrees': [
            {'t': 'trait', 'id': 'a'},
          ],
        },
      );
      expect(sent.statusCode, 200, reason: sent.body);
      final list = jsonDecode(
        (await ask('/copies/liste', cookie: cookie)).body,
      );
      expect(list.single, containsPair('n', board.journal.length));
      final seal =
          '${board.id}~${board.journal.length}~${list.single['sceau']}';

      board.receive([
        {'t': 'trait', 'id': 'b'},
      ]);
      final rest = jsonDecode(
        (await ask(
          '/copies/une?id=${board.id}&garde=$seal',
          cookie: cookie,
        )).body,
      );
      expect(rest['la'], 1);
      expect([for (final entry in rest['journal']) entry['id']], ['b']);
      expect(rest['fiche']['seance'], 'Ohm');

      final worker = await ask('/sw.js');
      expect(worker.body, isNot(contains('__')));
      expect(worker.body, contains('tableau.js'));
    });

    test('keeps the notes', () async {
      final cookie = await enter();
      final sent = await ask(
        '/notes/$_note/sync',
        cookie: cookie,
        body: {
          'meta': {
            'titre': {'v': 'Ohm', 't': 1},
          },
        },
      );
      expect(sent.statusCode, 200, reason: sent.body);
      expect(
        jsonDecode((await ask('/notes', cookie: cookie)).body)['notes'],
        hasLength(1),
      );
    });

    test('shows a link that a camera can read', () {
      final svg = HostDoor.qrOf('https://$host/entrer#${devices.newCode()}');
      expect(svg, startsWith('<svg'));
      expect('h1v1h-1z'.allMatches(svg).length, greaterThan(300));
    });
  });

  group('tailscale', () {
    ({Tailscale tool, List<String> asked}) fake(Map<String, Object> answers) {
      final asked = <String>[];
      return (
        asked: asked,
        tool: Tailscale(
          '/usr/bin/true', // what isn't answered succeeds
          run: (arguments) async {
            final line = arguments.join(' ');
            asked.add(line);
            return ProcessResult(0, 0, jsonEncode(answers[line] ?? {}), '');
          },
        ),
      );
    }

    test('says where the user is', () async {
      const line = 'status --json --peers=false';
      Future<Object> look(String state) async => (await fake({
        line: {
          'BackendState': state,
          'Self': {'DNSName': 'pc.tail1.ts.net.'},
        },
      }).tool.look());
      expect(await look('Running'), (
        state: TailscaleState.ready,
        name: 'pc.tail1.ts.net',
      ));
      expect(await look('NeedsLogin'), (
        state: TailscaleState.signedOut,
        name: 'pc.tail1.ts.net',
      ));
      expect(await look('Stopped'), (
        state: TailscaleState.stopped,
        name: 'pc.tail1.ts.net',
      ));
    });

    const served = {
      'serve status --json': {
        'TCP': {
          '443': {'HTTPS': true},
          '8443': {'HTTPS': true},
        },
        'Web': {
          'pc.tail1.ts.net:443': {
            'Handlers': {
              '/': {'Proxy': 'http://127.0.0.1:9120'},
            },
          },
          'pc.tail1.ts.net:8443': {
            'Handlers': {
              '/': {'Proxy': 'http://127.0.0.1:47421'},
            },
          },
        },
      },
    };

    test('leaves what the user already serves', () async {
      final tool = fake(served).tool;
      expect(
        await tool.serve(47421, name: 'pc.tail1.ts.net'),
        Uri.parse('https://pc.tail1.ts.net:8443'),
      );
      expect(
        await tool.serve(5000, name: 'pc.tail1.ts.net'),
        Uri.parse('https://pc.tail1.ts.net:10443'),
      );
    });

    test('takes away only its own', () async {
      final (:tool, :asked) = fake(served);
      await tool.unserve(47421);
      expect(asked, ['serve status --json', 'serve --https=8443 off']);
    });
  });

  test('the app starts with the computer, wherever it is', () {
    final entry = Background.desktopEntry(r'/opt/l"a $x/ardoise');
    expect(entry, contains(r'Exec="/opt/l\"a \$x/ardoise" --arriere-plan'));
    final agent = Background.launchAgent('/Applications/A&B.app');
    expect(agent, contains('<string>/Applications/A&amp;B.app</string>'));
    expect(agent, startsWith('<?xml'));
  });

  test('the app opened again shows the one that is there', () async {
    var opened = 0;
    Future<bool> begin({bool isQuiet = false}) =>
        OnlyOne.begin(folder, onOpened: () => opened++, isQuiet: isQuiet);
    expect(await begin(), isTrue);
    expect(await begin(), isFalse);
    expect(opened, 1);
    expect(await begin(isQuiet: true), isFalse);
    expect(opened, 1);
    await OnlyOne.end();
    expect(await begin(), isTrue, reason: 'the first one was closed');
    await OnlyOne.end();
  });
}
