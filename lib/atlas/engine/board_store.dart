import 'dart:convert';
import 'dart:io';
import 'dart:math';

/// Something the user asked for that can't be done, in words for them.
class BoardRefusal implements Exception {
  const new(this.message);
  final String message;

  @override
  String toString() => message;
}

/// The boards kept on this device, in the files the board's server uses: a
/// folder a server wrote can be read here, and the other way round.
///
/// ```text
/// <board>/journal.jsonl    everything on the board, in order, only added to
/// <board>/etat.json        its name, and how far each script has played
/// <board>/fichiers/        the pictures on it
/// .hall/hall.json          the folders, and what is in them
/// .derniere                the board that is open
/// ```
///
/// Everything is written at once and in order: nothing is lost when the system
/// closes the app.
class BoardStore {
  new(this.root, {DateTime Function()? clock})
    : _clock = clock ?? DateTime.now {
    Directory('${root.path}/.hall').createSync(recursive: true);
  }

  final Directory root;
  final DateTime Function() _clock;
  final _boards = <String, Board>{};

  int get _now => _clock().millisecondsSinceEpoch;

  // -------------------------------------------------------------------- boards

  static final _id = RegExp(r'^[a-z0-9]+(-[a-z0-9]+)*$');

  /// Whether [id] is a board here. An id is never a path.
  bool exists(Object? id) =>
      id is String &&
      _id.hasMatch(id) &&
      Directory('${root.path}/$id').existsSync();

  List<String> get ids => [
    for (final entry in root.listSync().whereType<Directory>())
      if (_nameOf(entry.path) case final name when _id.hasMatch(name)) name,
  ]..sort();

  static String _nameOf(String path) =>
      path.substring(path.lastIndexOf(RegExp(r'[/\\]')) + 1);

  Board board(String id) {
    if (!exists(id)) {
      throw const BoardRefusal('Cette Ardoise n’existe plus.');
    }
    return _boards[id] ??= Board._read(Directory('${root.path}/$id'), id, this);
  }

  File get _lastFile => File('${root.path}/.derniere');
  String? _openId;

  /// The one on the screen, null as long as there is none.
  Board? get open {
    final id =
        _openId ??
        (_lastFile.existsSync() ? _lastFile.readAsStringSync().trim() : null);
    return exists(id) ? board(id!) : null;
  }

  Board openBoard(String id) {
    final opened = board(id);
    if (_openId != id) {
      // a year of boards doesn't stay in memory
      _boards.removeWhere((other, _) => other != id);
      _write(_lastFile, id);
      _openId = id;
    }
    return opened;
  }

  /// Creates a board and opens it. Two boards can't have the same name.
  Board create(Object? name, {Object? folder}) {
    final cleaned = _cleanName(name);
    var id = idOf(cleaned);
    if (id.isEmpty) id = 'ardoise-${_randomHex(6)}'; // 数学, αβγ
    if (exists(id)) {
      throw const BoardRefusal('Une Ardoise porte déjà ce nom.');
    }
    final hall = _readHall(), into = _folderOrNull(hall, folder);
    Directory('${root.path}/$id/fichiers').createSync(recursive: true);
    final board = _boards[id] = Board._(this, id, cleaned);
    board.save();
    (hall['places'] as Map)[id] = into;
    _writeHall(hall);
    return openBoard(id);
  }

  static const _plain = {
    'à': 'a', 'á': 'a', 'â': 'a', 'ä': 'a', 'ã': 'a', 'å': 'a', //
    'ç': 'c', 'č': 'c', 'ć': 'c', 'ď': 'd', //
    'è': 'e', 'é': 'e', 'ê': 'e', 'ë': 'e', 'ě': 'e', 'ę': 'e', //
    'ì': 'i', 'í': 'i', 'î': 'i', 'ï': 'i', //
    'ñ': 'n', 'ń': 'n', 'ň': 'n', //
    'ò': 'o', 'ó': 'o', 'ô': 'o', 'ö': 'o', 'õ': 'o', //
    'ř': 'r', 'š': 's', 'ś': 's', 'ť': 't', //
    'ù': 'u', 'ú': 'u', 'û': 'u', 'ü': 'u', 'ů': 'u', //
    'ý': 'y', 'ÿ': 'y', 'ž': 'z', 'ź': 'z', 'ż': 'z',
  };

  /// The same as the server's, so that a board has one id everywhere.
  static String idOf(String name) {
    final plain = name
        .toLowerCase()
        .split('')
        .map((letter) => _plain[letter] ?? letter)
        .join()
        .replaceAll(RegExp('[\u0300-\u036f]'), '')
        .replaceAll(RegExp('[^a-z0-9]+'), '-')
        .replaceAll(RegExp(r'^-|-$'), '');
    return plain
        .substring(0, min(60, plain.length))
        .replaceAll(RegExp(r'-$'), '');
  }

  static String _cleanName(Object? name) {
    final text = '${name ?? ''}'.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (text.isEmpty) throw const BoardRefusal('Il faut un nom.');
    return String.fromCharCodes(text.runes.take(80));
  }

  static String _randomHex(int bytes) => [
    for (var i = 0; i < bytes; i++)
      Random.secure().nextInt(256).toRadixString(16).padLeft(2, '0'),
  ].join();

  // ------------------------------------------------------------------- folders

  File get _hallFile => File('${root.path}/.hall/hall.json');

  Map<String, dynamic> _readHall() => {
    'dossiers': <dynamic>[],
    'places': <String, dynamic>{},
    'noms': <String, dynamic>{},
    'fichiers': <dynamic>[],
    ..._readJson(_hallFile),
  };

  void _writeHall(Map<String, dynamic> hall) =>
      _write(_hallFile, const JsonEncoder.withIndent(' ').convert(hall));

  static Map<String, dynamic> _find(Map<String, dynamic> hall, Object? id) {
    for (final folder in hall['dossiers'] as List) {
      if (folder['id'] == id) return folder as Map<String, dynamic>;
    }
    throw const BoardRefusal('Ce dossier n’existe plus.');
  }

  static String? _folderOrNull(Map<String, dynamic> hall, Object? id) =>
      id == null ? null : _find(hall, id)['id'] as String;

  /// The folders and the boards in them, as the app reads them.
  Map<String, Object?> hall() {
    final hall = _readHall();
    final folders = {
      for (final folder in hall['dossiers'] as List) folder['id'],
    };
    Object? known(Object? id) => folders.contains(id) ? id : null;
    final openId = open?.id;
    return {
      'dossiers': [
        for (final folder in hall['dossiers'] as List)
          {...folder as Map, 'dans': known(folder['dans'])},
      ],
      'ardoises': [
        for (final id in ids)
          {
            'id': id,
            'nom': hall['noms'][id] ?? board(id).name,
            'dans': known(hall['places'][id]),
            'fin': board(id).lastWorked,
            'ici': id == openId,
          },
      ],
    };
  }

  /// One change to the folders, by its name in the app.
  void act(Map<String, dynamic> what) {
    final hall = _readHall();
    final folders = hall['dossiers'] as List;
    final id = what['id'];
    void checkBoard() {
      if (!exists(id)) {
        throw const BoardRefusal('Cette Ardoise n’existe plus.');
      }
    }

    switch (what['quoi']) {
      case 'dossier':
        folders.add({
          'id': 'd${_randomHex(5)}',
          'nom': _cleanName(what['nom']),
          'couleur': 'bleu',
          'dans': _folderOrNull(hall, what['dans']),
        });
      case 'renommer' when what['type'] == 'dossier':
        _find(hall, id)['nom'] = _cleanName(what['nom']);
      case 'renommer':
        checkBoard();
        hall['noms'][id] = _cleanName(what['nom']);
      case 'ranger' when what['type'] == 'dossier':
        final folder = _find(hall, id);
        final into = _folderOrNull(hall, what['dans']);
        Object? above = into;
        for (var i = 0; above != null && i < 200; i++) {
          if (above == id) {
            throw const BoardRefusal(
              'Un dossier ne se range pas dans lui-même.',
            );
          }
          above = _find(hall, above)['dans'];
        }
        folder['dans'] = into;
      case 'ranger':
        checkBoard();
        hall['places'][id] = _folderOrNull(hall, what['dans']);
      case 'defaire':
        // what's inside goes to the folder above: nothing is lost
        final folder = _find(hall, id), above = folder['dans'];
        folders.remove(folder);
        for (final other in folders) {
          if (other['dans'] == id) other['dans'] = above;
        }
        (hall['places'] as Map).updateAll(
          (_, place) => place == id ? above : place,
        );
      default:
        throw const BoardRefusal('Action inconnue.');
    }
    _writeHall(hall);
  }

  /// What a board is called, and the course it's in: its topmost folder.
  ({String name, String? course}) courseOf(String id) {
    final hall = _readHall();
    final byId = {
      for (final folder in hall['dossiers'] as List) folder['id']: folder,
    };
    dynamic folder = byId[hall['places'][id]];
    for (var i = 0; i < 200 && byId[folder?['dans']] != null; i++) {
      folder = byId[folder['dans']];
    }
    return (
      name: hall['noms'][id] as String? ?? board(id).name,
      course: folder?['nom'] as String?,
    );
  }

  // --------------------------------------------------------------------- times

  late final _timesFile = File('${root.path}/.hall/temps.json');
  late final Map<String, dynamic> _times = _readJson(_timesFile);
  var _lastBeat = 0;

  static String _day(DateTime time) =>
      time.toIso8601String().substring(0, 'yyyy-mm-dd'.length);

  /// The board is on the screen: it says so every 20 seconds.
  void beat() {
    final board = open;
    if (board == null) return;
    final elapsed = _now - _lastBeat;
    _lastBeat = _now;
    if (elapsed >= 45000) return; // the first one after a break
    final today = _times[_day(_clock())] ??= <String, dynamic>{};
    final before = today[board.name] as num? ?? 0;
    today[board.name] = ((before + elapsed / 1000) * 10).round() / 10;
    _write(_timesFile, jsonEncode(_times));
  }

  /// The time worked, in seconds: today, by board, and the last days.
  Map<String, Object?> times() {
    num sum(Map<dynamic, dynamic>? day) =>
        (day?.values ?? const []).fold<num>(0, (a, b) => a + (b as num));
    final today = _times[_day(_clock())] as Map? ?? {};
    final byBoard = <String, num>{};
    for (final day in _times.values) {
      for (final MapEntry(:key, :value) in (day as Map).entries) {
        byBoard[key as String] = (byBoard[key] ?? 0) + (value as num);
      }
    }
    final days = _times.keys.toList()..sort();
    return {
      's': sum(today),
      'aujourdhui': today,
      'jours': [
        for (final day in days.skip(max(0, days.length - 14)))
          [day, sum(_times[day] as Map).round()],
      ],
      'seances': byBoard,
      'seance': open?.name,
    };
  }

  // --------------------------------------------------------------------- files

  static Map<String, dynamic> _readJson(File file) {
    try {
      return jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
    } on FileSystemException {
      return {};
    } on FormatException {
      return {};
    }
  }

  /// The whole file or the one before, never half of it.
  static void _write(File file, String text) {
    final part = File('${file.path}.part')
      ..writeAsStringSync(text, flush: true);
    part.renameSync(file.path);
  }
}

/// One board: its journal, and what is known beside it.
class Board {
  new _(this._store, this.id, this.name);

  factory _read(Directory folder, String id, BoardStore store) {
    final state = BoardStore._readJson(File('${folder.path}/etat.json'));
    final board = Board._(store, id, state['nom'] as String? ?? id)
      .._state = state
      ..steps.addAll((state['avances'] as Map? ?? {}).cast());
    final file = board._journalFile;
    if (!file.existsSync()) return board;
    final bytes = file.readAsBytesSync();
    // one line can be damaged, not the others
    const lines = LineSplitter();
    for (final line in lines.convert(
      utf8.decode(bytes, allowMalformed: true),
    )) {
      try {
        board._journal.add(jsonDecode(line) as Map<String, dynamic>);
      } on FormatException {
        continue;
      } on TypeError {
        continue;
      }
    }
    // the app was closed in the middle of a line: the next one starts its own
    if (bytes.isNotEmpty && bytes.last != 10) {
      file.writeAsBytesSync([10], mode: .append, flush: true);
    }
    return board;
  }

  final BoardStore _store;
  final String id, name;

  /// What a newer version of the app, or a server, may have added.
  var _state = <String, dynamic>{};

  /// How far each script has played on the student's screen.
  final steps = <String, Map<String, dynamic>>{};

  final _journal = <Map<String, dynamic>>[];
  List<Map<String, dynamic>> get journal => _journal;

  Directory get folder => Directory('${_store.root.path}/$id');
  File get _journalFile => File('${folder.path}/journal.jsonl');

  /// When the student last wrote here, in milliseconds.
  int? get lastWorked {
    for (final entry in _journal.reversed) {
      if (entry['t'] == 'code' || entry['t'] == 'coupe') continue;
      if (entry['h'] case final num time) return time.round();
    }
    return null;
  }

  void save() => BoardStore._write(
    File('${folder.path}/etat.json'),
    jsonEncode({'lu': 0, ..._state, 'nom': name, 'avances': steps}),
  );

  /// How much of the journal the teacher has read.
  int get read => min((_state['lu'] as num? ?? 0).toInt(), _journal.length);
  set read(int length) {
    _state['lu'] = length;
    save();
  }

  /// Whether the student sent something the teacher hasn't read.
  bool get isWaiting => _journal.skip(read).any(wakes);

  /// The scripts the student hasn't seen until the end.
  List<String> get unfinished => [
    for (final entry in _journal)
      if (entry['t'] == 'code' &&
          steps[entry['id']]?['fini'] != true &&
          !_journal.any((e) => e['t'] == 'coupe' && e['id'] == entry['id']))
        entry['id'] as String,
  ];

  /// Adds to the journal, and says what was added.
  List<Map<String, dynamic>> add(Iterable<Map<String, dynamic>> entries) {
    final added = [
      for (final entry in entries) {...entry, 'h': _store._now},
    ];
    if (added.isEmpty) return added;
    _journalFile.writeAsStringSync(
      added.map((entry) => '${jsonEncode(entry)}\n').join(),
      mode: .append,
      flush: true,
    );
    _journal.addAll(added);
    return added;
  }

  static const _wakes = {'envoi', 'signal', 'erreur'};

  /// Whether [entry] is something the teacher has to look at.
  static bool wakes(Map<String, dynamic> entry) => _wakes.contains(entry['t']);

  static const _allowed = {..._wakes, 'trait', 'texte', 'gomme', 'geste'};

  /// What the student did. A stroke sent again after a cut counts once.
  List<Map<String, dynamic>> receive(Object? entries, {Object? from}) {
    final onBoard = <Object?>{};
    void follow(Map<String, dynamic> entry) {
      if (entry['t'] == 'trait') onBoard.add(entry['id']);
      if (entry['t'] == 'gomme') {
        (entry['ids'] as List?)?.forEach(onBoard.remove);
      }
    }

    _journal.forEach(follow);
    final news = <Map<String, dynamic>>[];
    for (final entry in entries as List? ?? const []) {
      if (entry is! Map<String, dynamic>) continue;
      if (!_allowed.contains(entry['t'])) continue;
      if (entry['t'] == 'trait' && onBoard.contains(entry['id'])) continue;
      follow(entry);
      news.add({...entry, 'cid': from});
    }
    return add(news);
  }

  /// How far the script [script] has played. Never goes back.
  void advance(
    String script,
    int step, {
    bool isDone = false,
    Map<dynamic, dynamic>? places,
  }) {
    if (!_journal.any((e) => e['t'] == 'code' && e['id'] == script)) return;
    final before = steps[script];
    steps[script] = {
      'n': max(before?['n'] as int? ?? 0, step),
      'fini': before?['fini'] == true || isDone,
      'places': {...?places, ...?before?['places'] as Map?},
    };
    save();
  }
}
