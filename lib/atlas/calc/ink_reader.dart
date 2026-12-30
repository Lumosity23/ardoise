import 'package:logging/logging.dart';
import 'package:saber/atlas/calc/calculator.dart';
import 'package:saber/atlas/calc/ink_lines.dart';
import 'package:saber/atlas/calc/inktex/local_reader.dart';
import 'package:saber/atlas/calc/latex_text.dart';
import 'package:saber/atlas/calc/samples.dart';
import 'package:saber/atlas/hall/ardoise_hall.dart';

/// Reads a few strokes as text; the most likely reading comes first.
abstract class InkReader {
  /// A quick reader of numbers. There is none: a [FormulaReader] reads them all.
  static InkReader? instance;

  /// Reads words rather than calculations. Without it, what is written after a
  /// box is shown as it was written.
  static InkReader? words;

  /// Whether handwriting can be read now. May start a download.
  Future<bool> prepare();
  Future<List<String>> read(List<InkStroke> strokes);
}

/// Reads a whole calculation at once, with its fractions, roots and units.
///
/// It's slower than [InkReader], but understands how signs are laid out.
abstract class FormulaReader {
  static FormulaReader? instance = LocalFormulaReader(
    server: ServerFormulaReader(),
  );

  /// What [strokes] say, for the [Calculator], or null if it isn't certain.
  Future<String?> read(List<InkStroke> strokes);

  /// Whether [strokes] were read before, so that it takes no time to say it.
  Future<bool> knows(List<InkStroke> strokes);
}

/// The model runs on the user's own server, and needs the network.
class ServerFormulaReader implements FormulaReader {
  static final log = Logger('ServerFormulaReader');
  final _cache = <String, String?>{};

  /// Without network, a pause before trying again.
  DateTime? _quietUntil;

  static String _keyOf(List<InkStroke> strokes) =>
      strokes.map((stroke) => stroke.id).join(' ');

  @override
  Future<bool> knows(List<InkStroke> strokes) async =>
      _cache.containsKey(_keyOf(strokes));

  @override
  Future<String?> read(List<InkStroke> strokes) async {
    final hall = ArdoiseHall.instance;
    if (!hall.isPaired || hall.isOnComputer) return null;
    final key = _keyOf(strokes);
    if (_cache.containsKey(key)) return _cache[key];
    if (_quietUntil?.isAfter(DateTime.now()) ?? false) return null;
    try {
      final reply = await hall.call(
        '/lire',
        body: {
          'traits': [
            for (final stroke in strokes)
              [
                for (final point in stroke.points) ...[
                  (point.dx * 10).roundToDouble() / 10,
                  (point.dy * 10).roundToDouble() / 10,
                ],
              ],
          ],
        },
      );
      final isSure =
          (reply['confiance'] as num) > .85 && (reply['pire'] as num) > .45;
      return _cache[key] = isSure
          ? calculationFromLatex(reply['latex'] as String)
          : null;
    } on ArdoiseException catch (error) {
      log.info('Not read: $error');
      _quietUntil = DateTime.now().add(const Duration(minutes: 1));
      return null;
    }
  }
}

/// Turns handwritten lines into text the [Calculator] understands.
///
/// What the user said comes first, then what was learned from their writing,
/// then the general [reader], if there is one on this device.
class InkLineReader {
  new({this.reader, this.samples});

  final InkReader? reader;
  final CalcSamples? samples;
  final _cache = <String, String>{};

  /// The text of [line], or null if a part can't be read with certainty.
  Future<String?> read(InkLine line, Set<String> variables) async {
    if (samples?.textOf(line) case final text?) return text;
    var sides = line.sides;
    // Only the last calculation of `U = 12 − 8 = 2 × 2 =` matters.
    if (line.wantsResult && sides.length > 3) {
      sides = sides.sublist(sides.length - 2);
    }
    final texts = <String>[];
    for (final side in sides) {
      final text = await _readParts(side, variables);
      if (text == null) return null;
      texts.add(text);
    }
    return texts.join(' = ').trim();
  }

  Future<String?> _readParts(List<InkPart> parts, Set<String> variables) async {
    final text = StringBuffer();
    for (final part in parts) {
      switch (part) {
        case InkWord(:final signs):
          final word = await _readSigns(signs, variables);
          if (word == null) return null;
          text.write(word);
        case InkPower(:final signs):
          final power = await _readSigns(signs, variables);
          // A small raised circle is a degree sign or a zero: don't choose.
          if (power == null || power == '0') return null;
          text.write('^($power)');
        case InkFraction(:final numerator, :final denominator):
          final top = await _readParts(numerator, variables);
          final bottom = await _readParts(denominator, variables);
          if (top == null || bottom == null) return null;
          text.write('(($top)/($bottom))');
      }
    }
    return text.toString();
  }

  Future<String?> _readSigns(
    List<List<InkStroke>> signs,
    Set<String> variables,
  ) async {
    if (samples?.learner.read(signs) case final learned?) {
      return tidy(learned, variables);
    }
    final reader = this.reader;
    if (reader == null) return null;
    final strokes = [for (final sign in signs) ...sign];
    final key = strokes.map((s) => s.id).join(' ');
    if (!_cache.containsKey(key)) {
      if (!await reader.prepare()) return null;
      final candidates = await reader.read(strokes);
      if (candidates.isEmpty) return null;
      _cache[key] = candidates.first;
    }
    return tidy(_cache[key]!, variables);
  }

  /// Fixes what a reader of words gets wrong in a calculation.
  static String? tidy(String text, Set<String> variables) {
    text = text.trim().replaceAll(RegExp(r'\s+'), ' ');
    // Letters that look like digits, but only right next to a digit or a sign.
    text = text.replaceAllMapped(
      RegExp(r'(?<![\p{L}])[lI|](?![\p{L}])', unicode: true),
      (match) => variables.contains(match[0]) ? match[0]! : '1',
    );
    text = text.replaceAllMapped(
      RegExp(r'(?<=[\d.,])[oO](?![\p{L}])', unicode: true),
      (match) => variables.contains(match[0]) ? match[0]! : '0',
    );
    // An x between two numbers is a multiplication sign.
    text = text.replaceAllMapped(
      RegExp(r'(?<=[\d)])\s*[xX*]\s*(?=[\d(])'),
      (match) => '×',
    );
    // Digits written apart are one number: `1 2` was written `12`.
    text = text.replaceAll(RegExp(r'(?<=\d)\s+(?=\d)'), '');
    return text.isEmpty ? null : text;
  }
}
