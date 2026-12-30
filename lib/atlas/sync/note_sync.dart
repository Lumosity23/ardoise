import 'dart:convert';
import 'dart:typed_data';

import 'package:bson/bson.dart';
import 'package:crypto/crypto.dart';
import 'package:fixnum/fixnum.dart';
import 'package:saber/atlas/canvas/bson_numbers.dart';
import 'package:saber/atlas/canvas/tile.dart';
import 'package:saber/atlas/storage/stored_note.dart';
import 'package:saber/atlas/stroke_journal.dart';
import 'package:saber/atlas/sync/sync_state.dart';
import 'package:saber/atlas/sync/sync_transport.dart';

/// Where a note keeps its PDF and image files (`main.sbn2.0`, `.1`…).
abstract interface class NoteAssets {
  Future<Uint8List?> read(int index);

  /// The index of the file whose SHA-256 is [sha256], if the note has it.
  Future<int?> indexOfSha(String sha256);

  /// Adds a file and returns its index.
  Future<int> add(Uint8List bytes);
}

/// What an exchange found out about a note, besides its contents.
class NoteSyncOutcome {
  /// The note's name and folder, when another device changed them.
  String? title, folder;

  /// The note was deleted on another device, and nothing was written here
  /// since: what this device knew is all on the server.
  var isDeleted = false;

  /// The same page was changed here and elsewhere, beyond its strokes (typed
  /// text, images): the other version is now in the note, and the caller must
  /// keep the one that was here.
  var hasConflict = false;
}

/// Exchanges one note with the server.
///
/// It works on the note as it is stored (the decoded BSON map), not on an open
/// editor: strokes are never edited, so adding or erasing them in the map is
/// all a pull has to do. The whole exchange is idempotent, so a failure at any
/// point only costs a retry.
///
/// What goes through the journal (strokes) and what goes through settings:
/// - strokes: the journal `j` and the contents of the strokes it names;
/// - settings, the most recent wins key by key: `pages` (the ordered ids),
///   `style` (background, line height), `folder` (where the note is), `deleted`
///   (nothing is destroyed on the server), `page:<id>` (everything on a page that
///   is not a stroke: text, images, PDF), `title`, and on a canvas `layout`,
///   `rep:<id>` (a landmark) and `lien:<id>` (a link between two).
class NoteSync {
  new({required this.transport, required this.states, int Function()? clock})
    : _clock = clock ?? (() => DateTime.now().millisecondsSinceEpoch);

  final SyncTransport transport;
  final SyncStateStore states;
  final int Function() _clock;

  static const _batch = 500;
  static const _pageKeyPrefix = 'page:';

  /// The settings that are a list of the note: key prefix to field.
  static const _listPrefixes = {'rep:': 'rep', 'lien:': 'lien'};

  /// The keys of a page that say what it holds besides strokes.
  static const _contentKeys = {'i', 'b', 'q'};

  /// An empty note, to receive a note that exists only on the server.
  static Map<String, dynamic> newDocument(String noteId) => {
    'v': 21,
    'nid': noteId,
    'ni': 0,
    'z': <dynamic>[],
    'j': <dynamic>[],
  };

  /// Returns whether [doc] changed and must be written. Throws when the
  /// server cannot be reached, in which case [doc] is untouched.
  Future<bool> sync(
    Map<String, dynamic> doc,
    NoteAssets assets, {
    required String title,
    String? folder,
    NoteSyncOutcome? outcome,
  }) async {
    final noteId = doc['nid'] as String;
    final state = states.load(noteId);

    final hasPushed = await _push(noteId, doc, assets, state, (
      title: title,
      folder: folder,
    ), outcome);

    final pulled = <Map<String, dynamic>>[];
    final strokes = <String, Uint8List>{};
    var remoteMeta = <String, MetaField>{};
    var cursor = state.cursor;
    while (true) {
      final page = await transport.pull(noteId, since: cursor, limit: _batch);
      pulled.addAll(page.ops);
      strokes.addAll(page.strokes);
      remoteMeta = page.meta;
      cursor = page.cursor;
      if (!page.hasMore) break;
    }

    if (remoteMeta['deleted'] case MetaField(value: true, :final timestamp)) {
      if (!hasPushed) {
        outcome?.isDeleted = true;
        return false;
      }
      // Written here since: the note is alive again, everywhere.
      await _revive(noteId, timestamp);
    }

    final newer = {
      for (final entry in remoteMeta.entries)
        if (entry.value.timestamp > (state.metaTime[entry.key] ?? -1))
          entry.key: entry.value,
    };
    final files = await _download(noteId, newer, assets, state);

    if (newer['title']?.value case final String title) outcome?.title = title;
    if (newer['folder']?.value case final String folder) {
      outcome?.folder = folder;
    }

    // Nothing below waits for the network or can fail halfway.
    var changed = _applyMeta(doc, newer, files, state);
    changed |= _applyOps(doc, pulled, strokes);
    changed |= _pruneEmptyPages(doc, newer);
    if (changed) _reindex(doc);
    state
      ..cursor = cursor
      ..file = null
      ..seen = seenIn(remoteMeta);
    if (_list(doc['j']) case [..., final last]) state.sent(last);
    states.save(noteId, state);
    return changed;
  }

  /// What the server's settings are, in short.
  static String seenIn(Map<String, MetaField> meta) => _hash({
    for (final entry in meta.entries) entry.key: entry.value.timestamp,
  });

  // --- push ---------------------------------------------------------------

  /// Tells the server that the user deleted a note on this device. The server
  /// keeps it, marked: writing in it elsewhere brings it back.
  Future<void> markDeleted(String noteId, int deletedAt) => transport.push(
    noteId,
    PushBatch(meta: {'deleted': MetaField(true, deletedAt)}),
  );

  /// Sends what the server doesn't have of a note that was deleted here, for it
  /// to come back whole on any device. Returns whether it has all of it.
  Future<bool> sendLast(
    Map<String, dynamic> doc,
    NoteAssets assets, {
    required String title,
    required String folder,
  }) async {
    final noteId = doc['nid'] as String;
    final outcome = NoteSyncOutcome();
    await _push(noteId, doc, assets, states.load(noteId), (
      title: title,
      folder: folder,
    ), outcome);
    return !outcome.hasConflict;
  }

  /// Tells the server that a deleted note came back, if it has it.
  Future<void> markRestored(String noteId) async {
    final MetaField? deleted;
    try {
      final page = await transport.pull(noteId, since: 0, limit: 1);
      deleted = page.meta['deleted'];
    } on SyncException catch (error) {
      if (error.statusCode == 404) return;
      rethrow;
    }
    if (deleted case MetaField(value: true, :final timestamp)) {
      await _revive(noteId, timestamp);
    }
  }

  /// After [deletedAt], even if the device that deleted it is ahead of time.
  Future<void> _revive(String noteId, int deletedAt) {
    final now = _clock();
    return transport.push(
      noteId,
      PushBatch(
        meta: {
          'deleted': MetaField(false, now > deletedAt ? now : deletedAt + 1),
        },
      ),
    );
  }

  /// Returns whether this device had something the server didn't know.
  Future<bool> _push(
    String noteId,
    Map<String, dynamic> doc,
    NoteAssets assets,
    SyncState state,
    ({String title, String? folder}) place,
    NoteSyncOutcome? outcome,
  ) async {
    final journal = _list(doc['j']);
    final ops = state.newOps(journal);
    final knownStrokes = state.knownStrokes(journal, ops);
    final strokeIndex = _strokesOf(
      doc,
      {for (final op in ops) op['s'] as String}..removeAll(knownStrokes),
    );

    final meta = await _localMeta(doc, assets, place, state);
    final serverKeys = await _settingsOnServerForNewDevice(noteId, state);
    final changed = <String, MetaField>{};
    for (final entry in meta.entries) {
      final hash = _hash(entry.value.value);
      if (serverKeys.contains(entry.key)) {
        // Never synced here, and the server already has this setting: a note
        // that has just been created from the server must not overwrite it
        // with its empty one. The pull below brings the server's value.
        state.metaHash[entry.key] = hash;
        state.metaTime[entry.key] = -1;
        continue;
      }
      if (state.metaHash[entry.key] == hash) continue;
      // a landmark knows when it was changed; the rest changed "now"
      final wanted = entry.value.editedAt ?? _clock();
      final time = wanted > (state.metaTime[entry.key] ?? 0)
          ? wanted
          : state.metaTime[entry.key]! + 1;
      changed[entry.key] = MetaField(entry.value.value, time);
    }

    await _findConflicts(noteId, changed, state, outcome);

    // Files before the settings that name them: the server never holds a page
    // that points at a file it does not have.
    for (final file in meta.values) {
      for (final entry in file.files.entries) {
        if (state.uploadedAssets.contains(entry.key)) continue;
        await transport.putAsset(noteId, entry.key, entry.value);
        state.uploadedAssets.add(entry.key);
      }
    }

    for (var start = 0; start < ops.length || start == 0; start += _batch) {
      final slice = ops.skip(start).take(_batch).toList();
      final contents = <String, Uint8List>{};
      for (final op in slice) {
        final id = op['s'] as String;
        if (knownStrokes.contains(id) || contents.containsKey(id)) continue;
        final stroke = strokeIndex[id];
        if (stroke == null) {
          throw SyncException(
            'Trait $id nommé par le journal et absent.',
            statusCode: 422,
          );
        }
        contents[id] = BsonCodec.serialize(StoredStroke.plain(stroke)).byteList;
      }
      final last = start + _batch >= ops.length;
      if (slice.isEmpty && !(last && changed.isNotEmpty)) break;
      final merged = await transport.push(
        noteId,
        PushBatch(ops: slice, strokes: contents, meta: last ? changed : {}),
      );
      if (slice.isNotEmpty) state.sent(slice.last);
      knownStrokes.addAll(contents.keys);
      if (last) {
        for (final entry in changed.entries) {
          // Ours only if the server kept our instant; otherwise someone's
          // newer value won and the pull below applies it.
          if (merged[entry.key]?.timestamp == entry.value.timestamp) {
            state.metaHash[entry.key] = _hash(entry.value.value);
            state.metaTime[entry.key] = entry.value.timestamp;
          }
        }
      }
      states.save(noteId, state);
    }
    return ops.isNotEmpty || changed.isNotEmpty;
  }

  /// Takes out of [changed] the pages that were also changed elsewhere.
  Future<void> _findConflicts(
    String noteId,
    Map<String, MetaField> changed,
    SyncState state,
    NoteSyncOutcome? outcome,
  ) async {
    if (outcome == null) return;
    final pages = {
      for (final key in changed.keys)
        if (key.startsWith(_pageKeyPrefix) && state.metaTime.containsKey(key))
          key,
    };
    if (pages.isEmpty) return;
    final page = await transport.pull(noteId, since: state.cursor, limit: 1);
    for (final key in pages) {
      final theirs = page.meta[key];
      if (theirs == null ||
          theirs.timestamp <= state.metaTime[key]! ||
          _hash(theirs.value) == _hash(changed[key]!.value)) {
        continue;
      }
      // Theirs stays, ours is kept by the caller: were ours sent, theirs would
      // be gone without anyone having seen it.
      outcome.hasConflict = true;
      changed.remove(key);
    }
  }

  /// The settings the server already has, if this device has never synced the
  /// note; none otherwise.
  Future<Set<String>> _settingsOnServerForNewDevice(
    String noteId,
    SyncState state,
  ) async {
    if (!state.isNew) return {};
    try {
      return (await transport.pull(
        noteId,
        since: 0,
        limit: 1,
      )).meta.keys.toSet();
    } on SyncException catch (error) {
      if (error.statusCode == 404) return {};
      rethrow;
    }
  }

  Future<Map<String, _LocalMeta>> _localMeta(
    Map<String, dynamic> doc,
    NoteAssets assets,
    ({String title, String? folder}) place,
    SyncState state,
  ) async {
    final canvas = doc['layout'] == NoteLayout.canvas.name;
    final pages = _syncedPages(doc, canvas);
    final meta = <String, _LocalMeta>{
      // a note without a layout is a note with pages
      if (canvas) 'layout': _LocalMeta(NoteLayout.canvas.name),
      'title': _LocalMeta(place.title),
      if (place.folder case final folder?) 'folder': _LocalMeta(folder),
      'style': _LocalMeta(
        _plain({'b': doc['b'], 'p': doc['p'], 'l': doc['l'], 'lt': doc['lt']}),
      ),
      'pages': _LocalMeta([
        for (final page in pages)
          _plain({
            'id': page['pid'],
            'w': page['w'],
            'h': page['h'],
            if (canvas) ...{'x': page['x'], 'y': page['y']},
          }),
      ]),
    };
    final shas = <int, Future<(String, Uint8List)>>{};
    for (final page in pages) {
      final key = '$_pageKeyPrefix${page['pid']}';
      // A tile that only holds strokes has no setting of its own: announcing
      // an empty one would undo an image another device put there.
      if (canvas && !_hasContent(page) && !state.metaHash.containsKey(key)) {
        continue;
      }
      final files = <String, Uint8List>{};
      final blob = <String, dynamic>{};
      for (final entry in page.entries) {
        if (entry.key == 's' || entry.key == 'pid') continue;
        blob[entry.key] = await _withShaInsteadOfIndex(
          _withoutPageIndex(entry.key, entry.value),
          assets,
          files,
          shas,
        );
      }
      meta[key] = _LocalMeta(blob, files: files);
    }
    if (canvas) _addEmptiedTiles(meta, state);
    for (final MapEntry(key: prefix, value: field) in _listPrefixes.entries) {
      for (final item in _list(doc[field])) {
        meta['$prefix${item['id']}'] = _LocalMeta(
          _plain({...item}..remove('id')),
          editedAt: readInt(item['m']),
        );
      }
    }
    return meta;
  }

  /// The pages the note announces. The editor keeps a blank page at the end of
  /// a note and adds one on every opening, with a new id each time: it would
  /// look like a change made on this device and override the order another
  /// device just set. On a canvas the order means nothing: tiles are sorted so
  /// that two devices that hold the same ones say the same thing.
  static List<Map<String, dynamic>> _syncedPages(
    Map<String, dynamic> doc,
    bool canvas,
  ) {
    final pages = _list(doc['z']).toList();
    if (canvas) {
      return pages
        ..removeWhere(_isBlank)
        ..sort((a, b) => (a['pid'] as String).compareTo(b['pid'] as String));
    }
    while (pages.isNotEmpty && _isBlank(pages.last)) {
      pages.removeLast();
    }
    return pages;
  }

  /// A tile that lost its last image may be gone from the note: say that it is
  /// empty, or the other devices would keep the image.
  static void _addEmptiedTiles(Map<String, _LocalMeta> meta, SyncState state) {
    for (final key in state.metaHash.keys) {
      if (!key.startsWith(_pageKeyPrefix) || meta.containsKey(key)) continue;
      final tile = TileCoord.fromId(key.substring(_pageKeyPrefix.length));
      if (tile == null) continue;
      meta[key] = _LocalMeta(_tilePage(tile)..remove('pid'));
    }
  }

  /// The index of its page, which an image carries, differs from one device to
  /// the next: it is not part of what is shared, see [_reindex].
  static Object? _withoutPageIndex(String key, Object? value) {
    Object? strip(Object? image) =>
        image is Map ? ({...image}..remove('i')) : image;
    return switch (key) {
      'i' when value is List => [for (final image in value) strip(image)],
      'b' => strip(value),
      _ => value,
    };
  }

  /// [value] as the server's JSON can carry it.
  static Object? _plain(Object? value) => switch (value) {
    Int64() => value.toInt(),
    List() => [for (final item in value) _plain(item)],
    Map() => <String, dynamic>{
      for (final entry in value.entries)
        entry.key as String: _plain(entry.value),
    },
    _ => value,
  };

  /// The images of a page point to a file by its index in the note, which
  /// differs from one device to the next; the server knows it by its hash.
  ///
  /// The pages of a PDF all point to the same file: it is read once for all,
  /// in [shas].
  Future<Object?> _withShaInsteadOfIndex(
    Object? value,
    NoteAssets assets,
    Map<String, Uint8List> files,
    Map<int, Future<(String, Uint8List)>> shas,
  ) async {
    if (value is List) {
      return [
        for (final item in value)
          await _withShaInsteadOfIndex(item, assets, files, shas),
      ];
    }
    if (value is Int64) return value.toInt();
    if (value is! Map) return value;
    final copy = <String, dynamic>{
      for (final entry in value.entries)
        entry.key as String: await _withShaInsteadOfIndex(
          entry.value,
          assets,
          files,
          shas,
        ),
    };
    final index = copy['a'];
    if (index is int) {
      final (sha, bytes) = await (shas[index] ??= _read(assets, index));
      files[sha] = bytes;
      copy
        ..remove('a')
        ..['sha'] = sha;
    }
    return copy;
  }

  static Future<(String, Uint8List)> _read(NoteAssets assets, int index) async {
    final bytes = await assets.read(index);
    if (bytes == null) {
      throw SyncException(
        'Fichier $index de la note introuvable.',
        statusCode: 422,
      );
    }
    return (sha256.convert(bytes).toString(), bytes);
  }

  // --- pull ---------------------------------------------------------------

  /// Fetches the files the newer pages name and gives each an index in the
  /// note, before anything is modified. Returns the index of each file by hash.
  Future<Map<String, int>> _download(
    String noteId,
    Map<String, MetaField> newer,
    NoteAssets assets,
    SyncState state,
  ) async {
    final wanted = <String>{};
    void collect(Object? value) {
      if (value is List) value.forEach(collect);
      if (value is Map) {
        final sha = value['sha'];
        if (sha is String) wanted.add(sha);
        value.values.forEach(collect);
      }
    }

    for (final entry in newer.entries) {
      if (entry.key.startsWith(_pageKeyPrefix)) collect(entry.value.value);
    }
    final indices = <String, int>{};
    for (final sha in wanted) {
      var index = await assets.indexOfSha(sha);
      index ??= await assets.add(await transport.getAsset(noteId, sha));
      indices[sha] = index;
      state.uploadedAssets.add(sha);
    }
    return indices;
  }

  bool _applyMeta(
    Map<String, dynamic> doc,
    Map<String, MetaField> newer,
    Map<String, int> files,
    SyncState state,
  ) {
    var changed = false;
    if (newer['layout']?.value case final String layout) {
      doc['layout'] = layout;
      changed = true;
    }
    final pages = _list(doc['z']);

    final order = newer['pages']?.value;
    if (order is List) {
      final byId = {for (final page in pages) page['pid'] as String: page};
      final rebuilt = <Map<String, dynamic>>[];
      for (final entry in order.cast<Map>()) {
        final id = entry['id'] as String;
        rebuilt.add(
          byId.remove(id) ??
              ({
                'pid': id,
                'w': entry['w'],
                'h': entry['h'],
                'x': entry['x'],
                'y': entry['y'],
              }..removeWhere((_, value) => value == null)),
        );
      }
      // Pages the server does not list stay while they hold something: their
      // strokes may be waiting for an erase, see [_pruneEmptyPages].
      rebuilt.addAll(byId.values);
      doc['z'] = rebuilt;
      changed = true;
    }

    final style = newer['style']?.value;
    if (style is Map) {
      for (final key in const ['b', 'p', 'l', 'lt']) {
        if (style[key] == null) {
          doc.remove(key);
        } else {
          doc[key] = style[key];
        }
      }
      changed = true;
    }

    for (final entry in newer.entries) {
      if (!entry.key.startsWith(_pageKeyPrefix)) continue;
      final id = entry.key.substring(_pageKeyPrefix.length);
      final blob = entry.value.value;
      if (blob is! Map) continue;
      var target = _list(doc['z'])
          .where((page) => page['pid'] == id)
          .firstOrNull;
      // a tile that holds an image may arrive before the list that names it
      final tile = TileCoord.fromId(id);
      if (target == null && tile != null && _hasContent(blob)) {
        target = _addTile(doc, tile);
      }
      if (target == null) continue;
      for (final key in target.keys.toList()) {
        if (key != 's' && key != 'pid') target.remove(key);
      }
      for (final item in blob.entries) {
        target[item.key as String] = _withIndexInsteadOfSha(item.value, files);
      }
      changed = true;
    }

    changed |= _applyListItems(doc, newer);

    for (final entry in newer.entries) {
      state.metaTime[entry.key] = entry.value.timestamp;
      state.metaHash[entry.key] = _hash(entry.value.value);
    }
    return changed;
  }

  /// The landmarks and links: each setting is one item of a list of the note.
  static bool _applyListItems(
    Map<String, dynamic> doc,
    Map<String, MetaField> newer,
  ) {
    var changed = false;
    for (final entry in newer.entries) {
      for (final MapEntry(key: prefix, value: field) in _listPrefixes.entries) {
        final value = entry.value.value;
        if (!entry.key.startsWith(prefix) || value is! Map) continue;
        final id = entry.key.substring(prefix.length);
        final items = (doc[field] ??= <dynamic>[]) as List;
        final item = <String, dynamic>{
          ...value.cast<String, dynamic>(),
          'id': id,
        };
        final index = items.indexWhere((item) => (item as Map)['id'] == id);
        if (index == -1) {
          items.add(item);
        } else {
          items[index] = item;
        }
        changed = true;
      }
    }
    return changed;
  }

  Object? _withIndexInsteadOfSha(Object? value, Map<String, int> files) {
    if (value is List) {
      return [for (final item in value) _withIndexInsteadOfSha(item, files)];
    }
    if (value is! Map) return value;
    final copy = <String, dynamic>{
      for (final entry in value.entries)
        if (entry.key != 'sha')
          entry.key as String: _withIndexInsteadOfSha(entry.value, files),
    };
    final sha = value['sha'];
    if (sha is String) copy['a'] = files[sha];
    return copy;
  }

  bool _applyOps(
    Map<String, dynamic> doc,
    List<Map<String, dynamic>> received,
    Map<String, Uint8List> strokes,
  ) {
    // What this device sent comes back.
    final ids = {for (final op in received) op['id']};
    final known = {
      for (final op in _list(doc['j']))
        if (ids.contains(op['id'])) op['id'],
    };
    final ops = [
      for (final op in received)
        if (known.add(op['id'])) op,
    ];
    if (ops.isEmpty) return false;

    // Where the strokes are that something happened to, found once for all:
    // there may be a year of lessons on the note, and a lesson to add to it.
    final named = {for (final op in ops) op['s']};
    final pageOf = <String, Map<String, dynamic>>{};
    for (final page in _list(doc['z'])) {
      for (final stroke in _list(page['s'])) {
        if (named.contains(stroke['id'])) pageOf[stroke['id'] as String] = page;
      }
    }
    final erased = {
      for (final stroke in _list(doc['e'])) stroke['id'] as String: stroke,
    };

    for (final op in ops) {
      final id = op['s'] as String;
      switch (JournalOpKind.fromName(op['o'])) {
        case .add || .restore:
          if (pageOf.containsKey(id)) break;
          var stroke = erased.remove(id);
          if (strokes[id] case final content? when stroke == null) {
            stroke = Map<String, dynamic>.from(
              BsonCodec.deserialize(BsonBinary.from(content)) as Map,
            );
          }
          if (stroke == null) break;
          if (_placeOnPage(doc, stroke, op) case final page?) pageOf[id] = page;
        case .erase:
          final page = pageOf.remove(id);
          if (page == null) break;
          final onPage = _list(page['s']);
          erased[id] = onPage.removeAt(
            onPage.lastIndexWhere((stroke) => stroke['id'] == id),
          );
        case null:
          break;
      }
    }
    if (erased.isNotEmpty || doc['e'] != null) doc['e'] = [...erased.values];
    final pages = {
      for (final (index, page) in _list(doc['z']).indexed) page['pid']: index,
    };
    (doc['j'] ??= <dynamic>[]).addAll([
      for (final op in ops) {...op, 'p': pages[op['g']] ?? op['p'] ?? 0},
    ]);
    return true;
  }

  /// Returns the page, or null if the note has none.
  Map<String, dynamic>? _placeOnPage(
    Map<String, dynamic> doc,
    Map<String, dynamic> stroke,
    Map<String, dynamic> op,
  ) {
    var page = _list(doc['z'])
        .where((page) => page['pid'] == op['g'])
        .firstOrNull;
    // the id of a tile says where it goes: it can be made from it
    final tile = TileCoord.fromId(op['g']);
    if (page == null && tile != null) page = _addTile(doc, tile);
    final pages = _list(doc['z']);
    if (pages.isEmpty) return null;
    page ??=
        pages[((op['p'] as num?)?.toInt() ?? 0).clamp(0, pages.length - 1)];
    (page['s'] ??= <dynamic>[]).add(stroke);
    return page;
  }

  static bool _isBlank(Map<String, dynamic> page) =>
      _list(page['s']).isEmpty && !_hasContent(page);

  static bool _hasContent(Map<Object?, Object?> page) =>
      page.keys.any(_contentKeys.contains);

  static Map<String, dynamic> _tilePage(TileCoord tile) => {
    'pid': tile.id,
    'w': TileCoord.side,
    'h': TileCoord.side,
    'x': tile.x,
    'y': tile.y,
  };

  static Map<String, dynamic> _addTile(
    Map<String, dynamic> doc,
    TileCoord tile,
  ) {
    final page = _tilePage(tile);
    ((doc['z'] ??= <dynamic>[]) as List).add(page);
    doc['layout'] = NoteLayout.canvas.name;
    return page;
  }

  /// A page the server no longer lists goes once nothing is left on it. Only
  /// when the list just changed: otherwise the blank page at the end of the
  /// note, which the list never names, would be removed on every exchange.
  bool _pruneEmptyPages(
    Map<String, dynamic> doc,
    Map<String, MetaField> newer,
  ) {
    final listed = newer['pages']?.value;
    if (listed is! List) return false;
    final ids = {for (final entry in listed.cast<Map>()) entry['id']};
    final pages = _list(doc['z']);
    final before = pages.length;
    pages.removeWhere((page) => !ids.contains(page['pid']) && _isBlank(page));
    return pages.length != before;
  }

  /// Strokes and images say which page they are on by its index.
  void _reindex(Map<String, dynamic> doc) {
    final pages = _list(doc['z']);
    for (var index = 0; index < pages.length; index++) {
      final page = pages[index];
      for (final stroke in _list(page['s'])) {
        stroke['i'] = index;
      }
      for (final image in _list(page['i'])) {
        image['i'] = index;
      }
      final background = page['b'];
      if (background is Map) (background as Map<String, dynamic>)['i'] = index;
    }
    var nextImageId = (doc['ni'] as num?)?.toInt() ?? 0;
    for (final page in pages) {
      final background = page['b'];
      for (final image in [
        ..._list(page['i']),
        if (background is Map<String, dynamic>) background,
      ]) {
        final id = (image['id'] as num?)?.toInt() ?? -1;
        if (id >= nextImageId) nextImageId = id + 1;
      }
    }
    doc['ni'] = nextImageId;
  }

  // --- the note as a map -----------------------------------------------------

  /// A list in the note that may be missing, as a growable list of maps held
  /// by the note itself: changing it changes the note.
  static List<Map<String, dynamic>> _list(Object? value) {
    if (value == null) return <Map<String, dynamic>>[];
    return (value as List).cast<Map<String, dynamic>>();
  }

  /// The strokes of the note with one of these [ids].
  static Map<String, Map<String, dynamic>> _strokesOf(
    Map<String, dynamic> doc,
    Set<String> ids,
  ) {
    if (ids.isEmpty) return const {};
    return {
      for (final strokes in [
        for (final page in _list(doc['z'])) page['s'],
        doc['e'],
      ])
        for (final stroke in _list(strokes))
          if (ids.contains(stroke['id'])) stroke['id'] as String: stroke,
    };
  }

  static String _hash(Object? value) =>
      sha256.convert(utf8.encode(_canonical(value))).toString();

  /// The same text for the same value, whatever the order of the keys.
  static String _canonical(Object? value) {
    if (value is Map) {
      final keys = value.keys.map((key) => key as String).toList()..sort();
      return '{${keys.map((key) => '${jsonEncode(key)}:${_canonical(value[key])}').join(',')}}';
    }
    if (value is List) return '[${value.map(_canonical).join(',')}]';
    if (value is Int64) return value.toInt().toString();
    return jsonEncode(value);
  }
}

class _LocalMeta {
  new(this.value, {this.files = const {}, this.editedAt});

  final Object? value;

  /// When the value was changed, if it says so itself.
  final int? editedAt;

  /// The files this value names, by hash.
  final Map<String, Uint8List> files;
}
