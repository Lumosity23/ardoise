import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:saber/atlas/calc/ink_lines.dart';
import 'package:saber/atlas/calc/ink_reader.dart';
import 'package:saber/atlas/calc/samples.dart';
import 'package:saber/atlas/calc/sign_learner.dart';

final _random = math.Random(7);
var _count = 0;

/// A sign drawn through [corners], a little different each time.
InkStroke draw(List<(double, double)> corners, double x, double y) {
  double shake() => (_random.nextDouble() - 0.5) * 2;
  final moved = [
    for (final (dx, dy) in corners)
      Offset(x + dx * 20 + shake(), y + dy * 40 + shake()),
  ];
  return InkStroke('s${_count++}', [
    for (var i = 1; i < moved.length; i++)
      for (var t = 0; t < 8; t++) Offset.lerp(moved[i - 1], moved[i], t / 8)!,
    moved.last,
  ]);
}

const one = [(0.0, 0.3), (0.5, 0.0), (0.5, 1.0)];
const two = [(0.0, 0.2), (0.5, 0.0), (1.0, 0.3), (0.0, 1.0), (1.0, 1.0)];
const seven = [(0.0, 0.0), (1.0, 0.0), (0.3, 1.0)];

List<InkStroke> lineOf(List<List<(double, double)>> signs) => [
  for (final (index, sign) in signs.indexed) draw(sign, index * 32, 0),
  for (final y in [15.0, 27.0])
    InkStroke('s${_count++}', [
      Offset(signs.length * 32 + 4, y),
      Offset(signs.length * 32 + 28, y + 1),
    ]),
];

void main() {
  test('reads signs only after enough examples', () {
    final learner = SignLearner();
    learner.add('1', [draw(one, 0, 0)]);
    expect(
      learner.read([
        [draw(one, 0, 0)],
      ]),
      isNull,
    );
    for (var i = 0; i < 3; i++) {
      learner
        ..add('1', [draw(one, 0, 0)])
        ..add('2', [draw(two, 0, 0)]);
    }
    expect(
      learner.read([
        [draw(two, 300, 90)],
        [draw(one, 340, 90)],
      ]),
      '21',
    );
    expect(
      learner.read([
        [draw(seven, 0, 0)],
      ]),
      isNull,
      reason: 'never seen',
    );
  });

  test('matches a text to its signs', () {
    expect(SignLearner.align('12 + 5 =', 4), ['1', '2', '+', '5']);
    expect(SignLearner.align('3² =', 2), ['3', '2']);
    expect(SignLearner.align('3^(2) =', 2), ['3', '2']);
    expect(SignLearner.align('((14)/(7)) =', 3), ['1', '4', '7']);
    expect(SignLearner.align('(1+2) =', 5), ['(', '1', '+', '2', ')']);
    expect(SignLearner.align('sin(3) =', 3), isNull);
  });

  test('a correction is learned, saved and used again', () async {
    final folder = Directory.systemTemp.createTempSync('samples');
    addTearDown(() => folder.deleteSync(recursive: true));
    final samples = CalcSamples(() async => folder);
    var notified = 0;
    samples.addListener(() => notified++);

    for (var i = 0; i < 3; i++) {
      final strokes = lineOf([two, one, seven]);
      final line = findInkLines(strokes).single;
      await samples.add(line, '217 =', .corrected, strokes: strokes);
      expect(await InkLineReader(samples: samples).read(line, {}), '217 =');
    }
    expect(notified, 3);

    // A new line, and an app that was restarted, without any other reader.
    final again = CalcSamples(() async => folder);
    await again.load();
    expect(again.checkedCount, 3);
    final line = findInkLines(lineOf([seven, two])).single;
    expect(await InkLineReader(samples: again).read(line, {}), '72 =');
  });

  test('an unchecked reading is kept but not learned', () async {
    final folder = Directory.systemTemp.createTempSync('samples');
    addTearDown(() => folder.deleteSync(recursive: true));
    final samples = CalcSamples(() async => folder);
    final strokes = lineOf([two, one]);
    final line = findInkLines(strokes).single;
    await samples.add(line, '21 =', .read, strokes: strokes);
    await samples.add(line, '21 =', .read, strokes: strokes);
    expect(samples.learner.exampleCount, 0);
    expect(samples.textOf(line), isNull);
    final file = File('${folder.path}/calc_samples.jsonl');
    expect(file.readAsLinesSync(), hasLength(1));
    file.writeAsStringSync('{"key": "cut', mode: FileMode.append);
    await CalcSamples(() async => folder).load();
  });
}
