import 'dart:math' as math;

import 'package:saber/atlas/hall/folders.dart';
import 'package:saber/atlas/ui/plain_text.dart';
import 'package:saber/data/prefs.dart';

/// Whether [title], of a calendar or a roadbook, is about the course [name].
bool isAboutCourse(String title, String name) {
  List<String> words(String text) => [
    for (final word in plainText(text).split(RegExp('[^a-z0-9]+')))
      if (word.length > 3) word,
  ];
  // the school writes « Electromagn. 2 »
  bool isSame(String a, String b) =>
      a == b ||
      math.min(a.length, b.length) >= 6 && (a.startsWith(b) || b.startsWith(a));
  bool contains(List<String> all, List<String> some) =>
      some.every((word) => all.any((other) => isSame(word, other)));
  final course = words(name), about = words(title);
  if (course.isEmpty || about.isEmpty) {
    return plainText(title) == plainText(name);
  }
  return contains(about, course) || contains(course, about);
}

/// Finds the folder of what a calendar talks about.
abstract final class CourseMatch {
  /// The folder of the course called [title], like `/Électronique`.
  static String? folderOf(String title) {
    for (final line in stows.atlasEventCourses.value) {
      if (line.split('\t') case [final name, final path]
          when name == title && Folders.instance.at(path) != null) {
        return path;
      }
    }
    for (final course in Folders.instance.root.folders) {
      if (isAboutCourse(title, course.name)) return course.path;
    }
    return null;
  }

  /// Whether [title] is about the course at [path].
  static bool isAbout(String title, String path) => switch (folderOf(title)) {
    null => isAboutCourse(title, path.substring(path.lastIndexOf('/') + 1)),
    final folder => folder == path,
  };

  /// The user says what [title] is about.
  static void choose(String title, String path) =>
      stows.atlasEventCourses.value = [
        for (final line in stows.atlasEventCourses.value)
          if (!line.startsWith('$title\t')) line,
        '$title\t$path',
      ];
}
