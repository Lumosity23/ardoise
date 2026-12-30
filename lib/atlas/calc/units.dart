/// What a value measures, as powers of metre, kilogram, second, ampere,
/// kelvin and mole.
typedef Dimension = (
  double m,
  double kg,
  double s,
  double a,
  double k,
  double mol,
);

const Dimension noDimension = (0, 0, 0, 0, 0, 0);

extension DimensionMath on Dimension {
  bool get isNone => this == noDimension;

  Dimension times(Dimension o, [double power = 1]) => (
    $1 + o.$1 * power,
    $2 + o.$2 * power,
    $3 + o.$3 * power,
    $4 + o.$4 * power,
    $5 + o.$5 * power,
    $6 + o.$6 * power,
  );

  Dimension raised(double power) => noDimension.times(this, power);
}

/// The units one meets in class. The gram and the litre are here too, but
/// results are never written with them.
const _units = <String, (double, Dimension)>{
  'm': (1, (1, 0, 0, 0, 0, 0)),
  'g': (1e-3, (0, 1, 0, 0, 0, 0)),
  's': (1, (0, 0, 1, 0, 0, 0)),
  'A': (1, (0, 0, 0, 1, 0, 0)),
  'K': (1, (0, 0, 0, 0, 1, 0)),
  'mol': (1, (0, 0, 0, 0, 0, 1)),
  'V': (1, (2, 1, -3, -1, 0, 0)),
  'Ω': (1, (2, 1, -3, -2, 0, 0)),
  'W': (1, (2, 1, -3, 0, 0, 0)),
  'J': (1, (2, 1, -2, 0, 0, 0)),
  'N': (1, (1, 1, -2, 0, 0, 0)),
  'Pa': (1, (-1, 1, -2, 0, 0, 0)),
  'C': (1, (0, 0, 1, 1, 0, 0)),
  'F': (1, (-2, -1, 4, 2, 0, 0)),
  'H': (1, (2, 1, -2, -2, 0, 0)),
  'Hz': (1, (0, 0, -1, 0, 0, 0)),
  'T': (1, (0, 1, -2, -1, 0, 0)),
  'Wb': (1, (2, 1, -2, -1, 0, 0)),
  'S': (1, (-2, -1, 3, 2, 0, 0)),
  'L': (1e-3, (3, 0, 0, 0, 0, 0)),
  'min': (60, (0, 0, 1, 0, 0, 0)),
  'h': (3600, (0, 0, 1, 0, 0, 0)),
  'bar': (1e5, (-1, 1, -2, 0, 0, 0)),
  'eV': (1.602176634e-19, (2, 1, -2, 0, 0, 0)),
};

const _prefixes = <String, double>{
  'p': 1e-12,
  'n': 1e-9,
  'µ': 1e-6,
  'μ': 1e-6,
  'u': 1e-6,
  'm': 1e-3,
  'c': 1e-2,
  'd': 1e-1,
  'k': 1e3,
  'M': 1e6,
  'G': 1e9,
};

typedef Unit = ({String name, double size, Dimension dimension});

/// The unit written [text], like `mA`, or null.
Unit? unitNamed(String text) {
  text = text.replaceAll('\u2126', 'Ω').replaceAll('ohm', 'Ω');
  if (_units[text] case (final size, final dimension)?) {
    return (name: text, size: size, dimension: dimension);
  }
  if (text.length < 2) return null;
  final prefix = _prefixes[text[0]], unit = _units[text.substring(1)];
  if (prefix == null || unit == null) return null;
  if (const {'min', 'h', 'bar'}.contains(text.substring(1))) return null;
  final name =
      '${text[0] == 'u' || text[0] == 'μ' ? 'µ' : text[0]}'
      '${text.substring(1)}';
  return (name: name, size: prefix * unit.$1, dimension: unit.$2);
}

/// The names results are given, the usual one first.
const _named = [
  'V', 'A', 'Ω', 'W', 'J', 'N', 'Pa', 'C', 'F', 'H', 'Hz', 'T', 'Wb', 'S', //
  'm', 's', 'K', 'mol',
];

/// [value] in the unit one would write: 0.002 A is `(2, 'mA')`.
(double, String) inUsualUnit(double value, Dimension dimension) {
  if (dimension.isNone) return (value, '');
  for (final name in _named) {
    if (_units[name]!.$2 != dimension) continue;
    if (name == 'K' || value == 0) return (value, name);
    final size = value.abs();
    // no kiloseconds
    final prefixes = name == 's'
        ? const ['', 'm', 'µ', 'n', 'p']
        : const ['G', 'M', 'k', '', 'm', 'µ', 'n', 'p'];
    for (final prefix in prefixes) {
      final scale = prefix.isEmpty ? 1.0 : _prefixes[prefix]!;
      // 0.9999999 of a unit is one, badly rounded.
      if (size / scale >= 1 - 1e-9) return (value / scale, '$prefix$name');
    }
    return (value, name);
  }
  if (dimension == _units['g']!.$2) {
    return value.abs() < 1 && value != 0 ? (value * 1000, 'g') : (value, 'kg');
  }
  final (m, kg, s, a, k, mol) = dimension;
  String part(String name, double power) =>
      power.abs() == 1 ? name : '$name${_superscript(power.abs())}';
  final powers = {'kg': kg, 'm': m, 's': s, 'A': a, 'K': k, 'mol': mol};
  final above = [
    for (final MapEntry(key: name, value: power) in powers.entries)
      if (power > 0) part(name, power),
  ];
  final below = [
    for (final MapEntry(key: name, value: power) in powers.entries)
      if (power < 0) part(name, power),
  ];
  final top = above.isEmpty ? '1' : above.join('·');
  return (
    value,
    switch (below.length) {
      0 => top,
      1 => '$top/${below.single}',
      _ => '$top/(${below.join('·')})',
    },
  );
}

String _superscript(double power) {
  if (power == power.roundToDouble()) {
    return '${power.round()}'
        .split('')
        .map((digit) => '⁰¹²³⁴⁵⁶⁷⁸⁹'[int.parse(digit)])
        .join();
  }
  return '^$power';
}

/// Close enough to be the same power after a square root.
double cleanPower(double power) {
  final halves = (power * 2).round() / 2;
  if ((power - halves).abs() > 1e-9) {
    throw const FormatException('Power of a unit');
  }
  return halves;
}
