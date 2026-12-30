import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:archive/archive_io.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:pdfrx/pdfrx.dart';
import 'package:saber/atlas/files/note_identity.dart';
import 'package:saber/atlas/files/note_picture.dart';
import 'package:saber/atlas/storage/note_file.dart';
import 'package:saber/atlas/storage/note_store.dart';
import 'package:saber/atlas/sync/atlas_sync_service.dart';
import 'package:saber/components/canvas/image/editor_image.dart';
import 'package:saber/data/editor/editor_core_info.dart';
import 'package:saber/data/editor/editor_exporter.dart';
import 'package:saber/data/editor/page.dart';
import 'package:saber/data/file_manager/file_manager.dart';
import 'package:saber/pages/editor/editor.dart';

/// What a note can be given as, to someone or to another app.
enum ExportFormat {
  pdf('PDF', 'Pour imprimer ou envoyer'),
  image('Image', 'Une image par page'),
  ardoise('Fichier Ardoise', 'Pour l’ouvrir et l’écrire ailleurs');

  new(this.label, this.explanation);
  final String label, explanation;
}

/// What became of the files that were imported.
class const ImportOutcome(
  /// The paths of the notes that were made.
  final List<String> notes,

  /// The names of the files that aren't notes, or can't be read.
  final List<String> refused,
);

/// What one does with whole notes: copy, import, export.
abstract final class NoteFiles {
  static final _log = Logger('NoteFiles');

  static const noteExtensions = ['sba', 'sbn2', 'sbn'];
  static const imageExtensions = [
    'png', 'jpg', 'jpeg', 'webp', 'gif', 'bmp', 'svg', //
  ];
  static const importable = [
    ...noteExtensions,
    'pdf',
    ...imageExtensions,
    'zip',
  ];

  // --------------------------------------------------------------------- copy

  /// Copies the note at [path] beside it, and returns the path of the copy.
  static Future<String> duplicate(String path) async {
    final isOld = !FileManager.doesFileExist(path + Editor.extension);
    final extension = isOld ? Editor.extensionOldJson : Editor.extension;
    final copy = await _copyName(path);
    final from = path + extension, to = copy + extension;

    // what the note needs comes first, and the note that names it last
    for (var i = 0; FileManager.doesFileExist('$from.$i'); i++) {
      await _copyFile('$from.$i', '$to.$i');
    }
    if (FileManager.doesFileExist('$from.p')) {
      await _copyFile('$from.p', '$to.p');
    }
    final bytes = await FileManager.readFile(from);
    if (bytes == null) throw PathNotFoundException(from, const OSError());
    await FileManager.writeFile(
      to,
      isOld ? bytes : _renewed(bytes),
      awaitWrite: true,
    );
    AtlasSyncService.instance.scheduleSync(copy);
    return copy;
  }

  static Future<void> _copyFile(String from, String to) =>
      FileManager.getFile(from).copy(FileManager.getFile(to).path);

  /// « Filtres (copie) », « Filtres (copie 2) »…
  static Future<String> _copyName(String path) async {
    final name = path.replaceFirst(RegExp(r' \(copie( \d+)?\)$'), '');
    for (var i = 1; ; i++) {
      final copy = i == 1 ? '$name (copie)' : '$name (copie $i)';
      if (await FileManager.suffixFilePathToMakeItUnique(copy) == copy) {
        return copy;
      }
    }
  }

  static Uint8List _renewed(Uint8List note) {
    final doc = NoteFile.read(note);
    renewIdentity(doc);
    return NoteFile.write(doc).$1;
  }

  // ------------------------------------------------------------------- import

  /// Makes a note in [folder] of each of the [files] of this device.
  static Future<ImportOutcome> import(
    Iterable<String> files,
    String folder,
  ) async {
    final parent = folder.endsWith('/') ? folder : '$folder/';
    final outcome = (notes: <String>[], refused: <String>[]);
    for (final file in files) {
      try {
        await _import(file, parent, outcome);
      } catch (e, st) {
        _log.warning('Not imported: ${p.extension(file)}', e, st);
        outcome.refused.add(p.basename(file));
      }
    }
    outcome.notes.forEach(AtlasSyncService.instance.scheduleSync);
    return ImportOutcome(outcome.notes, outcome.refused);
  }

  /// Other apps don't always say what a [file] is: then a copy that does.
  static Future<String> withExtension(String file) async {
    if (p.extension(file).isNotEmpty) return file;
    try {
      final start = await File(file).openRead(0, 5).expand((e) => e).toList();
      final extension = String.fromCharCodes(start) == '%PDF-' ? 'pdf' : 'sbn2';
      final folder = await getTemporaryDirectory();
      final copy = p.join(folder.path, '${p.basename(file)}.$extension');
      return (await File(file).copy(copy)).path;
    } on FileSystemException catch (e) {
      _log.warning('Not readable', e);
      return file; // it will be refused by name
    }
  }

  static Future<void> _import(
    String file,
    String parent,
    ({List<String> notes, List<String> refused}) outcome,
  ) async {
    final extension = p.extension(file).toLowerCase().replaceFirst('.', '');
    if (extension == 'zip') return _importZip(file, parent, outcome);
    final note = switch (extension) {
      _ when noteExtensions.contains(extension) => await _importNote(
        file,
        parent,
      ),
      'pdf' when Editor.canRasterPdf => await _importPdf(file, parent),
      _ when imageExtensions.contains(extension) => await _importImage(
        file,
        parent,
      ),
      _ => null,
    };
    if (note == null) {
      outcome.refused.add(p.basename(file));
    } else {
      outcome.notes.add(note);
    }
  }

  static Future<String?> _importNote(String file, String parent) async {
    final note = await FileManager.importFile(file, parent);
    if (note == null) return null;
    // it may come from this very device, where the note still is
    final path = note + Editor.extension;
    if (await FileManager.readFile(path) case final bytes?) {
      await FileManager.writeFile(path, _renewed(bytes), awaitWrite: true);
      await drawPicture(note);
    }
    return note;
  }

  static Future<String> _importPdf(String file, String parent) async {
    final path = await _freeName(file, parent);
    final note = await EditorCoreInfo.loadFromFilePath(path);
    try {
      note.pages.addAll(await pdfPages(note, file, at: 0));
      await write(note);
    } finally {
      note.dispose();
    }
    return path;
  }

  /// A page to write on for each of the pages of the PDF at [file]. The first
  /// one will be the page [at] of [note].
  static Future<List<EditorPage>> pdfPages(
    EditorCoreInfo note,
    String file, {
    required int at,
    VoidCallback? onLoad,
  }) async {
    final pdf = await note.assetCache.pdfDocumentCache.load(file);
    final pages = <EditorPage>[];
    for (final unread in pdf.pages.toList()) {
      // until it's read, a page is said to be of the size of the first one
      final page = await unread.ensureLoaded();
      // one width for all, so that a pen has the same size on every page
      final size = Size(
        EditorPage.defaultWidth,
        EditorPage.defaultWidth * page.height / page.width,
      );
      pages.add(
        EditorPage(
          size: size,
          backgroundImage: PdfEditorImage(
            id: note.nextImageId++,
            pdfBytes: null,
            pdfFile: File(file),
            pdfPage: page.pageNumber - 1,
            pageIndex: at + pages.length,
            pageSize: size,
            naturalSize: page.size,
            dstRect: Offset.zero & size,
            newImage: false,
            onMoveImage: null,
            onDeleteImage: null,
            onMiscChange: null,
            onLoad: onLoad,
            assetCache: note.assetCache,
          ),
        ),
      );
    }
    return pages;
  }

  static Future<String> _importImage(String file, String parent) async {
    final path = await _freeName(file, parent);
    final note = await EditorCoreInfo.loadFromFilePath(path);
    try {
      final isSvg = p.extension(file).toLowerCase() == '.svg';
      final bytes = await File(file).readAsBytes();
      final natural = isSvg ? await _svgSize(bytes) : await _imageSize(bytes);
      final size = Size(
        EditorPage.defaultWidth,
        EditorPage.defaultWidth * natural.height / natural.width,
      );
      final place = Offset.zero & size;
      final EditorImage image = isSvg
          ? SvgEditorImage(
              id: note.nextImageId++,
              svgString: utf8.decode(bytes),
              svgFile: null,
              pageIndex: 0,
              pageSize: size,
              naturalSize: natural,
              dstRect: place,
              newImage: false,
              onMoveImage: null,
              onDeleteImage: null,
              onMiscChange: null,
              assetCache: note.assetCache,
            )
          : PngEditorImage(
              id: note.nextImageId++,
              extension: p.extension(file).toLowerCase(),
              imageProvider: MemoryImage(bytes),
              pageIndex: 0,
              pageSize: size,
              naturalSize: natural,
              srcRect: Offset.zero & natural,
              dstRect: place,
              // a photo in the dark is still a photo
              invertible: false,
              newImage: false,
              onMoveImage: null,
              onDeleteImage: null,
              onMiscChange: null,
              assetCache: note.assetCache,
            );
      note.pages.add(EditorPage(size: size, backgroundImage: image));
      await write(note);
    } finally {
      note.dispose();
    }
    return path;
  }

  static Future<Size> _imageSize(Uint8List bytes) async {
    final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
    final image = await ui.ImageDescriptor.encoded(buffer);
    final size = Size(image.width.toDouble(), image.height.toDouble());
    image.dispose();
    buffer.dispose();
    return size;
  }

  static Future<Size> _svgSize(Uint8List bytes) async {
    final picture = await vg.loadPicture(SvgBytesLoader(bytes), null);
    final size = picture.size;
    picture.picture.dispose();
    return size.isEmpty ? const Size(1, 1) : size;
  }

  static Future<String> _freeName(String file, String parent) =>
      FileManager.suffixFilePathToMakeItUnique(
        '$parent${_safe(p.basenameWithoutExtension(file))}',
      );

  static String _safe(String name) {
    final safe = name.replaceAll(RegExp(r'[<>:"/\\|?*\x00-\x1f]'), '-').trim();
    return safe.replaceAll('.', '').isEmpty ? 'Note' : safe;
  }

  /// The notes of an archive, in the folders they have there.
  static Future<void> _importZip(
    String file,
    String parent,
    ({List<String> notes, List<String> refused}) outcome,
  ) async {
    final temporary = await getTemporaryDirectory();
    await temporary.create(recursive: true);
    final work = await temporary.createTemp('ardoise');
    final input = InputFileStream(file);
    try {
      for (final (index, entry) in ZipDecoder().decodeStream(input).indexed) {
        final parts = p.posix.split(entry.name.replaceAll(r'\', '/'));
        if (!entry.isFile || parts.last.startsWith('.')) continue;
        // an archive in an archive is refused like any unknown file
        if (p.extension(parts.last).toLowerCase() == '.zip') {
          outcome.refused.add(parts.last);
          continue;
        }
        // the names come from outside: none of them leads out of [work]
        final folder = await Directory('${work.path}/$index').create();
        final extracted = File(
          '${folder.path}/${_safe(p.basenameWithoutExtension(parts.last))}'
          '${p.extension(parts.last)}',
        );
        await extracted.writeAsBytes(entry.content);
        final folders = [
          for (final part in parts.take(parts.length - 1))
            if (part.replaceAll('.', '').isNotEmpty) '${_safe(part)}/',
        ].join();
        await _import(extracted.path, '$parent$folders', outcome);
      }
    } finally {
      await input.close();
      await work.delete(recursive: true);
    }
  }

  /// Writes a new [note], with its files and its picture.
  static Future<void> write(EditorCoreInfo note) async {
    // the page after the last one is there to be written on
    if (!note.isCover) note.pages.add(EditorPage());
    await FileManager.createFolder(p.dirname(note.filePath));
    await NoteStore.save(note, currentPageIndex: 0);
    await drawPicture(note.filePath);
  }

  /// The picture on the card. A note without one can still be opened.
  static Future<void> drawPicture(String path) async {
    final note = await EditorCoreInfo.loadFromFilePath(path);
    try {
      await FileManager.writeFile(
        '$path${Editor.extension}.p',
        await notePicture(note),
        awaitWrite: true,
      );
    } catch (e, st) {
      _log.warning('No picture of $path', e, st);
    } finally {
      note.dispose();
    }
  }

  static final _refreshing = <String, Future<void>>{};
  static Future<void> _drawing = Future.value();

  /// Draws the picture of the note at [path] if it has no good one, or if the
  /// note came from another device since. One at a time: there may be a whole
  /// year.
  static Future<void> refreshPicture(String path) => _refreshing[path] ??=
      () async {
        final file = FileManager.getFile('$path${Editor.extension}');
        if (!file.existsSync()) return;
        final picture = File('${file.path}.p');
        if (picture.existsSync() &&
            // an empty one was left by an app stopped while it wrote
            picture.lengthSync() > 0 &&
            !picture.lastModifiedSync().isBefore(file.lastModifiedSync())) {
          return;
        }
        await (_drawing = _drawing.then((_) => drawPicture(path)));
      }().whenComplete(() {
        // not returned: it would wait for itself
        _refreshing.remove(path);
      });

  // ------------------------------------------------------------------- export

  /// The notes in the folder at [path] and in its folders.
  static Future<List<String>> notesIn(String path) async {
    final children = await FileManager.getChildrenOfDirectory(path);
    final prefix = path.endsWith('/') ? path : '$path/';
    return [
      for (final file in children?.files ?? const <String>[]) '$prefix$file',
      for (final folder in children?.directories ?? const <String>[])
        ...await notesIn('$prefix$folder'),
    ];
  }

  /// Makes one file of the [notes]: the note itself if there's only one, or an
  /// archive that keeps the folders they have in [root]. Null when there's
  /// nothing to give.
  static Future<(String name, Uint8List bytes)?> export(
    List<String> notes,
    ExportFormat format, {
    required BuildContext context,
    String? name,
    String root = '',
    void Function(int done)? onProgress,
  }) async {
    final files = <(String, Uint8List)>[];
    for (final (index, path) in notes.indexed) {
      onProgress?.call(index);
      final note = await EditorCoreInfo.loadFromFilePath(path);
      try {
        if (!context.mounted) return null;
        final place = path.startsWith('$root/')
            ? path.substring(root.length + 1)
            : p.basename(path);
        files.addAll(await _files(note, format, place, context));
      } finally {
        note.dispose();
      }
    }
    onProgress?.call(notes.length);
    if (files.isEmpty) return null;
    if (files.length == 1)
      return (p.basename(files.single.$1), files.single.$2);

    final archive = Archive();
    final taken = <String>{};
    for (final (name, bytes) in files) {
      var free = name;
      for (var i = 2; !taken.add(free); i++) {
        free = '${p.withoutExtension(name)} ($i)${p.extension(name)}';
      }
      archive.addFile(ArchiveFile(free, bytes.length, bytes));
    }
    return (
      '${_safe(name ?? p.basename(notes.first))}.zip',
      Uint8List.fromList(ZipEncoder().encode(archive)),
    );
  }

  static Future<List<(String, Uint8List)>> _files(
    EditorCoreInfo note,
    ExportFormat format,
    String place,
    BuildContext context,
  ) async {
    switch (format) {
      case .ardoise:
        final sba = await note.saveToSba(currentPageIndex: null);
        return [('$place.sba', Uint8List.fromList(sba))];
      case .pdf:
        final pdf = await EditorExporter.generatePdf(printable(note), context);
        return [('$place.pdf', await pdf.save())];
      case .image:
        final printed = printable(note);
        final pages = [
          for (final (index, page) in printed.pages.indexed)
            if (index == 0 || page.isNotEmpty) index,
        ];
        return [
          for (final index in pages)
            (
              pages.length == 1
                  ? '$place.png'
                  : '$place, page ${index + 1}.png',
              await _pagePicture(printed, index),
            ),
        ];
    }
  }

  static Future<Uint8List> _pagePicture(EditorCoreInfo note, int index) async {
    // sharp on a screen, yet never larger than a picture can be
    final size = note.pages[index].size;
    final image = await EditorExporter.screenshotPage(
      coreInfo: note,
      pageIndex: index,
      rasterizeAllStrokes: true,
      pixelRatio: math.min(2, 4000 / size.longestSide),
    );
    final png = await image.toByteData(format: .png);
    image.dispose();
    return png!.buffer.asUint8List();
  }
}
