import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:saber/atlas/harness/model.dart';
import 'package:saber/atlas/harness/provider.dart';
import 'package:saber/atlas/harness/work_log.dart';

/// What a tool gives back. The pictures come after the results, in a message
/// of their own: not every provider takes them in a result.
class const ToolResult(
  final String text, {
  final List<List<int>> images = const [],
});

class const Tool(
  final ToolSpec spec,
  final Future<ToolResult> Function(Map<String, dynamic> arguments) run,
);

/// Runs the one of [tools] with this [name]. What goes wrong is said in the
/// result: the model reads it and does otherwise.
Future<ToolResult> runTool(
  List<Tool> tools,
  String name,
  Map<String, dynamic> Function() arguments,
) async {
  try {
    final tool = tools.where((tool) => tool.spec.name == name).firstOrNull;
    if (tool == null) {
      final names = [for (final tool in tools) tool.spec.name].join(', ');
      return ToolResult('Outil inconnu : $name. Il y a : $names');
    }
    final result = await tool.run(arguments());
    return ToolResult(_shorten(result.text), images: result.images);
  } catch (e) {
    return ToolResult('Erreur : $e');
  }
}

/// The most characters of a result: the start and the end of a longer one.
const _mostText = 20000;

String _shorten(String text) {
  if (text.length <= _mostText) return text;
  const half = _mostText ~/ 2;
  return '${text.substring(0, half)}\n[… coupé …]\n'
      '${text.substring(text.length - half)}';
}

/// Who thinks behind a teacher: it's told what the student did, and acts with
/// the tools it was given.
abstract interface class Mind {
  /// Gives what it says last. Throws [ProviderRefusal] or [TurnStopped].
  Future<String> answer(String text, {List<List<int>> images});

  /// Ends the turn as soon as possible. What was said stays said.
  void stop();

  /// Whether it's known that it can't look at pictures.
  bool get isBlind;

  /// All the tokens since the board is open.
  Usage get spent;

  /// Told what it does besides the tools: one of the words of `WorkStep`.
  abstract void Function(String kind, String text)? onNews;
}

/// Makes the mind of a teacher, who keeps what it needs in the [folder] of the
/// board.
typedef MindMaker = Mind Function({
  required String system,
  required List<Tool> tools,
  required Directory folder,
});

/// The user stopped the turn.
class TurnStopped implements Exception {
  const new();
}

/// A conversation with a model that has tools.
///
/// It is A0 Lite's loop (https://github.com/agent0ai/a0lite, MIT), without its
/// terminal: the model only has the [tools] it's given, so it works where an
/// app may not start programs, and can't do anything else to the device.
///
/// The conversation is a file with a message on every line. It's added to and
/// never rewritten, so that the provider finds what it has already read in its
/// cache: see [CacheHint].
class Agent implements Mind {
  new({
    required this.model,
    required this.system,
    required this.tools,
    this.file,
    this.onText,
    this.preferred = 400000,
    Duration Function(int tries)? pause,
  }) : _pause = pause ?? _wait {
    if (file?.existsSync() ?? false) _read();
  }

  Model model;
  final String system;
  final List<Tool> tools;
  final File? file;
  final void Function(String text)? onText;
  final Duration Function(int tries) _pause;

  /// From this many tokens on, a summary takes the place of the conversation,
  /// if the [model] can read that much.
  final int preferred;

  /// Room is left for an answer. A model nobody knows is taken for a usual one.
  int get longest => min(preferred, (model.context ?? 128000) * 4 ~/ 5);

  final messages = <Message>[];

  /// The same for all the requests of a conversation, and says nothing of it.
  /// It's kept with the first message, for when the app is opened again.
  String get _conversation =>
      messages.firstOrNull?['_conversation'] as String? ?? 'ardoise';

  void _begin() => _keep({
    'role': 'system',
    'content': system,
    '_conversation': [
      for (var i = 0; i < 4; i++)
        Random.secure().nextInt(1 << 32).toRadixString(16).padLeft(8, '0'),
    ].join(),
  });

  /// The same tools in every request, a summary's too: they come first in what
  /// the provider reads, and without them it would read all again.
  List<ToolSpec> get _specs => [for (final tool in tools) tool.spec];

  @override
  Usage spent = const Usage();

  /// How full the conversation is.
  var size = 0;

  @override
  bool get isBlind => model.isBlind;

  /// More steps than a lesson needs: a model that goes round in circles costs
  /// the user money.
  static const mostSteps = 40;

  static Duration _wait(int tries) => Duration(seconds: 2 << tries);

  @override
  void Function(String kind, String text)? onNews;

  Completer<void>? _stop;
  bool get isWorking => _stop != null;

  @override
  void stop() {
    if (_stop case final stop? when !stop.isCompleted) stop.complete();
  }

  void _keep(Message message) {
    file?.writeAsStringSync(
      '${jsonEncode(message)}\n',
      mode: .append,
      flush: true,
    );
    messages.add(message);
  }

  void _read() {
    final text = file!.readAsStringSync();
    // a line that was cut must not swallow the next one
    if (text.isNotEmpty && !text.endsWith('\n')) {
      file!.writeAsStringSync('\n', mode: .append, flush: true);
    }
    for (final line in const LineSplitter().convert(text)) {
      try {
        messages.add(jsonDecode(line) as Message);
      } on FormatException {
        continue; // the app was closed in the middle of it
      }
    }
    _answerLostCalls();
    size = _estimate();
  }

  /// About four letters to a token, and a thousand tokens to a picture.
  int _estimate() {
    var tokens = 0;
    for (final message in messages) {
      final content = message['content'];
      if (content is List) {
        for (final part in content) {
          tokens += part['type'] == 'image_url'
              ? 1000
              : '${part['text']}'.length ~/ 4;
        }
      } else {
        tokens += '$content'.length ~/ 4;
      }
      tokens += '${message['tool_calls'] ?? ''}'.length ~/ 4;
    }
    return tokens;
  }

  static const _handover = '''
La conversation devient longue : seul ce que tu écris maintenant en restera. Écris-le pour toi, en moins de 400 mots, sans appeler d'outil :
- où en est la leçon : le plan, ce qui est fait, ce que l'élève fait maintenant ;
- ce qu'il a compris, ses erreurs, ce qu'il a demandé ;
- les id des objets du tableau qui serviront encore, et les pages du cours utiles.''';

  /// Goes on with a summary. What was said before stays in a file beside.
  ///
  /// In the middle of a turn ([isWorking]), what was asked stays word for word.
  /// A conversation that's already too long is read without its pictures and
  /// with short results ([isLight]).
  Future<void> _summarise(
    Future<void> stop, {
    bool isWorking = false,
    bool isLight = false,
  }) async {
    final read = isLight ? messages.map(_lightened).toList() : messages;
    final reply = await _orStop(
      model.complete(
        [
          ...read,
          {'role': 'user', 'content': _handover},
        ],
        tools: _specs,
        conversation: _conversation,
      ),
      stop,
    );
    spent += reply.usage;
    final summary = (reply.message['content'] as String).trim();
    if (summary.isEmpty) return; // better too long than forgotten
    onNews?.call(WorkStep.summary, summary);
    final asked = messages.lastWhere(
      (message) => message['role'] == 'user' && message['_tools'] != true,
    );
    if (file case final file? when file.existsSync()) {
      var number = 1;
      while (File('${file.path}.$number').existsSync()) {
        number++;
      }
      file.renameSync('${file.path}.$number');
    }
    messages.clear();
    final before = 'Ce qui s’est passé avant :\n$summary';
    _begin();
    if (isWorking) {
      final said = Model.withoutPictures(asked)['content'];
      _keep({
        'role': 'user',
        'content': '$before\n\nLa demande en cours, à finir :\n$said',
      });
    } else {
      _keep({'role': 'user', 'content': before});
      _keep({'role': 'assistant', 'content': 'Je continue.'});
    }
    size = _estimate();
  }

  static Message _lightened(Message message) {
    // thoughts wouldn't hold after what was cut
    final light = {...Model.withoutPictures(message)}..remove('_thought');
    final content = light['content'];
    return message['role'] == 'tool' && (content as String).length > 1000
        ? {...light, 'content': '${content.substring(0, 1000)}…'}
        : light;
  }

  /// The app was closed while tools ran: a provider refuses a call that has no
  /// result.
  void _answerLostCalls() {
    final answered = {for (final message in messages) message['tool_call_id']};
    final asked = messages.lastIndexWhere((m) => m['tool_calls'] != null);
    if (asked < 0) return;
    for (final call in messages[asked]['tool_calls'] as List) {
      if (answered.contains(call['id'])) continue;
      _keep(_result(call, 'Interrompu : l’app a été fermée.'));
    }
  }

  static Message _result(dynamic call, String text) => {
    'role': 'tool',
    'tool_call_id': call['id'],
    'content': text,
  };

  /// Answers [text]: asks the model, runs the tools it calls, and asks again
  /// until it's done.
  @override
  Future<String> answer(
    String text, {
    List<List<int>> images = const [],
  }) async {
    if (isWorking) throw StateError('Already answering');
    final stop = _stop = Completer<void>();
    try {
      if (messages.isEmpty) _begin();
      if (size > longest) await _summarise(stop.future);
      _keep({
        'role': 'user',
        'content': images.isEmpty
            ? text
            : [
                {'type': 'text', 'text': text},
                for (final image in images) imagePart(image),
              ],
      });
      for (var step = 0; step < mostSteps; step++) {
        if (step > 0 && size > longest) {
          await _summarise(stop.future, isWorking: true);
        }
        Reply reply;
        try {
          reply = await _ask(stop.future);
        } on ProviderRefusal catch (e) {
          if (!e.isTooLong || messages.length < 4) rethrow;
          await _summarise(stop.future, isWorking: true, isLight: true);
          reply = await _ask(stop.future);
        }
        _keep(reply.message);
        spent += reply.usage;
        size = reply.usage.input + reply.usage.output;
        final calls = reply.message['tool_calls'] as List? ?? const [];
        if (calls.isEmpty) return reply.message['content'] as String;
        if (reply.message['content'] case final String said
            when said.trim().isNotEmpty) {
          onNews?.call(WorkStep.word, said.trim());
        }
        await _runAll(calls, stop.future);
      }
      throw const ProviderRefusal(
        'Le prof tourne en rond : il s’est arrêté tout seul.',
      );
    } finally {
      _stop = null;
    }
  }

  static const _tries = 4;

  Future<Reply> _ask(Future<void> stop) async {
    for (var tries = 0; ; tries++) {
      final said = StringBuffer();
      try {
        return await _orStop(
          model.complete(
            messages,
            tools: _specs,
            conversation: _conversation,
            onText: (text) {
              said.write(text);
              onText?.call(text);
            },
          ),
          stop,
        );
      } on TurnStopped {
        if (said.isNotEmpty) {
          _keep({'role': 'assistant', 'content': '$said'});
        }
        rethrow;
      } on ProviderAway catch (e) {
        if (tries + 1 >= _tries) rethrow;
        onNews?.call(WorkStep.retry, e.message);
        await _orStop(Future<void>.delayed(_pause(tries)), stop);
      }
    }
  }

  static Future<T> _orStop<T>(Future<T> work, Future<void> stop) =>
      .any([work, stop.then((_) => throw const TurnStopped())]);

  /// All the calls of an answer at the same time. Each one has a result, in
  /// the order they were asked, even when the user stops everything.
  Future<void> _runAll(List<dynamic> calls, Future<void> stop) async {
    var isStopped = false;
    final results = await Future.wait([
      for (final call in calls)
        _orStop(_run(call), stop).onError<TurnStopped>((_, _) {
          isStopped = true;
          return const ToolResult('Interrompu par l’élève.');
        }),
    ]);
    for (final (i, call) in calls.indexed) {
      _keep(_result(call, results[i].text));
    }
    final images = [for (final result in results) ...result.images];
    if (images.isNotEmpty) {
      _keep({
        'role': 'user',
        '_tools': true,
        'content': [
          {'type': 'text', 'text': 'Images des outils :'},
          for (final image in images) imagePart(image),
        ],
      });
    }
    if (isStopped) throw const TurnStopped();
  }

  Future<ToolResult> _run(dynamic call) =>
      runTool(tools, call['function']['name'] as String, () {
        final text = call['function']['arguments'] as String;
        return text.trim().isEmpty
            ? {}
            : Map<String, dynamic>.from(jsonDecode(text) as Map);
      });
}
