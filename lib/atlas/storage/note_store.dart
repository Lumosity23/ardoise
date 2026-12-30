import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:logging/logging.dart';
import 'package:saber/atlas/storage/note_file.dart';
import 'package:saber/components/canvas/_asset_cache.dart';
import 'package:saber/data/editor/editor_core_info.dart';
import 'package:saber/data/file_manager/file_manager.dart';
import 'package:saber/pages/editor/editor.dart';

/// What a save writes: a whole file, or what goes at the end of it.
class const NoteSave(
  final Uint8List bytes,
  final OrderedAssetCache assets, {
  required final bool isNext,
});

/// Puts notes in their files.
abstract final class NoteStore {
  static final _log = Logger('NoteStore');

  /// Saves [note]: what is new goes at the end of its file, or the file is
  /// written again if it can't be.
  static Future<void> save(
    EditorCoreInfo note, {
    required int? currentPageIndex,
  }) async {
    final path = note.filePath + Editor.extension;
    final file = FileManager.getFile(path);
    final length = file.existsSync() ? file.lengthSync() : null;
    final save = note.prepareSave(
      currentPageIndex: currentPageIndex,
      fileLength: length,
    );
    try {
      // The files a page names are there before the page says so.
      await _saveAssets(note, path, save.assets);
      if (!save.isNext) {
        await FileManager.writeFile(path, save.bytes, awaitWrite: true);
      } else if (save.bytes.isNotEmpty) {
        final isDone = await FileManager.appendToNote(
          path,
          save.bytes,
          onlyIf: () => file.existsSync() && file.lengthSync() == length,
        );
        if (!isDone) {
          // it was tidied meanwhile, or taken away
          note.tail = null;
          return await NoteStore.save(note, currentPageIndex: currentPageIndex);
        }
      }
      await FileManager.removeUnusedAssets(path, numAssets: save.assets.length);
    } catch (_) {
      // nobody knows how far it went: the next save writes everything
      note
        ..tail = null
        ..savedAssets = const SavedAssets();
      rethrow;
    }
  }

  /// Writes the images and PDFs of [note] that aren't in their files yet.
  static Future<void> _saveAssets(
    EditorCoreInfo note,
    String path,
    OrderedAssetCache assets,
  ) async {
    await Future.wait([
      for (var i = 0; i < assets.length; i++)
        if (!note.savedAssets.isSaved(i, assets))
          assets
              .getBytes(i)
              .then(
                (bytes) =>
                    FileManager.writeFile('$path.$i', bytes, awaitWrite: true),
              ),
    ]);
    note.savedAssets = SavedAssets.of(assets);
  }

  /// Writes the file of a [note] that is closed again, once a lot was added to
  /// it: what was erased and written over takes room. The app goes on meanwhile.
  static Future<void> tidy(EditorCoreInfo note) async {
    final tail = note.tail, path = note.filePath + Editor.extension;
    if (tail == null || tail.added < math.max(1 << 20, tail.firstLength)) {
      return;
    }
    final file = FileManager.getFile(path);
    bool isSame() => file.existsSync() && file.lengthSync() == tail.length;
    try {
      if (!isSame()) return;
      await FileManager.replaceFile(
        path,
        await _tidied(file.path),
        onlyIf: isSame,
      );
    } catch (e, st) {
      // it's only longer than it could be
      _log.warning('Not tidied', e, st);
    }
  }

  static Future<Uint8List> _tidied(String path) => Isolate.run(
    () => NoteFile.write(NoteFile.read(File(path).readAsBytesSync())).$1,
  );
}

/// The images and PDFs of a note as they were at its last save: they are only
/// written again when they change.
class SavedAssets {
  const new() : _assets = const [];
  new of(OrderedAssetCache assets) : _assets = assets.items;

  final List<Object> _assets;

  bool isSaved(int index, OrderedAssetCache assets) =>
      index < _assets.length && identical(_assets[index], assets.items[index]);
}
