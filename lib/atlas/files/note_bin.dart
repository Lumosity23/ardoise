import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:saber/atlas/files/note_identity.dart';
import 'package:saber/atlas/storage/note_file.dart';
import 'package:saber/atlas/stroke_journal.dart';
import 'package:saber/data/file_manager/file_manager.dart';
import 'package:saber/pages/editor/editor.dart';

/// A note that was deleted and can still come back.
class const DeletedNote({
  /// Where it was, without its extension.
  required final String path,
  required final DateTime deletedAt,

  /// What the server knows it by. A note of Saber has none.
  final String? noteId,

  /// Its files, or null when only the server still has them.
  final Directory? files,

  /// Whether the server has all of it.
  final bool isSent = false,

  /// What this device knew of its relation with the server.
  final Map<String, dynamic>? sync,
}) {
  /// The last instant it can come back.
  DateTime get until => deletedAt.add(NoteBin.keeps);

  /// Its file here, without knowing which version of the app wrote it.
  File? get file {
    if (files case final files?) {
      for (final extension in [Editor.extension, Editor.extensionOldJson]) {
        final file = File('${files.path}/${NoteBin._note}$extension');
        if (file.existsSync()) return file;
      }
    }
    return null;
  }

  File? get picture {
    final picture = File('${file?.path}.p');
    return picture.existsSync() ? picture : null;
  }
}

/// The notes deleted on this device, each with its files, for a month. They are
/// apart from the notes: nothing that goes through these sees them.
class NoteBin {
  new({this.directoryOverride});

  static var instance = NoteBin();

  static const keeps = Duration(days: 30);

  @visibleForTesting
  final Directory? directoryOverride;
  @visibleForTesting
  DateTime Function() clock = DateTime.now;

  static final _log = Logger('NoteBin');
  static const _note = 'note', _about = 'corbeille.json', _unfinished = '.part';

  Future<Directory> _directory() async =>
      directoryOverride ??
      Directory(
        p.join(
          (await getApplicationSupportDirectory()).path,
          'ardoise',
          'corbeille',
        ),
      );

  Future<void> _before = Future.value();

  /// The user may want a note back just when the server hears that it's gone:
  /// what changes the bin waits for its turn.
  Future<T> _alone<T>(Future<T> Function() change) {
    final done = _before.then((_) => change());
    _before = done.then((_) {}, onError: (_) {});
    return done;
  }

  /// Copies the note at [filePath] and its files here, before it's deleted. It
  /// is here whole or not at all.
  Future<void> keep(String filePath, {String? noteId, bool isSent = false}) =>
      _alone(() => _keep(filePath, noteId: noteId, isSent: isSent));

  Future<void> _keep(
    String filePath, {
    required String? noteId,
    required bool isSent,
  }) async {
    final home = await _directory();
    final now = clock().millisecondsSinceEpoch;
    final place = '${home.path}/$now-${newAtlasId()}';
    final making = Directory('$place$_unfinished');
    await making.create(recursive: true);
    try {
      final from = FileManager.getFile(filePath);
      final extension = p.extension(filePath);
      final to = '${making.path}/$_note$extension';
      for (var i = 0; ; i++) {
        final asset = File('${from.path}.$i');
        if (!asset.existsSync()) break;
        await asset.copy('$to.$i');
      }
      final picture = File('${from.path}.p');
      if (picture.existsSync()) await picture.copy('$to.p');
      await from.copy(to);
      await _writeAbout(
        making,
        DeletedNote(
          path: filePath.substring(0, filePath.length - extension.length),
          deletedAt: .fromMillisecondsSinceEpoch(now),
          noteId: noteId,
          isSent: isSent,
        ),
      );
      await making.rename(place);
    } catch (_) {
      if (making.existsSync()) making.deleteSync(recursive: true);
      rethrow;
    }
  }

  static Future<void> _writeAbout(Directory files, DeletedNote note) async {
    final file = File('${files.path}/$_about');
    final part = File('${file.path}$_unfinished');
    await part.writeAsString(
      jsonEncode({
        'path': note.path,
        'deletedAt': note.deletedAt.millisecondsSinceEpoch,
        'noteId': ?note.noteId,
        'isSent': note.isSent,
        'sync': ?note.sync,
      }),
      flush: true,
    );
    await part.rename(file.path);
  }

  static DeletedNote _readAbout(Directory files) {
    final json = jsonDecode(File('${files.path}/$_about').readAsStringSync());
    return DeletedNote(
      path: json['path'] as String,
      deletedAt: .fromMillisecondsSinceEpoch(json['deletedAt'] as int),
      noteId: json['noteId'] as String?,
      files: files,
      isSent: json['isSent'] as bool? ?? false,
      sync: (json['sync'] as Map?)?.cast<String, dynamic>(),
    );
  }

  /// The notes that are here, the last deleted first. Those that were here for
  /// too long go away for good.
  Future<List<DeletedNote>> read() => _alone(_read);

  Future<List<DeletedNote>> _read() async {
    final home = await _directory();
    if (!home.existsSync()) return [];
    final notes = <DeletedNote>[];
    for (final files in home.listSync().whereType<Directory>()) {
      try {
        if (files.path.endsWith(_unfinished)) {
          // the app stopped in the middle: the note was still at its place
          final age = clock().difference(files.statSync().modified);
          if (age.inHours >= 1) await files.delete(recursive: true);
          continue;
        }
        final note = _readAbout(files);
        if (clock().isBefore(note.until)) {
          notes.add(note);
        } else {
          await files.delete(recursive: true);
        }
      } catch (e, st) {
        _log.warning('A deleted note cannot be read', e, st);
      }
    }
    return notes..sort((a, b) => b.deletedAt.compareTo(a.deletedAt));
  }

  /// The last that was deleted of the note [noteId], if it's here.
  Future<DeletedNote?> last(String noteId) async {
    for (final note in await read()) {
      if (note.noteId == noteId) return note;
    }
    return null;
  }

  /// The server knows that [note] is deleted, and has all of it if [isSent].
  Future<void> markSent(
    DeletedNote note, {
    required bool isSent,
    required Map<String, dynamic> sync,
  }) => _alone(() async {
    final files = note.files;
    if (files == null || !files.existsSync()) return;
    await _writeAbout(
      files,
      DeletedNote(
        path: note.path,
        deletedAt: note.deletedAt,
        noteId: note.noteId,
        isSent: isSent,
        sync: sync,
      ),
    );
  });

  /// The note [noteId] came back from elsewhere. What the server doesn't have
  /// stays here.
  Future<void> forgetSent(String noteId) => _alone(() async {
    for (final note in await _read()) {
      if (note.noteId == noteId && note.isSent) {
        await note.files!.delete(recursive: true);
      }
    }
  });

  /// Puts [note] back where it was, beside the one that has its name now if
  /// there is one, and returns where it is. It's another note if [asNew].
  Future<String> bringBack(DeletedNote note, {bool asNew = false}) =>
      _alone(() => _bringBack(note, asNew: asNew));

  Future<String> _bringBack(DeletedNote note, {required bool asNew}) async {
    final from = note.file!;
    final to = await FileManager.suffixFilePathToMakeItUnique(
      note.path + p.extension(from.path),
    );
    // what the note needs comes first, and the note that names it last
    await FileManager.getFile(to).parent.create(recursive: true);
    for (var i = 0; ; i++) {
      final asset = File('${from.path}.$i');
      if (!asset.existsSync()) break;
      await asset.copy(FileManager.getFile('$to.$i').path);
    }
    await note.picture?.copy(FileManager.getFile('$to.p').path);
    var bytes = await from.readAsBytes();
    if (asNew) bytes = _renewed(bytes);
    await FileManager.writeFile(to, bytes, awaitWrite: true);
    await note.files!.delete(recursive: true);
    return to.substring(0, to.length - p.extension(to).length);
  }

  static Uint8List _renewed(Uint8List note) {
    final doc = NoteFile.read(note);
    renewIdentity(doc);
    return NoteFile.write(doc).$1;
  }
}
