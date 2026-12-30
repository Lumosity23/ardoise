import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:saber/atlas/harness/agent.dart';
import 'package:saber/atlas/harness/model.dart';
import 'package:saber/atlas/harness/provider.dart';

/// Answers one after the other, and what was asked.
class _Provider {
  new(
    this.answers, {
    this.api = .chat,
    this.cache = .none,
    this.name = 'm',
    this.context,
  });
  final List<Object> answers;
  final Api api;
  final CacheHint cache;
  final String name;
  final int? context;
  final asked = <Map<String, dynamic>>[];
  final headers = <Map<String, String>>[];

  Model get model => Model(
    ProviderClient(
      Provider(
        id: 'p',
        title: 'P',
        description: '',
        url: 'https://p.test/v1/',
        api: api,
        cache: cache,
      ),
      pass: () async => {'authorization': 'Bearer k'},
      client: MockClient.streaming((request, body) async {
        expect(request.headers['authorization'], 'Bearer k');
        asked.add(jsonDecode(await body.bytesToString()));
        headers.add(request.headers);
        final answer = answers.removeAt(0);
        if (answer is int) {
          return http.StreamedResponse(
            Stream.value(
              utf8.encode(
                answer == 413
                    ? '{"error":{"message":"prompt is too long"}}'
                    : '{"error":{"message":"non"}}',
              ),
            ),
            answer,
          );
        }
        final lines = [
          for (final event in answer as List) 'data: ${jsonEncode(event)}\n\n',
        ].join();
        // cut in the middle of letters, as a network does
        final bytes = utf8.encode('$lines: ping\n\ndata: [DONE]\n\n');
        return http.StreamedResponse(
          Stream.fromIterable([
            for (var i = 0; i < bytes.length; i += 7)
              bytes.sublist(i, (i + 7).clamp(0, bytes.length)),
          ]),
          200,
        );
      }),
    ),
    name,
    context: context,
  );
}

/// Claude's events: a thought, then a call or a text.
List<Object> _claude({String? text, String? tool, int read = 0}) => [
  {
    'type': 'message_start',
    'message': {
      'usage': {
        'input_tokens': 3,
        'cache_read_input_tokens': read,
        'cache_creation_input_tokens': 20,
        'output_tokens': 1,
      },
    },
  },
  {
    'type': 'content_block_start',
    'index': 0,
    'content_block': {'type': 'thinking', 'thinking': '', 'signature': ''},
  },
  {
    'type': 'content_block_delta',
    'index': 0,
    'delta': {'type': 'signature_delta', 'signature': 'sig'},
  },
  if (text != null) ...[
    {
      'type': 'content_block_start',
      'index': 1,
      'content_block': {'type': 'text', 'text': ''},
    },
    {
      'type': 'content_block_delta',
      'index': 1,
      'delta': {'type': 'text_delta', 'text': text},
    },
  ],
  if (tool != null) ...[
    {
      'type': 'content_block_start',
      'index': 1,
      'content_block': {
        'type': 'tool_use',
        'id': 'c1',
        'name': tool,
        'input': <String, Object>{},
      },
    },
    for (final piece in ['{"x"', ':1}'])
      {
        'type': 'content_block_delta',
        'index': 1,
        'delta': {'type': 'input_json_delta', 'partial_json': piece},
      },
  ],
  {
    'type': 'message_delta',
    'delta': {'stop_reason': tool == null ? 'end_turn' : 'tool_use'},
    'usage': {'output_tokens': 9},
  },
];

List<Object> _response({String? text, String? tool}) => [
  if (tool != null)
    {
      'type': 'response.output_item.done',
      'item': {
        'type': 'function_call',
        'call_id': 'c1',
        'name': tool,
        'arguments': '{"x":1}',
      },
    },
  if (text != null) {'type': 'response.output_text.delta', 'delta': text},
  {
    'type': 'response.completed',
    'response': {
      'usage': {'input_tokens': 5, 'output_tokens': 1},
    },
  },
];

/// What a provider reads of a request, in the order it reads it, piece by
/// piece.
List<String> _read(Map<String, dynamic> asked) => [
  jsonEncode(asked['tools']),
  jsonEncode(asked['system'] ?? asked['instructions']),
  for (final message in (asked['messages'] ?? asked['input']) as List)
    if (message['content'] case final List<dynamic> parts)
      for (final part in parts) jsonEncode([message['role'], part])
    else
      jsonEncode(message),
];

Map<String, Object?> _delta(Map<String, Object?> delta, [String? finish]) => {
  'choices': [
    {'delta': delta, 'finish_reason': finish},
  ],
};

List<Object> _says(String text) => [
  _delta({'content': text}),
  _delta({}, 'stop'),
  {
    'choices': <Object>[],
    'usage': {'prompt_tokens': 10, 'completion_tokens': 2},
  },
];

/// A call in two pieces.
List<Object> _calls(String name, String arguments, {String id = 'c1'}) => [
  _delta({
    'reasoning_content': 'hmm',
    'tool_calls': [
      {
        'index': 0,
        'id': id,
        'function': {'name': name, 'arguments': ''},
      },
    ],
  }),
  _delta({
    'tool_calls': [
      {
        'index': 0,
        'function': {'arguments': arguments},
      },
    ],
  }, 'tool_calls'),
];

Tool _tool(
  String name,
  FutureOr<ToolResult> Function(Map<String, dynamic>) run,
) => Tool(
  ToolSpec(name: name, description: '', parameters: const {}),
  (arguments) async => run(arguments),
);

void main() {
  Agent agentOf(
    _Provider provider, {
    List<Tool> tools = const [],
    File? file,
  }) => Agent(
    model: provider.model,
    system: 'Tu es le prof.',
    tools: tools,
    file: file,
    pause: (_) => Duration.zero,
  );

  test('an answer comes as it is written', () async {
    final provider = _Provider([
      [
        _delta({'content': ' '}),
        _delta({'content': 'Écris '}),
        ..._says('2×3 = 6'),
      ],
    ]);
    final agent = agentOf(provider);
    expect(await agent.answer('Combien ?'), 'Écris 2×3 = 6');
    expect(provider.asked.single['messages'], [
      {'role': 'system', 'content': 'Tu es le prof.'},
      {'role': 'user', 'content': 'Combien ?'},
    ]);
    expect(agent.size, 12);
  });

  test('tools run, and the model goes on with what they found', () async {
    final provider = _Provider([
      _calls('lire', '{"page":3}'),
      _calls('rien', '{}', id: 'c2'),
      _calls('lire', '{oups', id: 'c3'),
      _says('Voilà'),
    ]);
    final agent = agentOf(
      provider,
      tools: [
        _tool(
          'lire',
          (q) => ToolResult(
            'page ${q['page']}',
            images: [
              [1],
            ],
          ),
        ),
      ],
    );
    expect(await agent.answer('Lis'), 'Voilà');
    final messages = provider.asked.last['messages'] as List;
    expect(messages[2]['tool_calls'][0]['function']['arguments'], '{"page":3}');
    expect(messages[2]['reasoning_content'], 'hmm', reason: 'its own thought');
    expect(messages[2], isNot(contains('_thought')));
    expect(messages[3], {
      'role': 'tool',
      'tool_call_id': 'c1',
      'content': 'page 3',
    });
    expect(messages[4]['content'][1]['type'], 'image_url');
    expect(messages[6]['content'], contains('Il y a : lire'));
    expect(messages[8]['content'], startsWith('Erreur'));
  });

  test(
    'a provider that is busy is asked again, one that refuses is not',
    () async {
      final busy = _Provider([429, 503, _says('Oui')]);
      expect(await agentOf(busy).answer('?'), 'Oui');
      expect(busy.asked, hasLength(3));

      final refuses = _Provider([401]);
      await expectLater(
        agentOf(refuses).answer('?'),
        throwsA(
          isA<ProviderRefusal>()
              .having((e) => e.status, 'status', 401)
              .having((e) => e.message, 'message', 'P : non'),
        ),
      );
      expect(refuses.asked, hasLength(1));
    },
  );

  test('an answer that breaks off is asked again', () async {
    final provider = _Provider([
      [
        _delta({'content': 'Je co'}),
      ],
      _says('Je commence'),
    ]);
    expect(await agentOf(provider).answer('?'), 'Je commence');
  });

  test('stops at once, and every call still has a result', () async {
    final provider = _Provider([_calls('attendre', '{}'), _says('Suite')]);
    final started = Completer<void>();
    final agent = agentOf(
      provider,
      tools: [
        _tool('attendre', (_) {
          started.complete();
          return Completer<ToolResult>().future;
        }),
      ],
    );
    final answer = expectLater(agent.answer('?'), throwsA(isA<TurnStopped>()));
    await started.future;
    agent.stop();
    await answer;
    expect(agent.isWorking, isFalse);
    expect(agent.messages.last['tool_call_id'], 'c1');
    expect(await agent.answer('Continue'), 'Suite');
  });

  test('goes on after the app was closed in the middle of a tool', () async {
    final folder = Directory.systemTemp.createTempSync('harness');
    addTearDown(() => folder.deleteSync(recursive: true));
    final file = File('${folder.path}/messages.jsonl');
    file.writeAsStringSync(
      [
        jsonEncode({'role': 'system', 'content': 'Tu es le prof.'}),
        jsonEncode({'role': 'user', 'content': 'Lis'}),
        jsonEncode({
          'role': 'assistant',
          'content': '',
          'tool_calls': [
            {
              'id': 'c1',
              'type': 'function',
              'function': {'name': 'lire', 'arguments': '{}'},
            },
          ],
        }),
        '{"role":"to',
      ].join('\n'),
    );
    final provider = _Provider([_says('Me revoilà')]);
    expect(
      await agentOf(provider, file: file).answer('Tu es là ?'),
      'Me revoilà',
    );
    expect((provider.asked.single['messages'] as List).map((m) => m['role']), [
      'system',
      'user',
      'assistant',
      'tool',
      'user',
    ]);
    // and it's all there once more
    final again = agentOf(_Provider([]), file: file);
    expect(again.messages.last['content'], 'Me revoilà');
  });

  test('a model that goes round in circles is stopped', () async {
    final provider = _Provider([
      for (var i = 0; i < Agent.mostSteps; i++) _calls('x', '{}', id: 'c$i'),
    ]);
    final agent = agentOf(
      provider,
      tools: [_tool('x', (_) => const ToolResult('x'))],
    );
    await expectLater(agent.answer('?'), throwsA(isA<ProviderRefusal>()));
  });

  test('what providers say of their models', () {
    ModelInfo read(Map<String, dynamic> json) =>
        .fromJson({'id': 'm', ...json});
    final openRouter = read({
      'context_length': 1048576,
      'architecture': {
        'input_modalities': ['text'],
      },
      'supported_parameters': ['tools'],
    });
    expect(openRouter.context, 1048576);
    expect(openRouter.seesImages, isFalse);
    expect(openRouter.takesTools, isTrue);
    final mistral = read({
      'max_context_length': 256000,
      'capabilities': {'vision': true, 'function_calling': false},
    });
    expect((mistral.seesImages, mistral.takesTools), (true, false));
    expect(read({}).seesImages, isNull);
  });

  test('summarised at 400 000 tokens, or before if the model reads less', () {
    int longest(int? context) => Agent(
      model: Model(_Provider([]).model.client, 'm', context: context),
      system: '',
      tools: const [],
    ).longest;
    expect(longest(1000000), 400000);
    expect(longest(200000), 160000);
    expect(longest(null), 102400);
  });

  test(
    'too long for the model in the middle of a turn: nothing is lost',
    () async {
      final provider = _Provider([
        _calls('lire', '{}'),
        413,
        _says('On lisait la page 3.'),
        _says('Voilà'),
      ]);
      final agent = agentOf(
        provider,
        tools: [_tool('lire', (_) => ToolResult('mot ' * 4000))],
      );
      expect(await agent.answer('Explique la page 3'), 'Voilà');
      final last = provider.asked.last['messages'] as List;
      expect(last, hasLength(2));
      expect(last.last['content'], contains('On lisait la page 3.'));
      expect(last.last['content'], endsWith('Explique la page 3'));
      // the one who summarises isn't sent too much again
      final summarised = jsonEncode(provider.asked[2]);
      expect(summarised.length, lessThan(5000));
    },
  );

  test(
    'OpenAI’s own API: thoughts go back with the call they led to',
    () async {
      const thought = {'type': 'reasoning', 'encrypted_content': 'zz'};
      final provider = _Provider(api: .responses, [
        [
          {'type': 'response.output_item.done', 'item': thought},
          {
            'type': 'response.output_item.done',
            'item': {
              'type': 'function_call',
              'call_id': 'c1',
              'name': 'lire',
              'arguments': '{}',
            },
          },
          {
            'type': 'response.completed',
            'response': {
              'usage': {'input_tokens': 5, 'output_tokens': 1},
            },
          },
        ],
        [
          {'type': 'response.output_text.delta', 'delta': 'Voilà'},
          {'type': 'response.completed', 'response': <String, Object>{}},
        ],
      ]);
      final agent = agentOf(
        provider,
        tools: [_tool('lire', (_) => const ToolResult('page'))],
      );
      expect(await agent.answer('Lis'), 'Voilà');
      final asked = provider.asked.last;
      expect(asked['instructions'], 'Tu es le prof.');
      expect(asked['store'], isFalse);
      expect((asked['input'] as List).skip(1), [
        thought,
        {
          'type': 'function_call',
          'call_id': 'c1',
          'name': 'lire',
          'arguments': '{}',
        },
        {'type': 'function_call_output', 'call_id': 'c1', 'output': 'page'},
      ]);
    },
  );

  group('what was read stays in the cache of', () {
    List<Object> chat({String? text, String? tool}) =>
        tool == null ? _says(text!) : _calls(tool, '{"x":1}');
    final providers = {
      'chat completions': (Api.chat, chat),
      'responses': (Api.responses, _response),
      'Claude': (Api.messages, _claude),
    };
    for (final MapEntry(key: name, value: (api, says)) in providers.entries) {
      test(name, () async {
        final folder = Directory.systemTemp.createTempSync('prof');
        addTearDown(() => folder.deleteSync(recursive: true));
        final provider = _Provider(
          [
            says(tool: 'voir'),
            says(text: 'Vu.'),
            says(text: 'Oui.'),
            // too long by now: a summary, and the conversation goes on
            says(text: 'Le résumé.'),
            says(text: 'Encore.'),
          ],
          api: api,
          context: 10000,
        );
        Agent agent() => Agent(
          model: provider.model,
          system: 'Tu es prof.',
          file: File('${folder.path}/prof.jsonl'),
          tools: [
            _tool(
              'voir',
              (_) => const ToolResult(
                'un trait',
                images: [
                  [1],
                ],
              ),
            ),
          ],
        );
        await agent().answer('Regarde');
        // the app was closed meanwhile
        final again = agent();
        expect(await again.answer('Encore ?'), 'Oui.');
        again.size = 9000;
        expect(await again.answer('Et là ?'), 'Encore.');
        final read = provider.asked.map(_read).toList();
        for (var i = 1; i < 4; i++) {
          expect(read[i].length, greaterThan(read[i - 1].length));
          expect(read[i].take(read[i - 1].length), read[i - 1]);
        }
        expect(read[4].take(2), read[3].take(2));
        expect(read[4].length, lessThan(read[3].length));
      });
    }
  });

  test('each provider is told which conversation goes on', () async {
    Future<_Provider> ask(CacheHint cache, {String name = 'm'}) async {
      final provider = _Provider(
        [_says('Un'), _says('Deux')],
        cache: cache,
        name: name,
      );
      final agent = agentOf(provider);
      await agent.answer('1');
      await agent.answer('2');
      return provider;
    }

    final mistral = await ask(.key);
    final key = mistral.asked.first['prompt_cache_key'] as String;
    expect(key, hasLength(32));
    expect(mistral.asked.last['prompt_cache_key'], key);
    expect((await ask(.key)).asked.first['prompt_cache_key'], isNot(key));

    final grok = await ask(.grok);
    expect(grok.headers.first['x-grok-conv-id'], hasLength(32));
    expect(grok.headers.last, grok.headers.first);

    // only Claude has to be asked, behind OpenRouter too
    final claude = await ask(.session, name: 'anthropic/claude-sonnet-5.6');
    expect(claude.asked.last['session_id'], hasLength(32));
    expect(claude.asked.last['cache_control'], {
      'type': 'ephemeral',
      'ttl': '1h',
    });
    final other = await ask(.session, name: 'google/gemini');
    expect(other.asked.last, isNot(contains('cache_control')));

    final unknown = await ask(.none);
    expect(unknown.asked.last.keys, {
      'model',
      'messages',
      'stream',
      'stream_options',
    });
    expect(jsonEncode(unknown.asked.last), isNot(contains('_conversation')));
  });

  test(
    'Claude: thoughts go back as they came, and the cache is counted',
    () async {
      final provider = _Provider([
        _claude(tool: 'voir'),
        _claude(text: 'Vu.', read: 100),
      ], api: .messages);
      final agent = agentOf(
        provider,
        tools: [
          _tool(
            'voir',
            (given) => ToolResult(
              '$given',
              images: [
                [1],
              ],
            ),
          ),
        ],
      );
      expect(await agent.answer('Regarde'), 'Vu.');
      expect(provider.asked.first['cache_control'], isNotNull);
      final [_, said, results] = provider.asked.last['messages'] as List;
      expect(said, {
        'role': 'assistant',
        'content': [
          {'type': 'thinking', 'thinking': '', 'signature': 'sig'},
          {
            'type': 'tool_use',
            'id': 'c1',
            'name': 'voir',
            'input': {'x': 1},
          },
        ],
      });
      expect(results['role'], 'user');
      expect(
        [for (final block in results['content']) block['type']],
        ['tool_result', 'text', 'image'],
      );
      expect((agent.spent.input, agent.spent.cached), (23 + 123, 100));
      expect(agent.spent.output, 18);
    },
  );

  test('DeepSeek counts its cache under another name', () async {
    final provider = _Provider([
      [
        _delta({'content': 'Oui'}, 'stop'),
        {
          'usage': {'prompt_tokens': 10, 'prompt_cache_hit_tokens': 8},
        },
      ],
    ]);
    final agent = agentOf(provider);
    await agent.answer('?');
    expect(agent.spent.cached, 8);
  });

  test('what Anthropic says of its models, and how it takes a key', () {
    final claude = ModelInfo.fromJson({
      'id': 'claude-opus-5-6',
      'max_input_tokens': 1000000,
      'capabilities': {
        'image_input': {'supported': true},
      },
    });
    expect((claude.context, claude.seesImages), (1000000, true));
    expect(Provider.byId('anthropic')!.pass('k'), {'x-api-key': 'k'});
    expect(Provider.byId('mistral')!.pass('k'), {'authorization': 'Bearer k'});
    expect(Provider.byId('ollama')!.pass(''), isEmpty);
  });
}
