import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:logging/logging.dart';
import 'package:path_provider/path_provider.dart';
import 'package:saber/atlas/cards/card_import.dart';
import 'package:saber/atlas/engine/board_store.dart';
import 'package:saber/atlas/hall/ardoise_hall.dart';
import 'package:saber/atlas/stroke_journal.dart';

/// A question of a course, and its answer: words, with formulas between `$`.
class const CourseCard({
  required final String id,
  required final String question,
  required final String answer,
  final String? hint,

  /// Made by the user or their teacher in the app, here or on a device that
  /// goes with this one: it can be changed. The others are the server's.
  final bool isOwn = false,
}) {
  factory fromJson(dynamic json, {bool isOwn = false}) => CourseCard(
    id: json['id'] as String,
    question: json['q'] as String,
    answer: json['r'] as String,
    hint: json['indice'] as String?,
    isOwn: isOwn,
  );

  Map<String, Object> toJson() => {
    'id': id,
    'q': question,
    'r': answer,
    'indice': ?hint,
  };
}

class const CardCourse({
  required final String id,
  required final String name,
  required final List<CourseCard> cards,
}) {
  factory fromJson(dynamic json, {bool isOwn = false}) => CardCourse(
    id: json['id'] as String,
    name: json['nom'] as String,
    cards: [
      for (final card in json['cartes'] as List)
        CourseCard.fromJson(card, isOwn: isOwn),
    ],
  );

  Map<String, Object> toJson() => {
    'id': id,
    'nom': name,
    'cartes': [for (final card in cards) card.toJson()],
  };
}

/// One time a card was answered.
class const CardTry({
  required final String id,
  required final String cardId,
  required final DateTime time,
  required final bool isRight,
}) {
  factory fromJson(dynamic json) => CardTry(
    id: json['id'] as String,
    cardId: json['carte'] as String,
    time: .fromMillisecondsSinceEpoch((json['h'] as num).round()),
    isRight: json['bon'] == true,
  );

  Map<String, Object> toJson() => {
    'id': id,
    'carte': cardId,
    'h': time.millisecondsSinceEpoch,
    'bon': isRight,
  };
}

/// How well a card is known, worked out from its tries alone: so every device
/// says the same, whatever the order in which they heard of them.
class const CardProgress(final int level, final DateTime? due) {
  /// After how many days a card comes back, each time it's known.
  static const _days = [1, 2, 4, 8, 16];

  factory of(Iterable<CardTry> tries) {
    var level = 0;
    DateTime? due;
    for (final CardTry(:time, :isRight)
        in tries.toList()..sort((a, b) => a.time.compareTo(b.time))) {
      if (!isRight) {
        level = 0;
        due = time;
      } else if (level == 0 || !time.isBefore(due!)) {
        // revised ahead of time, it says nothing about the memory
        level = min(level + 1, _days.length);
        due = DateTime(time.year, time.month, time.day + _days[level - 1]);
      }
    }
    return CardProgress(level, due);
  }

  bool get isNew => due == null;
  bool isDue(DateTime now) => !(due?.isAfter(now) ?? false);
}

/// The revision cards, kept on this device: those that the user or their teacher
/// made here, and those of the server, if there is one. They can be revised
/// without a network, and the tries leave once the server answers.
class Cards extends ChangeNotifier {
  @visibleForTesting
  new({Directory? directory}) : _directoryOverride = directory;

  static var instance = Cards();
  static final _log = Logger('Cards');

  final Directory? _directoryOverride;

  /// What the server has, and what was made here.
  List<CardCourse> _shared = const [], _own = const [];

  /// The cards of both, a course at a time.
  List<CardCourse> get courses => _courses;
  List<CardCourse> _courses = const [];

  /// By id, so that a try heard of twice counts once.
  final _tries = <String, CardTry>{};
  final _unsent = <String>{};

  /// When each of the user's own cards was last changed, by id, and which of
  /// them were taken away: the latest wins on every device.
  final _changed = <String, int>{};
  final _gone = <String>{};
  final _unsentCards = <String>{};
  var _progress = <String, CardProgress>{};

  CardProgress progress(CourseCard card) =>
      _progress[card.id] ?? const CardProgress(0, null);

  void _workOut() {
    _courses = [
      for (final course in _shared)
        CardCourse(
          id: course.id,
          name: course.name,
          cards: [...course.cards, ...?_ownOf(course.id)?.cards],
        ),
      for (final course in _own)
        if (!_shared.any((other) => other.id == course.id)) course,
    ];
    final byCard = <String, List<CardTry>>{};
    for (final one in _tries.values) (byCard[one.cardId] ??= []).add(one);
    _progress = byCard.map((id, tries) => MapEntry(id, CardProgress.of(tries)));
  }

  CardCourse? _ownOf(String id) =>
      _own.where((course) => course.id == id).firstOrNull;

  // --------------------------------------------------------- what is made here

  /// Puts [cards] with those of the [course]. The same question again changes
  /// its answer: how well it's known stays.
  Future<({int added, int changed})> add(
    String course,
    Iterable<CardText> cards,
  ) async {
    await load();
    final id = BoardStore.idOf(course);
    if (id.isEmpty) throw const BoardRefusal('Il faut le nom d’un cours.');
    final before = _ownOf(id);
    final kept = [...?before?.cards];
    var added = 0, changed = 0;
    for (final (:question, :answer, :hint) in cards) {
      final at = kept.indexWhere((card) => _same(card.question, question));
      final card = CourseCard(
        id: at < 0 ? newAtlasId() : kept[at].id,
        question: question,
        answer: answer,
        hint: hint,
        isOwn: true,
      );
      if (at < 0) {
        kept.add(card);
        added++;
      } else {
        kept[at] = card;
        changed++;
      }
    }
    await _put(CardCourse(id: id, name: before?.name ?? course, cards: kept));
    return (added: added, changed: changed);
  }

  static bool _same(String a, String b) => _plain(a) == _plain(b);
  static String _plain(String text) =>
      text.toLowerCase().replaceAll(RegExp(r'\s+'), ' ').trim();

  /// Writes a card of [course] again. It's still as well known as before.
  Future<void> change(CardCourse course, CourseCard card, CardText to) => _put(
    CardCourse(
      id: course.id,
      name: course.name,
      cards: [
        for (final other in _ownOf(course.id)?.cards ?? <CourseCard>[])
          if (other.id == card.id)
            CourseCard(
              id: card.id,
              question: to.question,
              answer: to.answer,
              hint: to.hint,
              isOwn: true,
            )
          else
            other,
      ],
    ),
  );

  /// Takes away [removed], which can be put back with [restore].
  Future<void> remove(CardCourse course, Set<String> removed) => _put(
    CardCourse(
      id: course.id,
      name: course.name,
      cards: [
        for (final card in _ownOf(course.id)?.cards ?? <CourseCard>[])
          if (!removed.contains(card.id)) card,
      ],
    ),
  );

  /// The cards of [course] made here, as they were.
  Future<void> restore(CardCourse course) => _put(
    CardCourse(
      id: course.id,
      name: course.name,
      cards: [
        for (final card in course.cards)
          if (card.isOwn) card,
      ],
    ),
  );

  Future<void> _put(CardCourse course) async {
    await load();
    _note(_ownOf(course.id)?.cards ?? const [], course.cards);
    final at = _own.indexWhere((other) => other.id == course.id);
    final own = [..._own];
    if (at < 0) {
      own.add(course);
    } else {
      own[at] = course;
    }
    _own = [
      for (final course in own)
        if (course.cards.isNotEmpty) course,
    ];
    _workOut();
    notifyListeners();
    await _save();
    if (ArdoiseHall.instance.isOnComputer) unawaited(refresh());
  }

  /// Writes down which cards changed, and when.
  void _note(List<CourseCard> before, List<CourseCard> after) {
    final olds = {for (final card in before) card.id: card};
    void change(String id) {
      final now = DateTime.now().millisecondsSinceEpoch;
      _changed[id] = max(now, (_changed[id] ?? 0) + 1);
      _unsentCards.add(id);
    }

    for (final card in after) {
      final old = olds.remove(card.id);
      if ('${old?.toJson()}' == '${card.toJson()}') continue;
      _gone.remove(card.id);
      change(card.id);
    }
    for (final id in olds.keys) {
      _gone.add(id);
      change(id);
    }
  }

  /// The own cards among [ids] as another device reads them.
  List<Map<String, Object>> _changesOf(Iterable<String> ids) {
    final wanted = ids.toSet();
    return [
      for (final course in _own)
        for (final card in course.cards)
          if (wanted.contains(card.id))
            {
              ...card.toJson(),
              'cours': course.name,
              'maj': _changed[card.id] ?? 1,
            },
      for (final id in _gone)
        if (wanted.contains(id))
          {'id': id, 'maj': _changed[id] ?? 1, 'efface': true},
    ];
  }

  static final _id = RegExp(r'^[\w-]{1,64}$');

  void _merge(List<dynamic> changes) {
    // a device whose clock is ahead doesn't win for ever
    final latest = DateTime.now().millisecondsSinceEpoch + 60000;
    for (final json in changes) {
      try {
        final id = json['id'] as String;
        final time = min((json['maj'] as num).round(), latest);
        final isKnown =
            _gone.contains(id) ||
            _own.any((course) => course.cards.any((card) => card.id == id));
        if (!_id.hasMatch(id)) continue;
        if (isKnown && time <= (_changed[id] ?? 1)) continue;
        final isGone = json['efface'] == true;
        final name = isGone ? '' : json['cours'] as String;
        final courseId = BoardStore.idOf(name);
        final card = isGone ? null : CourseCard.fromJson(json, isOwn: true);
        if (card != null && courseId.isEmpty) continue;

        final own = [
          for (final course in _own)
            CardCourse(
              id: course.id,
              name: course.name,
              cards: [
                for (final old in course.cards)
                  if (old.id != id)
                    old
                  else if (card != null && course.id == courseId)
                    card, // it keeps its place
              ],
            ),
        ];
        if (card != null && !own.any((course) => course.cards.contains(card))) {
          final at = own.indexWhere((course) => course.id == courseId);
          at < 0
              ? own.add(CardCourse(id: courseId, name: name, cards: [card]))
              : own[at].cards.add(card);
        }
        _own = [
          for (final course in own)
            if (course.cards.isNotEmpty) course,
        ];
        isGone ? _gone.add(id) : _gone.remove(id);
        _changed[id] = time;
      } catch (e) {
        _log.warning('A card that can’t be read: ${e.runtimeType}');
      }
    }
  }

  /// Takes what another device changed and tried, and gives all there is: this
  /// computer is the atelier. What comes twice counts once.
  Future<Map<String, Object>> exchange(
    List<dynamic> cards,
    List<dynamic> tries,
  ) async {
    await load();
    if (cards.isNotEmpty || tries.isNotEmpty) {
      _merge(cards);
      for (final json in tries) {
        final one = CardTry.fromJson(json);
        _tries[one.id] ??= one;
      }
      _workOut();
      notifyListeners();
      await _save();
    }
    final ids = {
      for (final course in _own)
        for (final card in course.cards) card.id,
    };
    return {
      'cartes': _changesOf(ids.followedBy(_gone)),
      'essais': [
        for (final one in _tries.values)
          if (ids.contains(one.cardId)) one.toJson(),
      ],
    };
  }

  /// The same from the device. What isn't answered goes the next time.
  Future<void> _exchange() async {
    final server = _servers;
    final cards = {for (final id in _unsentCards) id: _changed[id]};
    final tries = _unsent.toList();
    final answer = await ArdoiseHall.instance.call(
      '/cartes/echange',
      body: {
        'cartes': _changesOf(cards.keys),
        'essais': [for (final id in tries) ?_tries[id]?.toJson()],
      },
    );
    if (server != _servers) return;
    _unsent.removeAll(tries);
    // unless it changed again in the meantime
    _unsentCards.removeWhere(
      (id) => cards.containsKey(id) && cards[id] == _changed[id],
    );
    _shared = const [];
    _merge(answer['cartes'] as List);
    for (final json in answer['essais'] as List) {
      final one = CardTry.fromJson(json);
      _tries[one.id] ??= one;
    }
    _workOut();
  }

  /// How many there were: an answer of the last one comes too late.
  var _servers = 0;

  /// The server is another one: all that is here is news for it.
  Future<void> forgetServer() async {
    _servers++;
    await load();
    _markAll();
    await _save();
  }

  void _markAll() {
    _unsent.addAll(_tries.keys);
    _unsentCards.addAll([
      ..._gone,
      for (final course in _own)
        for (final card in course.cards) card.id,
    ]);
  }

  /// The cards of a course by its name, for the teacher.
  CardCourse? called(String course) =>
      _courses.where((one) => one.id == BoardStore.idOf(course)).firstOrNull;

  int dueIn(CardCourse course, [DateTime? now]) => course.cards
      .where((card) => progress(card).isDue(now ?? DateTime.now()))
      .length;
  int get due => _courses.fold(0, (sum, course) => sum + dueIn(course));

  /// The card to ask now: the ones to revise, then the new ones. One of the
  /// [latest] waits a little, so that it's remembered and not just repeated.
  CourseCard? next(
    CardCourse course, {
    List<String> latest = const [],
    bool isAhead = false,
    DateTime? now,
  }) {
    final time = now ?? DateTime.now();
    final cards = [
      for (final card in course.cards)
        if (isAhead || progress(card).isDue(time)) card,
    ];
    if (cards.isEmpty) return null;
    final rested = cards.where((card) => !latest.contains(card.id)).toList();
    if (rested.isEmpty) {
      return cards.reduce(
        (a, b) => latest.indexOf(a.id) < latest.indexOf(b.id) ? a : b,
      );
    }
    return rested.reduce(
      (a, b) => switch ((progress(a).due, progress(b).due)) {
        (_, null) => a,
        (null, _) => b,
        (final first?, final second?) => second.isBefore(first) ? b : a,
      },
    );
  }

  /// Counts at once: the next card depends on it. Then it's kept and sent.
  Future<void> answer(CourseCard card, {required bool isRight}) async {
    final one = CardTry(
      id: newAtlasId(),
      cardId: card.id,
      time: DateTime.now(),
      isRight: isRight,
    );
    _tries[one.id] = one;
    _unsent.add(one.id);
    _workOut();
    notifyListeners();
    await _save();
    unawaited(_send().catchError((Object e) => _log.info('Tries wait: $e')));
  }

  /// Sends the tries and asks for the cards. Never throws.
  Future<void> refresh() => _refreshing ??= _refresh().whenComplete(() {
    _refreshing = null;
  });
  Future<void>? _refreshing;

  Future<void> _refresh() async {
    try {
      await load();
      await _send();
      if (!ArdoiseHall.instance.isOnComputer) {
        _read(await ArdoiseHall.instance.call('/cartes/donnees'));
      }
      notifyListeners();
      await _save();
    } on ArdoiseException catch (e) {
      _log.info('Cards not refreshed: $e');
    } catch (e, st) {
      _log.warning('Cards not refreshed', e, st);
    }
  }

  Future<void>? _sending;
  Future<void> _send() =>
      _sending ??= _sendAll().whenComplete(() => _sending = null);

  Future<void> _sendAll() async {
    if (ArdoiseHall.instance.isOnComputer) {
      if (!ArdoiseHall.instance.shares(.cards)) return;
      do {
        await _exchange();
      } while (ArdoiseHall.instance.isOnComputer &&
          (_unsentCards.isNotEmpty || _unsent.isNotEmpty));
      return _save();
    }
    while (true) {
      // it only knows its own cards
      final known = {
        for (final course in _shared)
          for (final card in course.cards) card.id,
      };
      final batch = [
        for (final id in _unsent)
          if (known.contains(_tries[id]?.cardId)) id,
      ].take(200).toList();
      if (batch.isEmpty) return;
      await ArdoiseHall.instance.call(
        '/cartes/essais',
        body: {
          'essais': [for (final id in batch) _tries[id]!.toJson()],
        },
      );
      _unsent.removeAll(batch);
      await _save();
    }
  }

  void _read(dynamic json) {
    _shared = [for (final course in json['cours'] as List) .fromJson(course)];
    for (final one in json['essais'] as List) {
      final read = CardTry.fromJson(one);
      _tries[read.id] = read;
    }
    _workOut();
  }

  // --------------------------------------------------------------------- disk

  Future<File> get _file async {
    final directory =
        _directoryOverride ??
        Directory('${(await getApplicationSupportDirectory()).path}/ardoise');
    await directory.create(recursive: true);
    return File('${directory.path}/cartes.json');
  }

  Future<void>? _loading;
  Future<void> load() => _loading ??= _open();

  Future<void> _open() async {
    try {
      final file = await _file;
      if (!file.existsSync()) return;
      try {
        final json = jsonDecode(await file.readAsString());
        _own = [
          for (final course in json['miennes'] as List? ?? const [])
            .fromJson(course, isOwn: true),
        ];
        _read(json);
        _unsent.addAll((json['attend'] as List).cast<String>());
        if (json['maj'] case final Map<String, dynamic> changed) {
          _changed.addAll(changed.cast<String, int>());
          _gone.addAll((json['parties'] as List).cast<String>());
          _unsentCards.addAll((json['cartesAttend'] as List).cast<String>());
        } else {
          _markAll(); // from before they went anywhere
        }
        _unsent.retainAll(_tries.keys.toSet());
      } catch (e, st) {
        _log.severe('Cards not read', e, st);
        // never written over: it can still be read by hand
        await file.rename(
          '${file.path}.illisible-${DateTime.now().millisecondsSinceEpoch}',
        );
      }
    } catch (e, st) {
      _log.severe('No place for the cards', e, st);
    }
    notifyListeners();
  }

  Future<void> _saving = Future.value();

  /// Never throws: what couldn't be written is still here, and is sent.
  Future<void> _save() => _saving = _saving.then((_) async {
    try {
      final file = await _file;
      final next = File('${file.path}.part');
      await next.writeAsString(
        jsonEncode({
          'cours': [for (final course in _shared) course.toJson()],
          'miennes': [for (final course in _own) course.toJson()],
          'essais': [for (final one in _tries.values) one.toJson()],
          'attend': _unsent.toList(),
          'maj': _changed,
          'parties': _gone.toList(),
          'cartesAttend': _unsentCards.toList(),
        }),
        flush: true,
      );
      await next.rename(file.path);
    } catch (e, st) {
      _log.severe('Cards not kept', e, st);
    }
  });
}
