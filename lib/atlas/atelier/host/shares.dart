import 'package:saber/data/prefs.dart';

/// What the devices of the user may have in common. They say which, on the
/// computer that is their atelier.
enum Share {
  notes,
  boards,
  cards,
  teacher,
  todo,
  calendars,
  settings;

  /// What comes from the boards goes nowhere without them.
  bool get needsBoards => this == cards || this == teacher;

  /// Whether it goes from one device to the other, when [chosen] is checked.
  bool isIn(Set<Share> chosen) =>
      chosen.contains(this) && (!needsBoards || chosen.contains(boards));

  /// What is checked: here if this computer is the atelier, or else on the one
  /// this device is joined to, as far as is known.
  static Set<Share> get chosen {
    final kept = stows.atlasNotShared.value;
    return {
      for (final what in values)
        if (!kept.contains(what.name)) what,
    };
  }

  static set chosen(Set<Share> chosen) {
    final kept = [
      for (final what in values)
        if (!chosen.contains(what)) what.name,
    ];
    if (kept.join(' ') != stows.atlasNotShared.value.join(' ')) {
      stows.atlasNotShared.value = kept;
    }
  }
}
