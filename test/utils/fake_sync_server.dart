import 'dart:convert';
import 'dart:typed_data';

import 'package:saber/atlas/sync/sync_transport.dart';

/// The server's rules (`app/notes/routes.py`) in memory: operations and
/// strokes are added once and never changed, settings keep the most recent
/// value per key, files are named by their hash.
class FakeSyncServer implements SyncTransport {
  final _notes = <String, _Note>{};

  /// When true every call fails, like a tablet in airplane mode.
  var offline = false;

  /// A note the server doesn't want.
  String? refusedNote;

  /// Counts the operations received, duplicates included.
  var opsReceived = 0;

  int storedOps(String noteId) => _notes[noteId]?.ops.length ?? 0;

  var pushCount = 0;

  /// The settings of a note, each with the instant it last changed.
  Map<String, int> metaSnapshot(String noteId) => {
    for (final entry in _notes[noteId]!.meta.entries)
      entry.key: entry.value.timestamp,
  };

  void _check() {
    if (offline) throw const SyncException('hors ligne');
  }

  @override
  Future<Map<String, MetaField>> push(String noteId, PushBatch batch) async {
    _check();
    if (noteId == refusedNote) {
      throw const SyncException('illisible', statusCode: 422);
    }
    pushCount++;
    // the real transport sends JSON: a value it cannot carry fails there
    jsonEncode([for (final field in batch.meta.values) field.toJson()]);
    final note = _notes.putIfAbsent(noteId, _Note.new);
    for (final entry in batch.strokes.entries) {
      note.strokes.putIfAbsent(entry.key, () => entry.value);
    }
    for (final op in batch.ops) {
      opsReceived++;
      if (!note.strokes.containsKey(op['s'])) {
        throw const SyncException('trait inconnu', statusCode: 422);
      }
      if (note.ops.any((known) => known['seq_id'] == op['id'])) continue;
      note.ops.add({...op, 'seq_id': op['id'], 'seq': ++_sequence});
    }
    for (final entry in batch.meta.entries) {
      final existing = note.meta[entry.key];
      if (existing == null || entry.value.timestamp > existing.timestamp) {
        note.meta[entry.key] = entry.value;
      }
    }
    return Map.of(note.meta);
  }

  var _sequence = 0;

  @override
  Future<PullPage> pull(
    String noteId, {
    required int since,
    int limit = 500,
  }) async {
    _check();
    final note = _notes[noteId];
    if (note == null) throw const SyncException('inconnue', statusCode: 404);
    final after = note.ops.where((op) => (op['seq'] as int) > since).toList();
    final page = after.take(limit).toList();
    return PullPage(
      ops: [
        for (final op in page)
          {...op}..removeWhere((k, _) => k.startsWith('seq')),
      ],
      strokes: {
        for (final op in page)
          if (op['o'] != 'erase') op['s'] as String: note.strokes[op['s']]!,
      },
      meta: Map.of(note.meta),
      cursor: page.isEmpty ? since : page.last['seq'] as int,
      hasMore: after.length > limit,
    );
  }

  @override
  Future<Map<String, Map<String, MetaField>>> listNotes() async {
    _check();
    return {for (final entry in _notes.entries) entry.key: entry.value.meta};
  }

  @override
  Future<void> putAsset(String noteId, String sha256, Uint8List bytes) async {
    _check();
    _notes.putIfAbsent(noteId, _Note.new).assets[sha256] = bytes;
  }

  @override
  Future<Uint8List> getAsset(String noteId, String sha256) async {
    _check();
    final bytes = _notes[noteId]?.assets[sha256];
    if (bytes == null) throw const SyncException('inconnu', statusCode: 404);
    return bytes;
  }
}

class _Note {
  final ops = <Map<String, dynamic>>[];
  final strokes = <String, Uint8List>{};
  final meta = <String, MetaField>{};
  final assets = <String, Uint8List>{};
}
