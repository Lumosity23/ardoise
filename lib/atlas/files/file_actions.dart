import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_sharing_intent/model/sharing_file.dart';
import 'package:go_router/go_router.dart';
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;
import 'package:saber/atlas/accueil/accueil.dart';
import 'package:saber/atlas/files/cover_note.dart';
import 'package:saber/atlas/files/note_bin.dart';
import 'package:saber/atlas/files/note_files.dart';
import 'package:saber/atlas/hall/ardoise_actions.dart';
import 'package:saber/atlas/hall/ardoise_hall.dart';
import 'package:saber/atlas/hall/folders.dart';
import 'package:saber/atlas/sync/atlas_sync_service.dart';
import 'package:saber/atlas/sync/sync_transport.dart';
import 'package:saber/atlas/tabs/open_notes.dart';
import 'package:saber/atlas/ui/course_color.dart';
import 'package:saber/atlas/ui/dialogs.dart';
import 'package:saber/data/file_manager/file_manager.dart';
import 'package:saber/data/routes.dart';
import 'package:saber/pages/editor/editor.dart';

/// What the user does with their files and folders, from any page that shows
/// them: every question it asks and what it answers.
abstract final class FileActions {
  static final _log = Logger('FileActions');

  static String _extensionOf(String note) =>
      FileManager.doesFileExist(note + Editor.extensionOldJson) &&
          !FileManager.doesFileExist(note + Editor.extension)
      ? Editor.extensionOldJson
      : Editor.extension;

  static bool _exists(String note) =>
      FileManager.doesFileExist(note + Editor.extension) ||
      FileManager.doesFileExist(note + Editor.extensionOldJson);

  static String _count(int count) => count == 1 ? '1 note' : '$count notes';

  static String _named(List<String> notes) => notes.length == 1
      ? '« ${p.basename(notes.single)} »'
      : _count(notes.length);

  static void _say(
    ScaffoldMessengerState? messenger,
    String text, {
    SnackBarAction? action,
  }) => messenger
    ?..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        content: Text(text),
        action: action,
        // With a button, it would stay until it is touched.
        persist: false,
        duration: Duration(seconds: action == null ? 4 : 8),
      ),
    );

  // -------------------------------------------------------------------- notes

  static Future<void> renameNote(BuildContext context, String note) async {
    final folder = note.substring(0, note.lastIndexOf('/') + 1);
    final name = await askName(
      context,
      'Renommer',
      'Renommer',
      initial: p.basename(note),
      refuse: (name) =>
          FileManager.validateFilename(name) ??
          (_exists('$folder$name') ? 'Une note a déjà ce nom' : null),
    );
    if (name == null || name == p.basename(note)) return;
    await _move(note, '$folder$name');
  }

  static Future<String> _move(String from, String to) async {
    final extension = _extensionOf(from);
    final moved = await FileManager.moveFile(
      '$from$extension',
      '$to$extension',
    );
    final path = moved.substring(0, moved.length - extension.length);
    OpenNotes.renamed(from, path);
    return path;
  }

  static Future<void> duplicate(
    BuildContext context,
    List<String> notes,
  ) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    try {
      await showingWork(context, 'Copie…', (_) async {
        for (final note in notes) await NoteFiles.duplicate(note);
      });
      _say(messenger, notes.length == 1 ? 'Copie créée' : 'Copies créées');
    } catch (e, st) {
      _log.severe('Not duplicated', e, st);
      _say(messenger, 'La copie n’a pas marché');
    }
  }

  static Future<void> moveNotes(
    BuildContext context,
    List<String> notes,
  ) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    final folders = {for (final note in notes) p.dirname(note)};
    final folder = await pickFolder(
      context,
      'Déplacer ${_named(notes)}',
      current: folders.length == 1 ? folders.single : '',
    );
    if (folder == null) return;
    final moved = <(String, String)>[];
    for (final note in notes) {
      if (p.dirname(note) == folder) continue;
      moved.add((note, await _move(note, p.join(folder, p.basename(note)))));
    }
    if (moved.isEmpty) return;
    _say(
      messenger,
      folder == '/'
          ? '${_named(notes)} : hors des cours'
          : '${_named(notes)} : dans ${p.basename(folder)}',
      action: SnackBarAction(
        label: 'Annuler',
        onPressed: () async {
          for (final (from, to) in moved) await _move(to, from);
        },
      ),
    );
  }

  /// They go to the bin: nothing to confirm, but a way back.
  static Future<void> deleteNotes(
    BuildContext context,
    List<String> notes,
  ) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    // the bin counts in milliseconds
    final start = DateTime.now().subtract(const Duration(milliseconds: 1));
    final gone = <String>[];
    for (final note in notes) {
      try {
        await FileManager.deleteFile(note + _extensionOf(note));
      } catch (e, st) {
        _log.severe('Not deleted', e, st);
        return _say(
          messenger,
          '« ${p.basename(note)} » n’a pas pu aller dans la corbeille. '
          'Elle est toujours là.',
        );
      }
      OpenNotes.remove(note);
      gone.add(note);
    }
    _say(
      messenger,
      gone.length == 1
          ? '${_named(gone)} est dans la corbeille'
          : '${_named(gone)} sont dans la corbeille',
      action: SnackBarAction(
        label: 'Annuler',
        onPressed: () async {
          await restoreNotes(messenger, [
            for (final note in await NoteBin.instance.read())
              if (gone.contains(note.path) && note.deletedAt.isAfter(start))
                note,
          ]);
        },
      ),
    );
  }

  /// Returns the paths of the notes that came back.
  static Future<List<String>> restoreNotes(
    ScaffoldMessengerState? messenger,
    List<DeletedNote> notes, {
    SnackBarAction Function(String path)? action,
  }) async {
    final back = <String>[];
    Object? problem;
    for (final note in notes) {
      try {
        back.add(await AtlasSyncService.instance.restore(note));
      } catch (e, st) {
        _log.warning('Not restored', e, st);
        problem = e;
      }
    }
    if (back.isNotEmpty) await Folders.instance.read();
    final failed = notes.length - back.length;
    _say(
      messenger,
      problem != null
          ? '${failed == 1 ? '1 note n’a' : '$failed notes n’ont'} '
                'pas pu revenir : '
                '${problem is SyncException ? 'le serveur ne répond pas' : 'réessaie'}'
          : back.length == 1
          ? '${_named(back)} est revenue'
          : '${_named(back)} sont revenues',
      action: back.length == 1 && problem == null
          ? action?.call(back.single)
          : null,
    );
    return back;
  }

  static Future<void> exportNotes(
    BuildContext context,
    List<String> notes, {
    String? name,
    String root = '',
  }) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (notes.isEmpty) return _say(messenger, 'Il n’y a rien à exporter');
    final format = await showDialog<ExportFormat>(
      context: context,
      builder: (context) => SimpleDialog(
        title: Text('Exporter ${name == null ? _named(notes) : '« $name »'}'),
        children: [
          for (final format in ExportFormat.values)
            ListTile(
              contentPadding: const .symmetric(horizontal: 24, vertical: 2),
              leading: Icon(switch (format) {
                .pdf => Icons.picture_as_pdf_outlined,
                .image => Icons.image_outlined,
                .ardoise => Icons.article_outlined,
              }),
              title: Text(format.label),
              subtitle: Text(format.explanation),
              onTap: () => Navigator.pop(context, format),
            ),
        ],
      ),
    );
    if (format == null || !context.mounted) return;
    try {
      final file = await showingWork(
        context,
        'Export…',
        (label) => NoteFiles.export(
          notes,
          format,
          context: context,
          name: name,
          root: root,
          onProgress: (done) {
            if (notes.length > 1) {
              label.value = 'Export : $done sur ${notes.length}';
            }
          },
        ),
      );
      if (file == null || !context.mounted) return;
      await FileManager.exportFile(
        file.$1,
        file.$2,
        isImage: file.$1.endsWith('.png'),
        context: context,
      );
    } catch (e, st) {
      _log.severe('Not exported', e, st);
      _say(messenger, 'L’export n’a pas marché');
    }
  }

  /// Brings files of any known kind into [folder]. A single note is opened.
  static Future<void> import(BuildContext context, String? folder) async {
    // Android only knows the types of files that have one
    final isPrecise = !Platform.isAndroid && !Platform.isIOS;
    final files = await FilePicker.pickFiles(
      type: isPrecise ? .custom : .any,
      allowedExtensions: isPrecise ? NoteFiles.importable : null,
    );
    if (!context.mounted) return;
    await importFiles(context, [for (final file in files) ?file.path], folder);
  }

  /// What another app gives to this one: files, or a text that is no use.
  static Future<void> importShared(
    BuildContext context,
    List<SharedFile> shared,
  ) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    final files = <String>[];
    for (final SharedFile(:value, :type) in shared) {
      // a link that opens the app is dealt with as the address of a page
      if (value == null || type == .URL || type == .WEB_SEARCH) continue;
      if (type == .TEXT && !File(value).existsSync()) {
        _say(
          messenger,
          'Ardoise ouvre les notes, les PDF et les images, pas un texte seul',
        );
        return;
      }
      files.add(await NoteFiles.withExtension(value));
    }
    if (context.mounted) await importFiles(context, files, null);
  }

  static Future<void> importFiles(
    BuildContext context,
    List<String> files,
    String? folder,
  ) async {
    if (files.isEmpty) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    final outcome = await showingWork(
      context,
      files.length == 1 ? 'Import…' : 'Import de ${files.length} fichiers…',
      (_) => NoteFiles.import(files, folder ?? ''),
    );
    if (outcome.refused.isNotEmpty) {
      final names = outcome.refused.map((name) => '« $name »');
      _say(
        messenger,
        '${names.take(3).join(', ')}'
        '${names.length > 3 ? ' et ${names.length - 3} autres' : ''} : '
        'Ardoise ne sait pas lire ça. '
        'Elle lit les notes, les PDF et les images.',
      );
    } else if (outcome.notes.length > 1) {
      _say(messenger, '${_count(outcome.notes.length)} importées');
    }
    if (outcome.notes case [final note] when context.mounted) {
      await context.push(RoutePaths.editFilePath(note));
    }
  }

  // ------------------------------------------------------------------ folders

  static String? _refuseFolder(String parent, String name) =>
      FileManager.validateFilename(name) ??
      (FileManager.isDirectory('$parent/$name')
          ? 'Un dossier a déjà ce nom'
          : null);

  /// Makes a folder in [parent], or a course at the top.
  static Future<void> newFolder(BuildContext context, [String? parent]) async {
    final inside = parent == '/' ? '' : parent ?? '';
    final name = await askName(
      context,
      inside.isEmpty ? 'Nouveau cours' : 'Nouveau dossier',
      'Créer',
      refuse: (name) => _refuseFolder(inside, name),
    );
    if (name == null) return;
    await FileManager.createFolder('$inside/$name');
    await Folders.instance.read();
  }

  static Future<void> renameFolder(BuildContext context, String path) async {
    final parent = path.substring(0, path.lastIndexOf('/'));
    final name = await askName(
      context,
      'Renommer',
      'Renommer',
      initial: p.basename(path),
      refuse: (name) => _refuseFolder(parent, name),
    );
    if (name == null || name == p.basename(path) || !context.mounted) return;
    await tryArdoise(context, () async {
      await ArdoiseHall.instance.renameFolder(path, name);
      Accueil.instance.renameCourse(path, '$parent/$name');
      for (final note in OpenNotes.paths.toList()) {
        if (!note.startsWith('$path/')) continue;
        OpenNotes.renamed(note, '$parent/$name${note.substring(path.length)}');
      }
    });
    await Folders.instance.read();
  }

  static Future<void> deleteFolder(BuildContext context, String path) async {
    final notes = (await NoteFiles.notesIn(path)).length;
    if (!context.mounted) return;
    final hasBoards = ArdoiseHall.instance.boards.any(
      (board) => '${board.folder}/'.startsWith('$path/'),
    );
    final isSure = await confirmDelete(
      context,
      'Supprimer « ${p.basename(path)} » ?',
      [
        if (notes == 0)
          'Il n’y a pas de note dedans.'
        else
          'Il contient ${_count(notes)}, qui '
              '${notes == 1 ? 'ira' : 'iront'} dans la corbeille.',
        if (hasBoards) 'Tes Ardoises sont gardées, dans le dossier au-dessus.',
      ].join('\n\n'),
    );
    if (!isSure || !context.mounted) return;
    await tryArdoise(context, () => ArdoiseHall.instance.deleteFolder(path));
    await Folders.instance.read();
  }

  static Future<void> exportFolder(BuildContext context, String path) async {
    final notes = await NoteFiles.notesIn(path);
    if (!context.mounted) return;
    await exportNotes(context, notes, name: p.basename(path), root: path);
  }

  // -------------------------------------------------------------------- menus

  static Future<void> showNoteMenu(
    BuildContext context,
    Offset position,
    String note, {
    required VoidCallback onOpen,
    VoidCallback? onSelect,
  }) => showActions(context, position, [
    menuAction('Ouvrir', Icons.open_in_full, onOpen),
    if (onSelect != null)
      menuAction('Sélectionner', Icons.check_circle_outline, onSelect),
    null,
    menuAction(
      'Renommer',
      Icons.edit_outlined,
      () => renameNote(context, note),
    ),
    menuAction('Dupliquer', Icons.copy, () => duplicate(context, [note])),
    menuAction(
      'Déplacer',
      Icons.drive_file_move_outlined,
      () => moveNotes(context, [note]),
    ),
    menuAction('Exporter', Icons.ios_share, () => exportNotes(context, [note])),
    null,
    menuAction(
      'Supprimer',
      Icons.delete_outline,
      () => deleteNotes(context, [note]),
      isDangerous: true,
    ),
  ]);

  static Future<void> showFolderMenu(
    BuildContext context,
    Offset position,
    String path,
  ) {
    final isCourse = '/${CourseColor.courseOf(path)}' == path;
    return showActions(context, position, [
      if (isCourse) ...[
        menuAction(
          'Dessiner la couverture',
          Icons.brush_outlined,
          () => CoverNote.open(context, path),
        ),
        menuAction(
          'Couleur',
          Icons.palette_outlined,
          () => showCourseColors(context, path),
        ),
        menuAction(
          'Fiche du cours',
          Icons.map_outlined,
          () => context.push(RoutePaths.course(path)),
        ),
        null,
      ],
      menuAction(
        'Nouveau dossier dedans',
        Icons.create_new_folder_outlined,
        () => newFolder(context, path),
      ),
      menuAction(
        'Renommer',
        Icons.edit_outlined,
        () => renameFolder(context, path),
      ),
      menuAction(
        'Exporter',
        Icons.ios_share,
        () => exportFolder(context, path),
      ),
      null,
      menuAction(
        'Supprimer',
        Icons.delete_outline,
        () => deleteFolder(context, path),
        isDangerous: true,
      ),
    ]);
  }

  static Future<void> showBoardMenu(
    BuildContext context,
    Offset position,
    Ardoise board,
  ) => showActions(context, position, [
    menuAction(
      'Ouvrir',
      Icons.open_in_full,
      () => context.push(RoutePaths.board(board.id)),
    ),
    null,
    menuAction(
      'Renommer',
      Icons.edit_outlined,
      () => renameArdoise(context, board),
    ),
    menuAction(
      'Déplacer',
      Icons.drive_file_move_outlined,
      () => moveArdoise(context, board),
    ),
  ]);
}
