import 'dart:io';
import 'dart:typed_data';

import 'package:bson/bson.dart';
import 'package:crypto/crypto.dart';
import 'package:saber/atlas/sync/note_sync.dart';
import 'package:saber/atlas/sync/sync_state.dart';
import 'package:saber/atlas/sync/sync_transport.dart';
import 'package:saber/data/editor/editor_core_info.dart';
import 'package:saber/data/editor/page.dart';

class MemoryAssets implements NoteAssets {
  final files = <Uint8List>[];

  @override
  Future<Uint8List?> read(int index) async => files[index];

  @override
  Future<int?> indexOfSha(String sha256Hex) async {
    final index = files.indexWhere(
      (bytes) => sha256.convert(bytes).toString() == sha256Hex,
    );
    return index == -1 ? null : index;
  }

  @override
  Future<int> add(Uint8List bytes) async {
    files.add(bytes);
    return files.length - 1;
  }
}

/// One tablet or computer: its copy of the note, its own sync state.
class SyncDevice {
  new(this.name, this.server, this.noteId)
    : states = SyncStateStore(Directory.systemTemp.createTempSync('atlas-')) {
    engine = NoteSync(transport: server, states: states);
  }

  final String name;
  final SyncTransport server;
  final String noteId;
  final SyncStateStore states;
  final assets = MemoryAssets();
  late final NoteSync engine;
  EditorCoreInfo? core;

  Map<String, dynamic> currentDoc() {
    if (core == null) return NoteSync.newDocument(noteId);
    final (bson, _) = core!.saveToBinary(currentPageIndex: 0);
    return Map<String, dynamic>.from(
      BsonCodec.deserialize(BsonBinary.from(bson)) as Map,
    );
  }

  /// The note as stored: its files first, then the note that names them.
  Future<Map<String, dynamic>> _stored() async {
    if (core == null) return currentDoc();
    final (bson, ordered) = core!.saveToBinary(currentPageIndex: 0);
    if (ordered.length > 0) {
      final files = [
        for (var i = 0; i < ordered.length; i++)
          Uint8List.fromList(await ordered.getBytes(i)),
      ];
      assets.files
        ..clear()
        ..addAll(files);
    }
    return Map<String, dynamic>.from(
      BsonCodec.deserialize(BsonBinary.from(bson)) as Map,
    );
  }

  Future<void> sync() async {
    final doc = await _stored();
    if (await engine.sync(doc, assets, title: 'Maths') || core == null) {
      final bytes = BsonCodec.serialize(doc).byteList;
      for (final (index, file) in assets.files.indexed) {
        File('/tmp/atlas-sync-$name.sbn2.$index').writeAsBytesSync(file);
      }
      core = await EditorCoreInfo.loadFromFileContents(
        bsonBytes: bytes,
        path: '/tmp/atlas-sync-$name',
        onlyFirstPage: false,
      );
    }
  }

  EditorPage page(int index) => core!.pages[index];

  Set<String> visibleIds([int? pageIndex]) => {
    for (final p in core!.pages.indexed)
      if (pageIndex == null || p.$1 == pageIndex)
        for (final stroke in p.$2.strokes) stroke.id,
  };

  /// What the user sees: for each page, its id and its stroke ids.
  List<String> layout() {
    final pages = [
      for (final p in core!.pages)
        (p.id, ({for (final s in p.strokes) s.id}.toList()..sort())),
    ];
    // the editor adds its own blank page at the end of every opening
    while (pages.isNotEmpty && pages.last.$2.isEmpty) {
      pages.removeLast();
    }
    return [for (final p in pages) '${p.$1}: ${p.$2.join(',')}'];
  }
}
