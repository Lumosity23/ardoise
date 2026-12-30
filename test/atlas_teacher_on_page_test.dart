@Tags(['chrome'])
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:saber/atlas/engine/board_server.dart';
import 'package:saber/atlas/engine/board_store.dart';
import 'package:saber/atlas/harness/agent.dart';
import 'package:saber/atlas/harness/backstage.dart';
import 'package:saber/atlas/harness/board_script.dart';
import 'package:saber/atlas/harness/board_teacher.dart';
import 'package:saber/atlas/harness/claude_code.dart';
import 'package:saber/atlas/harness/model.dart';
import 'package:saber/atlas/harness/provider.dart';
import 'package:saber/atlas/harness/student.dart';
import 'package:saber/atlas/harness/teacher_guide.dart';

/// The real page in a Chrome without a window. `ARDOISE_CHROME=google-chrome`
/// runs these tests, `ARDOISE_PHOTOS=<folder>` keeps what the teacher sees.
final _chrome = Platform.environment['ARDOISE_CHROME'];
final _photos = Platform.environment['ARDOISE_PHOTOS'];

/// Which of its models gives a lesson.
final _claude = Platform.environment['ARDOISE_CLAUDE'];

class _ChromeBackstage implements Backstage, BackstagePage {
  new _(this._process, this._profile, this._socket, this._page);
  final Process _process;
  final Directory _profile;
  final WebSocket _socket;
  final Uri _page;
  final _waiting = <int, Completer<Map<String, dynamic>>>{};
  var _last = 0;
  Completer<void>? _loaded;

  static Future<_ChromeBackstage> open(Uri page) async {
    final profile = Directory.systemTemp.createTempSync('chrome');
    final process = await Process.start(_chrome!, [
      '--headless=new', '--remote-debugging-port=0', //
      '--user-data-dir=${profile.path}', '--no-first-run', '--no-sandbox',
      '--hide-scrollbars', '--disable-gpu', 'about:blank',
    ]);
    final address = Completer<Uri>();
    process.stderr
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen((line) {
          final match = RegExp(r'listening on (ws:\S+)').firstMatch(line);
          if (match != null) address.complete(Uri.parse(match[1]!));
        });
    final browser = await address.future.timeout(const Duration(seconds: 15));
    final list = await (await (await HttpClient().getUrl(
      Uri.http(browser.authority, '/json/list'),
    )).close()).transform(utf8.decoder).join();
    final tab = (jsonDecode(list) as List).firstWhere(
      (tab) => tab['type'] == 'page',
    );
    final socket = await WebSocket.connect(
      tab['webSocketDebuggerUrl'] as String,
    );
    final stage = _ChromeBackstage._(process, profile, socket, page);
    socket.listen(stage._hear);
    await stage._send('Page.enable');
    return stage;
  }

  void _hear(dynamic text) {
    final message = jsonDecode(text as String) as Map<String, dynamic>;
    if (message['method'] == 'Page.loadEventFired') _loaded?.complete();
    _waiting.remove(message['id'])?.complete(message);
  }

  Future<Map<String, dynamic>> _send(
    String method, [
    Map<String, Object?> parameters = const {},
  ]) async {
    final id = ++_last;
    _waiting[id] = Completer();
    _socket.add(jsonEncode({'id': id, 'method': method, 'params': parameters}));
    final answer = await _waiting[id]!.future.timeout(
      const Duration(seconds: 25),
    );
    if (answer['error'] != null) throw StateError('${answer['error']}');
    return answer['result'] as Map<String, dynamic>;
  }

  @override
  Future<T> use<T>(
    BoardScene scene,
    Future<T> Function(BackstagePage page) work,
  ) async {
    await resize(1280, 900);
    _loaded = Completer();
    await _send('Page.navigate', {'url': '$_page'});
    await _loaded!.future;
    await call('charger', scene.toJson());
    return work(this);
  }

  @override
  Future<Object?> call(String name, [Object? argument]) async {
    final answer = await _send('Runtime.evaluate', {
      'expression':
          'coulisse.$name(${argument == null ? '' : jsonEncode(argument)})',
      'awaitPromise': true,
      'returnByValue': true,
    });
    if (answer['exceptionDetails'] case final Map<String, dynamic> error) {
      throw StateError('${error['exception']?['description'] ?? error}');
    }
    return answer['result']['value'];
  }

  @override
  Future<void> resize(int width, int height) => _send(
    'Emulation.setDeviceMetricsOverride',
    {'width': width, 'height': height, 'deviceScaleFactor': 1, 'mobile': false},
  );

  @override
  Future<Uint8List> shoot() async => base64Decode(
    (await _send('Page.captureScreenshot', {'format': 'png'}))['data']
        as String,
  );

  @override
  Future<void> close() async {
    await _socket.close();
    _process.kill();
    await _process.exitCode;
    try {
      _profile.deleteSync(recursive: true);
    } on FileSystemException {
      // Chrome still writes for a moment
    }
  }
}

void main() {
  late Directory folder;
  late BoardServer server;
  late _ChromeBackstage backstage;

  setUp(() async {
    HttpOverrides.global = null; // the tests' own refuse every request
    folder = Directory.systemTemp.createTempSync('page');
    server = BoardServer(
      store: BoardStore(folder),
      asset: (path) async {
        final file = File('assets/ardoise/$path');
        return file.existsSync() ? file.readAsBytesSync() : null;
      },
      preferredPort: 0,
    );
    await server.start();
    backstage = await _ChromeBackstage.open(
      server.address.replace(
        path: '/',
        queryParameters: {'cle': server.boardKey, 'coulisse': '1'},
      ),
    );
  });
  tearDown(() async {
    await backstage.close();
    await server.stop();
    folder.deleteSync(recursive: true);
  });

  test('a lesson on the real page', () async {
    final board = server.store.create('Les alcools');
    final results = <String>[], pictures = <Uint8List>[];
    final scripts = [
      r"t.math('\frac{1}{2}')",
      'inconnu.casse()',
      "t.ecrire('Un'); t.ecrire('Deux par-dessus', { en: [0, 0] }); "
          "t.ecrire('Trois par-dessus', { en: [0, 0] });",
      r'''
t.titre('Les alcools');
t.ecrire(L`Un groupe {rouge|OH} sur un carbone, comme $C_2H_5OH$.`);
const m = t.molecule('CCO', { carbones: true });
t.entourer(m.atome([2]), { couleur: 'violet' });
t.question('Son nom ?', { id: 'rep-nom' });''',
    ];
    var turn = 0;
    final teacher = BoardTeacher(
      server: server,
      board: board.id,
      backstage: backstage,
      student: Student(Directory('${folder.path}/.eleve')),
      drawing: DrawingTools({
        for (final file in Directory('assets/ardoise/outils').listSync())
          if (file is File && file.path.endsWith('.js'))
            file.uri.pathSegments.last.replaceAll('.js', ''): file
                .readAsStringSync(),
      }),
      guide: TeacherGuide(File('assets/ardoise/GUIDE.md').readAsStringSync()),
      mind: ({required system, required tools, required folder}) => Agent(
        system: system,
        tools: tools,
        pause: (_) => Duration.zero,
        model: Model(
          ProviderClient(
            const Provider(
              id: 'p',
              title: 'P',
              description: '',
              url: 'https://p.test',
            ),
            pass: () async => const {},
            client: MockClient((request) async {
              final messages = jsonDecode(request.body)['messages'] as List;
              for (final message in messages.reversed) {
                if (message['role'] == 'assistant') break;
                if (message['role'] == 'tool') {
                  results.add(message['content'] as String);
                } else if (message['content'] is List) {
                  for (final part in message['content'] as List) {
                    if (part['type'] == 'image_url') {
                      pictures.add(
                        UriData.parse(part['image_url']['url'] as String)
                            .contentAsBytes(),
                      );
                    } else {
                      results.add(part['text'] as String);
                    }
                  }
                }
              }
              final script = scripts.elementAtOrNull(turn++);
              final event = {
                'choices': [
                  {
                    'delta': script == null
                        ? {'content': 'À toi.'}
                        : {
                            'tool_calls': [
                              {
                                'index': 0,
                                'id': 'c$turn',
                                'function': {
                                  'name': 'joue',
                                  'arguments': jsonEncode({'code': script}),
                                },
                              },
                            ],
                          },
                    'finish_reason': 'stop',
                  },
                ],
              };
              return http.Response.bytes(
                utf8.encode('data: ${jsonEncode(event)}\n\n'),
                200,
              );
            }),
          ),
          'm',
        ),
      ),
    );
    await teacher.call();
    expect(teacher.problem, isNull);
    printOnFailure(results.join('\n---\n'));
    expect(results, hasLength(greaterThanOrEqualTo(4)));
    for (final why in ['gabarit brut', 'inconnu is not', 'chevauche']) {
      expect(results, contains(contains(why)));
    }
    expect(board.journal, hasLength(1), reason: 'only the good one is shown');
    expect(board.journal.single['tailles'], isNotEmpty);

    // the student answers by hand, just under the question
    final played = results.lastWhere((text) => text.contains('s1 joué'));
    final place = RegExp(r'rep-nom \S+ x(-?\d+) y(-?\d+)').firstMatch(played)!;
    final x = int.parse(place[1]!) + 30, y = int.parse(place[2]!) + 40;
    board
      ..advance('s1', 99, isDone: true)
      ..receive([
        {
          't': 'trait',
          'id': 'k1',
          'e': 4,
          'pts': [
            for (var i = 0; i < 40; i++) [x + i * 4, y + (i % 10) * 3, .5],
          ],
        },
        {'t': 'envoi'},
      ]);
    results.clear();
    await teacher.call();
    printOnFailure(results.join('\n---\n'));
    expect(results.last, contains('à la main'));
    expect(results.last, contains('rep-nom'));

    if (_photos case final photos?) {
      for (final (index, png) in pictures.indexed) {
        File('$photos/prof-$index.png').writeAsBytesSync(png);
      }
      File('$photos/prof.txt').writeAsStringSync(
        '$played\n\n${results.join('\n')}\n\n${teacher.system}',
      );
    }
  }, skip: _chrome == null ? 'ARDOISE_CHROME is not set' : null);

  // With the subscription of whoever runs it: it's never run by itself.
  test(
    'a lesson with the Claude Code of this computer',
    () async {
      final board = server.store.create('Les alcools');
      final teacher = BoardTeacher(
        server: server,
        board: board.id,
        backstage: backstage,
        student: Student(Directory('${folder.path}/.eleve')),
        drawing: DrawingTools({
          for (final file in Directory('assets/ardoise/outils').listSync())
            if (file is File && file.path.endsWith('.js'))
              file.uri.pathSegments.last.replaceAll('.js', ''): file
                  .readAsStringSync(),
        }),
        guide: TeacherGuide(File('assets/ardoise/GUIDE.md').readAsStringSync()),
        mind: ({required system, required tools, required folder}) =>
            ClaudeCodeMind(
              system: system,
              tools: tools,
              model: _claude!,
              kept: File('${folder.path}/prof-claude.json'),
              folder: () => Directory.systemTemp.createTemp('claude-vide'),
            ),
      );
      Future<void> writes(String id, String text, int y) async {
        board.receive([
          {
            't': 'texte',
            'id': id,
            'e': 1,
            'x': 60,
            'y': y,
            'z': 1,
            'txt': text,
          },
          {'t': 'envoi'},
        ]);
        final watch = Stopwatch()..start();
        await teacher.call();
        final spent = teacher.mind.spent;
        printOnFailure('$text: ${watch.elapsed}, ${teacher.problem}');
        // ignore: avoid_print
        print(
          '${watch.elapsed.inSeconds} s, ${spent.input} read '
          '(${spent.cached} from the cache), ${spent.output} written, '
          '${board.journal.where((e) => e['t'] == 'code').length} scripts',
        );
        expect(teacher.problem, isNull);
      }

      await writes('k1', 'Montre-moi la molécule d’éthanol, en 3 objets.', 60);
      expect(board.journal.map((e) => e['t']), contains('code'));
      board.advance('s1', 99, isDone: true);
      await writes('k2', 'Où est le groupe OH ? Entoure-le en vert.', 900);
      if (_photos case final photos?) {
        await backstage.use(
          BoardScene(
            board: board.id,
            journal: board.journal,
            steps: board.steps,
          ),
          (page) async {
            final all = Area.fromJson(await page.call('etendue') as Map);
            File('$photos/claude.png')
                .writeAsBytesSync(await page.photograph(all));
          },
        );
        File('$photos/claude.jsonl')
            .writeAsStringSync(board.journal.map(jsonEncode).join('\n'));
      }
    },
    timeout: const Timeout(Duration(minutes: 8)),
    skip: _chrome == null || _claude == null ? 'ARDOISE_CLAUDE' : null,
  );
}
