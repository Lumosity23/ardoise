import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:logging/logging.dart';
import 'package:path_provider/path_provider.dart';
import 'package:saber/atlas/calc/ink_lines.dart';
import 'package:saber/atlas/calc/sign_learner.dart';

/// Where the text of a sample comes from.
enum SampleSource {
  /// Read by the app, nobody checked: useful later, never learned from.
  read,

  /// The user said the reading was right.
  confirmed,

  /// The user typed what they wrote.
  corrected,
}

/// The handwritten calculations and what they say, kept to learn from.
///
/// The file has one JSON object per line, the last one wins for the same
/// strokes. It stays in the app's private folder.
class CalcSamples extends ChangeNotifier {
  new(this._directory);

  static final instance = CalcSamples(getApplicationSupportDirectory);
  static final log = Logger('CalcSamples');

  final Future<Directory> Function() _directory;
  final learner = SignLearner();

  /// What the user said about a line, by [InkLine.key].
  final _known = <String, String>{};
  final _saved = <String, String>{};
  Future<void>? _loading;
  Future<void> _writing = Future.value();

  Future<File> get _file async =>
      File('${(await _directory()).path}/calc_samples.jsonl');

  /// The text of a line the user confirmed or corrected.
  String? textOf(InkLine line) => _known[line.key];

  int get checkedCount => _known.length;

  Future<void> load() => _loading ??= _load();

  Future<void> _load() async {
    try {
      final file = await _file;
      if (!file.existsSync()) return;
      final samples = <String, Map<String, dynamic>>{};
      for (final line in await file.readAsLines()) {
        try {
          final sample = jsonDecode(line) as Map<String, dynamic>;
          samples[sample['key'] as String] = sample;
        } catch (_) {
          // The app was closed while writing this line.
        }
      }
      for (final MapEntry(:key, value: sample) in samples.entries) {
        final text = sample['text'] as String;
        _saved[key] = text;
        if (sample['source'] == SampleSource.read.name) continue;
        _known[key] = text;
        for (final line in findInkLines(_strokesFrom(sample['strokes']))) {
          if (line.key == key) learner.addLine(line, text);
        }
      }
    } catch (error, stack) {
      log.warning('Could not load the samples', error, stack);
    }
  }

  static Iterable<InkStroke> _strokesFrom(dynamic json) =>
      (json as List).map((stroke) {
        final numbers = (stroke['p'] as List).cast<num>();
        return InkStroke(stroke['id'] as String, [
          for (var i = 0; i + 1 < numbers.length; i += 2)
            Offset(numbers[i].toDouble(), numbers[i + 1].toDouble()),
        ]);
      });

  /// Keeps [line] and its [text]. A checked line is learned from right away.
  Future<void> add(
    InkLine line,
    String text,
    SampleSource source, {
    required List<InkStroke> strokes,
    String? firstReading,
  }) async {
    await load();
    final key = line.key;
    if (source == SampleSource.read) {
      if (_known.containsKey(key) || _saved[key] == text) return;
    } else {
      _known[key] = text;
      learner.addLine(line, text);
      notifyListeners();
    }
    _saved[key] = text;
    final json = jsonEncode({
      'v': 1,
      'key': key,
      'at': DateTime.now().toUtc().toIso8601String(),
      'source': source.name,
      'text': text,
      'first': ?firstReading,
      'strokes': [
        for (final stroke in strokes)
          if (line.ids.contains(stroke.id))
            {
              'id': stroke.id,
              'p': [
                for (final point in stroke.points) ...[
                  _round(point.dx),
                  _round(point.dy),
                ],
              ],
            },
      ],
    });
    // One write at a time, so that lines can't be mixed up.
    await (_writing = _writing.then((_) async {
      try {
        await (await _file).writeAsString('$json\n', mode: FileMode.append);
      } catch (error, stack) {
        log.warning('Could not save the sample', error, stack);
      }
    }));
  }

  static double _round(double value) => (value * 10).roundToDouble() / 10;
}
