import 'dart:convert';
import 'dart:io';

/// What this device knows about a note's relation with the server. It lives
/// beside the app's data and never in the note: two devices never share it.
class SyncState {
  new({
    this.cursor = 0,
    this.lastOp,
    Set<String>? knownOps,
    Set<String>? knownStrokes,
    Set<String>? uploadedAssets,
    Map<String, String>? metaHash,
    Map<String, int>? metaTime,
    this.file,
    this.seen,
  }) : _knownOps = knownOps ?? {},
       _knownStrokes = knownStrokes ?? {},
       uploadedAssets = uploadedAssets ?? {},
       metaHash = metaHash ?? {},
       metaTime = metaTime ?? {};

  /// `sync_seq` of the last operation received.
  int cursor;

  /// The last operation of the journal that the server has. It has all those
  /// before: they are sent in the order of the journal, and what is received
  /// goes at the end once everything is sent.
  String? lastOp;

  /// Every operation and stroke the server had, as it was kept before.
  final Set<String> _knownOps, _knownStrokes;
  final Set<String> uploadedAssets;

  /// The hash of each setting as it was when it last matched the server, so
  /// that a different hash now means this device changed it.
  final Map<String, String> metaHash;

  /// When each setting last changed on the server, as far as this device knows.
  final Map<String, int> metaTime;

  /// The file and what the server had when they last matched: if both are the
  /// same, there is no need to open the note.
  String? file, seen;

  /// Whether this device ever exchanged this note.
  bool get isNew =>
      metaTime.isEmpty && cursor == 0 && lastOp == null && _knownOps.isEmpty;

  /// The operations of the [journal] that the server doesn't have.
  List<Map<String, dynamic>> newOps(List<Map<String, dynamic>> journal) {
    if (lastOp == null) {
      return [
        for (final op in journal)
          if (!_knownOps.contains(op['id'])) op,
      ];
    }
    final last = journal.lastIndexWhere((op) => op['id'] == lastOp);
    // a journal that isn't the same any more is sent again: it costs nothing
    // but time
    return journal.sublist(last + 1);
  }

  /// Those of the strokes named by [ops], the last of the [journal], that the
  /// server already has.
  Set<String> knownStrokes(
    List<Map<String, dynamic>> journal,
    List<Map<String, dynamic>> ops,
  ) {
    final named = {for (final op in ops) op['s'] as String};
    if (lastOp == null) return named.intersection(_knownStrokes);
    return {
      for (final op in journal.take(journal.length - ops.length))
        if (named.contains(op['s'])) op['s'] as String,
    };
  }

  /// The server has the journal up to [op].
  void sent(Map<String, dynamic> op) {
    lastOp = op['id'] as String;
    _knownOps.clear();
    _knownStrokes.clear();
  }

  Map<String, dynamic> toJson() => {
    'cursor': cursor,
    'lastOp': ?lastOp,
    if (_knownOps.isNotEmpty) 'knownOps': _knownOps.toList(),
    if (_knownStrokes.isNotEmpty) 'knownStrokes': _knownStrokes.toList(),
    'uploadedAssets': uploadedAssets.toList(),
    'metaHash': metaHash,
    'metaTime': metaTime,
    'file': ?file,
    'seen': ?seen,
  };

  factory fromJson(Map<String, dynamic> json) => SyncState(
    cursor: json['cursor'] as int? ?? 0,
    lastOp: json['lastOp'] as String?,
    knownOps: {...?(json['knownOps'] as List?)?.cast<String>()},
    knownStrokes: {...?(json['knownStrokes'] as List?)?.cast<String>()},
    uploadedAssets: {...?(json['uploadedAssets'] as List?)?.cast<String>()},
    metaHash: {...?(json['metaHash'] as Map?)?.cast<String, String>()},
    metaTime: {...?(json['metaTime'] as Map?)?.cast<String, int>()},
    file: json['file'] as String?,
    seen: json['seen'] as String?,
  );
}

/// One file per note, named by the note id.
class SyncStateStore {
  const new(this.directory);

  final Directory directory;

  /// The notes deleted here that the server hasn't heard of yet, and when.
  Map<String, int> loadDeleted() => _loadTimes('deleted');
  void saveDeleted(Map<String, int> deleted) => _saveTimes('deleted', deleted);

  /// The same for the notes that were deleted and came back.
  Map<String, int> loadRestored() => _loadTimes('restored');
  void saveRestored(Map<String, int> restored) =>
      _saveTimes('restored', restored);

  Map<String, int> _loadTimes(String name) {
    final file = File('${directory.path}/$name.json');
    if (!file.existsSync()) return {};
    try {
      return (jsonDecode(file.readAsStringSync()) as Map).cast<String, int>();
    } on FormatException {
      return {};
    }
  }

  void _saveTimes(String name, Map<String, int> times) {
    directory.createSync(recursive: true);
    final path = '${directory.path}/$name.json';
    File('$path.part')
      ..writeAsStringSync(jsonEncode(times))
      ..renameSync(path);
  }

  File _file(String noteId) => File('${directory.path}/$noteId.json');

  SyncState load(String noteId) {
    final file = _file(noteId);
    if (!file.existsSync()) return SyncState();
    try {
      return SyncState.fromJson(
        jsonDecode(file.readAsStringSync()) as Map<String, dynamic>,
      );
    } on FormatException {
      // A damaged state only costs one full exchange: everything is idempotent.
      return SyncState();
    }
  }

  /// Forgets what this device knew of a note, for a note it no longer has.
  void forget(String noteId) {
    final file = _file(noteId);
    if (file.existsSync()) file.deleteSync();
  }

  void save(String noteId, SyncState state) {
    directory.createSync(recursive: true);
    final temporary = File('${_file(noteId).path}.part')
      ..writeAsStringSync(jsonEncode(state.toJson()));
    temporary.renameSync(_file(noteId).path);
  }
}
