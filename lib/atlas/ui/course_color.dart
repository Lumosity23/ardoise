import 'package:flutter/material.dart';
import 'package:saber/atlas/ui/plain_text.dart';
import 'package:saber/data/prefs.dart';

/// The colour of a course: its folder has the same everywhere, in the lists,
/// on the covers and above its notes. Deep enough for chalk to be read on it.
enum CourseColor {
  sand('Ocre', Color(0xFF77602F)),
  coral('Brique', Color(0xFF7A463B)),
  sage('Sapin', Color(0xFF46604F)),
  sky('Océan', Color(0xFF3C556E)),
  lilac('Prune', Color(0xFF5A4D70)),
  stone('Acier', Color(0xFF4F5B69)),
  rose('Grenat', Color(0xFF7B3F55)),
  teal('Lagon', Color(0xFF2F6163));

  new(this.label, this.cover);
  final String label;
  final Color cover;

  /// What is less important, written on a cover.
  static const dimOnCover = Color(0xFFE4E3DC);

  /// A small mark on the page rather than a cover: light enough on slate.
  Color mark(Brightness brightness) => brightness == .light ? cover : onSlate;

  Color get onSlate => HSLColor.fromColor(cover).withLightness(.56).toColor();

  /// The course a folder or a note belongs to: `/Maths/Analyse` is in Maths.
  static String? courseOf(String path) {
    final first = path.split('/').where((part) => part.isNotEmpty).firstOrNull;
    return first;
  }

  /// What the courses of the user look like until they choose.
  static const _usual = {
    'chimi': coral,
    'electron': sand,
    'electr': sky,
    'magnet': sky,
    'physi': sage,
    'onde': sage,
    'optique': sage,
    'mecani': sage,
    'math': lilac,
    'analyse': lilac,
    'algebre': lilac,
    'info': teal,
    'program': teal,
    'dessin': rose,
  };

  /// The colour of the folder at [path]: the user's choice for its course, the
  /// one it usually has, or one drawn from its name. The same on every device.
  static CourseColor of(String path) {
    final course = courseOf(path) ?? '';
    for (final line in stows.atlasCourseColors.value) {
      if (line.split('\t') case [final name, final color] when name == course) {
        return values.asNameMap()[color] ?? sand;
      }
    }
    final name = plainText(course);
    for (final MapEntry(key: start, value: color) in _usual.entries) {
      if (name.contains(start)) return color;
    }
    var sum = 7;
    for (final unit in name.codeUnits) sum = (sum * 31 + unit) & 0x3fffffff;
    // steel is for what has no course
    final others = [
      for (final color in values)
        if (color != stone) color,
    ];
    return others[sum % others.length];
  }

  static void choose(String path, CourseColor color) {
    final course = courseOf(path);
    if (course == null) return;
    stows.atlasCourseColors.value = [
      for (final line in stows.atlasCourseColors.value)
        if (!line.startsWith('$course\t')) line,
      '$course\t${color.name}',
    ];
  }
}
