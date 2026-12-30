import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:ui';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:logging/logging.dart';
import 'package:path_provider/path_provider.dart';
import 'package:saber/atlas/accueil/own_calendars.dart';
import 'package:saber/atlas/accueil/tastes.dart';
import 'package:saber/atlas/atelier/host/shares.dart';
import 'package:saber/atlas/cards/cards.dart';
import 'package:saber/atlas/hall/ardoise_hall.dart';
import 'package:saber/atlas/stroke_journal.dart';
import 'package:saber/atlas/ui/course_color.dart';
import 'package:saber/data/prefs.dart';

DateTime _time(num milliseconds) =>
    .fromMillisecondsSinceEpoch(milliseconds.round());

enum EventKind {
  course,
  exercises,
  lab,
  exam,
  birthday,

  /// Time to study that the teacher put in the day, between the courses.
  study,
  other,
}

/// Something in one of the user's calendars.
class const CalendarEvent({
  required final String id,
  required final String title,
  final String place = '',
  final String notes = '',
  required final DateTime start,
  required final DateTime end,
  final bool allDay = false,
  final EventKind kind = .other,

  /// Of an exam: the points of its programme that are mastered.
  final (int, int)? progress,
}) {
  factory fromJson(dynamic json) => CalendarEvent(
    id: json['id'] as String,
    title: json['titre'] as String,
    place: json['lieu'] as String? ?? '',
    notes: json['notes'] as String? ?? '',
    start: _time(json['debut'] as num),
    end: _time(json['fin'] as num),
    allDay: json['jour'] == true,
    kind: switch (json['genre']) {
      'cours' => .course,
      'exercices' => .exercises,
      'labo' => .lab,
      'examen' => .exam,
      'anniversaire' => .birthday,
      'revision' => .study,
      _ => .other,
    },
    progress: switch (json['progres']) {
      {'faits': final int done, 'total': final int total} when total > 0 => (
        done,
        total,
      ),
      _ => null,
    },
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'titre': title,
    'lieu': place,
    'notes': notes,
    'debut': start.millisecondsSinceEpoch,
    'fin': end.millisecondsSinceEpoch,
    'jour': allDay,
    'genre': switch (kind) {
      .course => 'cours',
      .exercises => 'exercices',
      .lab => 'labo',
      .exam => 'examen',
      .birthday => 'anniversaire',
      .study => 'revision',
      .other => 'autre',
    },
    if (progress case (final done, final total)?)
      'progres': {'faits': done, 'total': total},
  };
}

/// An item that several devices change: of two versions the latest wins, and
/// a deletion is only a mark.
abstract class Shared {
  const new({required this.id, required this.changed, this.isDeleted = false});
  final String id;
  final int changed;
  final bool isDeleted;
  Map<String, Object?> toJson();
}

/// Where in a note a [Todo] was written.
class const TodoSource({
  required final String path,
  final String noteId = '',
  final String strokeId = '',

  /// What the app read there, to tell it from what the user typed.
  final String read = '',

  /// The line as it was written, each stroke as `x, y, x, y…`: the list
  /// shows this, everywhere, and not what a machine made of it.
  final List<List<int>> ink = const [],
}) {
  /// The ink as it's drawn.
  List<List<Offset>> get strokes => [
    for (final points in ink)
      [
        for (var i = 0; i + 1 < points.length; i += 2)
          Offset(points[i].toDouble(), points[i + 1].toDouble()),
      ],
  ];

  bool hasSameInk(List<List<int>> other) =>
      ink.length == other.length &&
      ink.indexed.every((stroke) => listEquals(stroke.$2, other[stroke.$1]));
}

class Todo extends Shared {
  const new({
    required super.id,
    required super.changed,
    super.isDeleted,
    required this.text,
    this.isDone = false,
    this.isStarred = false,
    this.due,
    this.source,
    this.isFromClaude = false,
    this.created = 0,
  });

  factory fromJson(dynamic json) => Todo(
    id: json['id'] as String,
    changed: (json['maj'] as num).round(),
    isDeleted: json['efface'] == true,
    text: json['texte'] as String? ?? '',
    isDone: json['fait'] == true,
    isStarred: json['etoile'] == true,
    due: DateTime.tryParse(json['pour'] as String? ?? ''),
    source: switch (json['note']) {
      final Map<dynamic, dynamic> note => TodoSource(
        path: note['chemin'] as String? ?? '',
        noteId: note['nid'] as String? ?? '',
        strokeId: note['trait'] as String? ?? '',
        read: note['lu'] as String? ?? '',
        ink: [
          for (final stroke in note['encre'] as List? ?? const [])
            [for (final number in stroke as List) (number as num).round()],
        ],
      ),
      _ => null,
    },
    isFromClaude: json['par'] == 'claude',
    created: (json['cree'] as num? ?? 0).round(),
  );

  /// What a box is called where its line can't be read.
  static String placeholder(String note) => 'Case dans « $note »';
  static final _placeholder = RegExp(r'^Case dans « .* »$');

  final String text;
  final bool isDone, isStarred, isFromClaude;

  /// Whether nobody read the line yet. The note may have a new name since.
  bool get isUnread => source != null && _placeholder.hasMatch(text);

  /// Whether the user typed the words: they are shown, and no reading
  /// replaces them.
  bool get hasOwnText => !isUnread && text != source?.read;

  /// The day it's for, or null.
  final DateTime? due;
  final TodoSource? source;
  final int created;

  Todo copyWith({
    String? text,
    bool? isDone,
    bool? isStarred,
    DateTime? Function()? due,
    bool? isDeleted,
    TodoSource? source,
    required int changed,
  }) => Todo(
    id: id,
    changed: changed,
    isDeleted: isDeleted ?? this.isDeleted,
    text: text ?? this.text,
    isDone: isDone ?? this.isDone,
    isStarred: isStarred ?? this.isStarred,
    due: due == null ? this.due : due(),
    source: source ?? this.source,
    isFromClaude: isFromClaude,
    created: created,
  );

  @override
  Map<String, Object?> toJson() => {
    'id': id,
    'maj': changed,
    if (isDeleted) 'efface': true,
    'texte': text,
    'fait': isDone,
    'etoile': isStarred,
    if (due case final due?) 'pour': dayId(due),
    if (source case final source?)
      'note': {
        'chemin': source.path,
        'nid': source.noteId,
        'trait': source.strokeId,
        'lu': source.read,
        if (source.ink.isNotEmpty && !isDeleted) 'encre': source.ink,
      },
    'par': isFromClaude ? 'claude' : 'moi',
    'cree': created,
  };
}

/// `2027-01-28`
String dayId(DateTime day) =>
    '${day.year}-${'${day.month}'.padLeft(2, '0')}-'
    '${'${day.day}'.padLeft(2, '0')}';

enum BlockType {
  next('prochain', 'Prochains cours'),
  exams('examens', 'Examens'),
  prepare('preparer', 'À préparer'),
  todo('todo', 'À faire'),
  birthdays('anniversaires', 'Anniversaires'),
  sessions('sessions', 'Sessions Claude'),
  time('temps', 'Temps de travail'),
  roadbooks('roadbooks', 'Mes cours'),
  text('texte', 'Texte');

  new(this.id, this.title);
  final String id, title;

  static BlockType fromId(Object? id) =>
      values.firstWhere((type) => type.id == id, orElse: () => text);
}

/// A block of the home page, that the user or the teacher arranges.
class HomeBlock extends Shared {
  const new({
    required super.id,
    required super.changed,
    super.isDeleted,
    required this.type,
    this.title = '',
    this.text = '',
    this.rank = 100,
    this.isPinned = false,
    this.isHidden = false,
    this.isFromClaude = false,
  });

  factory fromJson(dynamic json) => HomeBlock(
    id: json['id'] as String,
    changed: (json['maj'] as num).round(),
    isDeleted: json['efface'] == true,
    type: .fromId(json['type']),
    title: json['titre'] as String? ?? '',
    text: json['texte'] as String? ?? '',
    rank: (json['rang'] as num? ?? 100).toDouble(),
    isPinned: json['epingle'] == true,
    isHidden: json['cache'] == true,
    isFromClaude: json['par'] == 'claude',
  );

  final BlockType type;
  final String title, text;
  final double rank;

  /// The teacher leaves a pinned block alone.
  final bool isPinned;
  final bool isHidden, isFromClaude;

  String get name => title.isEmpty ? type.title : title;

  HomeBlock copyWith({
    String? title,
    String? text,
    double? rank,
    bool? isPinned,
    bool? isHidden,
    bool? isDeleted,
    bool? isFromClaude,
    required int changed,
  }) => HomeBlock(
    id: id,
    changed: changed,
    isDeleted: isDeleted ?? this.isDeleted,
    type: type,
    title: title ?? this.title,
    text: text ?? this.text,
    rank: rank ?? this.rank,
    isPinned: isPinned ?? this.isPinned,
    isHidden: isHidden ?? this.isHidden,
    isFromClaude: isFromClaude ?? this.isFromClaude,
  );

  @override
  Map<String, Object?> toJson() => {
    'id': id,
    'maj': changed,
    if (isDeleted) 'efface': true,
    'type': type.id,
    'titre': title,
    'texte': text,
    'rang': rank,
    'epingle': isPinned,
    'cache': isHidden,
    'par': isFromClaude ? 'claude' : 'moi',
  };
}

/// The colour the user chose for a course.
class ColorChoice extends Shared {
  const new({
    required super.id,
    required super.changed,
    super.isDeleted,
    required this.course,
    required this.color,
  });

  factory fromJson(dynamic json) => ColorChoice(
    id: json['id'] as String,
    changed: (json['maj'] as num).round(),
    isDeleted: json['efface'] == true,
    course: json['cours'] as String? ?? '',
    color: json['couleur'] as String? ?? '',
  );

  /// The same on every device.
  static String idOf(String course) => 'c-${sha1.convert(utf8.encode(course))}';

  final String course, color;

  @override
  Map<String, Object?> toJson() => {
    'id': id,
    'maj': changed,
    if (isDeleted) 'efface': true,
    'cours': course,
    'couleur': color,
  };
}

/// What the devices change on the home page, each with its own list.
enum HomePart {
  todo('todo', .todo),
  blocks('blocs', .settings),
  colors('couleurs', .settings),
  tastes('reglages', .settings);

  new(this.id, this.share);
  final String id;
  final Share share;
}

typedef CalendarSource = ({
  String id,
  String name,
  String kind,
  String host,
  DateTime? lastRead,
  String? problem,
  int count,
});
typedef Roadbook = ({String id, String course, String text, DateTime changed});
typedef MorningPreparation = ({bool isActive, int hour, DateTime? last});

/// What the home page shows: calendars, things to do, blocks, roadbooks.
///
/// Things to do and blocks are changed here first and sent when the server can
/// be reached; the rest is what the server last said, kept on disk. Without a
/// server, this device reads the calendars: see [OwnCalendars]. On the computer
/// that is the atelier, the other devices ask what is here.
class Accueil extends ChangeNotifier {
  @visibleForTesting
  new({
    this._directoryOverride,
    DateTime Function()? clock,
    http.Client? calendarClient,
  }) : clock = clock ?? DateTime.now {
    _own = OwnCalendars(
      () => _directory,
      clock: this.clock,
      client: calendarClient,
    );
  }

  static var instance = Accueil();
  static final _log = Logger('Accueil');

  final Directory? _directoryOverride;
  final DateTime Function() clock;

  /// The calendars that this device reads by itself.
  late final OwnCalendars _own;

  /// What the server read, and what this device did.
  List<CalendarEvent> get events => _events;
  @visibleForTesting
  set events(List<CalendarEvent> events) => _events = events;
  List<CalendarSource> get calendars => [
    ..._calendars,
    for (final source in _own.sources)
      if (!_isGiven || !_own.isShared(source.id)) source,
  ];

  /// Whether the server reads the calendars that this device gave it.
  static bool get _isGiven => ArdoiseHall.instance.shares(.calendars);

  var _events = const <CalendarEvent>[];
  var _eventsOfServer = const <CalendarEvent>[];
  var _calendars = const <CalendarSource>[];
  var roadbooks = const <Roadbook>[];

  /// Seconds of work on each board, over the last seven days.
  var weekTime = const <String, int>{};
  MorningPreparation morning = (isActive: false, hour: 6, last: null);

  final _todos = <String, Todo>{};

  /// Those that fill themselves are there from the start, as the server makes
  /// them: its own are newer.
  final _blocks = {
    for (final type in BlockType.values)
      if (type != .text)
        type.id: HomeBlock(
          id: type.id,
          changed: 0,
          type: type,
          rank: (type.index + 1) * 10,
        ),
  };
  final _colors = <String, ColorChoice>{};
  final _tastes = <String, TasteChoice>{};

  /// Whether the server keeps the tastes: older ones don't.
  var _takesTastes = false;

  /// The ids changed here that the server doesn't know yet.
  final _unsent = <String>{};

  /// Those that are on their way.
  final _leaving = <String>{};

  /// Whether something was ever received from the server.
  var hasData = false;

  Future<void>? _loading, _refreshing;
  Timer? _send;

  List<Todo> get todos => [
    for (final todo in _todos.values)
      if (!todo.isDeleted) todo,
  ]..sort(_byUrgency);

  static int _byUrgency(Todo a, Todo b) {
    if (a.isDone != b.isDone) return a.isDone ? 1 : -1;
    if (a.isStarred != b.isStarred) return a.isStarred ? -1 : 1;
    final due = switch ((a.due, b.due)) {
      (final a?, final b?) => a.compareTo(b),
      (_?, null) => -1,
      (null, _?) => 1,
      _ => 0,
    };
    return due != 0 ? due : a.created.compareTo(b.created);
  }

  /// Every block, hidden ones included, in the order of the page.
  List<HomeBlock> get blocks => [
    for (final block in _blocks.values)
      if (!block.isDeleted) block,
  ]..sort((a, b) => a.rank.compareTo(b.rank));

  /// The [blocks] there is something to choose about. Most are filled by the
  /// server: without one, they never show anything.
  List<HomeBlock> get arrangeable => [
    for (final block in blocks)
      if (ArdoiseHall.instance.hasWholeServer ||
          const <BlockType>[.next, .todo, .text].contains(block.type))
        block,
  ];

  /// Whether the blocks of this [type] are on the page.
  bool shows(BlockType type) =>
      !blocks.any((block) => block.type == type && block.isHidden);

  /// Whether [id] was ever on the list, even if it was removed since.
  bool knowsTodo(String id) => _todos.containsKey(id);

  /// Puts back what was removed, when an eraser is undone.
  void restoreTodo(String id) {
    if (_todos[id] case final todo? when todo.isDeleted) {
      saveTodo(todo.copyWith(isDeleted: false, changed: _now(todo.changed)));
    }
  }

  Todo? todo(String id) => switch (_todos[id]) {
    final todo? when !todo.isDeleted => todo,
    _ => null,
  };

  // ------------------------------------------------------------------ changes

  int _now([int after = 0]) {
    final now = clock().millisecondsSinceEpoch;
    return now > after ? now : after + 1;
  }

  void saveTodo(Todo todo) {
    _todos[todo.id] = todo;
    _changed(todo.id);
  }

  Todo addTodo(
    String text, {
    DateTime? due,
    bool isStarred = false,
    bool isDone = false,
    TodoSource? source,
    String? id,
  }) {
    final now = _now();
    final todo = Todo(
      id: id ?? newAtlasId(),
      changed: now,
      created: now,
      text: text.trim(),
      due: due,
      isStarred: isStarred,
      isDone: isDone,
      source: source,
    );
    saveTodo(todo);
    return todo;
  }

  void editTodo(
    Todo todo, {
    String? text,
    bool? isDone,
    bool? isStarred,
    DateTime? Function()? due,
    TodoSource? source,
  }) => saveTodo(
    todo.copyWith(
      text: text,
      isDone: isDone,
      isStarred: isStarred,
      due: due,
      source: source,
      changed: _now(todo.changed),
    ),
  );

  void deleteTodo(Todo todo) =>
      saveTodo(todo.copyWith(isDeleted: true, changed: _now(todo.changed)));

  void editBlock(
    HomeBlock block, {
    String? title,
    String? text,
    double? rank,
    bool? isPinned,
    bool? isHidden,
    bool? isDeleted,
  }) {
    _blocks[block.id] = block.copyWith(
      title: title,
      text: text,
      rank: rank,
      isPinned: isPinned,
      isHidden: isHidden,
      isDeleted: isDeleted,
      // what the user writes is theirs
      isFromClaude: title != null || text != null ? false : null,
      changed: _now(block.changed),
    );
    _changed(block.id);
  }

  void addTextBlock(String title, String text) {
    final id = newAtlasId();
    final first = blocks.firstOrNull?.rank ?? 10;
    _blocks[id] = HomeBlock(
      id: id,
      changed: _now(),
      type: .text,
      title: title.trim(),
      text: text.trim(),
      rank: first - 1,
    );
    _changed(id);
  }

  /// Puts the block at [from] of [arrangeable] at the place [to].
  void moveBlock(int from, int to) {
    final all = arrangeable;
    final block = all.removeAt(from);
    final before = to == 0 ? null : all[to - 1].rank;
    final after = to < all.length ? all[to].rank : null;
    editBlock(
      block,
      rank: switch ((before, after)) {
        (null, null) => block.rank,
        (null, final after?) => after - 1,
        (final before?, null) => before + 1,
        (final before?, final after?) => (before + after) / 2,
      },
    );
  }

  /// Gives the course of the folder at [path] a colour, on every device.
  void chooseColor(String path, CourseColor color) {
    final course = CourseColor.courseOf(path);
    if (course == null) return;
    CourseColor.choose(path, color);
    final id = ColorChoice.idOf(course);
    _colors[id] = ColorChoice(
      id: id,
      changed: _now(_colors[id]?.changed ?? 0),
      course: course,
      color: color.name,
    );
    _changed(id);
  }

  /// A course keeps its colour when its folder gets another name.
  void renameCourse(String from, String to) {
    if ('/${CourseColor.courseOf(from)}' != from) return;
    chooseColor(to, CourseColor.of(from));
  }

  void _changed(String id) {
    _unsent.add(id);
    notifyListeners();
    unawaited(_save());
    _send?.cancel();
    if (!ArdoiseHall.instance.isJoined) return;
    _send = Timer(const Duration(seconds: 2), () => unawaited(sendChanges()));
  }

  /// Sends what was changed here. Never throws: it stays to be sent.
  Future<void> sendChanges() async {
    _send?.cancel();
    final hall = ArdoiseHall.instance;
    if (_unsent.isEmpty || !hall.isPaired) return _saving;
    try {
      for (final part in HomePart.values) {
        if (!hall.shares(part.share)) continue;
        // an older server has nowhere to put them
        if (part == .tastes && !hall.isOnComputer && !_takesTastes) continue;
        final all = _all(part);
        final sent = [for (final id in _unsent) ?all[id]];
        if (sent.isEmpty) continue;
        // one that changes again in the meantime comes back in the list
        final ids = {for (final one in sent) one.id};
        _unsent.removeAll(ids);
        _leaving.addAll(ids);
        try {
          _merge(
            part,
            await hall.call('/accueil/${part.id}', body: {'elements': sent}),
          );
        } catch (_) {
          _unsent.addAll(ids);
          rethrow;
        } finally {
          _leaving.removeAll(ids);
        }
      }
      notifyListeners(); // it answers with what other devices changed
    } on ArdoiseException catch (e) {
      _log.info('Changes wait: $e');
    }
    await _save();
  }

  Map<String, Shared> _all(HomePart part) => switch (part) {
    .todo => _todos,
    .blocks => _blocks,
    .colors => _colors,
    .tastes => _tastes,
  };

  void _merge(HomePart part, dynamic list) => switch (part) {
    .todo => _mergeTodos(list),
    .blocks => _mergeBlocks(list),
    .colors => _mergeColors(list),
    .tastes => _mergeTastes(list),
  };

  void _mergeTodos(dynamic list) {
    for (final json in list as List) {
      final todo = Todo.fromJson(json);
      if ((_todos[todo.id]?.changed ?? -1) < todo.changed) {
        _todos[todo.id] = todo;
      }
    }
  }

  void _mergeBlocks(dynamic list) {
    for (final json in list as List) {
      if (json['type'] == 'pensees') continue; // no longer in the app
      final block = HomeBlock.fromJson(json);
      if ((_blocks[block.id]?.changed ?? -1) < block.changed) {
        _blocks[block.id] = block;
      }
    }
  }

  void _mergeColors(dynamic list) {
    for (final json in list as List? ?? const []) {
      final choice = ColorChoice.fromJson(json);
      if ((_colors[choice.id]?.changed ?? -1) >= choice.changed) continue;
      _colors[choice.id] = choice;
      if (CourseColor.values.asNameMap()[choice.color] case final color?) {
        CourseColor.choose('/${choice.course}', color);
      }
    }
  }

  /// The value of the atelier wins when nobody knows which is the latest.
  void _mergeTastes(dynamic list, {bool isFromAtelier = true}) {
    for (final json in list as List? ?? const []) {
      final choice = TasteChoice.fromJson(json);
      final known = _tastes[choice.id]?.changed ?? -1;
      if (isFromAtelier ? choice.changed < known : choice.changed <= known) {
        continue;
      }
      _tastes[choice.id] = choice;
      for (final taste in Taste.all) {
        if (taste.id == choice.id) taste.take(choice.value);
      }
    }
  }

  void _onTaste(Taste<dynamic> taste) {
    final known = _tastes[taste.id];
    if ('${known?.value}' == '${taste.value}') return;
    _tastes[taste.id] = TasteChoice(
      id: taste.id,
      changed: _now(known?.changed ?? 0),
      value: taste.value,
    );
    _changed(taste.id);
  }

  Future<void> _followTastes() async {
    for (final taste in Taste.all) {
      await taste.stow.waitUntilRead();
      if (!_tastes.containsKey(taste.id)) {
        final isDefault = taste.isDefault;
        _tastes[taste.id] = TasteChoice(
          id: taste.id,
          // chosen before anybody noted when
          changed: isDefault ? 0 : 1,
          value: taste.value,
        );
        if (!isDefault) _unsent.add(taste.id);
      } else {
        _onTaste(taste);
      }
      void follow() => _onTaste(taste);
      taste.stow.addListener(follow);
      _follows.add(() => taste.stow.removeListener(follow));
    }
  }

  final _follows = <VoidCallback>[];

  @override
  void dispose() {
    _send?.cancel();
    for (final stop in _follows) stop();
    super.dispose();
  }

  // ------------------------------------------------- for the other devices

  /// What this computer has, for the user's other devices: it's their atelier.
  Future<Map<String, Object?>> forDevices({bool isFresh = false}) async {
    await load();
    final shares = Share.chosen;
    if (Share.calendars.isIn(shares)) {
      // the device doesn't wait for a calendar that doesn't answer
      await _refreshOwn(isFresh)
          .timeout(const Duration(seconds: 6), onTimeout: () {});
    }
    return {
      for (final part in HomePart.values)
        if (part.share.isIn(shares)) part.id: _all(part).values.toList(),
      if (Share.calendars.isIn(shares)) ...{
        'evenements': _own.events,
        'agendas': [
          for (final source in _own.sources)
            {
              'id': source.id,
              'nom': source.name,
              'sorte': source.kind,
              'chez': source.host,
              'bon': source.lastRead?.millisecondsSinceEpoch,
              'souci': source.problem,
              'nombre': source.count,
            },
        ],
      },
    };
  }

  static final _id = RegExp(r'^[\w-]{1,64}$');

  /// Takes what another device changed, and gives all there is.
  Future<List<Shared>> take(HomePart part, List<dynamic> changes) async {
    await load();
    // a device whose clock is ahead doesn't win for ever
    final latest = clock().millisecondsSinceEpoch + 60000;
    for (final json in changes) {
      try {
        if (!_id.hasMatch(json['id'] as String)) continue;
        final change = [
          {
            ...json as Map<String, dynamic>,
            'maj': min((json['maj'] as num).round(), latest),
          },
        ];
        part == .tastes
            ? _mergeTastes(change, isFromAtelier: false)
            : _merge(part, change);
      } catch (e) {
        _log.warning('A change that can’t be read: ${e.runtimeType}');
      }
    }
    notifyListeners();
    await _save();
    return _all(part).values.toList();
  }

  /// Reads a calendar for all the devices, and gives its id.
  Future<String> takeCalendar(String name, String url, String kind) async {
    await load();
    if (_own.idOf(url) == null) {
      await _own.add(name, url, kind);
      _gatherEvents();
      notifyListeners();
    }
    return _own.idOf(url)!;
  }

  // ------------------------------------------------------------------- server

  /// How many there were: an answer of the last one comes too late.
  var _servers = 0;

  /// The server is another one, or none. What was on the last one stays there,
  /// and what is here is news for the next.
  Future<void> forgetServer() async {
    _servers++;
    await load();
    _unsent.addAll([
      for (final part in HomePart.values)
        for (final one in _all(part).values)
          if (one.changed > 0) one.id,
    ]);
    await _own.forgetShares();
    _received = null;
    _takesTastes = false;
    _read(const <String, dynamic>{});
    hasData = false;
    notifyListeners();
    await _save();
  }

  /// Gives the server the calendars that were only here.
  Future<void> _giveCalendars() async {
    for (final (:id, :body) in _own.unshared) {
      try {
        final answer = await ArdoiseHall.instance.call(
          '/accueil/agenda',
          body: body,
        );
        await _own.setShared(id, answer['id'] as String);
      } on ArdoiseOffline {
        return;
      } on ArdoiseException catch (e) {
        _log.info('A calendar stays here: $e');
      }
    }
  }

  /// Shows what is kept, then asks the server. Never throws.
  Future<void> refresh({bool fresh = false}) =>
      _refreshing ??= _refresh(fresh).whenComplete(() => _refreshing = null);

  Future<void> _refresh(bool fresh) async {
    await load();
    await Future.wait([_refreshOwn(fresh), _refreshFromServer(fresh)]);
    notifyListeners();
  }

  Future<void> _refreshOwn(bool fresh) async {
    if (_own.sources.isEmpty) return;
    await _own.refresh(fresh: fresh, withoutShared: _isGiven);
    _gatherEvents();
    notifyListeners();
  }

  Future<void> _refreshFromServer(bool fresh) async {
    final hall = ArdoiseHall.instance;
    if (!hall.isJoined) return;
    final server = _servers;
    // first, what the user shares: it may have changed on the computer. And
    // when the app opens, it isn't known yet whether the server is there
    if (hall.isOnComputer || !hall.isPaired) await hall.refresh();
    await sendChanges();
    final givesCalendars = hall.isOnComputer && hall.shares(.calendars);
    if (givesCalendars) await _giveCalendars();
    try {
      final json = await hall.call(
        '/accueil/donnees',
        query: fresh ? const {'frais': '1'} : null,
      ) as Map<String, dynamic>;
      if (server != _servers) return;
      if (hall.shares(.cards)) unawaited(Cards.instance.refresh());
      for (final part in HomePart.values) {
        if (json.remove(part.id) case final List<dynamic> list) {
          _merge(part, list);
          if (part == .tastes) _takesTastes = true;
        }
      }
      // what isn't shared any more stays as it was
      _received = {...?_received, ...json};
      _read(_received);
      await _save();
    } on ArdoiseException catch (e) {
      _log.info('Home page not refreshed: $e');
    } catch (e, st) {
      _log.warning('Home page not refreshed', e, st);
    }
  }

  /// The same thing in two calendars is only there once.
  void _gatherEvents() {
    final seen = <(DateTime, String)>{};
    _events = [
      for (final event in [..._eventsOfServer, ..._own.eventsHere(_isGiven)])
        if (seen.add((event.start, event.title))) event,
    ]..sort((a, b) => a.start.compareTo(b.start));
  }

  void _read(dynamic json) {
    _eventsOfServer = [
      for (final event in json['evenements'] as List? ?? const [])
        .fromJson(event),
    ];
    _gatherEvents();
    _calendars = [
      for (final source in json['agendas'] as List? ?? const [])
        (
          id: source['id'] as String,
          name: source['nom'] as String,
          kind: source['sorte'] as String,
          host: source['chez'] as String? ?? '',
          lastRead: switch (source['bon']) {
            final num time => _time(time),
            _ => null,
          },
          problem: source['souci'] as String?,
          count: (source['nombre'] as num? ?? 0).round(),
        ),
    ];
    roadbooks = [
      for (final book in json['roadbooks'] as List? ?? const [])
        (
          id: book['id'] as String,
          course: book['cours'] as String,
          text: book['texte'] as String,
          changed: _time(book['maj'] as num),
        ),
    ];
    weekTime = {
      for (final MapEntry(:key, :value)
          in (json['temps']?['semaine'] as Map? ?? const {}).entries)
        key as String: (value as num).round(),
    };
    morning = (
      isActive: json['matin']?['actif'] == true,
      hour: (json['matin']?['heure'] as num? ?? 6).round(),
      last: switch (json['matin']?['dernier']) {
        final num time => _time(time),
        _ => null,
      },
    );
    hasData = true;
  }

  /// The server reads it for every device; without one, this device does.
  Future<void> addCalendar(String name, String url, String kind) async {
    if (!ArdoiseHall.instance.hasWholeServer) {
      await _own.add(name, url, kind);
      _gatherEvents();
      notifyListeners();
      // the user's computer reads it for the other devices too
      return _isGiven ? refresh() : null;
    }
    await ArdoiseHall.instance.call(
      '/accueil/agenda',
      body: {'nom': name, 'url': url, 'sorte': kind},
    );
    await refresh();
  }

  Future<void> removeCalendar(String id) async {
    if (_own.has(id)) {
      await _own.remove(id);
      _gatherEvents();
      return notifyListeners();
    }
    if (_isGiven) {
      await ArdoiseHall.instance.call(
        '/accueil/agenda/retirer',
        body: {'id': id},
      );
    } else {
      // it isn't read any more: only what was kept of it goes
      _received = {
        ...?_received,
        'agendas': [
          for (final source in _received?['agendas'] as List? ?? const [])
            if (source['id'] != id) source,
        ],
      };
      if ((_received!['agendas'] as List).isEmpty) {
        _received!['evenements'] = const <Object>[];
      }
      _read(_received);
      await _save();
    }
    await _own.removeShared(id);
    await refresh();
  }

  /// Takes away an [event] that the teacher planned. The calendars themselves
  /// are never changed.
  Future<void> removePlanned(CalendarEvent event) async {
    const prefix = 'plan:';
    if (event.kind != .study || !event.id.startsWith(prefix)) return;
    await ArdoiseHall.instance.call(
      '/accueil/plan',
      body: {
        'elements': [
          {
            'id': event.id.substring(prefix.length),
            'titre': event.title,
            'note': event.notes,
            'debut': event.start.millisecondsSinceEpoch,
            'fin': event.end.millisecondsSinceEpoch,
            'efface': true,
            'maj': DateTime.now().millisecondsSinceEpoch,
          },
        ],
      },
    );
    await refresh();
  }

  Future<void> setMorning({required bool isActive, required int hour}) async {
    await ArdoiseHall.instance.call(
      '/accueil/matin',
      body: {'actif': isActive, 'heure': hour},
    );
    await refresh();
  }

  Future<void> prepareNow() =>
      ArdoiseHall.instance.call('/accueil/preparer', body: const {});

  // --------------------------------------------------------------------- disk

  Map<String, dynamic>? _received;

  Future<Directory> get _directory async {
    final directory =
        _directoryOverride ??
        Directory('${(await getApplicationSupportDirectory()).path}/ardoise');
    return await directory.create(recursive: true);
  }

  Future<File> get _file async =>
      File('${(await _directory).path}/accueil.json');

  /// Reads what is kept on this device, once.
  Future<void> load() => _loading ??= _load();

  Future<void> _load() async {
    unawaited(Cards.instance.load());
    await _own.load();
    _gatherEvents();
    await _loadKept();
    await _followTastes();
  }

  Future<void> _loadKept() async {
    try {
      final file = await _file;
      if (!file.existsSync()) return await _loadColors(file.parent);
      final json = jsonDecode(await file.readAsString());
      _mergeTodos(json['todo']);
      _mergeBlocks(json['blocs']);
      for (final one in json['reglages'] as List? ?? const []) {
        final choice = TasteChoice.fromJson(one);
        _tastes[choice.id] = choice; // the setting itself was kept too
      }
      _unsent.addAll((json['aEnvoyer'] as List).cast());
      if (json['couleurs'] case final List<dynamic> colors) {
        _mergeColors(colors);
      } else {
        await _loadColors(file.parent);
      }
      if (json['recu'] case final Map<String, dynamic> received) {
        _received = received;
        _read(received);
      }
      notifyListeners();
    } catch (e, st) {
      _log.warning('Home page not read', e, st);
    }
  }

  /// The colours chosen when they stayed on their device: now they are sent.
  /// They were chosen with the drawing on the cover, whose file says when.
  Future<void> _loadColors(Directory directory) async {
    await stows.atlasCourseColors.waitUntilRead();
    final drawings = [
      for (final name in ['couvertures', 'couvertures-avant'])
        File('${directory.path}/$name.json'),
    ].where((file) => file.existsSync()).firstOrNull;
    final changed = drawings?.lastModifiedSync().millisecondsSinceEpoch ?? 1;
    for (final line in stows.atlasCourseColors.value) {
      if (line.split('\t') case [final course, final color]) {
        final id = ColorChoice.idOf(course);
        if (_colors.containsKey(id)) continue; // chosen again since
        _colors[id] = ColorChoice(
          id: id,
          changed: changed,
          course: course,
          color: color,
        );
        _unsent.add(id);
      }
    }
  }

  Future<void> _saving = Future.value();

  Future<void> _save() => _saving = _saving.then((_) async {
    await load(); // or what was kept would be lost
    try {
      final file = await _file;
      final next = File('${file.path}.part');
      await next.writeAsString(
        jsonEncode({
          'todo': _todos.values.toList(),
          'blocs': _blocks.values.toList(),
          'couleurs': _colors.values.toList(),
          'reglages': _tastes.values.toList(),
          'aEnvoyer': {..._unsent, ..._leaving}.toList(),
          'recu': _received,
        }),
        flush: true,
      );
      await next.rename(file.path);
    } catch (e, st) {
      _log.warning('Home page not kept', e, st);
    }
  });
}
