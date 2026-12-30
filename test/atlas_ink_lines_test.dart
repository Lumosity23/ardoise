import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:saber/atlas/calc/calculator.dart';
import 'package:saber/atlas/calc/ink_lines.dart';
import 'package:saber/atlas/calc/ink_reader.dart';

/// Reads each stroke as the text in its id, before the `#`.
class _FakeReader implements InkReader {
  @override
  Future<bool> prepare() async => true;

  @override
  Future<List<String>> read(List<InkStroke> strokes) async => [
    strokes.map((s) => s.id.split('#').first).join(),
  ];
}

var _count = 0;

/// A sign that fills a box, written as one stroke.
InkStroke sign(
  String text,
  double x,
  double y, [
  double w = 18,
  double h = 40,
]) {
  return InkStroke('$text#${_count++}', [
    Offset(x, y),
    Offset(x + w, y + h / 2),
    Offset(x, y + h),
    Offset(x + w, y + h),
  ]);
}

InkStroke bar(double x, double y, [double w = 24]) =>
    InkStroke('-#${_count++}', [Offset(x, y), Offset(x + w, y + 1)]);

List<InkStroke> equals(double x, double y) => [bar(x, y - 6), bar(x, y + 6)];

Future<List<String?>> read(List<InkStroke> strokes) async {
  final reader = InkLineReader(reader: _FakeReader());
  return [
    for (final line in findInkLines(strokes)) await reader.read(line, {'x'}),
  ];
}

void main() {
  test('a simple line that waits for its result', () async {
    final strokes = [
      sign('1', 0, 0), sign('2', 25, 0), sign('+', 52, 10, 20, 20),
      sign('5', 80, 0), ...equals(110, 20), //
    ];
    final lines = findInkLines(strokes);
    expect(lines.single.wantsResult, isTrue);
    expect(lines.single.ids, hasLength(strokes.length));
    expect(await read(strokes), ['12+5 =']);
  });

  test(
    'lines are read from top to bottom, whatever the writing order',
    () async {
      expect(
        await read([
          sign('2', 0, 200), sign('x', 25, 212, 18, 24), ...equals(55, 220), //
          sign('x', 0, 12, 18, 24), ...equals(30, 20), sign('5', 66, 0),
        ]),
        ['x = 5', '2x ='],
      );
    },
  );

  test('a raised digit is a power, not one more digit', () async {
    final text = await read([
      sign('3', 0, 0), sign('2', 20, -12, 10, 18), //
      sign('+', 42, 10, 20, 20), sign('1', 70, 0), ...equals(95, 20),
    ]);
    expect(text, ['3^(2)+1 =']);
    expect(Calculator().evaluate(text.single!).value, 10);
  });

  test('a small raised circle is not guessed', () async {
    expect(
      await read([
        sign('3', 0, 0), sign('0', 25, 0), sign('0', 46, -8, 8, 9), //
        ...equals(70, 20),
      ]),
      [null],
    );
  });

  test('a fraction', () async {
    final text = await read([
      sign('1', 10, -50), sign('4', 32, -50), bar(0, 0, 60), sign('7', 20, 12),
      sign('+', 70, -10, 20, 20), sign('1', 100, -20), ...equals(130, 0), //
    ]);
    expect(text, ['((14)/(7))+1 =']);
    expect(Calculator().evaluate(text.single!).value, 3);
  });

  test('the digit after a comma is not a power', () async {
    expect(
      await read([
        sign('0', 0, 0), sign(',', 24, 32, 6, 22), sign('2', 36, 0), //
        ...equals(66, 20),
      ]),
      ['0,2 ='],
    );
  });

  test('the bottom of a fraction may go past the bar', () async {
    expect(
      await read([
        sign('8', 20, -50), bar(0, 0, 50), //
        sign('1', 4, 12), sign('0', 26, 12), sign('5', 49, 10),
        ...equals(84, 0),
      ]),
      ['((8)/(105)) ='],
    );
  });

  test('a sloping line is read like a level one', () async {
    for (final degrees in [-45, -30, -15, 12, 20, 35, 50]) {
      final angle = degrees * math.pi / 180;
      final strokes = [
        for (final stroke in [
          sign('1', 0, 0), sign('2', 25, 0), sign('+', 52, 10, 20, 20),
          sign('5', 80, 0), ...equals(110, 20), //
        ])
          stroke.turned(angle, const Offset(300, 300)),
      ];
      expect(await read(strokes), ['12+5 ='], reason: '$degrees°');
      final line = findInkLines(strokes).single;
      expect(line.angle, closeTo(angle, 0.12), reason: '$degrees°');
      expect(line.digitHeight, closeTo(40, 8), reason: '$degrees°');
    }
  });

  test('a sloping fraction', () async {
    final strokes = [
      for (final stroke in [
        sign('1', 5, -50), bar(-5, 0, 40), sign('4', 5, 10), //
        sign('+', 50, -10, 20, 20), sign('5', 85, -20), ...equals(120, 0),
      ])
        stroke.turned(0.5, Offset.zero),
    ];
    expect(await read(strokes), ['((1)/(4))+5 =']);
  });

  test('level and sloping lines on the same page', () async {
    final strokes = [
      sign('3', 0, 0),
      sign('+', 25, 10, 20, 20),
      sign('4', 52, 0),
      ...equals(80, 20),
      for (final stroke in [
        sign('6', 0, 300), sign('+', 25, 310, 20, 20), sign('1', 52, 300),
        ...equals(80, 320), //
      ])
        stroke.turned(-0.45, const Offset(0, 320)),
    ];
    expect((await read(strokes)).toSet(), {'3+4 =', '6+1 ='});
  });

  test('large writing, as on a page seen whole', () async {
    final strokes = [
      sign('1', 0, 0, 90, 200), sign('2', 120, 0, 90, 200),
      bar(250, 80, 120), bar(250, 130, 120), //
    ];
    expect(await read(strokes), ['12 =']);
  });

  test('a fraction does not make the digits look taller', () {
    final strokes = [
      sign('1', 5, -50), bar(-5, 0, 40), sign('4', 5, 10),
      ...equals(60, 0), //
    ];
    final line = findInkLines(strokes).single;
    expect(line.bounds.height, greaterThan(90));
    expect(line.digitHeight, 40);
  });

  test('no equals sign, no line', () {
    expect(findInkLines([sign('1', 0, 0), bar(30, 20), sign('2', 60, 0)]), []);
    expect(findInkLines(equals(0, 0)), isEmpty);
    expect(findInkLines([]), isEmpty);
  });

  test('a crossed equals sign is not an equals sign', () {
    final strokes = [
      sign('1', 0, 0), ...equals(30, 20), //
      InkStroke('/', const [Offset(36, 34), Offset(48, 6)]),
    ];
    expect(findInkLines(strokes), isEmpty);
  });

  test('tidies what a reader of words gets wrong', () {
    expect(InkLineReader.tidy('l + 2', {}), '1 + 2');
    expect(InkLineReader.tidy('1O', {}), '10');
    expect(InkLineReader.tidy('3 x 4', {}), '3×4');
    expect(InkLineReader.tidy('3x', {'x'}), '3x');
    expect(InkLineReader.tidy('1 2', {}), '12');
    expect(InkLineReader.tidy('sin(l)', {}), 'sin(1)');
    expect(InkLineReader.tidy('l + 2', {'l'}), 'l + 2');
    expect(InkLineReader.tidy(' ', {}), isNull);
  });
}
