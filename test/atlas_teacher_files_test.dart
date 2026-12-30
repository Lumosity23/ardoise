import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:saber/atlas/engine/board_store.dart';
import 'package:saber/atlas/harness/course_files.dart';
import 'package:saber/atlas/harness/student.dart';

class _Document(
  @override final String id,
  @override final String title,
  final List<String>? pages,
) implements CourseDocument {
  @override
  String get place => 'Théorie';
  @override
  String get kind => 'PDF';
  @override
  Future<List<String>> read() async => pages ?? (throw const FormatException());
  @override
  Future<Uint8List> picture(int page) async => Uint8List.fromList([page]);
}

void main() {
  group('the student', () {
    late Directory folder;
    late Student student;
    setUp(() {
      folder = Directory.systemTemp.createTempSync('student');
      student = Student(folder, clock: () => DateTime(2027, 1, 8));
    });
    tearDown(() => folder.deleteSync(recursive: true));

    test('how they like to learn, part by part', () {
      student
        ..addToSoul('fais', 'Un  schéma d’abord')
        ..addToSoul('evite', 'Les longs textes')
        ..addToSoul('fais', 'Des exemples')
        ..addToSoul('fais', 'Des exemples');
      expect(student.soul, '''
# Comment j’aime avoir cours

## Fais
- Un schéma d’abord
- Des exemples

## Évite
- Les longs textes''');
      expect(
        () => student.addToSoul('autre', 'x'),
        throwsA(isA<BoardRefusal>()),
      );
      final before = student.soul;
      expect(() => student.writeSoul('x' * 3001), throwsA(isA<BoardRefusal>()));
      expect(student.soul, before);
    });

    test('what they can do in a course, and nowhere else on the device', () {
      student.addNote('Chimie organique', 'Confond C=O et C=C');
      expect(
        student.notes('chimie organique'),
        '# Chimie organique\n- Confond C=O et C=C (2027-01-08)',
      );
      student.addNote('../../ailleurs', 'x');
      expect(File('${folder.path}/ailleurs.md').existsSync(), isTrue);
      expect(() => student.addNote('SOUL', 'x'), throwsA(isA<BoardRefusal>()));
      expect(student.about('Chimie organique'), contains('Confond'));
    });

    test('a programme written again keeps what is mastered', () {
      const text =
          '# Examen\nUne note\n## 1. Bases\n- [ ] Les alcanes ★\n'
          '- [ ] Les alcènes';
      student.writeProgramme('Chimie', text);
      student.markPoint('Chimie', 1, .mastered);
      final again = student.writeProgramme(
        'Chimie',
        '## 1. Bases\n- [ ] Les alcynes\n- [ ] les alcanes',
      );
      expect(
        [for (final p in again.points) (p.text, p.state)],
        [
          ('Les alcynes', PointState.unseen),
          ('les alcanes', PointState.mastered),
        ],
      );
      expect(again.summary, '✓ 1 · ◐ 0 · ○ 1, sur 2');
      expect(
        () => student.markPoint('Chimie', 9, .seen),
        throwsA(isA<BoardRefusal>()),
      );
      // an empty list doesn't replace it
      expect(
        () => student.writeProgramme('Chimie', 'rien'),
        throwsA(isA<BoardRefusal>()),
      );
      expect(student.programme('Chimie')!.points, hasLength(2));
      expect(Directory('${folder.path}/programme/.avant').existsSync(), isTrue);
    });
  });

  group('the files of the course', () {
    final files = CourseFiles(
      course: 'Chimie',
      documents: () async => [
        _Document('b', 'Syllabus', [
          'Sommaire',
          'Un aldéhyde a un groupe carbonyle au bout de sa chaîne. '
              'Les cétones l’ont au milieu.',
          '',
          'La cétone la plus simple est la propanone.',
        ]),
        _Document('c', 'Abîmé', null),
      ],
    );

    test('finds the pages with all the words, without the accents', () async {
      final found = await files.search('aldehyde CÉTONE');
      expect(found, contains('1 page :'));
      expect(found, contains('b p.2  Syllabus : « Un aldéhyde'));
      expect(found, contains('Illisibles : Abîmé'));
      expect(await files.search('cétones'), contains('2 pages :'));
      expect(await files.search('thermostat'), startsWith('Rien sur'));
      expect(
        await files.search('cétone thermostat'),
        contains('pas avec tous les mots'),
      );
    });

    test('reads pages, and says when there is only handwriting', () async {
      final read = await files.read('b', from: 3, to: 9);
      expect(read, contains('— p. 3 sur 4 —\n(pas de texte'));
      expect(read, endsWith('propanone.'));
      await expectLater(files.read('b', from: 5), throwsA(isA<BoardRefusal>()));
      await expectLater(files.read('../x'), throwsA(isA<BoardRefusal>()));
    });

    test('a long page is cut', () async {
      final long = CourseFiles(
        course: 'x',
        documents: () async => [
          _Document('a', 'Long', ['x' * 50000, 'y']),
        ],
      );
      final read = await long.read('a', to: 2);
      expect(read.length, lessThan(CourseFiles.mostRead + 100));
      expect(read, endsWith('(coupé ici)'));
    });

    test('a teacher does it all with one tool', () async {
      expect((await files.answer({})).text, contains('b  Théorie/'));
      // models fill in what they don't ask for
      final read = await files.answer({
        'cherche': '',
        'id': 'b',
        'pages': '2 - 4',
        'image': 0,
      });
      expect(read.text, allOf(contains('carbonyle'), contains('propanone')));
      expect((await files.answer({'cherche': 'cétone'})).text, contains('p.2'));
      final picture = await files.answer({'id': 'b', 'image': 2});
      expect(picture.images.single, [2]);
      await expectLater(
        files.answer({'id': 'b', 'pages': 'toutes'}),
        throwsA(isA<BoardRefusal>()),
      );
    });
  });
}
