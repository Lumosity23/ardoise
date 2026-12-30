import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:logging/logging.dart';
import 'package:path_provider/path_provider.dart';
import 'package:saber/atlas/harness/agent.dart';
import 'package:saber/atlas/harness/model.dart';

/// One thing the teacher did: a tool, a word, a summary.
class WorkStep {
  new(this.kind, {required this.at, this.sent = '', this.received = ''});

  factory fromJson(Map<String, dynamic> json) =>
      WorkStep(
          json['k'] as String,
          at: DateTime.fromMillisecondsSinceEpoch(json['h'] as int),
          sent: json['e'] as String? ?? '',
          received: json['r'] as String? ?? '',
        )
        ..images = json['i'] as int? ?? 0
        ..isOver = true;

  /// The name of a tool, or one of the words below.
  final String kind;
  static const word = '.dit', summary = '.resume', retry = '.essai';

  /// What the student sent, on the page that tells a turn.
  static const sending = '.envoi';

  final DateTime at;

  /// What the teacher sent to the tool, and what it got back.
  final String sent;
  String received;
  int images = 0;
  bool isOver = false;

  Map<String, Object?> toJson() => {
    'k': kind,
    'h': at.millisecondsSinceEpoch,
    if (sent.isNotEmpty) 'e': sent,
    if (received.isNotEmpty) 'r': received,
    if (images > 0) 'i': images,
  };

  /// In words for the student.
  String get title {
    Map<String, dynamic> asked;
    try {
      asked = jsonDecode(sent) as Map<String, dynamic>;
    } on Object {
      asked = const {};
    }
    return switch (kind) {
      word => received.isEmpty ? 'Dit' : '« ${received.trim()} »',
      sending => 'Ce que tu as envoyé',
      summary => 'Résume la conversation, devenue longue',
      retry => 'N’a pas eu de réponse, réessaie',
      'joue' when received.startsWith('Rien') || received.startsWith('Err') =>
        'Essaie d’écrire au tableau, puis corrige',
      'joue' => 'Écrit au tableau',
      'voir' => 'Regarde le tableau',
      'aide' => 'Relit son mode d’emploi : ${asked['sujet'] ?? ''}',
      'retiens' => 'Retient : ${asked['texte'] ?? ''}',
      'programme' when asked['contenu'] != null => 'Écrit le plan du cours',
      'programme' when asked['n'] != null =>
        'Coche le point ${asked['n']} du plan',
      'programme' => 'Regarde le plan du cours',
      'cours' when asked['cherche'] != null =>
        'Cherche dans tes documents : ${asked['cherche']}',
      'cours' when asked['id'] != null =>
        'Lit un document : ${asked['id']}'
            '${asked['pages'] == null ? '' : ', pages ${asked['pages']}'}',
      'cours' => 'Regarde la liste de tes documents',
      _ => kind,
    };
  }
}

/// From what the student asks to the end of the answer.
class WorkTurn {
  new({
    required this.session,
    required this.who,
    required this.where,
    required this.start,
    this.asked = '',
    this.images = 0,
    this.stop,
  });

  factory fromJson(Map<String, dynamic> json, String session) =>
      WorkTurn(
          session: session,
          who: json['qui'] as String? ?? '',
          where: json['chez'] as String? ?? '',
          start: DateTime.fromMillisecondsSinceEpoch(json['debut'] as int),
          asked: json['demande'] as String? ?? '',
          images: json['images'] as int? ?? 0,
        )
        ..end = switch (json['fin']) {
          final int time => DateTime.fromMillisecondsSinceEpoch(time),
          _ => null,
        }
        ..answer = json['reponse'] as String? ?? ''
        ..problem = json['souci'] as String?
        ..isStopped = json['arrete'] == true
        ..usage = Usage(
          input: json['lu'] as int? ?? 0,
          cached: json['cache'] as int? ?? 0,
          output: json['ecrit'] as int? ?? 0,
        )
        ..steps.addAll([
          for (final step in json['etapes'] as List? ?? const [])
            WorkStep.fromJson(step as Map<String, dynamic>),
        ]);

  /// The id of a board, or [WorkLog.notes].
  final String session;

  /// The model, and who runs it.
  final String who, where;
  final DateTime start;

  /// What was sent to the teacher, with how many pictures.
  final String asked;
  final int images;

  final steps = <WorkStep>[];
  DateTime? end;
  String answer = '';
  String? problem;
  bool isStopped = false;
  Usage usage = const Usage();

  /// Ends it. Null once it's over.
  void Function()? stop;

  Map<String, Object?> toJson() => {
    'debut': start.millisecondsSinceEpoch,
    'fin': ?end?.millisecondsSinceEpoch,
    'qui': who,
    'chez': where,
    'demande': asked,
    if (images > 0) 'images': images,
    if (answer.isNotEmpty) 'reponse': answer,
    'souci': ?problem,
    if (isStopped) 'arrete': true,
    'lu': usage.input,
    'cache': usage.cached,
    'ecrit': usage.output,
    'etapes': [for (final step in steps) step.toJson()],
  };
}

/// All that went on with one board, or with the questions of the notes.
class const WorkSession({
  required final String id,
  required final List<WorkTurn> turns,
}) {
  Usage get usage => turns.fold(const Usage(), (sum, turn) => sum + turn.usage);
}

/// What Claude last said of the plan of the user.
class const PlanLimit({
  required final String status,
  required final DateTime at,
  final String? window,
  final DateTime? resets,

  /// From 0 to 1. It only says it when there's little left.
  final double? used,
}) {
  static PlanLimit? parse(Object? json) {
    if (json is! Map || json['status'] is! String) return null;
    DateTime? time(Object? seconds) => seconds is num
        ? DateTime.fromMillisecondsSinceEpoch(seconds.toInt() * 1000)
        : null;
    return PlanLimit(
      status: json['status'] as String,
      window: json['rateLimitType'] as String?,
      resets: time(json['resetsAt']),
      used: (json['utilization'] as num?)?.toDouble(),
      at: time(json['at']) ?? DateTime.now(),
    );
  }

  bool get isReached => status == 'rejected';

  Map<String, Object?> toJson() => {
    'status': status,
    'rateLimitType': ?window,
    'resetsAt': ?_seconds(resets),
    'utilization': ?used,
    'at': _seconds(at),
  };
  static int? _seconds(DateTime? time) =>
      time == null ? null : time.millisecondsSinceEpoch ~/ 1000;
}

/// Everything the app has an AI do, while it does it and afterwards: nothing is
/// sent to one but through a [WorkTurn], so that the user sees it all. It stays
/// on this device.
class WorkLog extends ChangeNotifier {
  new({Future<Directory> Function()? folder, DateTime Function()? clock})
    : _folder = folder ?? _ownFolder,
      _clock = clock ?? DateTime.now;

  static var instance = WorkLog();
  static final _log = Logger('WorkLog');

  /// The session of the questions asked in the notes.
  static const notes = '.notes';

  static Future<Directory> _ownFolder() async =>
      Directory('${(await getApplicationSupportDirectory()).path}/prof-suivi')
          .create(recursive: true);

  final Future<Directory> Function() _folder;
  final DateTime Function() _clock;

  /// What is going on now.
  List<WorkTurn> get running => List.unmodifiable(_running);
  final _running = <WorkTurn>[];

  WorkTurn begin({
    required String session,
    required String who,
    required String where,
    required String asked,
    int images = 0,
    void Function()? stop,
  }) {
    final turn = WorkTurn(
      session: session,
      who: who,
      where: where,
      start: _clock(),
      asked: _cut(asked),
      images: images,
      stop: stop,
    );
    _running.add(turn);
    notifyListeners();
    // already now: the app may be closed before the end
    unawaited(_write(turn));
    return turn;
  }

  WorkStep step(WorkTurn turn, String kind, {String sent = ''}) {
    final step = WorkStep(kind, at: _clock(), sent: _cut(sent));
    turn.steps.add(step);
    notifyListeners();
    return step;
  }

  void done(WorkStep step, {String received = '', int images = 0}) {
    step
      ..received = _cut(received)
      ..images = images
      ..isOver = true;
    notifyListeners();
  }

  /// A thing without an end, as a [Mind] says them.
  void add(WorkTurn turn, String kind, String text) =>
      done(step(turn, kind), received: text);

  Future<void> end(
    WorkTurn turn, {
    Usage usage = const Usage(),
    String answer = '',
    String? problem,
    bool isStopped = false,
  }) {
    turn
      ..end = _clock()
      ..usage = usage
      ..answer = _cut(answer)
      ..problem = problem
      ..isStopped = isStopped
      ..stop = null;
    _running.remove(turn);
    final written = _write(turn);
    notifyListeners();
    return written;
  }

  /// Watches each of these [tools] during the turn that [now] tells.
  List<Tool> watch(List<Tool> tools, WorkTurn? Function() now) => [
    for (final tool in tools)
      Tool(tool.spec, (asked) async {
        final turn = now();
        if (turn == null) return tool.run(asked);
        final step = this.step(turn, tool.spec.name, sent: jsonEncode(asked));
        try {
          final result = await tool.run(asked);
          done(step, received: result.text, images: result.images.length);
          return result;
        } catch (e) {
          done(step, received: 'Erreur : $e');
          rethrow;
        }
      }),
  ];

  // -------------------------------------------------------------------- kept

  /// Enough to see what it was; the board has the rest.
  static const _mostText = 6000, _mostBytes = 3000000;
  static String _cut(String text) => text.length <= _mostText
      ? text
      : '${text.substring(0, _mostText)}\n[… ${text.length - _mostText} '
            'caractères de plus]';

  Future<void> _writing = .value();

  Future<void> _write(WorkTurn turn) {
    final line = '${jsonEncode(turn)}\n';
    return _writing = _writing.then((_) async {
      try {
        final file = await _fileOf(turn.session);
        if (file.existsSync() && file.lengthSync() > _mostBytes) {
          final lines = await file.readAsLines();
          await file.writeAsString(
            '${lines.skip(lines.length ~/ 2).join('\n')}\n',
            flush: true,
          );
        }
        await file.writeAsString(line, mode: .append, flush: true);
      } on Exception catch (e) {
        // a lesson goes on without it
        _log.warning('Not written', e);
      }
    });
  }

  Future<File> _fileOf(String session) async =>
      File('${(await _folder()).path}/$session.jsonl');

  /// The newest turn first, those that are going on included.
  Future<WorkSession> session(String id) async {
    await _writing;
    final turns = <int, WorkTurn>{};
    final file = await _fileOf(id);
    if (file.existsSync()) {
      for (final line in await file.readAsLines()) {
        try {
          final turn = WorkTurn.fromJson(
            jsonDecode(line) as Map<String, dynamic>,
            id,
          );
          turns[turn.start.millisecondsSinceEpoch] = turn; // its end too
        } on Object {
          continue; // the app was closed in the middle of it
        }
      }
    }
    for (final turn in _running) {
      if (turn.session == id) {
        turns[turn.start.millisecondsSinceEpoch] = turn;
      }
    }
    return WorkSession(
      id: id,
      turns: turns.values.toList()..sort((a, b) => b.start.compareTo(a.start)),
    );
  }

  /// The one that was last used first.
  Future<List<WorkSession>> sessions() async {
    await _writing;
    final all = [
      await for (final file in (await _folder()).list())
        if (file.path.endsWith('.jsonl'))
          await session(
            file.uri.pathSegments.last.replaceFirst(RegExp(r'\.jsonl$'), ''),
          ),
    ].where((session) => session.turns.isNotEmpty).toList();
    return all
      ..sort((a, b) => b.turns.first.start.compareTo(a.turns.first.start));
  }

  Future<void> forget(String id) async {
    await _writing;
    final file = await _fileOf(id);
    if (file.existsSync()) await file.delete();
    notifyListeners();
  }

  // ---------------------------------------------------------------- the plan

  Future<File> get _limitFile async =>
      File('${(await _folder()).path}/abonnement.json');

  Future<PlanLimit?> get limit async {
    try {
      return PlanLimit.parse(
        jsonDecode(await (await _limitFile).readAsString()),
      );
    } on Object {
      return null; // it never said anything
    }
  }

  Future<void> keepLimit(PlanLimit? limit) async {
    if (limit == null) return;
    try {
      await (await _limitFile).writeAsString(jsonEncode(limit), flush: true);
    } on Exception catch (e) {
      _log.warning('Limit not written', e);
    }
    notifyListeners();
  }
}
