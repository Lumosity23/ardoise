/// Turns the LaTeX of a handwriting reader into text for the calculator, or
/// null if there's something in it that isn't a calculation.
String? calculationFromLatex(String latex) {
  try {
    return _Latex(latex).sequence().trim();
  } on FormatException {
    return null;
  }
}

class _Latex {
  new(this.source);
  final String source;
  var _at = 0;

  static const _signs = {
    'times': '×', 'cdot': '×', 'ast': '×', 'div': '÷', 'pi': 'π', //
    'lbrack': '(', 'rbrack': ')', '{': '(', '}': ')', '%': '%', 'left': '',
    'right': '', ',': ' ', ' ': ' ', 'quad': ' ', 'colon': '÷',
    'Omega': 'Ω', 'mu': 'µ', 'alpha': 'α', 'beta': 'β', 'gamma': 'γ',
    'delta': 'δ', 'Delta': 'Δ', 'epsilon': 'ε', 'varepsilon': 'ε',
    'eta': 'η', 'theta': 'θ', 'lambda': 'λ', 'rho': 'ρ', 'sigma': 'σ',
    'tau': 'τ', 'phi': 'φ', 'varphi': 'φ', 'Phi': 'Φ', 'omega': 'ω',
  };
  static const _functions = {
    'sin', 'cos', 'tan', 'arcsin', 'arccos', 'arctan', 'ln', 'log', 'exp', //
  };

  bool get _isAtEnd => _at >= source.length;

  /// Everything up to [end], or the end of the text.
  String sequence([String? end]) {
    final text = StringBuffer();
    while (!_isAtEnd) {
      if (source[_at] == end) return text.toString();
      text.write(_item());
    }
    if (end != null) throw const FormatException('Unfinished');
    return text.toString();
  }

  String _item() {
    final sign = source[_at];
    switch (sign) {
      case r'\':
        return _command();
      case '{':
        return _argument();
      case '^':
        _at++;
        if (source.startsWith(RegExp(r'\{?\\circ\}?'), _at)) {
          _argument();
          return '°';
        }
        return '^(${_argument()})';
      case '_':
        _at++;
        final name = _argument().replaceAll(' ', '');
        if (!RegExp(r'^[\p{L}\d]+$', unicode: true).hasMatch(name)) {
          throw const FormatException('Subscript');
        }
        return '_$name';
      case '}' || '&' || '~' || r'$':
        throw const FormatException('Misplaced');
      case '|':
        throw const FormatException('Absolute value');
      default:
        _at++;
        return sign;
    }
  }

  /// What is between braces, or the next sign alone: `\frac12`.
  String _argument() {
    while (!_isAtEnd && source[_at] == ' ') {
      _at++;
    }
    if (_isAtEnd) throw const FormatException('Unfinished');
    if (source[_at] != '{') return _item();
    _at++;
    final inside = sequence('}');
    _at++;
    return inside;
  }

  String _command() {
    final name = RegExp(r'[a-zA-Z]+|.').matchAsPrefix(source, ++_at)?[0];
    if (name == null) throw const FormatException('Unfinished');
    _at += name.length;
    if (_functions.contains(name)) return ' $name ';
    switch (name) {
      case 'circ':
        return '°';
      case 'frac':
        return '((${_argument()})/(${_argument()}))';
      case 'sqrt':
        if (!_isAtEnd && source[_at] == '[') {
          _at++;
          final root = sequence(']');
          _at++;
          return '((${_argument()})^(1/($root)))';
        }
        return '√(${_argument()})';
      case 'text' || 'mathrm':
        return _argument();
      default:
        return _signs[name] ?? (throw FormatException('Unknown', name));
    }
  }
}
