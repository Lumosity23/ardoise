import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:saber/atlas/calc/calculator.dart';

void main() {
  double? value(String line) => Calculator().evaluate(line).value;
  String? shown(String line) => switch (value(line)) {
    null => null,
    final v => Calculator.format(v),
  };

  test('priorities, signs and powers', () {
    expect(value('2 + 3 × 4 ='), 14);
    expect(value('(2 + 3) × 4 ='), 20);
    expect(value('-2² ='), -4);
    expect(value('(-2)² ='), 4);
    expect(value('2^3^2 ='), 512);
    expect(value('2⁻¹ ='), 0.5);
    expect(value('10 − 4 − 3 ='), 3);
    expect(value('12 ÷ 4 : 3 ='), 1);
    expect(value('5! ='), 120);
    expect(value('2 × -3 ='), -6);
  });

  test('numbers are written like by hand', () {
    expect(shown('0,1 + 0,2 ='), '0,3');
    expect(shown('1/3 ='), '0,3333333333');
    expect(shown('1 000 × 2,5 ='), '2500');
    expect(shown('3 - 5 ='), '−2');
    expect(shown('10^15 ='), '1 × 10¹⁵');
    expect(shown('2,5/10^9 ='), '2,5 × 10⁻⁹');
    expect(shown('100 × 10 ='), '1000');
  });

  test('functions and constants', () {
    expect(value('√16 + 1 ='), 5);
    expect(value('√(9 + 16) ='), 5);
    expect(value('sin(30°) ='), closeTo(0.5, 1e-12));
    expect(value('cos(π) ='), -1);
    expect(value('ln(e) ='), 1);
    expect(value('log(1000) ='), closeTo(3, 1e-12));
    expect(value('2π ='), closeTo(2 * math.pi, 1e-12));
  });

  test('percentages apply to what is before them', () {
    expect(value('200 + 10% ='), closeTo(220, 1e-9));
    expect(value('200 − 10% ='), closeTo(180, 1e-9));
    expect(value('200 × 10% ='), closeTo(20, 1e-9));
    expect(value('50% ='), 0.5);
    expect(value('100 + 2 × 10% ='), closeTo(100.2, 1e-9));
  });

  test('a chain of equalities asks for the last calculation', () {
    expect(value('U = 12 - 8 = 2 × 2,5 ='), 5);
  });

  test('typeset like in a book', () {
    String? tex(String line) =>
        Calculator.evaluateAll(['x = 2', line])[1].latex;
    expect(tex('2,5 × 3 ='), r'2{,}5 \times 3');
    expect(tex('(1 + x)/(2x) ='), r'\frac{1 + x}{2 x}');
    expect(tex('√(9 + 16) ='), r'\sqrt{9 + 16}');
    expect(tex('3² ='), '{3}^{2}');
    expect(tex('y = sin(30°)'), r'y = \sin \left(30^{\circ}\right)');
    expect(tex('1/0 ='), isNull);
  });

  test('variables flow down the page', () {
    final results = Calculator.evaluateAll([
      'x = 5',
      'y = 2x + 1',
      'xy =',
      'prix = 12,5',
      '3prix =',
      'x = 1',
      'x + y =',
    ]);
    expect(results.map((r) => r.value), [5, 11, 55, 12.5, 37.5, 1, 12]);
    expect(results[1].name, 'y');
  });

  test('a line that became unreadable forgets its variable', () {
    final results = Calculator.evaluateAll(['x = 5', 'x = 5 +', '2x =']);
    expect(results.last.isNothing, isTrue);
  });

  test('stays silent rather than guess', () {
    for (final line in [
      '',
      '=',
      'bonjour',
      '2 +',
      '(2 + 3',
      '2 3 =',
      '1/0 =',
      '√(-4) =',
      '0^0 =',
      'ln(0) =',
      'x + 1 =',
      'sin 2π =',
      '2 = 2',
      'a = b = 3',
      '3,5! =',
      '171! =',
      '10^400 =',
      '×3 =',
      '2 # 3 =',
      'x2 =',
      '${'(' * 5000}1',
      '${'-' * 5000}1',
    ]) {
      expect(value(line), isNull, reason: line.length > 40 ? 'deep' : line);
    }
  });

  test('what is typed has no × and may have words in front', () {
    String? typed(String line, [Calculator? calculator]) {
      final result = (calculator ?? Calculator()).evaluateTyped(line);
      return result.isNothing ? null : result.written.$1;
    }

    expect(typed('2x3='), '6');
    expect(typed('12,5 x 4 ='), '50');
    expect(typed('2X(3+1)='), '8');
    expect(typed('2x3x4='), '24');
    expect(typed('Total : 12+5='), '17');
    expect(typed('a) 12 + 5 ='), '17');
    expect(typed('1. 12+5='), '17');
    expect(typed('10:4='), '2,5');
    expect(typed('aire = 2x3'), '6');
    // x is a variable here
    final calculator = Calculator()..evaluateTyped('x = 5');
    expect(typed('2x(3+1)=', calculator), '40');
    expect(typed('2x=', calculator), '10');
    // still nothing when it isn't clear
    expect(typed('3x='), null);
    expect(typed('Exercice 3 : la suite ='), null);
  });
}
