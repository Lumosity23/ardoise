import 'dart:async';
import 'dart:convert';

import 'package:saber/atlas/harness/provider.dart';

/// A message of a conversation, in the shape of chat completions. Whatever
/// starts with `_` is ours and isn't sent.
typedef Message = Map<String, dynamic>;

/// What a tool is called with, and what the model may do with it.
class const ToolSpec({
  required final String name,
  required final String description,

  /// A JSON schema of the arguments.
  required final Map<String, Object?> parameters,
});

/// Tokens a provider counted.
class const Usage({
  /// All that was sent, with what was [cached].
  final int input = 0,

  /// What the provider had already read, much cheaper.
  final int cached = 0,
  final int output = 0,
}) {
  Usage operator +(Usage other) => Usage(
    input: input + other.input,
    cached: cached + other.cached,
    output: output + other.output,
  );

  Usage operator -(Usage other) => Usage(
    input: input - other.input,
    cached: cached - other.cached,
    output: output - other.output,
  );
}

class const Reply(final Message message, final Usage usage);

/// One model of one provider.
class Model {
  new(this.client, this.name, {bool? seesImages, this.context})
    : _seesImages = seesImages;

  final ProviderClient client;
  final String name;

  /// How many tokens it can read at once, if it's known.
  final int? context;

  /// False once it's known that it can't look at pictures: they aren't sent
  /// any more, and the teacher asks for typed answers.
  bool get isBlind => _seesImages == false;
  bool? _seesImages;

  Future<Reply> complete(
    List<Message> messages, {
    List<ToolSpec> tools = const [],
    void Function(String text)? onText,

    /// Which conversation it is, always the same one: see [CacheHint].
    String? conversation,
  }) async {
    final hasPictures = messages.any(_hasPicture);
    try {
      return await _ask(messages, tools, onText, conversation);
    } on ProviderRefusal catch (e) {
      // thoughts only hold for the account and the conversation they come from
      if (e is! ProviderAway &&
          client.provider.api == .messages &&
          e.message.contains('thinking') &&
          messages.any((message) => message['_thought'] != null)) {
        for (final message in messages) {
          message.remove('_thought');
        }
        return _ask(messages, tools, onText, conversation);
      }
      final isAboutPictures =
          e is! ProviderAway && hasPictures && !isBlind && e.isAboutPictures;
      if (!isAboutPictures) rethrow;
      _seesImages = false;
      return _ask(messages, tools, onText, conversation);
    }
  }

  Future<Reply> _ask(
    List<Message> messages,
    List<ToolSpec> tools,
    void Function(String)? onText,
    String? conversation,
  ) {
    final sent = isBlind ? messages.map(withoutPictures).toList() : messages;
    return switch (client.provider.api) {
      .chat => _chat(sent, tools, onText, conversation),
      .responses => _responses(sent, tools, onText, conversation),
      .messages => _messages(sent, tools, onText),
    };
  }

  /// Claude only keeps what it's asked to. For an hour: a student who writes an
  /// answer is often longer than the usual five minutes, and all would be read
  /// again at full price.
  static const _claudeCache = {'type': 'ephemeral', 'ttl': '1h'};

  Map<String, Object?> _cacheFields(String? conversation) => {
    if (conversation != null)
      ...switch (client.provider.cache) {
        .key => {'prompt_cache_key': conversation},
        .session => {'session_id': conversation},
        .grok || .none => const {},
      },
    if (client.provider.cache == .session &&
        RegExp('^~?anthropic/').hasMatch(name))
      'cache_control': _claudeCache,
  };

  Map<String, String> _cacheHeaders(String? conversation) => {
    if (client.provider.cache == .grok) 'x-grok-conv-id': ?conversation,
  };

  /// Shows it a [picture] of the word [said], to know whether it can read what a
  /// student writes. It's for those whose provider doesn't say.
  /// Whether it answers at all. An account can be known, have models, and be
  /// refused at the first question. Throws what the student should read.
  Future<void> answers() => complete([
    {'role': 'user', 'content': 'Answer « ok », nothing else.'},
  ]);

  Future<bool> reads(List<int> picture, String said) async {
    final reply = await complete([
      {
        'role': 'user',
        'content': [
          {
            'type': 'text',
            'text':
                'Which word is in this picture? Answer with the word only, or '
                'with « none » if you see no picture.',
          },
          imagePart(picture),
        ],
      },
    ]);
    final heard = '${reply.message['content']}'.toLowerCase();
    return _seesImages = !isBlind && heard.contains(said.toLowerCase());
  }

  static bool _hasPicture(Message message) => switch (message['content']) {
    final List<dynamic> parts => parts.any((p) => p['type'] == 'image_url'),
    _ => false,
  };

  /// [message] with a word in place of each picture.
  static Message withoutPictures(Message message) => !_hasPicture(message)
      ? message
      : {
          ...message,
          'content': [
            for (final part in message['content'] as List)
              part['type'] == 'image_url' ? '[image]' : part['text'],
          ].join('\n'),
        };

  Never _fail(Object? error) {
    final message = error is Map ? error['message'] ?? error : error;
    final code = error is Map ? error['code'] ?? error['type'] : null;
    throw ProviderRefusal.of(
      client.provider,
      '$message',
      status: code is int ? code : null,
      code: '$code',
    );
  }

  // ----------------------------------------------------------- chat completions

  /// The fields in which a provider lets read what the model thinks. Some want
  /// it back with the calls it led to.
  static const _thoughts = ['reasoning_content', 'reasoning'];

  Future<Reply> _chat(
    List<Message> messages,
    List<ToolSpec> tools,
    void Function(String)? onText,
    String? conversation,
  ) async {
    final text = StringBuffer(), calls = <Map<String, dynamic>>[];
    final thought = StringBuffer();
    String? thoughtField, finish;
    var usage = const Usage();
    final events = client.events('/chat/completions', {
      'model': name,
      'messages': [for (final message in messages) _forChat(message)],
      'stream': true,
      'stream_options': {'include_usage': true},
      if (tools.isNotEmpty)
        'tools': [
          for (final tool in tools)
            {
              'type': 'function',
              'function': {
                'name': tool.name,
                'description': tool.description,
                'parameters': tool.parameters,
              },
            },
        ],
      ..._cacheFields(conversation),
      ...client.provider.body,
    }, headers: _cacheHeaders(conversation));
    await for (final event in events) {
      if (event['error'] case final error?) _fail(error);
      if (event['usage'] case final Map<String, dynamic> counted) {
        usage = Usage(
          input: counted['prompt_tokens'] as int? ?? 0,
          cached:
              (counted['prompt_tokens_details'] as Map?)?['cached_tokens']
                  as int? ??
              // DeepSeek
              counted['prompt_cache_hit_tokens'] as int? ??
              0,
          output: counted['completion_tokens'] as int? ?? 0,
        );
      }
      for (final choice in event['choices'] as List? ?? const []) {
        finish = choice['finish_reason'] as String? ?? finish;
        final delta = choice['delta'] as Map? ?? const {};
        for (final field in _thoughts) {
          if (delta[field] case final String piece when piece.isNotEmpty) {
            thoughtField ??= field;
            thought.write(piece);
            break;
          }
        }
        // some send a list of parts, with thoughts among them
        final piece = switch (delta['content']) {
          final String text => text,
          final List<dynamic> parts => [
            for (final part in parts)
              if (part['type'] == 'text') part['text'],
          ].join(),
          _ => '',
        };
        _hear(text, piece, onText);
        for (final part in delta['tool_calls'] as List? ?? const []) {
          // a call arrives whole, or in pieces that say which one they're of
          final index = part['index'] as int? ?? calls.length;
          while (calls.length <= index) {
            calls.add({
              'id': 'call_${calls.length}',
              'type': 'function',
              'function': {'name': '', 'arguments': ''},
            });
          }
          final call = calls[index], function = part['function'] as Map? ?? {};
          if (part['id'] case final String id when id.isNotEmpty) {
            call['id'] = id;
          }
          call['function']['name'] += function['name'] as String? ?? '';
          call['function']['arguments'] +=
              function['arguments'] as String? ?? '';
        }
      }
    }
    if (finish == null) {
      throw ProviderAway('${client.provider.title} : réponse coupée');
    }
    return Reply({
      'role': 'assistant',
      'content': text.toString(),
      if (calls.isNotEmpty) 'tool_calls': calls,
      if (thoughtField != null && calls.isNotEmpty)
        '_thought': {'field': thoughtField, 'text': '$thought', 'by': _route},
    }, usage);
  }

  /// Thoughts only go back to the model that had them.
  String get _route => '${client.provider.id}/$name';

  Message _forChat(Message message) {
    final thought = message['_thought'];
    return {
      for (final MapEntry(:key, :value) in message.entries)
        if (!key.startsWith('_')) key: value,
      if (thought is Map && thought['by'] == _route)
        thought['field'] as String: thought['text'],
    };
  }

  static void _hear(
    StringBuffer text,
    String piece,
    void Function(String)? onText,
  ) {
    final heard = text.isEmpty ? piece.trimLeft() : piece;
    if (heard.isEmpty) return;
    text.write(heard);
    onText?.call(heard);
  }

  // ----------------------------------------------------------------- responses

  /// Nothing is kept at the provider's: the whole conversation goes every
  /// time, with the model's thoughts encrypted by them.
  Future<Reply> _responses(
    List<Message> messages,
    List<ToolSpec> tools,
    void Function(String)? onText,
    String? conversation,
  ) async {
    final text = StringBuffer(), calls = <Map<String, dynamic>>[];
    final thoughts = <Object?>[];
    var usage = const Usage(), isDone = false;
    final events = client.events('/responses', {
      'model': name,
      'instructions': [
        for (final message in messages)
          if (message['role'] == 'system') message['content'],
      ].join('\n\n'),
      'input': [for (final message in messages) ..._forResponses(message)],
      if (tools.isNotEmpty)
        'tools': _boxed([
          for (final tool in tools)
            {
              'type': 'function',
              'strict': false,
              'name': tool.name,
              'description': tool.description,
              'parameters': tool.parameters,
            },
        ]),
      'include': ['reasoning.encrypted_content'],
      'store': false,
      'stream': true,
      ..._cacheFields(conversation),
      ...client.provider.body,
    }, headers: _cacheHeaders(conversation));
    await for (final event in events) {
      final type = event['type'] as String? ?? '';
      final response = event['response'] as Map? ?? const {};
      if (type == 'error') _fail(event['error'] ?? event);
      if (response['error'] case final error?) _fail(error);
      if (type == 'response.failed') _fail('réponse impossible');
      if (type case 'response.output_text.delta' || 'response.refusal.delta') {
        _hear(text, event['delta'] as String, onText);
      }
      if (type == 'response.output_item.done') {
        final item = event['item'] as Map<String, dynamic>;
        if (item['type'] == 'reasoning') thoughts.add(item);
        if (item['type'] == 'function_call') {
          calls.add({
            'id': item['call_id'],
            'type': 'function',
            'function': {'name': item['name'], 'arguments': item['arguments']},
          });
        }
      }
      if (response['usage'] case final Map<String, dynamic> counted) {
        usage = Usage(
          input: counted['input_tokens'] as int? ?? 0,
          cached:
              (counted['input_tokens_details'] as Map?)?['cached_tokens']
                  as int? ??
              0,
          output: counted['output_tokens'] as int? ?? 0,
        );
      }
      if (type case 'response.completed' || 'response.incomplete') {
        isDone = true;
      }
    }
    if (!isDone) {
      throw ProviderAway('${client.provider.title} : réponse coupée');
    }
    return Reply({
      'role': 'assistant',
      'content': text.toString(),
      if (calls.isNotEmpty) 'tool_calls': calls,
      if (thoughts.isNotEmpty && calls.isNotEmpty)
        '_thought': {'items': thoughts, 'by': _route},
    }, usage);
  }

  static const _box = 'ardoise';

  List<Object?> _boxed(List<Map<String, Object?>> tools) =>
      client.provider.boxesTools
      ? [
          {
            'type': 'namespace',
            'name': _box,
            'description': 'The whiteboard and the course.',
            'tools': tools,
          },
        ]
      : tools;

  Iterable<Map<String, Object?>> _forResponses(Message message) sync* {
    final role = message['role'] as String;
    if (role == 'system') return;
    if (role == 'tool') {
      yield {
        'type': 'function_call_output',
        'call_id': message['tool_call_id'],
        'output': message['content'],
      };
      return;
    }
    final thought = message['_thought'];
    if (thought is Map && thought['by'] == _route) {
      yield* (thought['items'] as List).cast();
    }
    final content = message['content'];
    if (content is List || content is String && content.isNotEmpty) {
      final said = role == 'assistant' ? 'output_text' : 'input_text';
      yield {
        'role': role,
        'content': [
          if (content is String)
            {'type': said, 'text': content}
          else
            for (final part in content as List)
              part['type'] == 'image_url'
                  ? {
                      'type': 'input_image',
                      'image_url': part['image_url']['url'],
                    }
                  : {'type': said, 'text': part['text']},
        ],
      };
    }
    for (final call in message['tool_calls'] as List? ?? const []) {
      yield {
        'type': 'function_call',
        if (client.provider.boxesTools) 'namespace': _box,
        'call_id': call['id'],
        'name': call['function']['name'],
        'arguments': call['function']['arguments'],
      };
    }
  }

  // ------------------------------------------------------------------ messages

  /// The most tokens of an answer, thoughts included: a long scene and more.
  static const _longestAnswer = 32000;

  Future<Reply> _messages(
    List<Message> messages,
    List<ToolSpec> tools,
    void Function(String)? onText,
  ) async {
    final text = StringBuffer(), blocks = <Map<String, dynamic>>[];
    final counted = <String, dynamic>{};
    String? stop;
    final events = client.events('/messages', {
      'model': name,
      'max_tokens': _longestAnswer,
      'cache_control': _claudeCache,
      if (tools.isNotEmpty)
        'tools': [
          for (final tool in tools)
            {
              'name': tool.name,
              'description': tool.description,
              'input_schema': tool.parameters,
            },
        ],
      'system': [
        for (final message in messages)
          if (message['role'] == 'system') message['content'],
      ].join('\n\n'),
      'messages': _turns(messages),
      'stream': true,
      ...client.provider.body,
    });
    await for (final event in events) {
      final delta = event['delta'] as Map? ?? const {};
      switch (event['type']) {
        case 'error':
          _fail(event['error']);
        case 'message_start':
          counted.addAll(event['message']['usage'] as Map<String, dynamic>);
        case 'content_block_start':
          final block = event['content_block'] as Map<String, dynamic>;
          blocks.add({...block, if (block['type'] == 'tool_use') 'input': ''});
        case 'content_block_delta':
          const pieces = {
            'text': 'text',
            'thinking': 'thinking',
            'signature': 'signature',
            'partial_json': 'input',
          };
          for (final MapEntry(key: from, value: to) in pieces.entries) {
            if (delta[from] case final String piece) {
              blocks.last[to] = '${blocks.last[to] ?? ''}$piece';
            }
          }
          if (delta['text'] case final String piece) _hear(text, piece, onText);
        case 'message_delta':
          stop = delta['stop_reason'] as String? ?? stop;
          counted.addAll(event['usage'] as Map<String, dynamic>? ?? const {});
      }
    }
    if (stop == null) {
      throw ProviderAway('${client.provider.title} : réponse coupée');
    }
    if (stop == 'refusal') _fail('le modèle ne veut pas répondre à ça');
    final calls = [
      for (final block in blocks)
        if (block['type'] == 'tool_use')
          {
            'id': block['id'],
            'type': 'function',
            'function': {'name': block['name'], 'arguments': block['input']},
          },
    ];
    for (final block in blocks) {
      if (block['type'] == 'tool_use') block['input'] = _object(block['input']);
    }
    // what comes from the cache, and what goes there, is counted apart
    int count(String field) => counted[field] as int? ?? 0;
    final cached = count('cache_read_input_tokens');
    return Reply(
      {
        'role': 'assistant',
        'content': text.toString(),
        if (calls.isNotEmpty) 'tool_calls': calls,
        // thoughts go back as they came, in their place among the rest
        if (blocks.any((b) => '${b['type']}'.contains('thinking')))
          '_thought': {'blocks': blocks, 'by': _route},
      },
      Usage(
        input:
            count('input_tokens') +
            cached +
            count('cache_creation_input_tokens'),
        cached: cached,
        output: count('output_tokens'),
      ),
    );
  }

  /// The arguments of a call, even of one that can't be read.
  static Map<String, dynamic> _object(dynamic arguments) {
    try {
      return jsonDecode(arguments as String) as Map<String, dynamic>;
    } on Object {
      return {};
    }
  }

  /// User and assistant in turn; what the tools gave is the user's.
  List<Map<String, Object?>> _turns(List<Message> messages) {
    final turns = <({String role, List<Object?> content})>[];
    for (final message in messages) {
      final role = message['role'] as String, thought = message['_thought'];
      if (role == 'system') continue;
      final content = message['content'];
      final blocks = <Object?>[
        if (role == 'tool')
          {
            'type': 'tool_result',
            'tool_use_id': message['tool_call_id'],
            'content': content,
          }
        else if (thought is Map && thought['by'] == _route)
          ...thought['blocks'] as List
        else ...[
          if (content is List)
            for (final part in content) _block(part as Map)
          else if ('$content'.trim().isNotEmpty)
            {'type': 'text', 'text': content},
          for (final call in message['tool_calls'] as List? ?? const [])
            {
              'type': 'tool_use',
              'id': call['id'],
              'name': call['function']['name'],
              'input': _object(call['function']['arguments']),
            },
        ],
      ];
      if (blocks.isEmpty) continue;
      final by = role == 'assistant' ? role : 'user';
      if (turns.lastOrNull?.role == by) {
        turns.last.content.addAll(blocks);
      } else {
        turns.add((role: by, content: blocks));
      }
    }
    return [
      for (final turn in turns) {'role': turn.role, 'content': turn.content},
    ];
  }

  static Object? _block(Map<dynamic, dynamic> part) {
    if (part['type'] != 'image_url') return part;
    final url = part['image_url']['url'] as String;
    final comma = url.indexOf(',');
    return {
      'type': 'image',
      'source': {
        'type': 'base64',
        'media_type': url.substring('data:'.length, url.indexOf(';')),
        'data': url.substring(comma + 1),
      },
    };
  }
}

/// A picture for a model, as a part of a message.
Map<String, Object?> imagePart(List<int> png) => {
  'type': 'image_url',
  'image_url': {'url': 'data:image/png;base64,${base64Encode(png)}'},
};
