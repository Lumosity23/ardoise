import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:saber/atlas/harness/agent.dart';
import 'package:saber/atlas/harness/claude_here.dart';
import 'package:saber/atlas/harness/model.dart';
import 'package:saber/atlas/harness/provider.dart';
import 'package:saber/atlas/harness/tool_door.dart';
import 'package:saber/atlas/harness/work_log.dart';
import 'package:uuid/uuid.dart';

/// The Claude Code the user installed on this computer and signed in to, by
/// themselves and with Anthropic. It's started as it is, and the app neither
/// asks for nor sees what proves who they are. On Android it's a [ClaudeHere]
/// that installs it.
class const ClaudeCode(final String path) {
  /// The names it has for its models, which stay when new ones come out.
  static const models = [
    ModelInfo(
      id: '',
      title: 'Celui de ton abonnement',
      seesImages: true,
      takesTools: true,
    ),
    ModelInfo(id: 'opus', title: 'Opus', seesImages: true, takesTools: true),
    ModelInfo(
      id: 'sonnet',
      title: 'Sonnet',
      seesImages: true,
      takesTools: true,
    ),
    ModelInfo(id: 'haiku', title: 'Haiku', seesImages: true, takesTools: true),
  ];

  /// Where it's explained how to install it.
  static final setupPage = Uri.parse('https://code.claude.com/docs/fr/setup');

  /// It may be installed anywhere, and an app that's started with a click
  /// doesn't have the paths of a terminal.
  static Future<ClaudeCode?> find([Map<String, String>? environment]) async {
    if (Platform.isAndroid) return ClaudeHere.instance.find();
    final given = environment ?? Platform.environment;
    final isWindows = Platform.isWindows, sep = Platform.pathSeparator;
    final home = given[isWindows ? 'USERPROFILE' : 'HOME'] ?? '';
    final folders = [
      ...(given['PATH'] ?? given['Path'] ?? '').split(isWindows ? ';' : ':'),
      if (home.isNotEmpty) '$home$sep.local${sep}bin',
      if (isWindows && given['APPDATA'] != null) '${given['APPDATA']}\\npm',
      if (!isWindows) ...[
        '/opt/homebrew/bin',
        '/usr/local/bin',
        if (home.isNotEmpty) ...['$home/.npm-global/bin', '$home/.bun/bin'],
      ],
    ];
    for (final folder in folders) {
      if (folder.isEmpty) continue;
      final names = isWindows
          ? const [
              'claude.exe',
              // npm puts a script there, which couldn't be stopped
              r'node_modules\@anthropic-ai\claude-code\bin\claude.exe',
            ]
          : const ['claude'];
      for (final name in names) {
        final path = '$folder$sep$name';
        if (File(path).existsSync()) return ClaudeCode(path);
      }
    }
    if (isWindows || environment != null) return null;
    // nvm and others are only known to the user's own shell
    try {
      final shell = await Process.run(given['SHELL'] ?? '/bin/sh', [
        '-lic',
        'command -v claude',
      ]).timeout(const Duration(seconds: 8));
      final path = '${shell.stdout}'.trim().split('\n').last;
      if (path.startsWith('/') && File(path).existsSync()) {
        return ClaudeCode(path);
      }
    } on Object {
      // no such shell, or it asks something
    }
    return null;
  }

  Map<String, String> _environment([Map<String, String> more = const {}]) {
    final given = Map.of(Platform.environment)..remove('CLAUDECODE');
    final paths = given.keys.firstWhere(
      (key) => key.toUpperCase() == 'PATH',
      orElse: () => 'PATH',
    );
    return {
      ...given,
      // what it needs may be beside it
      paths: [
        File(path).parent.path,
        ?given[paths],
      ].join(Platform.isWindows ? ';' : ':'),
      ...more,
    };
  }

  /// Whether it's the one the app installed, see `ClaudeHere`.
  bool get isInside => false;

  /// What it says to one question that takes no time.
  Future<({String said, String wrong})> run(List<String> arguments) async {
    final process = await start(arguments);
    try {
      unawaited(process.stdin.close().then((_) {}, onError: (_) {}));
      const decoder = Utf8Decoder(allowMalformed: true);
      final [said, wrong] = await Future.wait([
        process.stdout.transform(decoder).join(),
        process.stderr.transform(decoder).join(),
      ]).timeout(const Duration(seconds: 40));
      return (said: said, wrong: wrong);
    } finally {
      stop(process);
    }
  }

  /// How the user is signed in, null when they aren't: `pro`, `max`, or
  /// `api` for a key.
  Future<String?> account() async {
    try {
      final json = jsonDecode((await run(['auth', 'status'])).said) as Map;
      if (json['loggedIn'] != true) return null;
      return json['subscriptionType'] as String? ?? 'api';
    } on ProcessException {
      return null;
    } on Object {
      return null; // too old to say it
    }
  }

  /// How many are running now, whatever for: what the user is told of it comes
  /// from here.
  static final running = ValueNotifier(0);

  /// In this [folder]. It has to see what is in those of [shows] too.
  Future<Process> start(
    List<String> arguments, {
    Directory? folder,
    List<Directory> shows = const [],
    Map<String, String> environment = const {},
  }) async {
    final process = await launch(
      arguments,
      folder: folder,
      shows: shows,
      environment: environment,
    );
    running.value++;
    unawaited(process.exitCode.whenComplete(() => running.value--));
    return process;
  }

  @protected
  Future<Process> launch(
    List<String> arguments, {
    required Directory? folder,
    required List<Directory> shows,
    required Map<String, String> environment,
  }) => Process.start(
    path,
    arguments,
    workingDirectory: folder?.path,
    environment: _environment(environment),
    includeParentEnvironment: false,
  );

  void stop(Process process) => process.kill();

  /// Where it keeps the conversations.
  @protected
  Directory? get memory {
    final given = Platform.environment;
    final own = given['CLAUDE_CONFIG_DIR'];
    final home = given[Platform.isWindows ? 'USERPROFILE' : 'HOME'];
    if (own != null && own.isNotEmpty) return Directory(own);
    return home == null ? null : Directory('$home/.claude');
  }

  /// Deletes the conversation [session], one of those that the app began. The
  /// others are the user's own.
  Future<void> forget(String session) async {
    if (!Uuid.isValidUUID(fromString: session)) return;
    final projects = Directory('${memory?.path}/projects');
    if (!projects.existsSync()) return;
    await for (final project in projects.list(followLinks: false)) {
      if (project is! Directory) continue;
      final file = File('${project.path}/$session.jsonl');
      if (file.existsSync()) await file.delete();
      final beside = Directory('${project.path}/$session');
      if (beside.existsSync()) await beside.delete(recursive: true);
    }
  }
}

/// A teacher who thinks with [ClaudeCode]. It has the tools of the board and
/// none of its own: it can neither read the files of this computer nor run
/// anything on it.
///
/// It's started for each turn, and goes on with the conversation it kept.
class ClaudeCodeMind implements Mind {
  new({
    required this.system,
    required this.tools,
    required this.model,
    required this.kept,
    required this.folder,
    this.longest = 400000,
    Future<ClaudeCode?> Function()? find,
  }) : _find = find ?? ClaudeCode.find;

  final String system;
  final List<Tool> tools;

  /// As Claude Code calls it, or nothing for the one of the user's plan.
  final String model;

  /// Which conversation is the one of this board. Null for one question, that
  /// nobody goes on with.
  final File? kept;

  /// Where it's started: an empty folder, always the same one, or it wouldn't
  /// find its conversations again.
  final Future<Directory> Function() folder;

  /// From how many tokens on it makes a summary.
  final int longest;
  final Future<ClaudeCode?> Function() _find;

  @override
  Usage spent = const Usage();
  @override
  bool get isBlind => false;

  @override
  void Function(String kind, String text)? onNews;

  Completer<void>? _stop;
  @override
  void stop() {
    if (_stop case final stop? when !stop.isCompleted) stop.complete();
  }

  /// It thinks for minutes at times, but says that it does.
  static const silence = Duration(minutes: 12);

  String? get _session {
    try {
      return (jsonDecode(kept!.readAsStringSync()) as Map)['session']
          as String?;
    } on Object {
      return null; // nothing was said yet
    }
  }

  @override
  Future<String> answer(
    String text, {
    List<List<int>> images = const [],
  }) async {
    if (_stop != null) throw StateError('Already answering');
    final stop = _stop = Completer<void>();
    try {
      final code = await _find();
      if (code == null) {
        throw ProviderRefusal(
          Platform.isAndroid
              ? 'Claude Code n’est pas encore installé. $_whereToDoIt'
              : 'Claude Code n’est pas installé sur cet ordinateur.',
        );
      }
      final session = _session;
      if (session != null) {
        final said = await _turn(
          code,
          session,
          text,
          images,
          stop,
          isNew: false,
        );
        if (said != null) return said;
        // it was deleted since: another one begins
      }
      final begun = const Uuid().v4();
      kept?.writeAsStringSync(jsonEncode({'session': begun}), flush: true);
      return (await _turn(code, begun, text, images, stop, isNew: true))!;
    } finally {
      _stop = null;
    }
  }

  /// Null when it doesn't know this [session] any more.
  Future<String?> _turn(
    ClaudeCode code,
    String session,
    String text,
    List<List<int>> images,
    Completer<void> stop, {
    required bool isNew,
  }) async {
    if (stop.isCompleted) throw const TurnStopped();
    final papers = await Directory.systemTemp.createTemp('ardoise-');
    final door = tools.isEmpty ? null : await ToolDoor.open(tools);
    Process? process;
    try {
      final guide = File('${papers.path}/guide.txt');
      final doors = File('${papers.path}/tools.json');
      await guide.writeAsString(system);
      await doors.writeAsString(
        jsonEncode(door?.config ?? {'mcpServers': <String, Object?>{}}),
      );
      try {
        process = await code.start(
          [
            '-p',
            '--input-format', 'stream-json', //
            '--output-format', 'stream-json', '--verbose',
            '--system-prompt-file', guide.path,
            '--mcp-config', doors.path, '--strict-mcp-config',
            // none of its own tools, and nothing of the user's settings
            '--tools', '',
            '--allowedTools', 'mcp__${ToolDoor.name}',
            '--setting-sources', '',
            '--disable-slash-commands',
            '--max-turns', '${Agent.mostSteps}',
            if (model.isNotEmpty) ...['--model', model],
            isNew ? '--session-id' : '--resume', session,
            if (kept == null) '--no-session-persistence',
          ],
          folder: await folder(),
          shows: [papers],
          environment: {
            'CLAUDE_CODE_DISABLE_CLAUDE_MDS': '1',
            'CLAUDE_CODE_DISABLE_AUTO_MEMORY': '1',
            'CLAUDE_CODE_AUTO_COMPACT_WINDOW': '$longest',
            'ENABLE_TOOL_SEARCH': 'false',
            'MCP_TOOL_TIMEOUT': '${ToolDoor.patience.inMilliseconds}',
          },
        );
      } on ProcessException catch (e) {
        throw ProviderRefusal('Claude Code ne démarre pas (${e.message}).');
      }
      return await _listen(code, process, text, images, stop);
    } finally {
      if (process != null) code.stop(process);
      await door?.close();
      try {
        await papers.delete(recursive: true);
      } on FileSystemException {
        // still held for a moment on Windows: it's only the system's to clean
      }
    }
  }

  static const _whereToDoIt = 'Ouvre Paramètres, puis « Ton prof ».';

  Future<String?> _listen(
    ClaudeCode code,
    Process process,
    String text,
    List<List<int>> images,
    Completer<void> stop,
  ) async {
    final wrong = StringBuffer();
    final hears = process.stderr
        .transform(const Utf8Decoder(allowMalformed: true))
        .listen(wrong.write)
        .asFuture<void>();
    unawaited(stop.future.then((_) => code.stop(process)));
    process.stdin.writeln(
      jsonEncode({
        'type': 'user',
        'message': {
          'role': 'user',
          'content': [
            {'type': 'text', 'text': text},
            for (final image in images)
              {
                'type': 'image',
                'source': {
                  'type': 'base64',
                  'media_type': 'image/png',
                  'data': base64Encode(image),
                },
              },
          ],
        },
      }),
    );
    // it may be gone already: what it says then tells why
    unawaited(process.stdin.close().then((_) {}, onError: (_) {}));

    Map<dynamic, dynamic>? result, limit;
    var said = '';
    final lines = process.stdout
        .transform(const Utf8Decoder(allowMalformed: true))
        .transform(const LineSplitter())
        .timeout(silence);
    try {
      await for (final line in lines) {
        final Object? event;
        try {
          event = jsonDecode(line);
        } on FormatException {
          continue; // a word of something else
        }
        if (event is! Map) continue;
        if (event['type'] == 'rate_limit_event') {
          limit = event['rate_limit_info'] as Map?;
          unawaited(WorkLog.instance.keepLimit(PlanLimit.parse(limit)));
        }
        if (event['subtype'] == 'compact_boundary') {
          onNews?.call(WorkStep.summary, '');
        }
        if (event case {
          'type': 'assistant',
          'message': {'content': final List<dynamic> parts},
        }) {
          // the last one is the answer itself: it comes with the result
          final calls = parts.any((part) => part['type'] == 'tool_use');
          for (final part in parts) {
            if (part['type'] != 'text') continue;
            said = '${part['text']}'.trim();
          }
          if (calls && said.isNotEmpty) {
            onNews?.call(WorkStep.word, said);
            said = '';
          }
        }
        if (event['type'] == 'result') {
          result = event;
          break; // nothing after it is for us
        }
      }
    } on TimeoutException {
      if (!stop.isCompleted) {
        throw const ProviderAway('Claude Code ne répond plus.');
      }
    }
    if (stop.isCompleted) throw const TurnStopped();
    if (result == null) {
      await hears.timeout(const Duration(seconds: 2), onTimeout: () {});
    }
    if (result?['usage'] case final Map<dynamic, dynamic> counted) {
      int count(String field) => counted[field] as int? ?? 0;
      final cached = count('cache_read_input_tokens');
      spent += Usage(
        input:
            count('input_tokens') +
            cached +
            count('cache_creation_input_tokens'),
        cached: cached,
        output: count('output_tokens'),
      );
    }
    if (result != null && result['is_error'] != true) {
      return '${result['result'] ?? ''}'.trim();
    }
    final errors = result?['errors'];
    final why = [
      ?result?['result'],
      if (errors is List) ...errors,
      '$wrong',
    ].map((part) => '$part'.trim()).where((part) => part.isNotEmpty).join('\n');
    if (why.contains('No conversation found')) return null;
    if (limit?['status'] == 'rejected') {
      throw ProviderRefusal(
        'Tu es à la limite de ton abonnement Claude${_until(limit!)}.',
        code: 'limit',
      );
    }
    if (result?['subtype'] == 'error_max_turns') {
      throw const ProviderRefusal(
        'Le prof tourne en rond : il s’est arrêté tout seul.',
      );
    }
    // it says « run /login » too, which would turn in circles
    if (RegExp(
      'not have access to claude|(max|pro)\\b.{0,20} (is|are) required|'
      'requires? .{0,30}(subscription|plan)|disabled claude',
      caseSensitive: false,
    ).hasMatch(why)) {
      throw ProviderRefusal.noClaudePlan;
    }
    if (RegExp(
      '/login|not logged in|authenticat',
      caseSensitive: false,
    ).hasMatch(why)) {
      throw ProviderRefusal(
        code.isInside
            ? 'Claude Code n’est pas connecté. $_whereToDoIt'
            : 'Claude Code n’est pas connecté : ouvre un terminal, tape '
                  '« claude » et connecte-toi.',
        status: 401,
      );
    }
    if (why.contains('unknown option')) {
      throw ProviderRefusal(
        code.isInside
            ? 'Claude Code est trop ancien. $_whereToDoIt'
            : 'Ton Claude Code est trop ancien : tape « claude update » dans '
                  'un terminal.',
      );
    }
    throw ProviderRefusal(
      why.isEmpty
          ? 'Claude Code s’est arrêté tout seul.'
          : 'Claude Code : $why',
    );
  }

  static String _until(Map<dynamic, dynamic> limit) {
    if (limit['resetsAt'] is! num) return '';
    final time = DateTime.fromMillisecondsSinceEpoch(
      (limit['resetsAt'] as num).toInt() * 1000,
    );
    final hour = '${time.hour} h ${'${time.minute}'.padLeft(2, '0')}';
    return time.difference(DateTime.now()) < const Duration(hours: 20)
        ? ', jusqu’à $hour'
        : ', jusqu’au ${time.day}/${time.month} à $hour';
  }
}
