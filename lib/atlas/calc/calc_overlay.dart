import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_math_fork/flutter_math.dart';
import 'package:flutter_quill/flutter_quill.dart';
import 'package:saber/atlas/calc/calc_card.dart';
import 'package:saber/atlas/calc/calculator.dart';
import 'package:saber/atlas/calc/ink_lines.dart';
import 'package:saber/atlas/calc/ink_reader.dart';
import 'package:saber/atlas/calc/ink_scan.dart';
import 'package:saber/atlas/calc/inktex/local_reader.dart';
import 'package:saber/atlas/calc/samples.dart';
import 'package:saber/atlas/canvas/plane.dart';
import 'package:saber/data/editor/page.dart';
import 'package:saber/data/prefs.dart';

/// A result the page shows, for a picture of the page.
typedef ShownResult = ({
  String text,

  /// The middle of its left side, before the page is turned by [angle] around
  /// [pivot].
  Offset at,
  double size,
  double angle,
  Offset pivot,
});

typedef _Answer = ({InkLine line, String? text, CalcResult result});

/// Writes the result after a handwritten `12 + 5 =`, and the calculation as
/// it's written in a book.
///
/// The results are only shown: they are never part of the note, so they can't
/// change what the user wrote. Touching one opens [CalcCard], to check it.
class CalcOverlay extends StatefulWidget {
  const new({
    super.key,
    required EditorPage this.page,
    this.reader,
    this.formulas,
    this.samples,
  }) : tiles = null;

  /// Over an infinite sheet: a calculation can go from one tile to the next.
  const new plane({
    super.key,
    required List<EditorPage> this.tiles,
    this.reader,
    this.formulas,
    this.samples,
  }) : page = null;

  static final _shown = <_CalcOverlayState>{};

  /// The results shown now on any of [pages].
  static List<ShownResult> resultsOn(Iterable<EditorPage> pages) => [
    for (final state in _shown)
      if (state._pages.any(pages.contains))
        for (final (:line, text: _, :result) in state._answers)
          if (line.wantsResult && !result.isNothing)
            (
              text: switch (result.written) {
                (final number, '') => number,
                (final number, final unit) => '$number $unit',
              },
              at: Offset(
                line.bounds.right + line.digitHeight * .4,
                line.bounds.center.dy,
              ),
              size: _resultSize(line),
              angle: line.angle,
              pivot: line.pivot,
            ),
  ];

  /// A digit is about two thirds as tall as its font size: the result is as
  /// big as what was written.
  static double _resultSize(InkLine line) =>
      (line.digitHeight * 1.45).clamp(16, 400).toDouble();

  final EditorPage? page;
  final List<EditorPage>? tiles;
  final InkReader? reader;
  final FormulaReader? formulas;
  final CalcSamples? samples;

  @override
  State<CalcOverlay> createState() => _CalcOverlayState();
}

class _CalcOverlayState extends State<CalcOverlay> {
  /// Long enough to not calculate in the middle of a word.
  static const _pause = Duration(milliseconds: 600);

  late final _samples = widget.samples ?? CalcSamples.instance;
  late final _reader = InkLineReader(
    reader: widget.reader ?? InkReader.instance,
    samples: _samples,
  );
  Timer? _timer;
  var _answers = const <_Answer>[];

  /// The same, by [InkLine.key].
  var _answerTo = const <String, _Answer>{};
  final _scan = InkScan<InkLine>(findInkLines, (line) => line.ids.first);

  /// The [InkScan.version] the answers are for.
  int? _calculated;
  var _run = 0;

  @override
  void initState() {
    super.initState();
    CalcOverlay._shown.add(this);
    widget.page?.addListener(_schedule);
    stows.atlasCalculator.addListener(_restart);
    _samples.addListener(_restart);
    InkTexFiles.instance.addListener(_onReaderArrived);
    _schedule();
  }

  @override
  void didUpdateWidget(CalcOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.page != widget.page || oldWidget.tiles != widget.tiles) {
      oldWidget.page?.removeListener(_schedule);
      widget.page?.addListener(_schedule);
      if (oldWidget.page != widget.page) {
        _answers = const [];
        _answerTo = const {};
      }
      _calculated = null;
    }
    _schedule();
  }

  @override
  void dispose() {
    CalcOverlay._shown.remove(this);
    _timer?.cancel();
    widget.page?.removeListener(_schedule);
    stows.atlasCalculator.removeListener(_restart);
    _samples.removeListener(_restart);
    InkTexFiles.instance.removeListener(_onReaderArrived);
    super.dispose();
  }

  /// What couldn't be read may be now.
  void _onReaderArrived() {
    final hadReader = _hasReader;
    _hasReader = InkTexFiles.instance.isReady;
    if (_hasReader && !hadReader) _restart();
  }

  var _hasReader = InkTexFiles.instance.isReady;

  void _restart() {
    _calculated = null;
    _schedule();
  }

  List<EditorPage> get _pages => widget.tiles ?? [widget.page!];

  void _schedule() {
    if (_answers.isEmpty && _pages.every((page) => page.strokes.isEmpty)) {
      return;
    }
    _timer?.cancel();
    _timer = Timer(_pause, _calculate);
  }

  Future<void> _calculate() async {
    final run = ++_run;
    await _scan.update(stows.atlasCalculator.value ? _pages : const []);
    if (!mounted || run != _run || _calculated == _scan.version) return;

    double height(InkLine line) =>
        turn(line.bounds.center, line.angle, line.pivot).dy;
    final lines = _scan.found.toList()
      ..sort((a, b) => height(a).compareTo(height(b)));
    // What can be read here shows at once; the server then reads the rest.
    if (!await _answer(run, lines, null)) return;
    final formulas = widget.formulas ?? FormulaReader.instance;
    if (formulas != null && lines.any((line) => _isHard(line))) {
      await _answer(run, lines, formulas);
    }
  }

  /// More formulas than on a long lesson. Each takes a second or so to read: a
  /// year of them that comes from another device would empty the battery.
  static const _mostAtOnce = 40;

  /// The hard lines to read now: those that were read before, and a few more,
  /// near what was just written or else at the end of the sheet. The others
  /// wait for the next time something is written.
  Future<Set<InkLine>> _toRead(
    List<InkLine> lines,
    FormulaReader formulas,
  ) async {
    final latest = _scan.latest.toSet();
    final order = [
      for (final isLatest in [true, false])
        for (final line in lines.reversed)
          if (latest.contains(line) == isLatest) line,
    ];
    final toRead = <InkLine>{};
    var unread = 0;
    for (final line in order) {
      if (_samples.textOf(line) != null) continue;
      if (await formulas.knows(_levelStrokes(line))) {
        toRead.add(line);
      } else if (_isHard(line) && unread++ < _mostAtOnce) {
        toRead.add(line);
      }
    }
    return toRead;
  }

  /// A quick reader sees signs, not how they are laid out.
  bool _isHard(InkLine line) {
    if (_samples.textOf(line) != null) return false;
    final answer = _answerTo[line.key];
    return answer == null
        ? line.wantsResult || line.sides.last.isNotEmpty
        : answer.result.isNothing ||
              line.sides.any((side) => side.any((part) => part is! InkWord));
  }

  Future<bool> _answer(
    int run,
    List<InkLine> lines,
    FormulaReader? formulas,
  ) async {
    final answers = <_Answer>[];
    if (lines.isNotEmpty) {
      await _samples.load();
      final toRead = formulas == null ? null : await _toRead(lines, formulas);
      if (!mounted || run != _run) return false;
      final calculator = Calculator();
      for (final line in lines) {
        var text = await _reader.read(line, calculator.variables.keys.toSet());
        if (!mounted || run != _run) return false;
        if (formulas != null && toRead!.contains(line) && _isHard(line)) {
          final better = await formulas.read(_levelStrokes(line));
          if (!mounted || run != _run) return false;
          if (better != null && calculator.canEvaluate(better)) text = better;
        }
        final result = text == null
            ? CalcResult.nothing
            : calculator.evaluate(text);
        // `F = ma` is not a question, there's nothing to say about it.
        if (result.isNothing && !line.wantsResult) continue;
        answers.add((line: line, text: text, result: result));
        if (text != null && !result.isNothing) {
          unawaited(
            _samples.add(line, text, SampleSource.read, strokes: line.strokes),
          );
        }
      }
    }
    if (!mounted || run != _run) return false;
    _calculated = _scan.version;
    _answerTo = {for (final answer in answers) answer.line.key: answer};
    setState(() => _answers = answers);
    return true;
  }

  static List<InkStroke> _levelStrokes(InkLine line) => [
    for (final stroke in line.strokes)
      if (line.angle == 0) stroke else stroke.turned(-line.angle, line.pivot),
  ];

  Future<void> _check(_Answer answer) => showCalcCard(
    context,
    line: answer.line,
    strokes: answer.line.strokes,
    text: answer.text,
    samples: _samples,
  );

  @override
  Widget build(BuildContext context) {
    if (_answers.isEmpty) return const SizedBox.shrink();
    return Plane(
      children: [
        for (final answer in _answers)
          Positioned.fill(
            // A line that slopes has a result that slopes.
            child: Transform(
              transform: Matrix4.identity()
                ..translateByDouble(
                  answer.line.pivot.dx,
                  answer.line.pivot.dy,
                  0,
                  1,
                )
                ..rotateZ(answer.line.angle)
                ..translateByDouble(
                  -answer.line.pivot.dx,
                  -answer.line.pivot.dy,
                  0,
                  1,
                ),
              child: Plane(
                children: [
                  Positioned(
                    left:
                        answer.line.bounds.right + answer.line.digitHeight * .4,
                    top:
                        answer.line.bounds.center.dy -
                        math.max(80, answer.line.digitHeight),
                    height: math.max(160, answer.line.digitHeight * 2),
                    child: GestureDetector(
                      behavior: .opaque,
                      onTap: () => _check(answer),
                      child: Center(child: _AnswerText(answer)),
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

class const _AnswerText(final _Answer answer) extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final colors = ColorScheme.of(context);
    final (:line, text: _, :result) = answer;
    final latex = result.latex;
    final size = CalcOverlay._resultSize(line);
    if (latex == null) {
      return ListenableBuilder(
        listenable: InkTexFiles.instance,
        builder: (context, _) => switch (InkTexFiles.instance.progress) {
          null => Text(
            '?',
            semanticsLabel: 'Calcul non lu',
            style: TextStyle(fontSize: size * 0.8, color: colors.outline),
          ),
          // the first time: it's read once this is over
          final progress => Text(
            'Téléchargement : ${(progress * 100).round()} %',
            style: TextStyle(fontSize: size * 0.4, color: colors.outline),
          ),
        },
      );
    }
    return Row(
      spacing: size * 0.5,
      children: [
        if (line.wantsResult) _ResultText(result, line, size: size),
        // What was understood, so that a misreading can't go unnoticed.
        CalcFormula(
          latex,
          fontSize: size * 0.45,
          color: colors.onSurfaceVariant,
        ),
      ],
    );
  }
}

/// The result, and the rounded one if its last decimals are struck out. The
/// calculator goes on with the exact value.
class const _ResultText(
  final CalcResult result,
  final InkLine line, {
  required final double size,
}) extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final colors = ColorScheme.of(context);
    final style = TextStyle(
      fontFamily: 'Dekko',
      fontSize: size,
      height: 1,
      color: colors.primary,
    );
    final (number, unit) = result.written;
    final kept = _keptDecimals(number, style);
    final tail = unit.isEmpty ? '' : ' $unit';
    if (kept == null) return Text('$number$tail', style: style);
    final struck = number.length - (number.indexOf(',') + 1 + kept);
    return Text.rich(
      TextSpan(
        text: number.substring(0, number.length - struck),
        children: [
          TextSpan(
            text: number.substring(number.length - struck),
            style: TextStyle(color: colors.outline),
          ),
          TextSpan(text: ' ≈ ${result.rounded(kept)}$tail'),
        ],
      ),
      style: style,
    );
  }

  /// How many decimals are left of the strike, or null without one.
  int? _keptDecimals(String number, TextStyle style) {
    final comma = number.indexOf(',');
    if (comma < 0 || line.strikes.isEmpty || number.contains('×')) return null;
    final from = line.strikes.map((s) => s.bounds.left).reduce(math.min);
    final to = line.strikes.map((s) => s.bounds.right).reduce(math.max);
    final painter = TextPainter(
      text: TextSpan(text: number, style: style),
      textDirection: .ltr,
    )..layout();
    // where [CalcOverlay] puts the result
    final left = line.bounds.right + line.digitHeight * .4;
    double middle(int index) =>
        left +
        (painter.getOffsetForCaret(TextPosition(offset: index), .zero).dx +
                painter
                    .getOffsetForCaret(TextPosition(offset: index + 1), .zero)
                    .dx) /
            2;
    int? first;
    for (var i = comma + 1; i < number.length; i++) {
      if (middle(i) >= from && middle(i) <= to) {
        first = i;
        break;
      }
    }
    painter.dispose();
    return first == null ? null : first - comma - 1;
  }
}

/// A calculation as it's written in a book.
class const CalcFormula(
  final String latex, {
  super.key,
  required final double fontSize,
  final Color? color,
}) extends StatelessWidget {
  @override
  Widget build(BuildContext context) => Math.tex(
    latex,
    textStyle: TextStyle(fontSize: fontSize, color: color),
    onErrorFallback: (_) => const SizedBox.shrink(),
  );
}

/// Writes the results of the calculations typed on the keyboard.
class TypedCalcOverlay extends StatefulWidget {
  const new({super.key, required this.controller, required this.editorKey});

  final QuillController controller;
  final GlobalKey<EditorState> editorKey;

  @override
  State<TypedCalcOverlay> createState() => _TypedCalcOverlayState();
}

class _TypedCalcOverlayState extends State<TypedCalcOverlay> {
  var _results = const <({String value, Rect caret})>[];

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_schedule);
    stows.atlasCalculator.addListener(_schedule);
    _schedule();
  }

  @override
  void didUpdateWidget(TypedCalcOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_schedule);
      widget.controller.addListener(_schedule);
    }
    // The line height or the styles may have changed.
    _schedule();
  }

  @override
  void dispose() {
    widget.controller.removeListener(_schedule);
    stows.atlasCalculator.removeListener(_schedule);
    super.dispose();
  }

  /// The text must be laid out before asking where it is. The editor can need
  /// one more frame than us to show a change, so the places are read twice.
  void _schedule() => _afterFrames(2);

  void _afterFrames(int times) {
    WidgetsBinding.instance
      ..addPostFrameCallback((_) {
        if (!mounted) return;
        _calculate();
        if (times > 1) _afterFrames(times - 1);
      })
      ..ensureVisualUpdate();
  }

  void _calculate() {
    final text = widget.controller.document.toPlainText();
    final results = <({String value, Rect caret})>[];
    if (stows.atlasCalculator.value && text.contains('=')) {
      final editor = widget.editorKey.currentState?.renderEditor;
      final stack = context.findAncestorRenderObjectOfType<RenderStack>();
      if (editor == null || !editor.hasSize || stack == null) return;
      final calculator = Calculator();
      var offset = 0;
      for (final line in text.split('\n')) {
        final result = calculator.evaluateTyped(line);
        final written = line.trimRight();
        if (written.endsWith('=') && !result.isNothing) {
          final end = TextPosition(offset: offset + written.length);
          final paragraph = editor.childAtPosition(end).parentData;
          // Quill leaves out the margin on the left
          final caret = editor
              .getLocalRectForCaret(end)
              .translate((paragraph! as BoxParentData).offset.dx, 0);
          final (number, unit) = result.written;
          results.add((
            value: unit.isEmpty ? number : '$number $unit',
            caret:
                editor.localToGlobal(caret.topLeft, ancestor: stack) &
                caret.size,
          ));
        }
        offset += line.length + 1;
      }
    }
    if (listEquals(results, _results)) return;
    setState(() => _results = results);
  }

  @override
  Widget build(BuildContext context) {
    if (_results.isEmpty) return const SizedBox.shrink();
    final color = ColorScheme.of(context).primary;
    return IgnorePointer(
      child: Stack(
        clipBehavior: .none,
        children: [
          for (final (:value, :caret) in _results)
            Positioned(
              left: caret.right + caret.height * 0.25,
              top: caret.top,
              height: caret.height,
              child: Center(
                child: Text(
                  value,
                  style: TextStyle(
                    fontFamily: 'Neucha',
                    fontSize: caret.height * 0.72,
                    height: 1,
                    color: color,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
