import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;
import 'package:pdfrx/pdfrx.dart';
import 'package:saber/atlas/files/note_files.dart';
import 'package:saber/atlas/files/note_identity.dart';
import 'package:saber/atlas/files/note_kind.dart';
import 'package:saber/atlas/storage/note_file.dart';
import 'package:saber/components/canvas/image/editor_image.dart';
import 'package:saber/data/editor/editor_core_info.dart';
import 'package:saber/data/file_manager/file_manager.dart';
import 'package:saber/data/flavor_config.dart';

import 'utils/canvas_note.dart';
import 'utils/test_mock_channel_handlers.dart';

/// The smallest PDF with two pages.
Uint8List _pdf() {
  final objects = [
    '<< /Type /Catalog /Pages 2 0 R >>',
    '<< /Type /Pages /Kids [3 0 R 4 0 R] /Count 2 >>',
    '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 200 400] >>',
    '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 400 200] >>',
  ];
  final text = StringBuffer('%PDF-1.4\n');
  final offsets = <int>[];
  for (final (index, object) in objects.indexed) {
    offsets.add(text.length);
    text.write('${index + 1} 0 obj\n$object\nendobj\n');
  }
  final xref = text.length;
  text.write('xref\n0 5\n0000000000 65535 f \n');
  for (final offset in offsets) {
    text.write('${'$offset'.padLeft(10, '0')} 00000 n \n');
  }
  text.write('trailer << /Size 5 /Root 1 0 R >>\nstartxref\n$xref\n%%EOF');
  return Uint8List.fromList(text.toString().codeUnits);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setupMockPathProvider();
  FlavorConfig.setup();
  EditorImage.shouldLoadOutImmediately = true;

  Logger.root.onRecord.listen((record) {
    if (record.level >= Level.WARNING) {
      debugPrint('${record.message} ${record.error} ${record.stackTrace}');
    }
  });
  // the library the app is compiled with, when it was
  final pdfium = File('build/native_assets/linux/libpdfium.so').absolute;
  if (pdfium.existsSync()) Pdfrx.pdfiumModulePath = pdfium.path;

  late Directory outside;
  setUpAll(() async {
    await FileManager.init(shouldWatchRootDirectory: false);
    outside = Directory.systemTemp.createTempSync('atlas-dehors-');
  });
  tearDownAll(() => outside.deleteSync(recursive: true));

  var tests = 0;
  late String folder;
  setUp(() => folder = '/fichiers-$pid-${tests++}');
  tearDown(() {
    final directory = Directory(FileManager.documentsDirectory + folder);
    if (directory.existsSync()) directory.deleteSync(recursive: true);
  });

  File write(String name, List<int> bytes) =>
      File('${outside.path}/$name')..writeAsBytesSync(bytes);

  /// An infinite sheet of two strokes and a picture, saved in [folder].
  Future<String> sheet(String name) async {
    final core = newCanvas();
    drawAt(core, const Offset(120, 80));
    drawAt(core, const Offset(-900, 2200));
    addImage(core, const Offset(300, 300));
    final (bson, assets) = core.saveToBinary(currentPageIndex: 0);
    await FileManager.writeFile('$folder/$name.sbn2', bson, awaitWrite: true);
    for (var i = 0; i < assets.length; i++) {
      await FileManager.getFile('$folder/$name.sbn2.$i')
          .writeAsBytes(await assets.getBytes(i));
    }
    return '$folder/$name';
  }

  Future<Map<String, dynamic>> stored(String path) async =>
      NoteFile.read((await FileManager.readFile('$path.sbn2'))!);

  Set<String> strokeIds(Map<String, dynamic> doc) => {
    for (final page in doc['z'] as List)
      for (final stroke in page['s'] as List? ?? const [])
        stroke['id'] as String,
  };

  Future<BuildContext> somewhere(WidgetTester tester) async {
    await tester.pumpWidget(const MaterialApp(home: SizedBox()));
    return tester.element(find.byType(SizedBox));
  }

  test('a picture is whole at every moment while another is written', () async {
    final path = '$folder/Lue.sbn2.p';
    final pictures = [List.filled(400000, 1), List.filled(400000, 2)];
    await FileManager.writeFile(path, pictures[0], awaitWrite: true);
    var isWriting = true;
    final writes = () async {
      for (var i = 0; i < 40; i++) {
        await FileManager.writeFile(path, pictures[i % 2], awaitWrite: true);
      }
      isWriting = false;
    }();
    while (isWriting) {
      final read = await FileManager.getFile(path).readAsBytes();
      expect(read.length, 400000);
    }
    await writes;
  });

  group('a copy', () {
    test('has the same drawing and shares no identifier', () async {
      final note = await sheet('Filtres');
      final copy = await NoteFiles.duplicate(note);
      expect(copy, '$note (copie)');
      final before = await stored(note), after = await stored(copy);
      expect(after['nid'], isNot(before['nid']));
      expect(strokeIds(after), hasLength(2));
      expect(strokeIds(after).intersection(strokeIds(before)), isEmpty);
      // what is sent to the server is the journal: it names every stroke
      expect({
        for (final op in after['j'] as List) op['s'] as String,
      }, strokeIds(after));
      expect(
        await FileManager.readFile('$copy.sbn2.0'),
        await FileManager.readFile('$note.sbn2.0'),
      );

      final a = await EditorCoreInfo.loadFromFilePath(note);
      final b = await EditorCoreInfo.loadFromFilePath(copy);
      expect(planePoints(b).values.toSet(), planePoints(a).values.toSet());
      expect(b.atlas.journal.replay(), strokeIds(after));
    });

    test('of a copy counts on', () async {
      final note = await sheet('Filtres');
      final first = await NoteFiles.duplicate(note);
      expect(await NoteFiles.duplicate(note), '$note (copie 2)');
      expect(await NoteFiles.duplicate(first), '$note (copie 3)');
    });

    test('of a note from before the identifiers is left as it is', () {
      final doc = <String, dynamic>{
        'v': 19,
        'z': [
          {
            's': [<String, dynamic>{}],
          },
        ],
      };
      renewIdentity(doc);
      expect(doc.containsKey('nid'), isFalse);
      expect(strokesHaveNoId(doc), isTrue);
    });
  });

  group('the kind of a file', () {
    test('is read without reading the strokes', () async {
      final core = newCanvas();
      drawAt(core, Offset.zero);
      final (bson, _) = core.saveToBinary(currentPageIndex: 0);
      expect(NoteInfo.read(bson).kind, NoteKind.sheet);
      expect(NoteInfo.read(bson).pagesLabel, 'Feuille infinie');
    });

    test('is right for the notes of older versions', () {
      for (final (name, pages) in [
        ('v17_squiggles', 1),
        ('v19_separate_assets', 1),
      ]) {
        final bytes = File('test/sbn_examples/$name.sbn2').readAsBytesSync();
        final info = NoteInfo.read(bytes);
        expect(info.kind, NoteKind.pages, reason: name);
        expect(info.pages, pages, reason: name);
      }
    });

    test('is unknown when there is no note', () async {
      expect(await NoteInfos.of('$folder/rien'), isNull);
    });
  });

  group('what is imported', () {
    testWidgets('may be a picture, whose page has its shape', (tester) async {
      final file = write('Schéma.png', onePixelPng);
      final outcome = await tester.runAsync(
        () => NoteFiles.import([file.path], folder),
      );
      expect(outcome!.refused, isEmpty);
      expect(outcome.notes, ['$folder/Schéma']);
      await tester.runAsync(() async {
        final info = await NoteInfos.of(outcome.notes.single);
        expect(info!.kind, NoteKind.image);
        expect(info.pages, 1);
        final note = await EditorCoreInfo.loadFromFilePath(
          outcome.notes.single,
        );
        expect(note.pages.first.size, const Size(1000, 1000));
        expect(note.pages, hasLength(2), reason: 'one page to write on');
        expect(
          FileManager.doesFileExist('${outcome.notes.single}.sbn2.p'),
          isTrue,
          reason: 'there is a picture on its card',
        );
      });
    });

    testWidgets('may be a drawing in SVG', (tester) async {
      final file = write(
        'Montage.svg',
        utf8.encode(
          '<svg xmlns="http://www.w3.org/2000/svg" width="200" height="100">'
          '<title>é</title><path d="M0 0H200V100z"/></svg>',
        ),
      );
      final outcome = await tester.runAsync(
        () => NoteFiles.import([file.path], folder),
      );
      expect(outcome!.refused, isEmpty);
      final note = await tester.runAsync(
        () => EditorCoreInfo.loadFromFilePath(outcome.notes.single),
      );
      expect(note!.pages.first.size, const Size(1000, 500));
    });

    testWidgets('may be a PDF, a page for each of its pages', (tester) async {
      final file = write('Syllabus.pdf', _pdf());
      final outcome = await tester.runAsync(
        () => NoteFiles.import([file.path], folder),
      );
      expect(outcome!.refused, isEmpty);
      await tester.runAsync(() async {
        final info = await NoteInfos.of(outcome.notes.single);
        expect((info!.kind, info.pages), (NoteKind.pdf, 2));
        final note = await EditorCoreInfo.loadFromFilePath(
          outcome.notes.single,
        );
        expect(note.pages.map((page) => page.size).take(2), [
          const Size(1000, 2000),
          const Size(1000, 500),
        ]);
      });
    }, skip: !pdfium.existsSync());

    test('is known by what it starts with when nothing says it', () async {
      final pdf = write('piece-jointe', _pdf());
      final named = await NoteFiles.withExtension(pdf.path);
      expect(p.basename(named), 'piece-jointe.pdf');
      expect(File(named).readAsBytesSync(), pdf.readAsBytesSync());
      expect(pdf.existsSync(), isTrue, reason: 'it belongs to another app');

      final note = write('une-note', [1, 2, 3]);
      expect(
        p.basename(await NoteFiles.withExtension(note.path)),
        'une-note.sbn2',
      );
      final gone = '${outside.path}/parti';
      expect(await NoteFiles.withExtension(gone), gone);
      final known = write('Cours.PDF', _pdf()).path;
      expect(await NoteFiles.withExtension(known), known);
    });

    testWidgets('is refused by name when it is something else', (tester) async {
      final files = [
        write('budget.xlsx', [1, 2, 3]).path,
        write('abîmé.sba', [1, 2, 3]).path,
      ];
      final outcome = await tester.runAsync(
        () => NoteFiles.import(files, folder),
      );
      expect(outcome!.notes, isEmpty);
      expect(outcome.refused, ['budget.xlsx', 'abîmé.sba']);
    });
  });

  testWidgets('a picture an app stopped in the middle of is drawn again', (
    tester,
  ) async {
    final file = write(
      'Coupée.svg',
      utf8.encode(
        '<svg xmlns="http://www.w3.org/2000/svg" width="200" height="100">'
        '<path d="M0 0H200V100z"/></svg>',
      ),
    );
    await tester.runAsync(() async {
      final outcome = await NoteFiles.import([file.path], folder);
      final note = outcome.notes.single;
      final picture = FileManager.getFile('$note.sbn2.p');
      final before = picture.lengthSync();
      expect(before, greaterThan(0));
      picture.writeAsBytesSync(const []);
      await NoteFiles.refreshPicture(note);
      expect(picture.lengthSync(), before);
      expect(File('${picture.path}.part').existsSync(), isFalse);
    });
  });

  testWidgets('a note that is exported comes back as another note', (
    tester,
  ) async {
    final context = await somewhere(tester);
    await tester.runAsync(() async {
      final note = await sheet('Filtres');
      final (name, bytes) = (await NoteFiles.export(
        [note],
        .ardoise,
        context: context,
      ))!;
      expect(name, 'Filtres.sba');
      final file = write(name, bytes);
      final outcome = await NoteFiles.import([file.path], folder);
      expect(outcome.notes, ['$folder/Filtres (2)']);
      final before = await stored(note);
      final after = await stored(outcome.notes.single);
      expect(after['nid'], isNot(before['nid']));
      expect(strokeIds(after).intersection(strokeIds(before)), isEmpty);
      expect(strokeIds(after), hasLength(2));
    });
  });

  testWidgets('a folder is exported and imported with its folders', (
    tester,
  ) async {
    final context = await somewhere(tester);
    await tester.runAsync(() async {
      final own = folder;
      await sheet('Un');
      folder = '$own/Théorie';
      await sheet('Un');
      folder = own;
      final notes = await NoteFiles.notesIn(own);
      expect(notes, unorderedEquals(['$own/Un', '$own/Théorie/Un']));
      final done = <int>[];
      final (name, bytes) = (await NoteFiles.export(
        notes,
        .ardoise,
        context: context,
        name: 'Élec',
        root: own,
        onProgress: done.add,
      ))!;
      expect(name, 'Élec.zip');
      expect(done, [0, 1, 2]);
      final outcome = await NoteFiles.import([
        write(name, bytes).path,
      ], '$own/Retour');
      expect(outcome.refused, isEmpty);
      expect(
        outcome.notes,
        unorderedEquals(['$own/Retour/Un', '$own/Retour/Théorie/Un']),
      );
    });
  });

  testWidgets('an archive writes nothing outside of its folder', (
    tester,
  ) async {
    final archive = Archive()
      ..addFile(ArchiveFile('../../../dehors.png', 68, onePixelPng))
      ..addFile(ArchiveFile('/abs/lu.png', 68, onePixelPng))
      ..addFile(ArchiveFile('notes.txt', 1, [65]));
    final file = write('piège.zip', ZipEncoder().encode(archive));
    final outcome = await tester.runAsync(
      () => NoteFiles.import([file.path], folder),
    );
    expect(outcome!.refused, ['notes.txt']);
    for (final note in outcome.notes) {
      expect(p.normalize(note), startsWith('$folder/'));
    }
    expect(outcome.notes, hasLength(2));
  });

  testWidgets('an infinite sheet is exported whole, as one page', (
    tester,
  ) async {
    final context = await somewhere(tester);
    await tester.runAsync(() async {
      final note = await sheet('Grande');
      final (name, bytes) = (await NoteFiles.export(
        [note],
        .pdf,
        context: context,
      ))!;
      expect(name, 'Grande.pdf');
      final text = String.fromCharCodes(bytes);
      expect(text, startsWith('%PDF'));
      expect(RegExp(r'/Type\s*/Page\b').allMatches(text), hasLength(1));

      final (picture, png) = (await NoteFiles.export(
        [note],
        .image,
        context: context,
      ))!;
      expect(picture, 'Grande.png');
      expect(png.take(4), [0x89, 0x50, 0x4E, 0x47]);
    });
  });
}

bool strokesHaveNoId(Map<String, dynamic> doc) => (doc['z'] as List).every(
  (page) =>
      (page['s'] as List).every((stroke) => !(stroke as Map).containsKey('id')),
);
