import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_math_fork/flutter_math.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:perfect_freehand/perfect_freehand.dart';
import 'package:saber/atlas/calc/calc_card.dart';
import 'package:saber/atlas/calc/calc_overlay.dart';
import 'package:saber/atlas/calc/ink_lines.dart';
import 'package:saber/atlas/calc/ink_reader.dart';
import 'package:saber/atlas/calc/ink_scan.dart';
import 'package:saber/atlas/calc/inktex/local_reader.dart';
import 'package:saber/atlas/calc/samples.dart';
import 'package:saber/atlas/signs/ink_image.dart';
import 'package:saber/components/canvas/_stroke.dart';
import 'package:saber/components/canvas/inner_canvas.dart';
import 'package:saber/data/editor/editor_core_info.dart';
import 'package:saber/data/editor/page.dart';
import 'package:saber/data/flavor_config.dart';
import 'package:saber/data/prefs.dart';
import 'package:saber/i18n/strings.g.dart';
import 'package:sbn/tool_id.dart';

class _FixedReader implements InkReader {
  const new(this.text);
  final String text;
  @override
  Future<bool> prepare() async => true;
  @override
  Future<List<String>> read(List<InkStroke> strokes) async => [text];
}

class _FixedFormulas implements FormulaReader {
  new(this.text);
  String? text;
  var asked = 0;
  final _known = <String>{};

  /// The top of each line that was asked for.
  final places = <double>[];

  @override
  Future<bool> knows(List<InkStroke> strokes) async =>
      _known.contains(strokes.first.id);

  @override
  Future<String?> read(List<InkStroke> strokes) async {
    if (!_known.add(strokes.first.id)) return text;
    asked++;
    places.add(strokes.first.bounds.top);
    return text;
  }
}

Stroke _stroke(EditorPage page, List<Offset> points) {
  final stroke = Stroke(
    color: Colors.black,
    pressureEnabled: false,
    options: StrokeOptions(),
    pageIndex: 0,
    page: page,
    toolId: ToolId.fountainPen,
  );
  points.forEach(stroke.addPoint);
  return stroke;
}

/// Two signs and an equals sign.
EditorPage _page() {
  final page = EditorPage();
  _writeLine(page);
  return page;
}

void _writeLine(EditorPage page, [double y = 0]) {
  for (final points in [
    const [Offset(100, 100), Offset(118, 120), Offset(100, 140)],
    const [Offset(130, 100), Offset(148, 120), Offset(130, 140)],
    const [Offset(170, 114), Offset(180, 114), Offset(194, 115)],
    const [Offset(170, 126), Offset(180, 126), Offset(194, 127)],
  ]) {
    page.strokes.add(
      _stroke(page, [for (final point in points) point + Offset(0, y)]),
    );
  }
}

void main() {
  FlavorConfig.setup();

  late Directory folder;
  late CalcSamples samples;
  setUp(() {
    folder = Directory.systemTemp.createTempSync('samples');
    samples = CalcSamples(() async => folder);
  });
  tearDown(() {
    folder.deleteSync(recursive: true);
    stows.atlasCalculator.value = true;
  });

  /// The samples are in a real file, which needs real time.
  Future<void> calculate(WidgetTester tester) async {
    await tester.pump(const Duration(seconds: 1));
    for (var i = 0; i < 5; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }
    await tester.pumpAndSettle();
  }

  Future<void> show(
    WidgetTester tester,
    EditorPage page,
    String text, {
    FormulaReader? formulas,
  }) async {
    await tester.runAsync(samples.load);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 1000,
            height: 1400,
            child: CalcOverlay(
              page: page,
              reader: _FixedReader(text),
              formulas: formulas ?? _FixedFormulas(null),
              samples: samples,
            ),
          ),
        ),
      ),
    );
    await calculate(tester);
  }

  testWidgets('a handwritten line gets its result and a clean version', (
    tester,
  ) async {
    final page = _page();
    await show(tester, page, '12 + 5');
    expect(find.text('17'), findsOneWidget);
    expect(find.byType(Math), findsOneWidget);
    expect(tester.getTopLeft(find.text('17')).dx, greaterThan(194));
    expect(page.strokes, hasLength(4), reason: 'the note is untouched');

    // the teacher's picture shows it too, in green and in the same place
    final results = CalcOverlay.resultsOn([page]);
    expect(results.single.text, '17');
    final shown = tester.getRect(find.text('17'));
    expect(results.single.at.dx, closeTo(shown.left, 1));
    expect(results.single.at.dy, closeTo(shown.center.dy, 1));
    expect(CalcOverlay.resultsOn([EditorPage()]), isEmpty);
    final green = await tester.runAsync(() async {
      final bytes = await pictureOfInk(
        handwritingOf([page]),
        const Rect.fromLTRB(80, 80, 320, 160),
        results: results,
      );
      final codec = await ui.instantiateImageCodec(bytes!);
      final image = (await codec.getNextFrame()).image;
      final pixels = (await image.toByteData())!.buffer.asUint8List();
      var left = image.width;
      for (var i = 0; i < pixels.length; i += 4) {
        if (pixels[i + 1] > pixels[i] + 60) {
          left = math.min(left, i ~/ 4 % image.width);
        }
      }
      return 80 + left * 240 / image.width;
    });
    expect(green, inInclusiveRange(shown.left - 2, shown.left + 12));

    page.strokes.removeLast();
    page.redrawStrokes();
    await calculate(tester);
    expect(find.text('17'), findsNothing);
    expect(CalcOverlay.resultsOn([page]), isEmpty);
  });

  testWidgets('the server reads what the device could not', (tester) async {
    final formulas = _FixedFormulas('((10 V)/(3 kΩ)) =');
    await show(tester, _page(), 'l0 Y', formulas: formulas);
    expect(find.text('3,3333333333 mA'), findsOneWidget);
    expect(formulas.asked, 1);
  });

  testWidgets('says that what reads is on its way', (tester) async {
    addTearDown(() => InkTexFiles.instance = InkTexFiles());
    final files = InkTexFiles.instance = InkTexFiles()..progress = .424;
    await show(tester, _page(), 'illisible');
    expect(find.text('Téléchargement : 42 %'), findsOneWidget);
    expect(find.text('?'), findsNothing);

    files.progress = null;
    await tester.runAsync(files.load); // it tells
    await tester.pump();
    expect(find.text('?'), findsOneWidget);
  });

  testWidgets('what could not be read is read once InkTeX is there', (
    tester,
  ) async {
    final before = InkTexFiles.instance;
    final files = InkTexFiles.instance = InkTexFiles(directory: folder);
    addTearDown(() => InkTexFiles.instance = before);
    final formulas = _FixedFormulas(null);
    await show(tester, _page(), 'l0 Y', formulas: formulas);
    expect(find.text('?'), findsOneWidget);
    formulas.text = '12 + 5 =';
    File('${folder.path}/manifest.json').writeAsStringSync('{}');
    await tester.runAsync(() async {
      await files.load();
      await Future<void>.delayed(const Duration(milliseconds: 700));
    });
    await calculate(tester);
    expect(find.text('17'), findsOneWidget);
  });

  testWidgets('of a year of lines, a few are read at a time', (tester) async {
    final page = EditorPage(size: const Size(1000, 7000));
    for (var line = 0; line < 55; line++) {
      _writeLine(page, line * 110);
    }
    final formulas = _FixedFormulas('12 + 5 =');
    await show(tester, page, 'l0 Y', formulas: formulas);
    expect(formulas.asked, 40);
    expect(formulas.places.reduce(math.min), 100 + 15 * 110);
    expect(find.text('17'), findsNWidgets(40));

    _writeLine(page, 55 * 110);
    page.redrawStrokes();
    await calculate(tester);
    expect(formulas.asked, 56, reason: 'the others, and no line twice');
    expect(find.text('17'), findsNWidgets(56));
  });

  testWidgets('a simple calculation stays on the device', (tester) async {
    final formulas = _FixedFormulas('9 =');
    await show(tester, _page(), '12 + 5', formulas: formulas);
    expect(find.text('17'), findsOneWidget);
    expect(formulas.asked, 0);
  });

  testWidgets('striking out decimals rounds the result', (tester) async {
    final page = _page();
    await show(tester, page, '10/3');
    final result = find.text('3,3333333333');
    final rect = tester.getRect(result);
    // from the third decimal on
    final digit = rect.width / 11.5;
    final y = rect.center.dy;
    page.strokes.add(
      _stroke(page, [
        for (var x = rect.left + digit * 3.6; x < rect.right + 4; x += 6)
          Offset(x, y),
      ]),
    );
    page.redrawStrokes();
    await calculate(tester);
    expect(find.text('3,3333333333 ≈ 3,33'), findsOneWidget);

    page.strokes.removeLast();
    page.redrawStrokes();
    await calculate(tester);
    expect(result, findsOneWidget);
  });

  testWidgets('correcting a misreading changes the result for good', (
    tester,
  ) async {
    await show(tester, _page(), '12 + S');
    expect(find.text('?'), findsOneWidget);

    await tester.tap(find.text('?'));
    await tester.pumpAndSettle();
    expect(find.byType(CalcCard), findsOneWidget);
    await tester.enterText(find.byType(TextField), '12 + 5 =');
    await tester.pump();
    await tester.runAsync(() async {
      await tester.tap(find.text('Corriger'));
      await Future<void>.delayed(const Duration(milliseconds: 800));
    });
    await tester.pumpAndSettle();
    await calculate(tester);
    expect(find.text('17'), findsOneWidget);
    expect(samples.checkedCount, 1);
  });

  testWidgets('can be turned off', (tester) async {
    stows.atlasCalculator.value = false;
    await show(tester, _page(), '12 + 5');
    expect(find.text('17'), findsNothing);
  });

  testWidgets('typed calculations get their results next to them', (
    tester,
  ) async {
    final coreInfo = EditorCoreInfo(filePath: '/calcul');
    final page = EditorPage();
    coreInfo.pages.add(page);
    await tester.pumpWidget(
      TranslationProvider(
        child: MaterialApp(
          home: Scaffold(
            body: OverflowBox(
              maxWidth: 1000,
              maxHeight: 1400,
              alignment: .topLeft,
              child: InnerCanvas(
                pageIndex: 0,
                redrawPageListenable: page,
                width: 1000,
                height: 1400,
                textEditing: true,
                coreInfo: coreInfo,
                currentStroke: null,
                currentStrokeDetectedShape: null,
                currentSelection: null,
                currentToolIsSelect: false,
                currentScale: 1,
              ),
            ),
          ),
        ),
      ),
    );
    page.quill.controller.document.insert(0, 'prix = 12,5\nbonjour =\n3prix =');
    page.quill.controller.notifyListeners();
    await tester.pump();
    await tester.pump();
    expect(find.text('37,5'), findsOneWidget);
    // On the third line, after the text.
    final position = tester.getCenter(find.text('37,5'));
    expect(
      position.dy,
      inInclusiveRange(coreInfo.lineHeight * 3, coreInfo.lineHeight * 4.5),
    );
    expect(position.dx, greaterThan(60));
    expect(
      page.quill.controller.document.toPlainText(),
      isNot(contains('37,5')),
    );

    // Typed one key at a time, it ends up at the same place as measured late.
    final quill = page.quill.controller;
    quill.clear();
    for (final key in '2+2 ='.split('')) {
      final at = quill.document.length - 1;
      quill.replaceText(at, 0, key, TextSelection.collapsed(offset: at + 1));
      await tester.pump();
    }
    await tester.pump();
    await tester.pump();
    final soon = tester.getTopLeft(find.text('4'));
    quill.notifyListeners();
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 100));
    expect(tester.getTopLeft(find.text('4')), soon);

    // After the "=" that is on the screen, not on it.
    final written = tester.renderObject<RenderParagraph>(
      find.byWidgetPredicate(
        (widget) => widget is RichText && widget.text.toPlainText() == '2+2 =',
      ),
    );
    final equals = written.getBoxesForSelection(
      const TextSelection(baseOffset: 4, extentOffset: 5),
    );
    final end = written.localToGlobal(Offset(equals.last.right, 0)).dx;
    expect(soon.dx, inInclusiveRange(end + 2, end + 30));
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 2));
  });
}
