import 'dart:math' as math;

import 'package:saber/atlas/calc/units.dart';

/// What one line of a note gives once calculated.
class CalcResult {
  const new({this.name, this.value, this.latex, this.dimension = noDimension});

  static const nothing = CalcResult();

  /// The variable this line defines, as in `x = 5`.
  final String? name;

  /// The value of the line, or null if there is nothing certain to say. With
  /// units, it's in those of the SI.
  final double? value;

  /// The line as it's written in a book.
  final String? latex;

  final Dimension dimension;

  bool get isNothing => value == null;

  /// The number and its unit, as they're written: `2,5` and `mA`.
  (String, String) get written {
    final (number, unit) = inUsualUnit(value!, dimension);
    return (Calculator.format(number), unit);
  }

  /// The number with only [decimals] of its decimals.
  String rounded(int decimals) => Calculator.format(
    double.parse(inUsualUnit(value!, dimension).$1.toStringAsFixed(decimals)),
    decimals: decimals,
  );
}

/// The smart calculator: evaluates the lines of a note from top to bottom.
/// A line can define a variable, and the lines below it can use it.
///
/// It works offline and never guesses: a line that isn't fully understood
/// gives [CalcResult.nothing] rather than a wrong answer.
class Calculator {
  final Map<String, double> variables = {};
  final Map<String, Dimension> _dimensions = {};

  static List<CalcResult> evaluateAll(Iterable<String> lines) {
    final calculator = Calculator();
    return [for (final line in lines) calculator.evaluate(line)];
  }

  /// Evaluates `expr`, `expr =`, `name = expr` or `name = expr =`.
  CalcResult evaluate(String line) {
    try {
      var parts = line.split('=').map((part) => part.trim()).toList();
      if (parts.length > 1 && parts.last.isEmpty) {
        parts.removeLast();
        // `U = 12 − 8 = 2 × 2 =` asks for the last calculation.
        if (parts.length > 2) parts = [parts.last];
      }
      switch (parts) {
        case [final expression]:
          final term = _calculate(expression);
          return CalcResult(
            value: term.value,
            latex: term.tex,
            dimension: term.dimension,
          );
        case [final name, final expression] when _isVariableName(name):
          // A line that can't be read must not leave an old value behind.
          variables.remove(name);
          final (:value, :tex, bare: _, :dimension) = _calculate(expression);
          variables[name] = value;
          _dimensions[name] = dimension;
          return CalcResult(
            name: name,
            value: value,
            latex: '${_texName(name)} = $tex',
            dimension: dimension,
          );
        default:
          return CalcResult.nothing;
      }
    } on FormatException {
      return CalcResult.nothing;
    }
  }

  static final _timesLetter = RegExp(r'(?<=[\d)²³%]\s*)[xX](?=\s*[\d(])');
  static final _label = RegExp(
    r'^\s*(?:\p{L}[^=:]*:|\p{L}\s*\)|\d+\s*[.)])\s*(?=\S)',
    unicode: true,
  );

  /// [evaluate], for a line of the keyboard: it has no `×`, so `2 x 3 =` says
  /// it with a letter, unless that is a variable. And there may be something
  /// in front, as in `Total : 12 + 5 =` or `a) 12 + 5 =`.
  CalcResult evaluateTyped(String line) {
    final text = line.replaceAllMapped(_timesLetter, (match) {
      final name = RegExp(r'^[xX]\d*').stringMatch(line.substring(match.start));
      final isVariable =
          variables.containsKey(match[0]) || variables.containsKey(name);
      return isVariable ? match[0]! : '×';
    });
    final result = evaluate(text);
    if (!result.isNothing) return result;
    final label = _label.stringMatch(text);
    return label == null ? result : evaluate(text.substring(label.length));
  }

  /// Whether [line] can be understood, without changing any variable.
  bool canEvaluate(String line) {
    final trial = Calculator()
      ..variables.addAll(variables)
      .._dimensions.addAll(_dimensions);
    return !trial.evaluate(line).isNothing;
  }

  _Term _calculate(String expression) {
    final term = _Parser(
      _tokenize(expression, variables),
      variables,
      _dimensions,
    ).parse();
    if (!term.value.isFinite) throw const FormatException('Not finite');
    return term;
  }

  static final _variableName = RegExp(r'^\p{L}[\p{L}\d_]*$', unicode: true);
  static bool _isVariableName(String name) =>
      _variableName.hasMatch(name) &&
      !_functions.containsKey(name) &&
      !_constants.containsKey(name);

  /// Writes a value the way it's written by hand: `0,3` and not
  /// `0.30000000000000004`.
  /// With [decimals], the zeros at the end stay: 2.50 has been rounded there.
  static String format(
    double value, {
    String decimalSeparator = ',',
    int? decimals,
  }) {
    if (decimals != null && value.abs() < 1e12) {
      return value
          .toStringAsFixed(decimals)
          .replaceFirst('.', decimalSeparator)
          .replaceFirst('-', '−');
    }
    if (value == 0) return '0';
    final size = value.abs();
    if (size >= 1e12 || size < 1e-6) {
      var [mantissa, exponent] = value.toStringAsExponential(6).split('e');
      mantissa = _trimZeros(mantissa).replaceFirst('.', decimalSeparator);
      final sign = exponent.startsWith('-') ? '⁻' : '';
      final digits = exponent.replaceAll(RegExp('[+-]'), '');
      final power = digits.split('').map((d) => _superscripts[int.parse(d)]);
      return '${mantissa.replaceFirst('-', '−')} × 10$sign${power.join()}';
    }
    final integerDigits = size < 1 ? 1 : size.toStringAsFixed(0).length;
    final text = value.toStringAsFixed((12 - integerDigits).clamp(0, 10));
    return _trimZeros(text)
        .replaceFirst('.', decimalSeparator)
        .replaceFirst('-', '−');
  }

  static String _trimZeros(String number) => number.contains('.')
      ? number.replaceFirst(RegExp(r'\.?0+$'), '')
      : number;
}

const _superscripts = '⁰¹²³⁴⁵⁶⁷⁸⁹';

const _constants = <String, double>{'π': math.pi, 'pi': math.pi, 'e': math.e};

final _functions = <String, double Function(double)>{
  '√': _squareRoot,
  'sqrt': _squareRoot,
  'sin': math.sin,
  'cos': math.cos,
  'tan': math.tan,
  'arcsin': math.asin,
  'arccos': math.acos,
  'arctan': math.atan,
  'ln': _naturalLog,
  'log': (x) => _naturalLog(x) / math.ln10,
  'exp': math.exp,
  'abs': (x) => x.abs(),
};

double _squareRoot(double x) =>
    x < 0 ? throw const FormatException('Root of a negative') : math.sqrt(x);

double _naturalLog(double x) =>
    x <= 0 ? throw const FormatException('Log of a non-positive') : math.log(x);

enum _Kind { number, name, function, symbol, unit }

typedef _Token = ({_Kind kind, String text});

final _tokenPattern = RegExp(
  r'(?<number>\d+(?:[.,]\d+)?)|(?<word>[\p{L}_][\p{L}\d_]*)|(?<power>[⁻⁰¹²³⁴⁵⁶⁷⁸⁹]+)|(?<symbol>[-+−–×*·⋅÷/:^()\[\]!%°√])',
  unicode: true,
);

List<_Token> _tokenize(String text, Map<String, double> variables) {
  // `1 000` and `1 000 000` are single numbers, `1 2` is unclear.
  text = text.replaceAllMapped(
    RegExp(r'\d{1,3}(?:[ \u00a0\u202f]\d{3})+(?!\d)'),
    (match) => match[0]!.replaceAll(RegExp(r'\s'), ''),
  );
  final tokens = <_Token>[];
  var position = 0;
  while (position < text.length) {
    if (text[position].trim().isEmpty) {
      position++;
      continue;
    }
    final match = _tokenPattern.matchAsPrefix(text, position) as RegExpMatch?;
    if (match == null) throw FormatException('Unknown sign', text, position);
    position = match.end;
    if (match.namedGroup('number') case final number?) {
      tokens.add((kind: .number, text: number.replaceFirst(',', '.')));
    } else if (match.namedGroup('word') case final word?) {
      if (_canBeUnit(tokens) &&
          !variables.containsKey(word) &&
          !_constants.containsKey(word) &&
          unitNamed(word) != null) {
        tokens.add((kind: .unit, text: word));
      } else {
        tokens.addAll(_splitWord(word, variables));
      }
    } else if (match.namedGroup('power') case final power?) {
      final digits = power
          .split('')
          .map((c) => c == '⁻' ? '-' : '${_superscripts.indexOf(c)}')
          .join();
      if (int.tryParse(digits) == null) throw const FormatException('Power');
      tokens.addAll([
        (kind: .symbol, text: '^'),
        (kind: .symbol, text: '('),
        if (digits.startsWith('-')) (kind: .symbol, text: '-'),
        (kind: .number, text: digits.replaceFirst('-', '')),
        (kind: .symbol, text: ')'),
      ]);
    } else {
      tokens.add(switch (match.namedGroup('symbol')!) {
        '√' => (kind: .function, text: '√'),
        '−' || '–' => (kind: .symbol, text: '-'),
        '×' || '·' || '⋅' => (kind: .symbol, text: '*'),
        '÷' || ':' => (kind: .symbol, text: '/'),
        '[' => (kind: .symbol, text: '('),
        ']' => (kind: .symbol, text: ')'),
        final symbol => (kind: .symbol, text: symbol),
      });
    }
  }
  return tokens;
}

/// A unit comes after a number, or after another unit as in `m/s`.
bool _canBeUnit(List<_Token> before) {
  bool isValue(_Token token) =>
      token.kind == .number || (token.kind == .symbol && token.text == ')');
  switch (before.lastOrNull) {
    case null:
      return false;
    case (kind: .unit, text: _):
      return true;
    case (kind: .symbol, text: '/' || '*') when before.length > 1:
      final previous = before[before.length - 2];
      return previous.kind == .unit ||
          // m²/s
          previous.kind == .number &&
              before.length > 3 &&
              before[before.length - 3].text == '^' &&
              before[before.length - 4].kind == .unit ||
          previous.text == ')' &&
              before.any((token) => token.kind == .unit) &&
              before.last.text == '/';
    case final last:
      return isValue(last);
  }
}

/// Reads `xy` as x × y when both are known, and `prix` as one variable.
Iterable<_Token> _splitWord(String word, Map<String, double> variables) {
  _Token? known(String part) {
    if (variables.containsKey(part)) return (kind: .name, text: part);
    if (_functions.containsKey(part)) return (kind: .function, text: part);
    if (_constants.containsKey(part)) return (kind: .name, text: part);
    return null;
  }

  if (known(word) case final token?) return [token];
  for (var length = word.length - 1; length > 0; length--) {
    final start = known(word.substring(0, length));
    if (start == null) continue;
    final rest = word.substring(length);
    // `x2` is not x × 2: it may be an x₂ that was never defined.
    if (RegExp(r'^[\d_]').hasMatch(rest)) continue;
    return [start, ..._splitWord(rest, variables)];
  }
  throw FormatException('Unknown name', word);
}

/// A value and how it's typeset. [bare] is [tex] without its outer brackets,
/// for the places that don't need them, like under a square root.
typedef _Term = ({double value, String tex, String bare, Dimension dimension});

_Term _term(
  double value,
  String tex, {
  String? bare,
  Dimension dimension = noDimension,
}) => (value: value, tex: tex, bare: bare ?? tex, dimension: dimension);

String _texName(String name) => switch (name) {
  'π' || 'pi' => r'\pi ',
  _ when name.length == 1 => name,
  _ => '\\text{${name.replaceAll('_', r'\_')}}',
};

class _Parser {
  new(this.tokens, this.variables, this.dimensions);

  final List<_Token> tokens;
  final Map<String, double> variables;
  final Map<String, Dimension> dimensions;
  var _next = 0;
  var _depth = 0;

  /// Whether the last factor read was a bare percentage, for `200 + 10%`.
  var _wasPercentage = false;
  var _isInExponent = false;

  _Token? get _token => _next < tokens.length ? tokens[_next] : null;

  bool _isSymbol(String symbol) =>
      _token?.kind == .symbol && _token?.text == symbol;

  bool _take(String symbol) {
    if (!_isSymbol(symbol)) return false;
    _next++;
    return true;
  }

  _Term parse() {
    final term = _sum();
    if (_token != null) throw const FormatException('Unexpected end');
    return term;
  }

  _Term _sum() {
    if (++_depth > 100) throw const FormatException('Too deep');
    var left = _product();
    while (_isSymbol('+') || _isSymbol('-')) {
      final sign = tokens[_next++].text;
      final start = _next;
      final right = _product();
      // Only a lone percentage applies to what's before it.
      final isPercentage = _wasPercentage && _next == start + 2;
      final amount = isPercentage ? left.value * right.value : right.value;
      // Volts and amperes don't add up; 0 is 0 in every unit.
      if (!isPercentage && left.dimension != right.dimension) {
        throw const FormatException('Different units');
      }
      left = _term(
        sign == '+' ? left.value + amount : left.value - amount,
        '${left.tex} $sign ${right.tex}',
        dimension: left.dimension,
      );
    }
    _depth--;
    return left;
  }

  _Term _product() {
    var left = _signed();
    while (true) {
      if (_take('*')) {
        final right = _signed();
        left = _term(
          left.value * right.value,
          '${left.tex} \\times ${right.tex}',
          dimension: left.dimension.times(right.dimension),
        );
      } else if (_take('/')) {
        final right = _signed();
        if (right.value == 0) throw const FormatException('Division by zero');
        left = _term(
          left.value / right.value,
          '\\frac{${left.bare}}{${right.bare}}',
          dimension: left.dimension.times(right.dimension, -1),
        );
      } else if (_isSymbol('(') ||
          _token?.kind == .name ||
          _token?.kind == .function) {
        final right = _power(); // 2x, 3(x + 1), 2√3
        left = _term(
          left.value * right.value,
          '${left.tex} ${right.tex}',
          dimension: left.dimension.times(right.dimension),
        );
      } else {
        // `3 4` is not a product, most likely a misread digit.
        if (_token?.kind == .number) throw const FormatException('Two numbers');
        return left;
      }
    }
  }

  _Term _signed() {
    if (++_depth > 100) throw const FormatException('Too deep');
    final _Term term;
    if (_take('-')) {
      final positive = _signed();
      term = _term(
        -positive.value,
        '-${positive.tex}',
        dimension: positive.dimension,
      );
    } else if (_take('+')) {
      term = _signed();
    } else {
      final number = _power();
      // In 10³ Ω the unit isn't part of the exponent.
      term = _token?.kind == .unit && !_isInExponent
          ? _withUnit(number)
          : number;
    }
    _depth--;
    return term;
  }

  _Term _power() {
    final base = _postfix();
    if (!_take('^')) return base;
    final wasInExponent = _isInExponent;
    _isInExponent = true;
    final exponent = _signed();
    _isInExponent = wasInExponent;
    if (!exponent.dimension.isNone) throw const FormatException('Power');
    if (base.value == 0 && exponent.value <= 0) {
      throw const FormatException('0 to the 0');
    }
    return _term(
      math.pow(base.value, exponent.value).toDouble(),
      '{${base.tex}}^{${exponent.bare}}',
      dimension: _raised(base.dimension, exponent.value),
    );
  }

  static Dimension _raised(Dimension dimension, double power) {
    if (dimension.isNone) return dimension;
    final (m, kg, s, a, k, mol) = dimension.raised(power);
    return (
      cleanPower(m),
      cleanPower(kg),
      cleanPower(s),
      cleanPower(a),
      cleanPower(k),
      cleanPower(mol),
    );
  }

  /// `5 mA`, `3 m/s²`: the units belong to the number before them.
  _Term _withUnit(_Term number) {
    if (!number.dimension.isNone) throw const FormatException('Two units');
    var value = number.value;
    var dimension = noDimension;
    final names = StringBuffer();
    var direction = 1.0;
    while (_token?.kind == .unit) {
      final unit = unitNamed(tokens[_next++].text)!;
      var power = direction;
      names.write(unit.name);
      if (_take('^')) {
        final exponent = _unitPower();
        power *= exponent;
        names.write('^{${_whole(exponent)}}');
      }
      value *= math.pow(unit.size, power);
      dimension = dimension.times(unit.dimension, power);
      final after = _next + 1 < tokens.length ? tokens[_next + 1] : null;
      if (after?.kind == .unit && (_isSymbol('/') || _isSymbol('*'))) {
        final sign = tokens[_next++].text;
        direction = sign == '/' ? -1 : 1;
        names.write(sign == '/' ? '/' : r'\cdot ');
      } else if (_token?.kind == .unit) {
        names.write(r'\,');
      }
    }
    return _term(
      value,
      '${number.tex}\\,\\mathrm{$names}',
      dimension: dimension,
    );
  }

  static String _whole(double value) =>
      value == value.roundToDouble() ? '${value.round()}' : '$value';

  double _unitPower() {
    final inBrackets = _take('(');
    final sign = _take('-') ? -1 : 1;
    final token = _token;
    if (token?.kind != .number) throw const FormatException('Power of a unit');
    _next++;
    if (inBrackets && !_take(')')) throw const FormatException('Bracket');
    return sign * double.parse(token!.text);
  }

  _Term _postfix() {
    var term = _atom();
    _wasPercentage = false;
    while (true) {
      final value = term.value;
      if (!term.dimension.isNone) return term;
      if (_take('!')) {
        if (value < 0 || value > 170 || value != value.roundToDouble()) {
          throw const FormatException('Factorial');
        }
        var product = 1.0;
        for (var i = 2; i <= value; i++) {
          product *= i;
        }
        term = _term(product, '${term.tex}!');
      } else if (_take('%')) {
        term = _term(value / 100, '${term.tex}\\%');
        _wasPercentage = true;
      } else if (_take('°')) {
        term = _term(value * math.pi / 180, '${term.tex}^{\\circ}');
      } else {
        return term;
      }
    }
  }

  _Term _atom() {
    final token = _token;
    if (token == null) throw const FormatException('Unfinished');
    _next++;
    switch (token.kind) {
      case .number:
        return _term(
          double.parse(token.text),
          token.text.replaceFirst('.', '{,}'),
        );
      case .name:
        return _term(
          variables[token.text] ?? _constants[token.text]!,
          _texName(token.text),
          dimension: dimensions[token.text] ?? noDimension,
        );
      case .unit:
        throw const FormatException('Unit without a number');
      case .function:
        // Without brackets, `sin 2x` is unclear, `sin x` and `√9` aren't.
        final inBrackets = _isSymbol('(');
        final inside = inBrackets ? _atom() : _postfix();
        if (!inBrackets &&
            token.text != '√' &&
            (_token?.kind == .name || _token?.kind == .function)) {
          throw const FormatException('Brackets needed');
        }
        final isRoot = token.text == '√' || token.text == 'sqrt';
        if (!inside.dimension.isNone && !isRoot && token.text != 'abs') {
          throw const FormatException('Function of a unit');
        }
        return _term(
          _functions[token.text]!(inside.value),
          switch (token.text) {
            '√' || 'sqrt' => '\\sqrt{${inside.bare}}',
            'abs' => '\\left|${inside.bare}\\right|',
            final name => '\\$name ${inside.tex}',
          },
          dimension: isRoot ? _raised(inside.dimension, .5) : inside.dimension,
        );
      case .symbol:
        if (token.text != '(') throw const FormatException('Misplaced sign');
        final inside = _sum();
        if (!_take(')')) throw const FormatException('Missing bracket');
        return _term(
          inside.value,
          '\\left(${inside.tex}\\right)',
          bare: inside.tex,
          dimension: inside.dimension,
        );
    }
  }
}
