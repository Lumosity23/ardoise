import 'dart:async';
import 'dart:convert';
import 'dart:isolate';
import 'dart:math';

import 'package:archive/archive_io.dart';
import 'package:bson/bson.dart';
import 'package:fixnum/fixnum.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;
import 'package:saber/atlas/canvas/landmarks.dart';
import 'package:saber/atlas/canvas/tile.dart';
import 'package:saber/atlas/files/cover_note.dart';
import 'package:saber/atlas/storage/note_file.dart';
import 'package:saber/atlas/storage/note_store.dart';
import 'package:saber/atlas/storage/stored_note.dart';
import 'package:saber/atlas/stroke_journal.dart';
import 'package:saber/atlas/stroke_ledger.dart';
import 'package:saber/components/canvas/_asset_cache.dart';
import 'package:saber/components/canvas/_stroke.dart';
import 'package:saber/components/canvas/image/editor_image.dart';
import 'package:saber/data/editor/page.dart';
import 'package:saber/data/file_manager/file_manager.dart';
import 'package:saber/data/flavor_config.dart';
import 'package:saber/data/prefs.dart';
import 'package:saber/data/tools/stroke_properties.dart';
import 'package:saber/pages/editor/editor.dart';
import 'package:sbn/canvas_background_pattern.dart';
import 'package:sbn/has_size.dart';
import 'package:sbn/read_only_reason.dart';

class EditorCoreInfo {
  static final log = Logger('EditorCoreInfo');

  /// The version of the file format.
  /// Increment this if earlier versions of the app can't satisfiably read the file.
  ///
  /// Version history:
  /// - 21: Atlas: a note has a layout (`layout`); on a canvas its pages are
  ///   tiles placed by `x` and `y`, and it has landmarks (`rep`) and links
  ///   (`lien`); an image may keep the origin of an excerpt (`o`)
  /// - 20: Atlas: strokes have an id, author and role; erased strokes are kept
  ///   in `e` and the journal of operations in `j`
  /// - 19: Assets are now stored in separate files, and added the `sba` file format.
  /// - 18: [Pencil] tool introduced
  /// - 17: [PdfEditorImage] introduced
  /// - 16: [ShapePen] tool introduced
  /// - 15: Tablature background pattern
  /// - 14: Store images as BsonBinary
  /// - 13: Save points as BsonBinary
  /// - 12: Don't store empty pressure
  /// - 11: Centralise storage of image assets
  /// - 10: Remove old inversion code
  /// - 9: Add [Stroke.offset] property
  /// - 8: Store strokes and images in their respective pages
  /// - 7: Set image as background
  /// - 6: Save Quill data
  /// - 5: Store images' file extension
  /// - 4: Store page sizes in [EditorPage.size]
  /// - 3: Store page sizes for each page
  /// - 2: Store width and height in sbn
  /// - 1: Store version in sbn
  static const sbnVersion = 21;

  /// The reason why the note is read-only,
  /// or `null` if the note is editable.
  ReadOnlyReason? readOnlyReason;

  /// Whether the note is read-only.
  /// See [readOnlyReason] for the reason.
  bool get readOnly => readOnlyReason != null;

  String filePath;

  /// The file name without its parent directories.
  String get fileName => p.basename(filePath);

  AssetCache assetCache;
  int nextImageId;
  Color? backgroundColor;
  CanvasBackgroundPattern backgroundPattern;
  int lineHeight;
  int lineThickness;
  List<EditorPage> pages;

  /// Atlas: the stroke journal and the erased strokes, see [StrokeLedger].
  var atlas = StrokeLedger();

  /// Atlas: where the file of this note ends, if a save can add to it.
  NoteTail? tail;

  /// Atlas: how many operations of the journal are in the file.
  var _savedOps = 0;

  /// Atlas: the images and PDFs that are in their files.
  var savedAssets = const SavedAssets();

  /// Atlas: identifies this note on the server and on every device.
  var noteId = newAtlasId();

  /// Atlas: pages or canvas, see [NoteLayout].
  NoteLayout layout;
  bool get isCanvas => layout == .canvas;

  /// Atlas: whether this is what is drawn on a course, see [CoverNote].
  bool get isCover => CoverNote.isCover(filePath);

  /// Atlas: the landmarks and links of the canvas.
  var map = CanvasMap();

  /// Atlas: the index of the page that is the tile at [tile], which is created
  /// blank if the note does not have it. Blank tiles are not saved, and tiles
  /// are only added at the end, so an index stays good while the note is open.
  int tileIndexAt(TileCoord tile) {
    assert(isCanvas);
    final index = pages.indexWhere((page) => page.tile == tile);
    if (index != -1) return index;
    pages.add(EditorPage(tile: tile));
    return pages.length - 1;
  }

  /// Stores the current page index so that it can be restored when the file is reloaded.
  int? initialPageIndex;

  static final placeholder = EditorCoreInfo.newPlaceholder();

  /// Atlas: what a note shows until it's read. Two notes may be opening side by
  /// side: each one has its own page.
  factory newPlaceholder() =>
      EditorCoreInfo._(
        filePath: '',
        readOnlyReason: .placeholder,
        nextImageId: 0,
        backgroundColor: null,
        backgroundPattern: .none,
        lineHeight: stows.lastLineHeight.value,
        lineThickness: stows.lastLineThickness.value,
        pages: [],
        initialPageIndex: null,
        assetCache: null,
        layout: .pages,
      ).._migrateOldStrokesAndImages(
        fileVersion: sbnVersion,
        strokesJson: null,
        imagesJson: null,
        inlineAssets: null,
        onlyFirstPage: true,
      );

  bool get isEmpty =>
      pages.every((EditorPage page) => page.isEmpty) && map.isEmpty;
  bool get isNotEmpty => !isEmpty;

  @visibleForTesting
  new({required this.filePath, this.readOnlyReason, this.layout = .pages})
    : nextImageId = 0,
      backgroundPattern = layout == .canvas
          ? .dots
          : CoverNote.isCover(filePath)
          ? .none
          : stows.lastBackgroundPattern.value,
      lineHeight = stows.lastLineHeight.value,
      lineThickness = stows.lastLineThickness.value,
      pages = [],
      assetCache = AssetCache() {
    // Atlas: the rest of the app expects a note to have a page
    if (isCanvas) tileIndexAt(const TileCoord(0, 0));
  }

  new _({
    required this.filePath,
    required this.readOnlyReason,
    required this.nextImageId,
    this.backgroundColor,
    required this.backgroundPattern,
    required this.lineHeight,
    required this.lineThickness,
    required this.pages,
    required this.initialPageIndex,
    required AssetCache? assetCache,
    required this.layout,
  }) : assetCache = assetCache ?? AssetCache() {
    _handleEmptyImageIds();
  }

  factory fromJson(
    Map<String, dynamic> json, {
    required String filePath,
    required bool onlyFirstPage,
  }) {
    ReadOnlyReason? readOnlyReason;
    final fileVersion = json['v'] as int? ?? 0;
    if (fileVersion > sbnVersion) {
      readOnlyReason ??= .versionTooNew;
      log.warning(
        'File version $fileVersion is newer than supported $sbnVersion. '
        'Note may be read incorrectly or incompletely.',
      );
    }

    /// Note that inline assets aren't used anymore
    /// since sbnVersion 19.
    final List<Uint8List>? inlineAssets = (json['a'] as List?)
        ?.map(
          (asset) => switch (asset) {
            (final String base64) => base64Decode(base64),
            (final Uint8List bytes) => bytes,
            (final List<dynamic> bytes) => Uint8List.fromList(
              bytes.cast<int>(),
            ),
            (final BsonBinary bsonBinary) => bsonBinary.byteList,
            _ => () {
              log.severe('Invalid asset type: ${asset.runtimeType}');
              return Uint8List(0);
            }(),
          },
        )
        .toList();

    final Color? backgroundColor;
    switch (json['b']) {
      case (final int value):
        backgroundColor = Color(value);
      case (final Int64 value):
        backgroundColor = Color(value.toInt());
      case null:
        backgroundColor = null;
      default:
        throw Exception(
          'Invalid color value: (${json['b'].runtimeType}) ${json['b']}',
        );
    }

    final assetCache = AssetCache();

    return EditorCoreInfo._(
        filePath: filePath,
        readOnlyReason: readOnlyReason,
        nextImageId: json['ni'] as int? ?? 0,
        backgroundColor: backgroundColor,
        backgroundPattern: CanvasBackgroundPattern.fromName(
          json['p'] as String?,
        ),
        lineHeight: json['l'] as int? ?? stows.lastLineHeight.value,
        lineThickness: json['lt'] as int? ?? stows.lastLineThickness.value,
        pages: _parsePagesJson(
          json['z'] as List?,
          inlineAssets: inlineAssets,
          readOnlyReason: readOnlyReason,
          onlyFirstPage: onlyFirstPage,
          fileVersion: fileVersion,
          sbnPath: filePath,
          assetCache: assetCache,
        ),
        initialPageIndex: json['c'] as int?,
        assetCache: assetCache,
        layout: NoteLayout.fromName(json['layout']),
      )
      .._migrateOldStrokesAndImages(
        fileVersion: fileVersion,
        strokesJson: json['s'] as List?,
        imagesJson: json['i'] as List?,
        inlineAssets: inlineAssets,
        fallbackPageSize: json['w'] != null && json['h'] != null
            ? Size(json['w'] as double, json['h'] as double)
            : null,
        onlyFirstPage: onlyFirstPage,
      )
      .._sortStrokes()
      .._atlasLoad(json, fileVersion: fileVersion, onlyFirstPage: onlyFirstPage)
      ..noteId = json['nid'] as String? ?? newAtlasId()
      ..map = CanvasMap.fromJson(json['rep'] as List?, json['lien'] as List?);
  }

  /// Old json format is just a list of strokes
  new fromOldJson(
    List<dynamic> json, {
    required this.filePath,
    required bool onlyFirstPage,
  }) : nextImageId = 0,
       layout = .pages,
       backgroundPattern = .none,
       lineHeight = stows.lastLineHeight.value,
       lineThickness = stows.lastLineThickness.value,
       pages = [],
       assetCache = AssetCache() {
    _migrateOldStrokesAndImages(
      fileVersion: 0,
      strokesJson: json,
      imagesJson: null,
      inlineAssets: null,
      onlyFirstPage: onlyFirstPage,
    );
    _sortStrokes();
    _atlasLoad(null, fileVersion: 0, onlyFirstPage: onlyFirstPage);
  }

  /// Atlas: gives the ledger the strokes just read, see [StrokeLedger.load].
  void _atlasLoad(
    Map<String, dynamic>? json, {
    required int fileVersion,
    required bool onlyFirstPage,
  }) {
    final erased = <Stroke>[];
    for (final strokeJson in (json?['e'] as List?) ?? const []) {
      final map = strokeJson as Map<String, dynamic>;
      final pageIndex = map['i'] as int? ?? 0;
      if (onlyFirstPage && pageIndex > 0) continue;
      erased.add(
        Stroke.fromJson(
          map,
          fileVersion: fileVersion,
          pageIndex: pageIndex,
          page: pages.isEmpty
              ? const HasSize(EditorPage.defaultSize)
              : HasSize(pages[min(pageIndex, pages.length - 1)].size),
        ),
      );
    }
    atlas.load(
      pages: pages,
      savedJournal: json?['j'] == null
          ? null
          : StrokeJournal.fromJson(json!['j'] as List),
      erased: erased,
      // a copy that lost its identity starts a journal of its own
      baseline: fileVersion < 20 || json?['nid'] == null && json?['j'] == null,
    );
  }

  static List<EditorPage> _parsePagesJson(
    List<dynamic>? pages, {
    required List<Uint8List>? inlineAssets,
    required ReadOnlyReason? readOnlyReason,
    required bool onlyFirstPage,
    required int fileVersion,
    required String sbnPath,
    required AssetCache assetCache,
  }) {
    if (pages == null || pages.isEmpty) return [];
    if (pages[0] is List) {
      // old format (list of [width, height])
      return pages
          .take(onlyFirstPage ? 1 : pages.length)
          .map(
            (dynamic page) => EditorPage(
              width: page[0] as double?,
              height: page[1] as double?,
            ),
          )
          .toList();
    } else {
      return pages
          .take(onlyFirstPage ? 1 : pages.length)
          .map(
            (dynamic page) => EditorPage.fromJson(
              page as Map<String, dynamic>,
              inlineAssets: inlineAssets,
              readOnly: readOnlyReason != null,
              fileVersion: fileVersion,
              sbnPath: sbnPath,
              assetCache: assetCache,
            ),
          )
          .toList();
    }
  }

  void _handleEmptyImageIds() {
    for (final page in pages) {
      for (final image in page.images) {
        if (image.id == -1) image.id = nextImageId++;
      }
    }
  }

  /// Performs the following migrations:
  ///
  /// Migrates from fileVersion 7 to 8.
  /// In version 8, strokes and images are stored in their respective pages.
  ///
  /// Creates a page if there are no pages.
  ///
  /// Migrates from fileVersion 11 to 12.
  /// In version 12, points are deleted if they are too close to each other.
  void _migrateOldStrokesAndImages({
    required int fileVersion,
    required List<dynamic>? strokesJson,
    required List<dynamic>? imagesJson,
    required List<Uint8List>? inlineAssets,
    Size? fallbackPageSize,
    required bool onlyFirstPage,
  }) {
    if (strokesJson != null) {
      final hasSize = HasSize(fallbackPageSize ?? EditorPage.defaultSize);
      final strokes = EditorPage.parseStrokesJson(
        strokesJson,
        page: hasSize,
        onlyFirstPage: onlyFirstPage,
        fileVersion: fileVersion,
      );
      for (final stroke in strokes) {
        if (onlyFirstPage) assert(stroke.pageIndex == 0);
        while (stroke.pageIndex >= pages.length) {
          pages.add(EditorPage(size: fallbackPageSize));
        }
        pages[stroke.pageIndex].insertStroke(stroke);
      }
    }

    if (imagesJson != null) {
      final images = EditorPage.parseImagesJson(
        imagesJson,
        inlineAssets: inlineAssets,
        isThumbnail: readOnlyReason != null,
        onlyFirstPage: onlyFirstPage,
        sbnPath: filePath,
        assetCache: assetCache,
      );
      for (final image in images) {
        if (onlyFirstPage) assert(image.pageIndex == 0);
        while (image.pageIndex >= pages.length) {
          pages.add(EditorPage(size: fallbackPageSize));
        }
        pages[image.pageIndex].images.add(image);
      }
    }

    // add a page if there are no pages,
    // or if the last page is not empty
    if (isCanvas) {
      // Atlas: a canvas has no page to add at the end, see [tileIndexAt]
      tileIndexAt(const TileCoord(0, 0));
    } else if (isCover) {
      if (pages.isEmpty) pages.add(EditorPage(size: CoverNote.size));
    } else if (pages.isEmpty || pages.last.isNotEmpty && !onlyFirstPage) {
      pages.add(EditorPage(size: fallbackPageSize));
    }

    // delete points that are too close to each other
    if (fileVersion < 12) {
      for (final page in pages) {
        for (final stroke in page.strokes) {
          stroke.optimisePoints();
        }
      }
    }
  }

  void _sortStrokes() {
    for (final page in pages) {
      page.sortStrokes();
    }
  }

  static Future<EditorCoreInfo> loadFromFilePath(
    String path, {
    bool onlyFirstPage = false,
    NoteLayout newNoteLayout = .pages,
  }) async {
    // Atlas: the synchronisation may just be writing it
    if (FileManager.writingOf(path + Editor.extension) case final writing?) {
      await writing;
    }
    final file = FileManager.getFile(path + Editor.extension);
    if (file.existsSync() && file.lengthSync() > _largeFile) {
      return _orCorrupted(
        path,
        () => _inIsolate(
          () => EditorCoreInfo._loadFromFileIsolate(
            null,
            file.readAsBytesSync(),
            path,
            onlyFirstPage,
          ),
        ),
      );
    }

    final bsonBytes = await FileManager.readFile(path + Editor.extension);

    final String? jsonString;
    if (bsonBytes != null) {
      jsonString = null;
    } else {
      final jsonBytes = await FileManager.readFile(
        path + Editor.extensionOldJson,
      );
      jsonString = jsonBytes != null ? utf8.decode(jsonBytes) : null;
    }

    if (bsonBytes == null && jsonString == null) {
      return EditorCoreInfo(filePath: path, layout: newNoteLayout);
    }

    return loadFromFileContents(
      jsonString: jsonString,
      bsonBytes: bsonBytes,
      path: path,
      onlyFirstPage: onlyFirstPage,
    );
  }

  /// Beyond that, a note is read on another processor.
  static const _largeFile = 1024 * 1024;

  /// Atlas: runs [load] away from what is on the screen. What it returns is
  /// handed over, not copied.
  static Future<EditorCoreInfo> _inIsolate(
    FutureOr<EditorCoreInfo> Function() load,
  ) {
    final documentsDirectory = FileManager.documentsDirectory;
    return Isolate.run(() async {
      // We need to rerun some "init" methods in the isolate,
      // see https://github.com/saber-notes/saber/issues/1031.
      FlavorConfig.setupFromEnvironment();
      await FileManager.init(
        documentsDirectory: documentsDirectory,
        shouldWatchRootDirectory: false,
      );
      StrokeOptionsExtension.setDefaults();
      return load();
    });
  }

  @visibleForTesting
  static Future<EditorCoreInfo> loadFromFileContents({
    String? jsonString,
    Uint8List? bsonBytes,
    required String path,
    required bool onlyFirstPage,
    bool alwaysUseIsolate = false,
  }) async {
    EditorCoreInfo load() => EditorCoreInfo._loadFromFileIsolate(
      jsonString,
      bsonBytes,
      path,
      onlyFirstPage,
    );

    final length = jsonString?.length ?? bsonBytes!.length;
    return _orCorrupted(
      path,
      // if the file is small, just run it on the main thread
      () => alwaysUseIsolate || length > _largeFile ? _inIsolate(load) : load(),
    );
  }

  /// A note that can't be read is shown as such, and never written over.
  static Future<EditorCoreInfo> _orCorrupted(
    String path,
    FutureOr<EditorCoreInfo> Function() load,
  ) async {
    try {
      return await load();
    } catch (e, st) {
      log.severe('Failed to load file: $e', e, st);
      if (kDebugMode) rethrow;
      return EditorCoreInfo(filePath: path, readOnlyReason: .corrupted);
    }
  }

  factory _loadFromFileIsolate(
    String? jsonString,
    Uint8List? bsonBytes,
    String path,
    bool onlyFirstPage,
  ) {
    final dynamic json;
    NoteTail? tail;
    try {
      if (bsonBytes != null) {
        (json, tail) = NoteFile.open(bsonBytes);
      } else if (jsonString != null) {
        json = jsonDecode(jsonString);
      } else {
        throw ArgumentError('Both bsonBytes and jsonString are null');
      }
    } catch (e, st) {
      log.severe('Failed to parse file: $e', e, st);
      rethrow;
    }

    if (json == null) {
      throw Exception('Failed to parse json');
    } else if (json is List) {
      // old format
      return EditorCoreInfo.fromOldJson(
        json,
        filePath: path,
        onlyFirstPage: onlyFirstPage,
      );
    } else {
      final note = EditorCoreInfo.fromJson(
        json as Map<String, dynamic>,
        filePath: path,
        onlyFirstPage: onlyFirstPage,
      );
      // Atlas: a copy that starts its journal over has to be written again
      if (tail != null && json['j'] != null && !onlyFirstPage) {
        note
          ..tail = tail
          .._savedOps = note.atlas.journal.ops.length;
      }
      return note;
    }
  }

  /// Returns the json map and a list of assets.
  /// Assets are stored in separate files.
  (Map<String, dynamic> json, OrderedAssetCache) toJson() {
    // Atlas: write what changed since the last gesture before serialising
    atlas.reconcile(pages);

    /// This will be populated in various [toJson] methods.
    final assets = OrderedAssetCache();
    return (_toJson(assets, (stroke) => stroke.toJson()), assets);
  }

  /// Atlas: without [strokeToJson], everything but the strokes and the journal.
  Map<String, dynamic> _toJson(
    OrderedAssetCache assets,
    Map<String, dynamic> Function(Stroke stroke)? strokeToJson,
  ) => {
    'v': sbnVersion,
    'ni': nextImageId,
    'b': backgroundColor?.toARGB32(),
    'p': backgroundPattern.name,
    'l': lineHeight,
    'lt': lineThickness,
    'z': isCanvas
        ? _tilesToJson(assets, strokeToJson)
        : [
            for (final page in pages)
              page.toJson(assets, strokeToJson: strokeToJson),
          ],
    'c': isCanvas ? null : initialPageIndex,
    'nid': noteId,
    'layout': layout.name,
    if (map.landmarks.isNotEmpty) 'rep': map.landmarksToJson(),
    if (map.links.isNotEmpty) 'lien': map.linksToJson(),
    if (strokeToJson != null) ...{
      if (atlas.journal.ops.isNotEmpty) 'j': atlas.journal.toJson(),
      if (atlas.erasedStrokes.isNotEmpty) 'e': _erasedToJson(strokeToJson),
    },
  };

  /// Atlas: the erased strokes. On a canvas the journal says where each one
  /// was, and its page index means nothing.
  List<Map<String, dynamic>> _erasedToJson(
    Map<String, dynamic> Function(Stroke stroke) strokeToJson,
  ) {
    final strokes = [
      for (final stroke in atlas.erasedStrokes) strokeToJson(stroke),
    ];
    if (isCanvas) {
      for (final stroke in strokes) {
        stroke['i'] = 0;
      }
    }
    return strokes;
  }

  /// Atlas: the tiles that hold something. Strokes and images say which page
  /// they are on by its index in this list, not in [pages].
  List<Map<String, dynamic>> _tilesToJson(
    OrderedAssetCache assets,
    Map<String, dynamic> Function(Stroke stroke)? strokeToJson,
  ) => [
    for (final (index, page) in pages.where((page) => page.isNotEmpty).indexed)
      _withPageIndex(page.toJson(assets, strokeToJson: strokeToJson), index),
  ];

  static Map<String, dynamic> _withPageIndex(
    Map<String, dynamic> page,
    int index,
  ) {
    for (final key in const ['s', 'i']) {
      for (final item in (page[key] as List?) ?? const []) {
        (item as Map)['i'] = index;
      }
    }
    (page['b'] as Map?)?['i'] = index;
    return page;
  }

  /// Converts the current note as an SBA (Saber Archive) file,
  /// which contains the main bson file and all the assets
  /// compressed into a zip file.
  ///
  /// In the archive, the main bson file is named `main.sbn2`,
  /// and the assets are named `main.sbn2.0`, `main.sbn2.1`, etc.
  ///
  /// If [currentPageIndex] isn't null,
  /// [initialPageIndex] will be updated to it before saving.
  Future<List<int>> saveToSba({required int? currentPageIndex}) async {
    final (bson, assets) = saveToBinary(currentPageIndex: currentPageIndex);
    const filePath = 'main${Editor.extension}';

    final archive = Archive();
    archive.addFile(ArchiveFile(filePath, bson.length, bson));

    await Future.wait([
      for (int i = 0; i < assets.length; ++i)
        assets
            .getBytes(i)
            .then(
              (bytes) => archive.addFile(
                ArchiveFile('$filePath.$i', bytes.length, bytes),
              ),
            ),
    ]);

    return ZipEncoder().encode(archive);
  }

  /// Atlas: what to write in the file of this note, which is now [fileLength]
  /// long. The note believes it's done: if it can't be, forget the [tail].
  NoteSave prepareSave({
    required int? currentPageIndex,
    required int? fileLength,
  }) {
    assetCache.allowRemovingAssets = false;
    try {
      return _prepareSave(currentPageIndex, fileLength);
    } finally {
      assetCache.allowRemovingAssets = true;
    }
  }

  NoteSave _prepareSave(int? currentPageIndex, int? fileLength) {
    initialPageIndex = currentPageIndex ?? initialPageIndex;
    atlas.reconcile(pages);
    final assets = OrderedAssetCache();
    final styles = <Object, Map<String, dynamic>>{};
    Map<String, dynamic> toStored(Stroke stroke) => stroke.toStored(styles);
    final ops = atlas.journal.ops;

    final Uint8List bytes;
    final tail = this.tail;
    final isNext =
        tail != null && tail.length == fileLength && !atlas.hasSilentMoves;
    if (isNext) {
      final newOps = ops.sublist(_savedOps);
      final added = {
        for (final op in newOps)
          if (op.kind == .add) op.strokeId,
      };
      bytes = NoteFile.writeNext(
        tail,
        head: _toJson(assets, null),
        strokes: [
          for (final id in added)
            if (atlas[id] case final stroke?) toStored(stroke),
        ],
        ops: newOps.map(StoredOp.new),
      );
    } else {
      final (file, newTail) = NoteFile.write({
        ..._toJson(assets, toStored),
        if (ops.isNotEmpty) 'j': [for (final op in ops) StoredOp(op)],
      });
      bytes = file;
      this.tail = newTail;
      atlas.hasSilentMoves = false;
    }
    _savedOps = ops.length;
    return NoteSave(bytes, assets, isNext: isNext);
  }

  /// Returns the bson bytes and the assets.
  (Uint8List bson, OrderedAssetCache assets) saveToBinary({
    required int? currentPageIndex,
  }) {
    initialPageIndex = currentPageIndex ?? initialPageIndex;
    final (json, assets) = toJson();
    final bson = BsonCodec.serialize(json);
    return (bson.byteList, assets);
  }

  void dispose() {
    for (final page in pages) {
      page.dispose();
    }
    assetCache.dispose();
  }

  EditorCoreInfo copyWith({
    String? filePath,
    ReadOnlyReason? readOnlyReason,
    int? nextImageId,
    Color? backgroundColor,
    CanvasBackgroundPattern? backgroundPattern,
    int? lineHeight,
    int? lineThickness,
    List<EditorPage>? pages,
  }) {
    return EditorCoreInfo._(
        filePath: filePath ?? this.filePath,
        readOnlyReason: readOnlyReason ?? this.readOnlyReason,
        nextImageId: nextImageId ?? this.nextImageId,
        backgroundColor: backgroundColor ?? this.backgroundColor,
        backgroundPattern: backgroundPattern ?? this.backgroundPattern,
        lineHeight: lineHeight ?? this.lineHeight,
        lineThickness: lineThickness ?? this.lineThickness,
        pages: pages ?? this.pages,
        initialPageIndex: initialPageIndex,
        assetCache: assetCache,
        layout: layout,
      )
      ..atlas = atlas
      ..noteId = noteId
      ..map = map;
  }
}
