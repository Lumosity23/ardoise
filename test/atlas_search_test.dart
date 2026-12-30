import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_quill/flutter_quill.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:pdfrx/pdfrx.dart';
import 'package:perfect_freehand/perfect_freehand.dart';
import 'package:saber/atlas/hall/ardoise_hall.dart';
import 'package:saber/atlas/prof/soul_page.dart';
import 'package:saber/atlas/search/note_search.dart';
import 'package:saber/atlas/signs/questions.dart';
import 'package:saber/components/canvas/_asset_cache.dart';
import 'package:saber/components/canvas/_stroke.dart';
import 'package:saber/components/canvas/image/editor_image.dart';
import 'package:saber/data/editor/editor_core_info.dart';
import 'package:saber/data/editor/page.dart';
import 'package:saber/data/flavor_config.dart';
import 'package:sbn/tool_id.dart';

/// A PDF of one page that says [words].
Uint8List _pdf(String words) {
  final content =
      'BT /F1 24 Tf 60 700 Td (Theoreme de) Tj 240 0 Td ($words) Tj ET';
  final objects = [
    '<</Type/Catalog/Pages 2 0 R>>',
    '<</Type/Pages/Kids[3 0 R]/Count 1>>',
    '<</Type/Page/Parent 2 0 R/MediaBox[0 0 612 792]/Contents 4 0 R'
        '/Resources<</Font<</F1 5 0 R>>>>>>',
    '<</Length ${content.length}>>\nstream\n$content\nendstream',
    '<</Type/Font/Subtype/Type1/BaseFont/Helvetica>>',
  ];
  final pdf = StringBuffer('%PDF-1.4\n');
  final places = <int>[];
  for (final (i, object) in objects.indexed) {
    places.add(pdf.length);
    pdf.write('${i + 1} 0 obj\n$object\nendobj\n');
  }
  final table = pdf.length;
  pdf.write('xref\n0 6\n0000000000 65535 f \n');
  for (final place in places) {
    pdf.write('${'$place'.padLeft(10, '0')} 00000 n \n');
  }
  pdf.write('trailer\n<</Size 6/Root 1 0 R>>\nstartxref\n$table\n%%EOF');
  return ascii.encode('$pdf');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  FlavorConfig.setup();

  EditorPage typed(String text) => EditorPage(
    quill: QuillStruct(
      controller: QuillController(
        document: Document()..insert(0, text),
        selection: const TextSelection.collapsed(offset: 0),
      ),
      focusNode: FocusNode(),
    ),
  );

  test('accents, capitals and small digits don’t matter', () {
    expect(placesOf('energie', 'L’ÉNERGIE, une énergie'), [(2, 9), (15, 22)]);
    expect(placesOf('c3h8', 'du C₃H₈.'), [(3, 7)]);
    expect(placesOf("l'oeil", 'L’œil'), [(0, 5)]);
    expect(placesOf('loi de faraday', 'la loi\nde  Faraday'), [(3, 18)]);
    expect(placesOf('  ', 'abc'), isEmpty);
  });

  test('finds typed text and what the teacher answered', () async {
    final folder = Directory.systemTemp.createTempSync('cherche');
    final before = Questions.instance;
    addTearDown(() {
      Questions.instance = before;
      folder.deleteSync(recursive: true);
    });
    final page = typed('Rien\nLa diode bloque\n');
    final stroke = Stroke(
      color: Colors.black,
      pressureEnabled: false,
      options: StrokeOptions(),
      pageIndex: 0,
      page: page,
      toolId: ToolId.fountainPen,
    )..addPoint(const Offset(300, 400), .5);
    page.strokes.add(stroke);
    File('${folder.path}/questions.json').writeAsStringSync(
      jsonEncode({
        stroke.id: {'q': 'Pourquoi ?', 'r': 'La **diode** est polarisée.'},
      }),
    );
    Questions.instance = Questions(directory: folder);
    final note = EditorCoreInfo(filePath: '/Ohm')
      ..pages = [page, typed('une Diode')];
    final hits = await findInNote(note, 'diode');
    expect(hits.map((hit) => hit.pageIndex), [0, 0, 1]);
    expect(hits.first.area.top, note.lineHeight * 2.2);
    expect(hits[1].area.topLeft, const Offset(300, 400));
    expect(await findInNote(note, 'transistor'), isEmpty);
  });

  final pdfium = File('build/linux/x64/release/bundle/lib/libpdfium.so');
  test('finds what a PDF says, and where', () async {
    Pdfrx.pdfiumModulePath = pdfium.absolute.path;
    final page = typed('');
    page.backgroundImage = PdfEditorImage(
      id: 1,
      assetCache: AssetCache(),
      pdfBytes: _pdf('Thevenin'),
      pdfFile: null,
      pdfPage: 0,
      pageIndex: 0,
      pageSize: page.size,
      onMoveImage: null,
      onDeleteImage: null,
      onMiscChange: null,
      naturalSize: const Size(612, 792),
    );
    final note = EditorCoreInfo(filePath: '/Cours')..pages = [page];
    final [hit] = await findInNote(note, 'thévenin');
    // the sheet is taller than the PDF, which is centered in it
    final scale = page.size.width / 612;
    final above = (page.size.height - 792 * scale) / 2;
    final left = hit.area.left / scale, right = hit.area.right / scale;
    final top = (hit.area.top - above) / scale;
    final bottom = (hit.area.bottom - above) / scale;
    expect(left, inInclusiveRange(297, 304));
    expect(right, inInclusiveRange(365, 402));
    expect(top, inInclusiveRange(65, 80));
    expect(bottom, inInclusiveRange(88, 102));
  }, skip: pdfium.existsSync() ? false : 'needs the Linux build');

  testWidgets('edits SOUL.md without writing over the teacher', (tester) async {
    var text = '## Fais\n- court', version = 'v1';
    final before = ArdoiseHall.instance;
    addTearDown(() => ArdoiseHall.instance = before);
    ArdoiseHall.instance = ArdoiseHall(
      readCookie: () async => 'k=1',
      client: MockClient((request) async {
        if (request.method == 'POST') {
          final body = jsonDecode(request.body) as Map;
          if (body['version'] != version) {
            return http.Response.bytes(utf8.encode('SOUL.md a changé'), 422);
          }
          text = body['texte'] as String;
          version = 'v2';
        }
        return http.Response(
          jsonEncode({'texte': text, 'version': version, 'max': 40}),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      }),
    );
    await tester.pumpWidget(const MaterialApp(home: SoulPage()));
    await tester.pumpAndSettle();
    expect(find.text('## Fais\n- court'), findsOneWidget);
    FilledButton save() => tester.widget(find.byType(FilledButton));
    expect(save().onPressed, isNull);
    await tester.enterText(find.byType(TextField), 'x' * 41);
    await tester.pump();
    expect(save().onPressed, isNull);
    await tester.enterText(find.byType(TextField), '## Fais\n- des dessins');
    await tester.pump();
    await tester.tap(find.text('Enregistrer'));
    await tester.pumpAndSettle();
    expect(text, '## Fais\n- des dessins');
    expect(find.textContaining('Enregistré'), findsOneWidget);

    version = 'v3'; // the teacher wrote meanwhile
    await tester.enterText(find.byType(TextField), 'autre');
    await tester.pump();
    await tester.tap(find.text('Enregistrer'));
    await tester.pumpAndSettle();
    expect(find.text('SOUL.md a changé'), findsOneWidget);
    expect(find.text('autre'), findsOneWidget);
  });
}
