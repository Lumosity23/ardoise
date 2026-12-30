@TestOn('!windows')
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:saber/atlas/harness/agent.dart';
import 'package:saber/atlas/harness/claude_code.dart';
import 'package:saber/atlas/harness/model.dart';
import 'package:saber/atlas/harness/provider.dart';
import 'package:saber/atlas/harness/tool_door.dart';
import 'package:saber/atlas/harness/work_log.dart';

/// Does as Claude Code does, and acts according to the model it's asked for.
const _fake = r'''
import 'dart:convert';
import 'dart:io';

Future<void> main(List<String> arguments) async {
  final here = File.fromUri(Platform.script).parent.path;
  if (arguments.first == 'auth') {
    print('{"loggedIn": true, "subscriptionType": "pro"}');
    return;
  }
  String? of(String name) {
    final index = arguments.indexOf(name);
    return index < 0 ? null : arguments[index + 1];
  }
  void say(Object event) => print(jsonEncode(event));
  Never end(Map<String, Object?> result) {
    say({'type': 'result', ...result});
    exit(result['is_error'] == true ? 1 : 0);
  }

  final said = await stdin.transform(utf8.decoder).join();
  final model = of('--model');
  final log = File('$here/log.jsonl');
  log.writeAsStringSync('${jsonEncode({
    'arguments': arguments,
    'said': jsonDecode(said),
    'guide': File(of('--system-prompt-file')!).readAsStringSync(),
    'folder': Directory.current.path,
    'quiet': Platform.environment['CLAUDE_CODE_DISABLE_CLAUDE_MDS'],
    'longest': Platform.environment['CLAUDE_CODE_AUTO_COMPACT_WINDOW'],
  })}\n', mode: FileMode.append);
  say({'type': 'system', 'subtype': 'init'});
  print('a word of something else');
  switch (model) {
    case 'limit':
      say({'type': 'rate_limit_event', 'rate_limit_info': {
        'status': 'rejected',
        'resetsAt': DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600,
      }});
      end({'is_error': true, 'result': "You've hit your limit"});
    case 'login':
      end({'is_error': true, 'result': 'Not logged in · Please run /login'});
    case 'free':
      end({'is_error': true, 'result': 'Your account does not have access to Claude Code. Please run /login.'});
    case 'old':
      stderr.writeln("error: unknown option '--system-prompt-file'");
      exit(1);
    case 'round':
      end({'is_error': true, 'subtype': 'error_max_turns'});
    case 'slow':
      await Future<void>.delayed(const Duration(minutes: 5));
  }
  if (of('--resume') != null && File('$here/lost').existsSync()) {
    stderr.writeln('No conversation found with session ID: x');
    exit(1);
  }

  final servers = jsonDecode(File(of('--mcp-config')!).readAsStringSync())['mcpServers'] as Map;
  var result = 'rien';
  if (servers['ardoise'] case final Map door) {
    final client = HttpClient();
    Future<dynamic> ask(String method, [Object? parameters]) async {
      final request = await client.postUrl(Uri.parse(door['url'] as String));
      (door['headers'] as Map).forEach((k, v) => request.headers.set('$k', '$v'));
      request.write(jsonEncode({'jsonrpc': '2.0', 'id': 1, 'method': method, 'params': parameters}));
      final response = await request.close();
      return jsonDecode(await response.transform(utf8.decoder).join());
    }
    final tools = (await ask('tools/list'))['result']['tools'] as List;
    final played = await ask('tools/call', {'name': tools.first['name'], 'arguments': {'code': '1'}});
    result = jsonEncode(played['result']['content']);
    client.close();
  }
  end({'is_error': false, 'result': result, 'usage': {
    'input_tokens': 4, 'cache_read_input_tokens': 100,
    'cache_creation_input_tokens': 20, 'output_tokens': 7,
  }});
}
''';

void main() {
  late Directory folder;
  final played = <Object?>[];
  final tools = [
    Tool(const ToolSpec(name: 'joue', description: 'd', parameters: {}), (
      asked,
    ) async {
      played.add(asked['code']);
      return const ToolResult(
        's1 joué.',
        images: [
          [1, 2, 3],
        ],
      );
    }),
    Tool(
      const ToolSpec(name: 'casse', description: 'd', parameters: {}),
      (_) async => throw StateError('non'),
    ),
  ];
  setUp(() {
    played.clear();
    folder = Directory.systemTemp.createTempSync('claude');
    WorkLog.instance = WorkLog(folder: () async => folder);
    File('${folder.path}/fake.dart').writeAsStringSync(_fake);
    final program = File('${folder.path}/claude')
      ..writeAsStringSync(
        '#!/bin/sh\nexec dart "${folder.path}/fake.dart" "\$@"\n',
      );
    Process.runSync('chmod', ['+x', program.path]);
    Directory('${folder.path}/vide').createSync();
  });
  tearDown(() => folder.deleteSync(recursive: true));

  List<Map<String, dynamic>> log() => [
    for (final line in File('${folder.path}/log.jsonl').readAsLinesSync())
      jsonDecode(line) as Map<String, dynamic>,
  ];
  ClaudeCodeMind mind({String model = '', bool isOnce = false}) =>
      ClaudeCodeMind(
        system: 'le guide',
        tools: isOnce ? const [] : tools,
        model: model,
        kept: isOnce ? null : File('${folder.path}/prof-claude.json'),
        folder: () async => Directory('${folder.path}/vide'),
        longest: 200000,
        find: () => ClaudeCode.find({'PATH': folder.path}),
      );

  test('it’s found where it is, and says who is signed in', () async {
    expect(await ClaudeCode.find({'PATH': '/nulle-part'}), isNull);
    final code = await ClaudeCode.find({'PATH': '/nulle-part:${folder.path}'});
    expect(code!.path, '${folder.path}/claude');
    expect(await code.account(), 'pro');
  });

  test(
    'plays with our tools only, and goes on with its conversation',
    () async {
      final teacher = mind(model: 'opus');
      final said = await teacher.answer(
        'Bonjour',
        images: [
          [9],
        ],
      );
      expect(played, ['1']);
      expect(jsonDecode(said), [
        {'type': 'text', 'text': 's1 joué.'},
        {'type': 'image', 'data': 'AQID', 'mimeType': 'image/png'},
      ]);
      expect((teacher.spent.input, teacher.spent.cached), (124, 100));

      final first = log().single;
      final arguments = first['arguments'] as List;
      String of(String name) => '${arguments[arguments.indexOf(name) + 1]}';
      expect(of('--tools'), '', reason: 'none of its own');
      expect(of('--allowedTools'), 'mcp__ardoise');
      expect(of('--setting-sources'), '');
      expect(arguments, contains('--strict-mcp-config'));
      expect(arguments, isNot(contains('--dangerously-skip-permissions')));
      expect(of('--model'), 'opus');
      expect((first['guide'], first['quiet']), ('le guide', '1'));
      expect(first['longest'], '200000');
      expect(first['folder'], endsWith('/vide'));
      expect(jsonEncode(first['said']), contains('"data":"CQ=="'));
      expect(
        File(of('--mcp-config')).existsSync(),
        isFalse,
        reason: 'the password goes with the turn',
      );

      // the app is opened again
      await mind().answer('Et après ?');
      final second = log().last['arguments'] as List;
      expect(second, isNot(contains('--model')));
      expect(second[second.indexOf('--resume') + 1], of('--session-id'));

      // the conversation was deleted
      File('${folder.path}/lost').createSync();
      await mind().answer('Encore');
      final last = log().last['arguments'] as List;
      expect(last, contains('--session-id'));
      expect(last, isNot(contains(of('--session-id'))));
    },
  );

  test('one question leaves nothing behind', () async {
    expect(await mind(isOnce: true).answer('Quoi ?'), 'rien');
    expect(log().single['arguments'], contains('--no-session-persistence'));
    expect(File('${folder.path}/prof-claude.json').existsSync(), isFalse);
  });

  test('what goes wrong is said in words for the student', () async {
    for (final (model, words) in [
      ('limit', 'limite de ton abonnement Claude, jusqu’'),
      ('login', 'n’est pas connecté'),
      ('free', 'pas d’abonnement Claude'),
      ('old', 'trop ancien'),
      ('round', 'tourne en rond'),
    ]) {
      await expectLater(
        mind(model: model).answer('…'),
        throwsA(
          isA<ProviderRefusal>().having((e) => '$e', '', contains(words)),
        ),
      );
    }
    final nowhere = ClaudeCodeMind(
      system: '',
      tools: tools,
      model: '',
      kept: null,
      folder: () async => folder,
      find: () async => null,
    );
    await expectLater(nowhere.answer('…'), throwsA(isA<ProviderRefusal>()));
  });

  test('it stops at once', () async {
    final teacher = mind(model: 'slow');
    final work = teacher.answer('…');
    unawaited(Future.delayed(const Duration(seconds: 3), teacher.stop));
    await expectLater(work, throwsA(isA<TurnStopped>()));
    // and can be called again
    await expectLater(() {
      final again = teacher.answer('…');
      teacher.stop();
      return again;
    }(), throwsA(isA<TurnStopped>()));
  });

  test('nobody else comes in through the door of the tools', () async {
    final door = await ToolDoor.open(tools);
    final server = (door.config['mcpServers']! as Map)['ardoise'] as Map;
    final url = Uri.parse(server['url'] as String);
    final pass = (server['headers'] as Map).cast<String, String>();
    expect(url.host, '127.0.0.1');
    Future<http.Response> call(String name, Map<String, String> headers) =>
        http.post(
          url,
          headers: headers,
          body: jsonEncode({
            'id': 1,
            'method': 'tools/call',
            'params': {'name': name},
          }),
        );
    expect((await call('joue', {})).statusCode, 401);
    expect((await call('joue', {'authorization': 'Bearer x'})).statusCode, 401);
    expect(played, isEmpty);
    expect((await http.get(url, headers: pass)).statusCode, 405);
    expect((await call('casse', pass)).body, contains('Erreur'));
    expect((await call('autre', pass)).body, contains('Outil inconnu'));
    expect((await http.post(url, headers: pass, body: '{')).statusCode, 400);
    await door.close();
    await expectLater(call('joue', pass), throwsA(isA<http.ClientException>()));
  });
}
