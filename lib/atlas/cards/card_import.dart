import 'dart:convert';

/// What is written on a card.
typedef CardText = ({String question, String answer, String? hint});

/// Reads the cards of a list, one a line: `question [tab] answer`, as Quizlet
/// and Anki write them, or with `::`, `;` or `,` between the two. A third
/// column is a hint, but for Anki, which puts tags there.
///
/// Lines that aren't cards are left out.
List<CardText> readCards(String source) {
  var text = source.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
  if (text.startsWith('\u{feff}')) text = text.substring(1);

  // Anki begins with what it wrote: `#separator:tab`, `#tags column:3`…
  String? between;
  final aside = <int>{};
  var isAnki = false;
  while (text.startsWith('#')) {
    final end = text.indexOf('\n');
    final line = end < 0 ? text : text.substring(0, end);
    final match = _header.firstMatch(line);
    if (match == null) break;
    isAnki = true;
    final value = match[2]!.trim();
    if (match[1] == 'separator') {
      between = _separators[value.toLowerCase()] ?? value;
    } else if (match[1]!.endsWith('column')) {
      if (int.tryParse(value) case final column?) aside.add(column - 1);
    }
    text = end < 0 ? '' : text.substring(end + 1);
  }

  between ??= _separatorOf(text);
  if (between == null) return const [];
  final cards = <CardText>[];
  for (final row in _rowsOf(text, between)) {
    final columns = [
      for (final (i, column) in row.indexed)
        if (!aside.contains(i)) _clean(column),
    ];
    if (columns.length < 2 || columns[0].isEmpty || columns[1].isEmpty) {
      continue;
    }
    final hint = isAnki ? null : columns.elementAtOrNull(2);
    cards.add((
      question: columns[0],
      answer: columns[1],
      hint: hint == null || hint.isEmpty ? null : hint,
    ));
  }
  return cards;
}

/// The text of a file, whatever wrote it.
String readCardFile(List<int> bytes) {
  try {
    return utf8.decode(bytes);
  } on FormatException {
    return latin1.decode(bytes); // Excel, on Windows
  }
}

final _header = RegExp(
  '^#(separator|html|columns|notetype|deck|tags|guid'
  r'|(?:notetype|deck|tags|guid) column):(.*)$',
);
const _separators = {
  'tab': '\t',
  'comma': ',',
  'semicolon': ';',
  'pipe': '|',
  'colon': ':',
  'space': ' ',
};

/// The one that is in most lines. A comma may be part of a sentence: it only
/// counts when each line has one.
String? _separatorOf(String text) {
  final lines = text.split('\n').where((line) => line.trim().isNotEmpty);
  if (lines.isEmpty) return null;
  for (final one in const ['\t', '::', ';']) {
    final having = lines.where((line) => line.contains(one)).length;
    if (having * 2 > lines.length) return one;
  }
  return lines.every((line) => line.contains(',')) ? ',' : null;
}

/// The columns of each line. Between quotes, a separator, a new line or a
/// doubled quote is part of the text.
Iterable<List<String>> _rowsOf(String text, String between) sync* {
  var row = <String>[];
  final column = StringBuffer();
  var isQuoted = false, isStart = true;
  for (var i = 0; i < text.length; i++) {
    final letter = text[i];
    if (isQuoted) {
      if (letter != '"') {
        column.write(letter);
      } else if (i + 1 < text.length && text[i + 1] == '"') {
        column.write('"');
        i++;
      } else {
        isQuoted = false;
      }
    } else if (letter == '"' && isStart && _closes(text, i, between)) {
      isQuoted = true;
      isStart = false;
    } else if (letter == '\n') {
      yield row..add(column.toString());
      row = [];
      column.clear();
      isStart = true;
    } else if (text.startsWith(between, i)) {
      row.add(column.toString());
      column.clear();
      i += between.length - 1;
      isStart = true;
    } else {
      column.write(letter);
      if (letter != ' ') isStart = false;
    }
  }
  if (row.isNotEmpty || column.isNotEmpty) yield row..add(column.toString());
}

/// Whether the quote at [start] ends right before a separator or a line: else
/// it's only a word between quotes.
bool _closes(String text, int start, String between) {
  for (var i = start + 1; i < text.length; i++) {
    if (text[i] != '"') continue;
    if (i + 1 < text.length && text[i + 1] == '"') {
      i++;
      continue;
    }
    final rest = i + 1;
    return rest == text.length ||
        text[rest] == '\n' ||
        text.startsWith(between, rest);
  }
  return false;
}

final _formula = RegExp(
  r'\[\$\$?\]([\s\S]+?)\[/\$\$?\]|\\\(([\s\S]+?)\\\)|\\\[([\s\S]+?)\\\]'
  r'|\$\$([\s\S]+?)\$\$',
);
final _newLine = RegExp(r'<br\s*/?>|</(?:div|p|li)>', caseSensitive: false);
// `a < b` isn't a tag
final _tag = RegExp(r'</?[a-zA-Z][^<>]*>');
const _entities = {
  '&nbsp;': ' ',
  '&lt;': '<',
  '&gt;': '>',
  '&quot;': '"',
  '&#39;': "'",
  '&amp;': '&',
};

/// Without what only Anki knows: tags of a page, sounds, other formula marks.
String _clean(String text) {
  var clean = text
      .replaceAll(_newLine, '\n')
      .replaceAll(_tag, '')
      .replaceAll(RegExp(r'\[sound:[^\]]*\]'), '');
  for (final MapEntry(:key, :value) in _entities.entries) {
    clean = clean.replaceAll(key, value);
  }
  return clean
      .replaceAllMapped(
        _formula,
        (m) => '\$${(m[1] ?? m[2] ?? m[3] ?? m[4])!.trim()}\$',
      )
      .replaceAll(RegExp(r'[ \t]+'), ' ')
      .replaceAll(RegExp(r' ?\n\s*'), '\n')
      .trim();
}
