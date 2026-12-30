import 'dart:typed_data';
import 'dart:ui';

import 'package:saber/atlas/canvas/plane.dart';
import 'package:saber/data/editor/editor_core_info.dart';
import 'package:saber/data/editor/editor_exporter.dart';
import 'package:saber/data/editor/page.dart';

/// The picture of [note] that is on its card: its first page, or what is
/// around the fullest place of an infinite sheet.
Future<Uint8List> notePicture(EditorCoreInfo note) async {
  if (note.isCover) {
    if (note.isEmpty) return Uint8List(0);
    // the colour of the course is under it, and can change
    note = note.copyWith(backgroundColor: const Color(0x00000000));
  }
  final shown = note.isCanvas ? _onePage(note, _fullestPlace(note)) : note;
  final page = shown.pages.first;
  final height = note.isCanvas || note.isCover
      ? page.size.height
      : page.previewHeight(lineHeight: note.lineHeight);
  final image = await EditorExporter.screenshotPage(
    coreInfo: shown,
    pageIndex: 0,
    rasterizeAllStrokes: true,
    targetSize: Size(720, 720 * height / page.size.width),
    cropHeight: height,
    pixelRatio: 1,
  );
  final png = await image.toByteData(format: .png);
  image.dispose();
  return png!.buffer.asUint8List();
}

/// Where the most is written, large enough to be recognised and no larger than
/// what can be read on a card.
Rect _fullestPlace(EditorCoreInfo note) {
  final tile = note.pages[_fullestTile(note)];
  final area = (TileBounds.of(tile) ?? Offset.zero & const Size(700, 560))
      .shift(tile.tile!.origin)
      .inflate(30);
  final width = area.width.clamp(480.0, 1100.0);
  return Rect.fromLTWH(area.left, area.top, width, width / 1.18);
}

int _fullestTile(EditorCoreInfo note) {
  int weight(EditorPage page) => page.strokes.length + page.images.length * 10;
  var fullest = 0;
  for (final (index, page) in note.pages.indexed) {
    if (weight(page) > weight(note.pages[fullest])) fullest = index;
  }
  return fullest;
}

/// [note] with pages that can be printed: an infinite sheet becomes one page,
/// as large as what is drawn on it.
EditorCoreInfo printable(EditorCoreInfo note) {
  if (!note.isCanvas) return note;
  return _onePage(
    note,
    (TileBounds.ofPlane(note.pages) ?? Rect.zero).inflate(40),
  );
}

/// The [area] of an infinite sheet as a note of one page.
EditorCoreInfo _onePage(EditorCoreInfo note, Rect area) {
  final page = EditorPage(size: area.size);
  for (final tile in note.pages) {
    final origin = tile.tile!.origin;
    if (TileBounds.of(tile)?.shift(origin).overlaps(area) != true) continue;
    final offset = origin - area.topLeft;
    for (final stroke in tile.strokes) {
      page.insertStroke(
        stroke.copy()
          ..pageIndex = 0
          ..shift(offset),
      );
    }
    for (final image in tile.images) {
      page.images.add(
        image.copy()
          ..pageIndex = 0
          ..dstRect = image.dstRect.shift(offset),
      );
    }
  }
  return note.copyWith(pages: [page]);
}
