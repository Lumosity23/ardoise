import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:perfect_freehand/perfect_freehand.dart';
import 'package:saber/atlas/accueil/accueil.dart';
import 'package:saber/atlas/files/note_files.dart';
import 'package:saber/atlas/sync/atlas_sync_service.dart';
import 'package:saber/components/canvas/_stroke.dart';
import 'package:saber/data/editor/editor_core_info.dart';
import 'package:saber/data/editor/page.dart';
import 'package:saber/data/file_manager/file_manager.dart';
import 'package:saber/data/routes.dart';
import 'package:saber/pages/editor/editor.dart';
import 'package:sbn/tool_id.dart';

/// What is drawn on a course: a note of one small page, hidden in the folder of
/// the course. So it has all the tools of a note, and goes to the other devices
/// with the notes. It's always chalk on the colour of the course.
abstract final class CoverNote {
  static final _log = Logger('CoverNote');

  /// The server leaves this name out of the documents of a course too
  /// (`cours.js`).
  static const name = '_couverture';
  static const size = Size(1000, 506);

  static String noteOf(String course) => '$course/$name';

  /// Whether the note, or one of its files, is a cover.
  static bool isCover(String path) {
    final file = p.basename(path);
    return file == name || file.startsWith('$name${Editor.extension}');
  }

  static Future<void> open(BuildContext context, String course) =>
      context.push(RoutePaths.editFilePath(noteOf(course)));

  /// The picture of the cover, or null when nothing is drawn on it.
  static File? pictureOf(String course) {
    final file = FileManager.getFile('${noteOf(course)}${Editor.extension}.p');
    return file.existsSync() && file.lengthSync() > 0 ? file : null;
  }

  /// Draws the picture again if the cover came from another device since.
  static Future<void> refresh(String course) =>
      NoteFiles.refreshPicture(noteOf(course));

  // --------------------------------------------------------- the old drawings

  static Future<void>? _converting;

  /// The covers were strokes in a file of this device: they become notes, once.
  static Future<void> convertOld({@visibleForTesting Directory? directory}) =>
      directory == null ? _converting ??= _convert(null) : _convert(directory);

  static Future<void> _convert(Directory? directory) async {
    try {
      // it needs to know when that file was written, for the colours
      await Accueil.instance.load();
      directory ??= Directory(
        '${(await getApplicationSupportDirectory()).path}/ardoise',
      );
      final file = File('${directory.path}/couvertures.json');
      if (!file.existsSync()) return;
      final drawings = jsonDecode(await file.readAsString()) as Map;
      for (final MapEntry(key: course, value: strokes) in drawings.entries) {
        final note = noteOf(course as String);
        if (!FileManager.isDirectory(course) ||
            FileManager.doesFileExist('$note${Editor.extension}')) {
          continue;
        }
        await _write(note, strokes as List);
        AtlasSyncService.instance.scheduleSync(note);
      }
      // kept, but not read again
      await file.rename('${directory.path}/couvertures-avant.json');
    } catch (e, st) {
      _log.warning('Old covers not converted', e, st);
    }
  }

  static Future<void> _write(String path, List<dynamic> strokes) async {
    final note = await EditorCoreInfo.loadFromFilePath(path);
    try {
      final page = EditorPage(size: size);
      note.pages.add(page);
      for (final points in strokes.cast<List<dynamic>>()) {
        final stroke = Stroke(
          color: Stroke.defaultColor,
          pressureEnabled: false,
          options: StrokeOptions(
            size: 9,
            smoothing: 0,
            streamline: 0,
            simulatePressure: false,
            isComplete: true,
          ),
          pageIndex: 0,
          page: page,
          toolId: ToolId.ballpointPen,
        );
        for (var i = 0; i + 1 < points.length; i += 2) {
          stroke.addPoint(
            Offset(
              (points[i] as num).toDouble(),
              (points[i + 1] as num).toDouble(),
            ),
          );
        }
        page.strokes.add(stroke);
      }
      await NoteFiles.write(note);
    } finally {
      note.dispose();
    }
  }
}
