import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:pdfrx/pdfrx.dart';
import 'package:saber/atlas/engine/board_store.dart';
import 'package:saber/atlas/files/note_files.dart';
import 'package:saber/atlas/harness/backstage.dart';
import 'package:saber/atlas/harness/course_documents.dart';
import 'package:saber/data/file_manager/file_manager.dart';
import 'package:saber/data/flavor_config.dart';

import 'utils/test_mock_channel_handlers.dart';

class _NoStage implements Backstage {
  @override
  Future<T> use<T>(
    BoardScene scene,
    Future<T> Function(BackstagePage page) work,
  ) => throw const BackstageProblem('pas ici');
  @override
  Future<void> close() async {}
}

/// A PDF with a page for each of [texts], written in large letters.
Uint8List _pdf(List<String> texts) {
  final objects = [
    '<< /Type /Catalog /Pages 2 0 R >>',
    '<< /Type /Pages /Count ${texts.length} /Kids '
        '[${[for (var i = 0; i < texts.length; i++) '${4 + 2 * i} 0 R'].join(' ')}] >>',
    '<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>',
    for (final (index, text) in texts.indexed) ...[
      '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 400 600] '
          '/Resources << /Font << /F1 3 0 R >> >> /Contents ${5 + 2 * index} 0 R >>',
      () {
        final drawn = 'BT /F1 48 Tf 40 500 Td ($text) Tj ET';
        return '<< /Length ${drawn.length} >>\nstream\n$drawn\nendstream';
      }(),
    ],
  ];
  final file = StringBuffer('%PDF-1.4\n');
  final offsets = <int>[];
  for (final (index, object) in objects.indexed) {
    offsets.add(file.length);
    file.write('${index + 1} 0 obj\n$object\nendobj\n');
  }
  final xref = file.length;
  file.write('xref\n0 ${objects.length + 1}\n0000000000 65535 f \n');
  for (final offset in offsets) {
    file.write('${'$offset'.padLeft(10, '0')} 00000 n \n');
  }
  file.write(
    'trailer << /Size ${objects.length + 1} /Root 1 0 R >>\n'
    'startxref\n$xref\n%%EOF',
  );
  return Uint8List.fromList(file.toString().codeUnits);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setupMockPathProvider();
  FlavorConfig.setup();
  // the library the app is compiled with, when it was
  final pdfium = File('build/native_assets/linux/libpdfium.so').absolute;
  if (pdfium.existsSync()) Pdfrx.pdfiumModulePath = pdfium.path;
  final course = 'Chimie-$pid';

  late Directory outside;
  setUpAll(() async {
    await FileManager.init(shouldWatchRootDirectory: false);
    outside = Directory.systemTemp.createTempSync('cours-');
  });
  tearDownAll(() {
    outside.deleteSync(recursive: true);
    final notes = Directory('${FileManager.documentsDirectory}/$course');
    if (notes.existsSync()) notes.deleteSync(recursive: true);
  });

  testWidgets('the teacher reads and sees a PDF of the course', (tester) async {
    await tester.runAsync(() async {
      final file = File(p.join(outside.path, 'Les alcools.pdf'))
        ..writeAsBytesSync(_pdf(['Methanol', 'Ethanol']));
      await NoteFiles.import([file.path], '/$course');
      final documents = await courseDocuments(
        course,
        boards: BoardStore(Directory(p.join(outside.path, 'ardoises'))),
        backstage: _NoStage(),
        except: '',
      );
      final document = documents.single;
      expect(document.id, 'les-alcools');
      expect(document.kind, contains('PDF'));

      final pages = await document.read();
      expect(pages, hasLength(2));
      expect(pages.first, contains('Methanol'));
      expect(pages.last, contains('Ethanol'));

      final png = await document.picture(2);
      final image = (await (await ui.instantiateImageCodec(
        png,
      )).getNextFrame()).image;
      expect(image.height, 1400);
      final pixels = (await image.toByteData())!;
      var dark = 0;
      for (var i = 0; i < pixels.lengthInBytes; i += 4) {
        if (pixels.getUint8(i) < 80) dark++;
      }
      expect(dark, greaterThan(2000), reason: 'the text is in the picture');
      await expectLater(document.picture(9), throwsA(isA<BoardRefusal>()));
    });
  }, skip: !pdfium.existsSync());
}
