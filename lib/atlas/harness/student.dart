import 'dart:io';

import 'package:saber/atlas/engine/board_store.dart';

/// How far the student is with a point of the programme.
enum PointState {
  unseen(' ', '○', 'à voir'),
  seen('~', '◐', 'vu, à consolider'),
  mastered('x', '✓', 'maîtrisé');

  new(this.mark, this.sign, this.label);
  final String mark, sign, label;
}

class const ProgrammePoint({
  required final int number,
  required final PointState state,
  required final String text,

  /// It's often asked at the exam.
  required final bool isStarred,
  required final int line,
});

/// What has to be known for a course, from a markdown file: `## chapter`, then
/// `- [ ] point` (`[~]` seen, `[x]` mastered, ★ often asked).
class Programme {
  new parse(this.name, String text) : lines = text.split('\n') {
    title = name;
    for (final (index, line) in lines.indexed) {
      if (_title.firstMatch(line) case final match?) {
        title = match[1]!.trim();
      } else if (_chapter.firstMatch(line) case final match?) {
        chapters.add((title: match[1]!.trim(), points: []));
      } else if (_point.firstMatch(line) case final match?) {
        if (chapters.isEmpty) chapters.add((title: '', points: []));
        chapters.last.points.add(
          ProgrammePoint(
            number: points.length + 1,
            state: PointState.values.firstWhere(
              (state) => state.mark == match[1]!.toLowerCase(),
            ),
            text: _clean(match[2]!),
            isStarred: match[2]!.contains('★'),
            line: index,
          ),
        );
      }
    }
  }

  static final _title = RegExp(r'^#\s+(.+)');
  static final _chapter = RegExp(r'^##\s+(.+)');
  static final _point = RegExp(r'^\s*[-*]\s+\[([ xX~])\]\s+(.+)');

  static String _clean(String text) =>
      text.replaceAll('★', '').replaceAll(RegExp(r'\s+'), ' ').trim();

  final String name;
  late String title;
  final List<String> lines;
  final chapters = <({String title, List<ProgrammePoint> points})>[];
  Iterable<ProgrammePoint> get points =>
      chapters.expand((chapter) => chapter.points);

  int count(PointState state) =>
      points.where((point) => point.state == state).length;

  String get summary =>
      '✓ ${count(.mastered)} · ◐ ${count(.seen)} · ○ ${count(.unseen)}, '
      'sur ${points.length}';

  /// As the board's page reads it.
  Map<String, Object?> toJson() => {
    'titre': title,
    'chapitres': [
      for (final chapter in chapters)
        {
          'titre': chapter.title,
          'items': [
            for (final point in chapter.points)
              {
                'n': point.number,
                'etat': point.state.mark,
                'texte': point.text,
                'etoile': point.isStarred,
              },
          ],
        },
    ],
  };

  @override
  String toString() => [
    '$title   $summary   (★ = tombe souvent)',
    for (final chapter in chapters) ...[
      if (chapter.title.isNotEmpty) chapter.title,
      for (final point in chapter.points)
        '  ${point.state.sign} ${point.number} '
            '${point.isStarred ? '★ ' : ''}${point.text}',
    ],
  ].join('\n');
}

/// What the teacher knows about the student: how they like to learn, what they
/// can do in every course, and what they have to know.
///
/// The same files as the server's, which people can read and write too:
///
/// ```text
/// SOUL.md                  how they like to learn, for all the courses
/// chimie-organique.md      a course: what they can do, what comes back wrong
/// programme/chimie.md      what has to be known for the exam
/// .avant/                  what was there before
/// ```
class Student {
  new(this.folder, {DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;

  final Directory folder;
  final DateTime Function() _clock;

  /// It's read at the start of every conversation: long, it costs every time.
  static const longestSoul = 3000;
  static const _soulParts = {
    'fais': 'Fais',
    'evite': 'Évite',
    'sait': 'À savoir',
  };

  File get _soulFile => File('${folder.path}/SOUL.md');
  String get soul => _read(_soulFile);

  static String _read(File file) =>
      file.existsSync() ? file.readAsStringSync().trim() : '';

  /// A name can't lead out of the folder: it's only letters and dashes.
  static String _nameOf(String course) {
    final name = BoardStore.idOf(course);
    if (name.isEmpty || name == 'soul') {
      throw const BoardRefusal('Il faut le nom d’un cours.');
    }
    return name;
  }

  File _noteFile(String course) => File('${folder.path}/${_nameOf(course)}.md');
  File _programmeFile(String course) =>
      File('${folder.path}/programme/${_nameOf(course)}.md');

  /// The whole file or the one before. What was there stays in `.avant`.
  void _write(File file, String text) {
    final directory = file.parent..createSync(recursive: true);
    if (file.existsSync()) {
      final before = Directory('${directory.path}/.avant')..createSync();
      final name = file.uri.pathSegments.last.replaceAll('.md', '');
      file.copySync(
        '${before.path}/$name.${_clock().millisecondsSinceEpoch}.md',
      );
    }
    final part = File('${file.path}.part')
      ..writeAsStringSync('${text.trim()}\n', flush: true);
    part.renameSync(file.path);
  }

  void writeSoul(String text) {
    final cleaned = text.trim();
    if (cleaned.length > longestSoul) {
      throw BoardRefusal(
        'SOUL.md serait trop long (${cleaned.length} caractères, '
        '$longestSoul au plus). Réécris-le plus court, sans perdre ce que '
        'l’élève y a mis.',
      );
    }
    if (cleaned != soul) _write(_soulFile, cleaned);
  }

  /// Adds a line to a [part] of it: `fais`, `evite` or `sait`.
  void addToSoul(String part, String note) {
    final title = _soulParts[part];
    if (title == null) {
      throw BoardRefusal('Partie : ${_soulParts.keys.join(', ')}.');
    }
    final line = '- ${note.replaceAll(RegExp(r'\s+'), ' ').trim()}';
    if (line == '- ') throw const BoardRefusal('La note est vide.');
    final before = soul;
    final lines = before.isEmpty
        ? ['# Comment j’aime avoir cours']
        : before.split('\n');
    if (lines.contains(line)) return;
    final start = lines.indexWhere((l) => l.trim() == '## $title');
    if (start < 0) {
      lines.addAll(['', '## $title', line]);
    } else {
      var end = start + 1;
      while (end < lines.length && !lines[end].startsWith('## ')) {
        end++;
      }
      while (end > start + 1 && lines[end - 1].trim().isEmpty) {
        end--;
      }
      lines.insert(end, line);
    }
    writeSoul(lines.join('\n'));
  }

  // --------------------------------------------------------------- the courses

  String notes(String course) => _read(_noteFile(course));

  void addNote(String course, String note) {
    final line = note.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (line.isEmpty) throw const BoardRefusal('La note est vide.');
    final file = _noteFile(course);
    if (!file.existsSync()) _write(file, '# $course');
    final day = _clock().toIso8601String().substring(0, 'yyyy-mm-dd'.length);
    file.writeAsStringSync('- $line ($day)\n', mode: .append, flush: true);
  }

  void writeNotes(String course, String text) =>
      _write(_noteFile(course), text);

  Programme? programme(String course) {
    final file = _programmeFile(course);
    return file.existsSync() ? .parse(course, file.readAsStringSync()) : null;
  }

  /// A list that's written again doesn't lose what is mastered: a point with
  /// the same text keeps its mark.
  Programme writeProgramme(String course, String text) {
    final marks = {
      for (final point in programme(course)?.points ?? <ProgrammePoint>[])
        if (point.state != .unseen) BoardStore.idOf(point.text): point.state,
    };
    final written = Programme.parse(course, text);
    if (written.points.isEmpty) {
      throw const BoardRefusal(
        'Aucun point dans ce programme. Le format : « # Titre », '
        '« ## Chapitre », puis « - [ ] Un point ★ » (★ = tombe souvent).',
      );
    }
    for (final point in written.points) {
      final state = marks[BoardStore.idOf(point.text)];
      if (point.state == .unseen && state != null) _mark(written, point, state);
    }
    _write(_programmeFile(course), written.lines.join('\n'));
    return programme(course)!;
  }

  Programme markPoint(String course, int number, PointState state) {
    final programme = this.programme(course);
    final point = programme?.points
        .where((point) => point.number == number)
        .firstOrNull;
    if (point == null) {
      throw BoardRefusal('Pas de point n°$number dans ce programme.');
    }
    _mark(programme!, point, state);
    _write(_programmeFile(course), programme.lines.join('\n'));
    return this.programme(course)!;
  }

  static void _mark(Programme programme, ProgrammePoint point, PointState to) =>
      programme.lines[point.line] = programme.lines[point.line].replaceFirst(
        RegExp(r'\[[ xX~]\]'),
        '[${to.mark}]',
      );

  /// What a teacher has to know before a lesson about [course].
  String about(String? course) => [
    if (soul.isNotEmpty) soul,
    if (course != null) ...[
      if (notes(course) case final notes when notes.isNotEmpty) notes,
      if (programme(course) case final programme?) '$programme',
    ],
  ].join('\n\n');
}
