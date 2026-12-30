import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:bson/bson.dart';
import 'package:flutter/material.dart';
import 'package:perfect_freehand/perfect_freehand.dart';
import 'package:saber/atlas/canvas/tile.dart';
import 'package:saber/components/canvas/_stroke.dart';
import 'package:saber/components/canvas/image/editor_image.dart';
import 'package:saber/data/editor/editor_core_info.dart';
import 'package:saber/data/editor/page.dart';

var _paths = 0;

/// A file path no other test uses.
String _newPath() =>
    '${Directory.systemTemp.path}/atlas-canvas-$pid-${_paths++}-'
    '${Random().nextInt(1 << 30)}';

EditorCoreInfo newCanvas() =>
    EditorCoreInfo(filePath: _newPath(), layout: .canvas);

Stroke testStroke(EditorPage page, int pageIndex, [Offset at = Offset.zero]) =>
    Stroke(
      color: Colors.black,
      pressureEnabled: false,
      options: StrokeOptions(size: 2),
      pageIndex: pageIndex,
      page: page,
      toolId: .fountainPen,
    )..addPoints([at, at + const Offset(20, 20), at + const Offset(40, 0)]);

/// A stroke whose first point is at [point] of the plane.
Stroke drawAt(EditorCoreInfo core, Offset point) {
  final tile = TileCoord.containing(point);
  final index = core.tileIndexAt(tile);
  final page = core.pages[index];
  final stroke = testStroke(page, index, point - tile.origin);
  page.insertStroke(stroke);
  return stroke;
}

/// A one pixel PNG.
final onePixelPng = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8DwHwAF'
  'BQIAX8jx0gAAAABJRU5ErkJggg==',
);

/// An image whose top left corner is at [point] of the plane.
PngEditorImage addImage(EditorCoreInfo core, Offset point) {
  final tile = TileCoord.containing(point);
  final index = core.tileIndexAt(tile);
  final image = PngEditorImage(
    id: core.nextImageId++,
    assetCache: core.assetCache,
    extension: '.png',
    imageProvider: MemoryImage(onePixelPng),
    pageIndex: index,
    pageSize: TileCoord.size,
    onMoveImage: null,
    onDeleteImage: null,
    onMiscChange: null,
    newImage: false,
    dstRect: (point - tile.origin) & const Size(100, 80),
    naturalSize: const Size(100, 80),
  );
  core.pages[index].images.add(image);
  return image;
}

Map<String, dynamic> documentOf(EditorCoreInfo core) {
  final (bson, _) = core.saveToBinary(currentPageIndex: 0);
  return Map<String, dynamic>.from(
    BsonCodec.deserialize(BsonBinary.from(bson)) as Map,
  );
}

Future<EditorCoreInfo> openDocument(
  Map<String, dynamic> document, {
  String? path,
}) => EditorCoreInfo.loadFromFileContents(
  bsonBytes: BsonCodec.serialize(document).byteList,
  path: path ?? _newPath(),
  onlyFirstPage: false,
);

/// Saves [core] with its files, as the editor does, and reads it back.
Future<EditorCoreInfo> reopen(EditorCoreInfo core) async {
  final path = _newPath();
  final (bson, assets) = core.saveToBinary(currentPageIndex: 0);
  for (var i = 0; i < assets.length; i++) {
    File('$path.sbn2.$i').writeAsBytesSync(await assets.getBytes(i));
  }
  return EditorCoreInfo.loadFromFileContents(
    bsonBytes: bson,
    path: path,
    onlyFirstPage: false,
  );
}

Set<String> tileIds(EditorCoreInfo core) => {
  for (final page in core.pages) page.id,
};

/// The tiles that hold at least one stroke.
Set<String> drawnTiles(EditorCoreInfo core) => {
  for (final page in core.pages)
    if (page.strokes.isNotEmpty) page.id,
};

/// Where each stroke is on the plane.
Map<String, String> planePoints(EditorCoreInfo core) => {
  for (final page in core.pages)
    for (final stroke in page.strokes)
      stroke.id: stroke.lowQualityPath
          .getBounds()
          .shift(page.tile!.origin)
          .toString(),
};
