import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:saber/atlas/engine/board_store.dart';
import 'package:saber/atlas/files/cover_note.dart';
import 'package:saber/atlas/files/note_files.dart';
import 'package:saber/atlas/files/note_kind.dart';
import 'package:saber/atlas/files/note_picture.dart';
import 'package:saber/atlas/harness/backstage.dart';
import 'package:saber/atlas/harness/course_files.dart';
import 'package:saber/components/canvas/image/editor_image.dart';
import 'package:saber/data/editor/editor_core_info.dart';
import 'package:saber/data/editor/editor_exporter.dart';
import 'package:saber/data/editor/page.dart';

/// Everything in the folder of [course]: its notes, its PDFs, and the other
/// boards ([except] is the one the teacher is on).
Future<List<CourseDocument>> courseDocuments(
  String course, {
  required BoardStore boards,
  required Backstage backstage,
  required String except,
}) async {
  final paths = [
    for (final path in await NoteFiles.notesIn('/$course'))
      if (!CoverNote.isCover(path)) path,
  ];
  final ids = idsOf(paths);
  return [
    for (final path in paths)
      _NoteDocument(
        id: ids[path]!,
        path: path,
        course: course,
        info: await NoteInfos.of(path),
      ),
    for (final id in boards.ids)
      if (id != except && boards.courseOf(id).course == course)
        _BoardDocument(boards, backstage, id),
  ];
}

/// A short id for each of [paths], from its name. Two notes with the same name
/// have something of their folders in it, whichever comes first.
@visibleForTesting
Map<String, String> idsOf(List<String> paths) {
  String nameOf(String path) {
    final id = BoardStore.idOf(p.posix.basename(path));
    return id.substring(0, id.length > 32 ? 32 : id.length);
  }

  final times = <String, int>{};
  for (final path in paths) {
    times.update(nameOf(path), (count) => count + 1, ifAbsent: () => 1);
  }
  return {
    for (final path in paths)
      path: switch (nameOf(path)) {
        final name when name.isNotEmpty && times[name] == 1 => name,
        final name => '${name.isEmpty ? 'note' : name}-${_mark(path)}',
      },
  };
}

/// Four letters that are always the same for this [path].
String _mark(String path) {
  var hash = 7;
  for (final unit in path.codeUnits) {
    hash = (hash * 31 + unit) & 0xFFFFF;
  }
  return hash.toRadixString(36).padLeft(4, '0');
}

class _NoteDocument implements CourseDocument {
  new({
    required this.id,
    required this.path,
    required String course,
    required NoteInfo? info,
  }) : title = p.posix.basename(path),
       place = _placeIn(course, path),
       kind = switch (info) {
         null => 'note',
         NoteInfo(kind: .pages) => 'note, ${info.pagesLabel}',
         NoteInfo(kind: .pdf) => 'PDF, ${info.pagesLabel}',
         _ => info.pagesLabel.toLowerCase(),
       };

  static String _placeIn(String course, String path) {
    final folder = p.posix.dirname(path);
    return folder.length > course.length + 2
        ? folder.substring(course.length + 2)
        : '';
  }

  @override
  final String id, title, place, kind;
  final String path;

  Future<T> _with<T>(Future<T> Function(EditorCoreInfo note) work) async {
    final note = await EditorCoreInfo.loadFromFilePath(path);
    try {
      return await work(note);
    } finally {
      note.dispose();
    }
  }

  @override
  Future<List<String>> read() => _with((note) async {
    if (note.isCanvas) {
      // its pieces aren't pages: one text for all of them
      final texts = [
        for (final tile in note.pages) ...await _textsOf(tile.images),
      ];
      return [texts.join('\n\n')];
    }
    return [
      for (final page in _written(note))
        [
          page.quill.controller.document.toPlainText().trim(),
          ...await _textsOf([?page.backgroundImage, ...page.images]),
        ].where((text) => text.isNotEmpty).join('\n\n'),
    ];
  });

  /// There's always an empty page at the end, ready to be written on.
  static Iterable<EditorPage> _written(EditorCoreInfo note) =>
      note.pages.length > 1 && note.pages.last.isEmpty
      ? note.pages.take(note.pages.length - 1)
      : note.pages;

  static Future<List<String>> _textsOf(List<EditorImage> images) async => [
    for (final image in images)
      if (image is PdfEditorImage) (await image.readText()).text.trim(),
  ];

  @override
  Future<Uint8List> picture(int page) => _with((note) async {
    final pages = note.isCanvas ? 1 : _written(note).length;
    if (page > pages) throw BoardRefusal('Pages de 1 à $pages.');
    final shown = printable(note), size = shown.pages[page - 1].size;
    // large enough to read what is written by hand, and no larger
    final zoom = 1400 / size.longestSide;
    final image = await EditorExporter.screenshotPage(
      coreInfo: shown,
      pageIndex: page - 1,
      rasterizeAllStrokes: true,
      targetSize: size * zoom,
      pixelRatio: 1,
    );
    final png = await image.toByteData(format: ImageByteFormat.png);
    image.dispose();
    return Uint8List.sublistView(png!);
  });
}

/// Another lesson of the same course.
class _BoardDocument implements CourseDocument {
  new(this._boards, this._backstage, this._board)
    : title = _boards.courseOf(_board).name;

  final BoardStore _boards;
  final Backstage _backstage;
  final String _board;

  @override
  final String title;

  @override
  String get id => 'ardoise-$_board';
  @override
  String get place => '';
  @override
  String get kind => 'une autre Ardoise';

  @override
  Future<List<String>> read() async => [
    [
      for (final entry in _boards.board(_board).journal)
        if (entry['t'] == 'code')
          entry['code']
        else if (entry['t'] == 'texte')
          'L’élève : ${entry['txt']}',
    ].join('\n\n'),
  ];

  @override
  Future<Uint8List> picture(int page) {
    final board = _boards.board(_board);
    return _backstage.use(
      BoardScene(
        board: _board,
        journal: board.journal,
        steps: board.steps,
        isLimited: true,
      ),
      (stage) async =>
          stage.photograph(.fromJson(await stage.call('etendue') as Map)),
    );
  }
}
