/// The drawing tools (`t.molecule`…) and the scripts that call them.
class const DrawingTools(final Map<String, String> sources) {
  static final _header = RegExp(r'^\s*/\*([\s\S]*?)\*/');
  static final _calls = RegExp(
    r'\bt\s*\.\s*([\p{L}_$][\p{L}\w$]*)',
    unicode: true,
  );

  static String _headerOf(String source) =>
      _header.firstMatch(source)?[1]?.trim() ?? '';

  /// Every teacher is shown these from the start.
  static const _known = {'question', 'corrige'};

  /// A few words for each of the others: what a teacher has to know to choose one.
  String get list => [
    for (final name in sources.keys.toList()..sort())
      if (!_known.contains(name)) 't.$name (${_wordsOf(sources[name]!)})',
  ].join(', ');

  /// `t.x(…) — draws a thing: how, with what` is « draws a thing ».
  static String _wordsOf(String source) =>
      _headerOf(source)
          .split('\n')
          .first
          .split(' — ')
          .last
          .split(RegExp('[:;,(.]'))
          .first
          .trim();

  /// How one is used, null when there's no such tool.
  String? manual(String name) => switch (sources[name]) {
    final source? => _headerOf(source),
    null => null,
  };

  /// The tools [script] calls, after those they need themselves. Their code
  /// stays with the lesson: it will play the same when the tool has changed.
  List<List<String>> usedBy(String script) {
    final used = <String, String>{}, seen = <String>{};
    void look(String code) {
      for (final match in _calls.allMatches(code)) {
        final name = match[1]!, source = sources[name];
        if (source == null || !seen.add(name)) continue;
        look(source.replaceFirst(_header, ''));
        used[name] = source;
      }
    }

    look(script);
    return [
      for (final MapEntry(:key, :value) in used.entries) [key, value],
    ];
  }
}

/// Where LaTeX is written in an ordinary string, in which JavaScript eats the
/// backslashes: `'\frac'` instead of ``L`\frac` ``.
List<String> eatenBackslashes(String code) {
  final found = <String>[];
  final raw = RegExp(r'(\bL|String\.raw)$');
  final command = RegExp(r'^\\([a-zA-Z]{2,}|[,;!{}|])');
  final meant = [
    RegExp(r'^\\(u[0-9a-fA-F]{4}|x[0-9a-fA-F]{2}|n[A-ZÀ-Ý])'),
    RegExp(r'^\\n(?!u\b|e\b|eq|abla|ot|i\b|parallel|mid|exists)'),
  ];
  var i = 0, line = 1;
  while (i < code.length) {
    final letter = code[i];
    if (letter == '\n') {
      line++;
      i++;
    } else if (code.startsWith('//', i) && (i == 0 || code[i - 1] != ':')) {
      final end = code.indexOf('\n', i);
      i = end < 0 ? code.length : end;
    } else if (code.startsWith('/*', i)) {
      final end = code.indexOf('*/', i);
      final next = end < 0 ? code.length : end + 2;
      line += '\n'.allMatches(code.substring(i, next)).length;
      i = next;
    } else if ('\'"`'.contains(letter)) {
      final isRaw = letter == '`' && raw.hasMatch(code.substring(0, i));
      final start = line;
      var j = i + 1;
      while (j < code.length && code[j] != letter) {
        if (code[j] == r'\') {
          final end = j + 20 < code.length ? j + 20 : code.length;
          final match = command.firstMatch(code.substring(j, end))?[0];
          if (!isRaw && match != null && !meant.any((m) => m.hasMatch(match))) {
            found.add('ligne $start : $match');
          }
          j += 2;
        } else {
          if (code[j] == '\n') line++;
          j++;
        }
      }
      i = j + 1;
    } else {
      i++;
    }
  }
  return found;
}
