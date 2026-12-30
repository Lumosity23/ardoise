import 'package:flutter_test/flutter_test.dart';
import 'package:saber/atlas/calc/calculator.dart';
import 'package:saber/atlas/calc/latex_text.dart';

String? last(List<String> lines) {
  final result = Calculator.evaluateAll(lines).last;
  if (result.isNothing) return null;
  final (number, unit) = result.written;
  return '$number $unit'.trim();
}

void main() {
  test('units follow the calculation', () {
    for (final (lines, expected) in [
      (['5 mA × 2 kΩ ='], '10 V'),
      (['5mA × 2kΩ ='], '10 V'),
      (['U = 12 V', 'R = 4,7 kΩ', 'U/R ='], '2,5531914894 mA'),
      (['12 V − 700 mV ='], '11,3 V'),
      (['1/(2π × 1 kΩ × 100 nF) ='], '1,5915494309 kHz'),
      (['√(16 V²) ='], '4 V'),
      (['3 m/s × 2 s ='], '6 m'),
      (['F = 2 kg × 9,81 m/s² ='], '19,62 N'),
      (['2 m × 3 m ='], '6 m²'),
      (['4,7 × 10^3 Ω ='], '4,7 kΩ'),
      (['1600 mA ='], '1,6 A'),
      (['0,25 kg ='], '250 g'),
      (['20 µs ='], '20 µs'),
      (['120 s ='], '120 s'),
      (['0 V ='], '0 V'),
      (['5 V/2 ='], '2,5 V'),
      (['10 N·m ='], '10 J'),
      (['8 mol/L ='], '8000 mol/m³'),
    ]) {
      expect(last(lines), expected, reason: '$lines');
    }
  });

  test('silent when the units make no sense', () {
    for (final lines in [
      ['5 V + 3 A ='],
      ['12 V − 8 ='],
      ['sin(5 V) ='],
      ['2^(3 V) ='],
      ['V ='],
      ['5 V A V 3 ='],
    ]) {
      expect(last(lines), isNull, reason: '$lines');
    }
  });

  test('a variable comes before a unit of the same name', () {
    expect(last(['m = 3', '2m =']), '6');
    expect(last(['V = 5', '2 V =']), '10');
  });

  test('typeset with an upright unit', () {
    expect(Calculator().evaluate('3 m/s² =').latex, r'3\,\mathrm{m/s^{2}}');
  });

  test('rounded where it was struck out', () {
    final result = Calculator().evaluate('10 V / 3 kΩ =');
    expect(result.rounded(2), '3,33');
    expect(result.rounded(0), '3');
    expect(Calculator().evaluate('2,496 =').rounded(2), '2,50');
  });

  test('LaTeX of the reader', () {
    for (final (latex, expected) in [
      (r'\frac{12}{4}+3=', '((12)/(4))+3='),
      (r'\frac12', '((1)/(2))'),
      (r'R_{1}=\sqrt{16}', 'R_1=√(16)'),
      (r'3^{2}\times10^{-6}', '3^(2)×10^(-6)'),
      (r'5k\Omega\cdot2mA=', '5kΩ×2mA='),
      (r'\sin30^{\circ}', 'sin 30°'),
      (r'\int x dx', null),
      (r'\frac{1}{', null),
    ]) {
      expect(calculationFromLatex(latex), expected, reason: latex);
    }
    expect(last([calculationFromLatex(r'\frac{12V}{4k\Omega}=')!]), '3 mA');
    expect(
      last([
        calculationFromLatex(r'R_{1}=2')!,
        calculationFromLatex('R_{1}+1=')!,
      ]),
      '3',
    );
  });
}
