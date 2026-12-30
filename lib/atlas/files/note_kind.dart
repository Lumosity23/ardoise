import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:logging/logging.dart';
import 'package:saber/atlas/storage/note_file.dart';
import 'package:saber/data/file_manager/file_manager.dart';
import 'package:saber/pages/editor/editor.dart';

/// What a file is, as one recognises it among the others.
enum NoteKind {
  pages('Note', Icons.article_outlined),
  sheet('Feuille infinie', Icons.all_out),
  pdf('PDF', Icons.picture_as_pdf_outlined),
  image('Image', Icons.image_outlined);

  new(this.label, this.icon);
  final String label;
  final IconData icon;
}

/// The kind of a note and how many pages it has, 0 for an infinite sheet.
class const NoteInfo(final NoteKind kind, [final int pages = 0]) {
  /// Reads just that from the [bytes] of a note, or of the rest of a note
  /// without its strokes. If they are there they are skipped, not read: a long
  /// course takes no longer than a short one.
  factory read(Uint8List bytes) {
    final note = _Bson(bytes, 0);
    if (note.string('layout') == 'canvas') return const NoteInfo(.sheet);
    final pages = note.document('z');
    if (pages == null) return const NoteInfo(.pages, 1);
    String? background;
    var count = 0, last = 0;
    for (final (index, page) in pages.documents.indexed) {
      if (index == 0) background = page.document('b')?.string('e');
      // there's always an empty page at the end, ready to be written on
      if (page.keys.any(
        const {'s', 'i', 'q', 'b', NoteFile.hasStrokes}.contains,
      )) {
        last = index + 1;
      }
      count++;
    }
    return NoteInfo(switch (background) {
      null => .pages,
      '.pdf' => .pdf,
      _ => .image,
    }, count == 0 ? 1 : last.clamp(1, count));
  }

  String get pagesLabel => switch (pages) {
    0 => kind.label,
    1 => kind == .image ? kind.label : '1 page',
    _ => '$pages pages',
  };
}

/// The [NoteInfo] of the notes, read once for each version of them.
abstract final class NoteInfos {
  static final _log = Logger('NoteInfos');
  static final _known = <String, (DateTime, Future<NoteInfo?>)>{};

  static Future<NoteInfo?> of(String path) {
    final file = path + Editor.extension;
    if (!FileManager.doesFileExist(file)) return Future.value();
    final changed = FileManager.lastModified(file);
    if (_known[path] case (final time, final info) when time == changed) {
      return info;
    }
    final info = _read(file);
    _known[path] = (changed, info);
    return info;
  }

  static Future<NoteInfo?> _read(String file) async {
    try {
      final bytes =
          NoteFile.headIn(FileManager.getFile(file)) ??
          await FileManager.readFile(file);
      return bytes == null ? null : NoteInfo.read(bytes);
    } catch (e) {
      _log.info('Kind of $file unknown: $e');
      return null;
    }
  }
}

/// A BSON document that is walked through without being decoded.
class _Bson {
  new(this._bytes, this._start)
    : _data = ByteData.sublistView(_bytes),
      _end = _start + ByteData.sublistView(_bytes).getInt32(_start, .little);

  final Uint8List _bytes;
  final ByteData _data;
  final int _start, _end;

  Iterable<(String key, int type, int at)> get _elements sync* {
    var at = _start + 4;
    while (at < _end - 1) {
      final type = _bytes[at];
      final nameEnd = _bytes.indexOf(0, at + 1);
      yield (utf8.decode(_bytes.sublist(at + 1, nameEnd)), type, nameEnd + 1);
      at = _after(type, nameEnd + 1);
    }
  }

  int _after(int type, int at) => switch (type) {
    0x06 || 0x0A || 0x7F || 0xFF => at,
    0x08 => at + 1,
    0x10 => at + 4,
    0x01 || 0x09 || 0x11 || 0x12 => at + 8,
    0x07 => at + 12,
    0x13 => at + 16,
    0x02 || 0x0D || 0x0E => at + 4 + _data.getInt32(at, .little),
    0x03 || 0x04 || 0x0F => at + _data.getInt32(at, .little),
    0x05 => at + 5 + _data.getInt32(at, .little),
    0x0B => _bytes.indexOf(0, _bytes.indexOf(0, at) + 1) + 1,
    _ => throw FormatException('Unknown BSON type', type, at),
  };

  Iterable<String> get keys => _elements.map((element) => element.$1);

  Iterable<_Bson> get documents => _elements
      .where((element) => element.$2 == 0x03)
      .map((element) => _Bson(_bytes, element.$3));

  String? string(String name) {
    for (final (key, type, at) in _elements) {
      if (key != name || type != 0x02) continue;
      final length = _data.getInt32(at, .little);
      return utf8.decode(_bytes.sublist(at + 4, at + 3 + length));
    }
    return null;
  }

  _Bson? document(String name) {
    for (final (key, type, at) in _elements) {
      if (key == name && (type == 0x03 || type == 0x04)) {
        return _Bson(_bytes, at);
      }
    }
    return null;
  }
}
