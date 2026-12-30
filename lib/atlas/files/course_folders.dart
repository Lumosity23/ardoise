import 'package:path/path.dart' as p;
import 'package:saber/atlas/accueil/accueil.dart';
import 'package:saber/atlas/accueil/french_dates.dart';
import 'package:saber/data/file_manager/file_manager.dart';
import 'package:saber/pages/editor/editor.dart';

/// How a course is arranged, the same for each of them: see docs/DOSSIERS.md,
/// which the server follows too.
abstract final class CourseFolders {
  static const theory = 'Théorie';
  static const exercises = 'Exercices';
  static const labs = 'Labos';
  static const exam = 'Examen';

  /// In the order they are shown.
  static const all = [theory, exercises, labs, exam];

  /// Where what is about an event of this [kind] goes.
  static String? forKind(EventKind kind) => switch (kind) {
    .course => theory,
    .exercises => exercises,
    .lab => labs,
    .exam => exam,
    _ => null,
  };

  /// These ones first and in their order. [other] says what to do with the
  /// rest.
  static int compare(
    String name,
    String another,
    int Function(String, String) other,
  ) {
    int rank(String name) => switch (all.indexOf(name)) {
      -1 => all.length,
      final rank => rank,
    };
    return switch (rank(name) - rank(another)) {
      0 => other(name, another),
      final order => order,
    };
  }

  /// The one infinite sheet where the whole theory of the course [folder] is
  /// written.
  static String theoryNote(String folder) =>
      '$folder/$theory/Notes - ${p.basename(folder)}';

  /// The note for [event], of the course [folder]. The theory has a single
  /// sheet, and so has what one writes for the exam.
  static String noteFor(CalendarEvent event, String folder) {
    final date = '${event.start.day} ${monthName(event.start)}';
    return switch (event.kind) {
      .course => theoryNote(folder),
      .exercises => '$folder/$exercises/Séance du $date',
      .lab => '$folder/$labs/Labo du $date',
      .exam => '$folder/$exam/Ma synthèse',
      _ => '$folder/$date',
    };
  }

  static bool exists(String note) =>
      FileManager.doesFileExist(note + Editor.extension);

  /// Where a new board made from [folder] goes: a lesson about a course is
  /// theory, unless one is in another of its folders.
  static String? forBoard(String? folder) =>
      folder != null && folder != '/' && p.dirname(folder) == '/'
      ? '$folder/$theory'
      : folder;
}
