import 'package:flutter/foundation.dart';
import 'package:saber/atlas/files/cover_note.dart';
import 'package:saber/atlas/tabs/note_pane.dart';
import 'package:saber/data/file_manager/file_manager.dart';
import 'package:saber/data/prefs.dart';
import 'package:saber/pages/editor/editor.dart';

/// Two notes side by side: the one in use, and the part of the window each one
/// takes.
typedef NotePair = ({
  String left,
  String right,
  NoteSide used,
  double leftShare,
  double rightShare,
});

/// The notes that have a tab, in the order they were opened. They are kept when
/// the app is closed.
abstract final class OpenNotes {
  /// More tabs than that and none can be read.
  static const most = 8;

  static List<String> get paths => stows.atlasOpenNotes.value;

  /// The first ones leave when there are too many, but not the one at [beside].
  static void add(String path, {String? beside}) {
    if (paths.contains(path) ||
        Editor.isReservedPath(path) ||
        CoverNote.isCover(path)) {
      return;
    }
    var tooMany = paths.length - most + 1;
    stows.atlasOpenNotes.value = [
      for (final other in paths)
        if (other == beside || tooMany-- <= 0) other,
      path,
    ];
  }

  /// Puts the tab of [path] at the place of the one of [other].
  static void moveTo(String path, String other) {
    final to = paths.indexOf(other);
    if (to < 0 || path == other || !paths.contains(path)) return;
    stows.atlasOpenNotes.value = [...paths]
      ..remove(path)
      ..insert(to, path);
  }

  static void remove(String path) => stows.atlasOpenNotes.value = [
    for (final other in paths)
      if (other != path) other,
  ];

  /// The two notes that were side by side the last time, until one of them is
  /// put away: they come back together.
  static NotePair? get pair => switch (stows.atlasNotePair.value) {
    [final left, final right, final used, final leftShare, final rightShare] =>
      (
        left: left,
        right: right,
        used: used == NoteSide.right.name ? .right : .left,
        leftShare: double.tryParse(leftShare) ?? .56,
        rightShare: double.tryParse(rightShare) ?? .56,
      ),
    _ => null,
  };
  static set pair(NotePair? pair) {
    final next = pair == null
        ? const <String>[]
        : [
            pair.left,
            pair.right,
            pair.used.name,
            pair.leftShare.toStringAsFixed(4),
            pair.rightShare.toStringAsFixed(4),
          ];
    if (!listEquals(next, stows.atlasNotePair.value)) {
      stows.atlasNotePair.value = next;
    }
  }

  static void renamed(String from, String to) {
    if (from == to) return;
    if (pair case final both? when both.left == from || both.right == from) {
      pair = (
        left: both.left == from ? to : both.left,
        right: both.right == from ? to : both.right,
        used: both.used,
        leftShare: both.leftShare,
        rightShare: both.rightShare,
      );
    }
    if (!paths.contains(from)) return;
    stows.atlasOpenNotes.value = [
      for (final path in paths)
        if (path == from) to else if (path != to) path,
    ];
  }

  /// The tab to show when the one of [path] is closed.
  static String? nextTo(String path) {
    final index = paths.indexOf(path);
    if (index < 0) return paths.lastOrNull;
    if (index + 1 < paths.length) return paths[index + 1];
    return index > 0 ? paths[index - 1] : null;
  }

  static bool exists(String path) =>
      FileManager.doesFileExist(path + Editor.extension) ||
      FileManager.doesFileExist(path + Editor.extensionOldJson);

  /// Forgets the notes that were deleted or moved from elsewhere. The [current]
  /// one may not be on the disk yet.
  static void forgetMissing({required String current}) {
    final kept = [
      for (final path in paths)
        if (path == current || exists(path)) path,
    ];
    if (kept.length < paths.length) stows.atlasOpenNotes.value = kept;
  }
}
