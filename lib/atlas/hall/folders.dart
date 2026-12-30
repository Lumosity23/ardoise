import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:logging/logging.dart';
import 'package:saber/atlas/hall/ardoise_hall.dart';
import 'package:saber/data/file_manager/file_manager.dart';
import 'package:saber/pages/editor/editor.dart';

/// A folder and all there is under it.
class const FolderNode({
  required final String path,
  final List<FolderNode> folders = const [],

  /// The notes and boards in it and in its folders.
  final int count = 0,

  /// The note last written in, whose picture is on the cover.
  final String? newest,
  final DateTime? changed,
}) {
  String get name => path.substring(path.lastIndexOf('/') + 1);
  String get countLabel => switch (count) {
    0 => 'vide',
    1 => '1 note',
    _ => '$count notes',
  };
}

/// The tree of the folders, read once for every page that shows it.
class Folders extends ChangeNotifier {
  new _() {
    FileManager.fileWriteStream.stream.listen((_) => _readSoon());
    ArdoiseHall.instance.addListener(_readSoon);
  }

  static final instance = Folders._();
  static final _log = Logger('Folders');

  var root = const FolderNode(path: '');
  var isRead = false;
  Timer? _soon;

  FolderNode? at(String path) {
    FolderNode? find(FolderNode node) {
      if (node.path == path) return node;
      for (final folder in node.folders) {
        if (path == folder.path || path.startsWith('${folder.path}/')) {
          return find(folder);
        }
      }
      return null;
    }

    return find(root);
  }

  /// Many files change at once when notes are received.
  void _readSoon() {
    if (!isRead || (_soon?.isActive ?? false)) return;
    _soon = Timer(const Duration(milliseconds: 400), () => unawaited(read()));
  }

  Future<void> read() async {
    try {
      root = await _read('', 0);
      isRead = true;
      notifyListeners();
    } catch (e, st) {
      _log.warning('Folders not read', e, st);
    }
  }

  static Future<FolderNode> _read(String path, int depth) async {
    final children = await FileManager.getChildrenOfDirectory('$path/');
    if (children == null || depth > 20) return FolderNode(path: path);
    final folders = [
      for (final name in children.directories)
        await _read('$path/$name', depth + 1),
    ];
    String? newest;
    DateTime? changed;
    void consider(String? note, DateTime? time) {
      if (time == null || (changed?.isAfter(time) ?? false)) return;
      newest = note;
      changed = time;
    }

    for (final folder in folders) consider(folder.newest, folder.changed);
    for (final file in children.files) {
      final note = '$path/$file';
      consider(note, FileManager.lastModified('$note${Editor.extension}'));
    }
    final boards = ArdoiseHall.instance.boardsIn(path.isEmpty ? null : path);
    return FolderNode(
      path: path,
      folders: folders,
      count:
          children.files.length +
          boards.length +
          folders.fold(0, (sum, folder) => sum + folder.count),
      newest: newest,
      changed: changed,
    );
  }
}
