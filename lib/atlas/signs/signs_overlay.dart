import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:saber/atlas/accueil/accueil.dart';
import 'package:saber/atlas/calc/calc_overlay.dart';
import 'package:saber/atlas/calc/ink_lines.dart';
import 'package:saber/atlas/calc/ink_reader.dart';
import 'package:saber/atlas/calc/ink_scan.dart';
import 'package:saber/atlas/canvas/plane.dart';
import 'package:saber/atlas/signs/ink_image.dart';
import 'package:saber/atlas/signs/ink_signs.dart';
import 'package:saber/atlas/signs/question_sheet.dart';
import 'package:saber/atlas/signs/questions.dart';
import 'package:saber/atlas/signs/teacher_note.dart';
import 'package:saber/data/editor/page.dart';
import 'package:saber/data/prefs.dart';

/// Understands the signs in the handwriting: a `#` makes a title, a box goes
/// to the list of things to do, a `?` can be asked to the teacher.
///
/// Like the calculator it only shows things: the note stays as it was written.
class SignsOverlay extends StatefulWidget {
  const new({
    super.key,
    required this.pages,
    required this.notePath,
    required this.noteId,
    this.words,
  });

  /// One page, or all the tiles of an infinite sheet.
  final List<EditorPage> pages;
  final String notePath, noteId;
  final InkReader? words;

  @override
  State<SignsOverlay> createState() => _SignsOverlayState();
}

class _SignsOverlayState extends State<SignsOverlay> {
  static const _pause = Duration(milliseconds: 900);

  /// A button nobody touched goes away: not every `?` is for the teacher.
  static const _offer = Duration(seconds: 25);

  /// How long the page says what it did with a box.
  static const _notice = Duration(seconds: 6);

  final _accueil = Accueil.instance;
  Timer? _timer, _offerTimer;
  var _signs = const <InkSign>[];
  var _scan = InkScan<InkSign>(findInkSigns, (sign) => sign.id);

  /// The [InkScan.version] of the signs, null before the first.
  int? _scanned;
  var _run = 0;

  /// The boxes seen here and whether there was a mark in them.
  final _boxes = <String, bool>{};

  /// What was removed from the list because its box was erased.
  final _removed = <String>{};
  final _questions = <String>{};
  final _offered = <String>{};
  final _readings = <String, String>{};

  /// The boxes that just went to the list: the page says so for a moment.
  final _announced = <String>{};
  Timer? _announcement;

  @override
  void initState() {
    super.initState();
    for (final page in widget.pages) {
      page.addListener(_schedule);
    }
    _accueil.addListener(_redraw);
    Questions.instance.addListener(_redraw);
    unawaited(Questions.instance.load());
    stows.atlasSigns.addListener(_restart);
    // On a blank page everything is new.
    if (widget.pages.every((page) => page.strokes.isEmpty)) _scanned = 0;
    _schedule();
  }

  List<EditorPage> _listening = const [];

  @override
  void didUpdateWidget(SignsOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.pages.length != widget.pages.length ||
        oldWidget.pages.firstOrNull != widget.pages.firstOrNull) {
      for (final page in _listening.isEmpty ? oldWidget.pages : _listening) {
        page.removeListener(_schedule);
      }
      for (final page in _listening = [...widget.pages]) {
        page.addListener(_schedule);
      }
      if (oldWidget.noteId != widget.noteId) {
        _signs = const [];
        _scan = InkScan(findInkSigns, (sign) => sign.id);
        _scanned = null;
        _boxes.clear();
      }
    }
    _schedule();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _offerTimer?.cancel();
    _announcement?.cancel();
    for (final page in {...widget.pages, ..._listening}) {
      page.removeListener(_schedule);
    }
    _accueil.removeListener(_redraw);
    Questions.instance.removeListener(_redraw);
    stows.atlasSigns.removeListener(_restart);
    super.dispose();
  }

  void _redraw() {
    if (!mounted || _signs.isEmpty) return;
    setState(() {});
  }

  void _announce(String id) {
    _announced.add(id);
    _announcement?.cancel();
    _announcement = Timer(_notice, () => setState(_announced.clear));
  }

  void _restart() {
    _scanned = null;
    _schedule();
  }

  void _schedule() {
    if (_signs.isEmpty && widget.pages.every((page) => page.strokes.isEmpty)) {
      return;
    }
    _timer?.cancel();
    _timer = Timer(_pause, _look);
  }

  Future<void> _look() async {
    final run = ++_run;
    await _scan.update(stows.atlasSigns.value ? widget.pages : const []);
    if (!mounted || run != _run || _scanned == _scan.version) return;
    final isFirst = _scanned == null;
    _scanned = _scan.version;
    final signs = _withoutRepeats(
      _scan.found.toList()..sort((a, b) => a.sign.top.compareTo(b.sign.top)),
    );
    setState(() => _signs = signs);

    final questions = {
      for (final sign in signs)
        if (sign is InkQuestion) sign.id,
    };
    if (!isFirst) {
      final fresh = questions.difference(_questions);
      if (fresh.isNotEmpty) {
        setState(() => _offered.addAll(fresh));
        _offerTimer?.cancel();
        _offerTimer = Timer(_offer, () => setState(_offered.clear));
      }
    }
    _questions
      ..clear()
      ..addAll(questions);

    if (!stows.atlasSigns.value) return;
    await _accueil.load();
    if (!mounted || run != _run) return;
    await _updateTodos(run, signs.whereType<InkBox>().toList());
  }

  /// `??` is one question.
  static List<InkSign> _withoutRepeats(List<InkSign> signs) {
    final questions = signs.whereType<InkQuestion>().toList();
    final repeated = {
      for (final a in questions)
        for (final b in questions)
          if (b.sign.left > a.sign.left &&
              b.sign.left - a.sign.right < a.sign.height * .9 &&
              (b.sign.center.dy - a.sign.center.dy).abs() < a.sign.height * .5)
            b,
    };
    return [
      for (final sign in signs)
        if (!repeated.contains(sign)) sign,
    ];
  }

  // ------------------------------------------------------------ things to do

  static String _todoId(String strokeId) => 'n-$strokeId';

  Future<String?> _read(List<InkStroke> strokes) async {
    final reader = widget.words ?? InkReader.words;
    if (reader == null || strokes.isEmpty) return null;
    final key = strokes.map((stroke) => stroke.id).join(' ');
    if (_readings[key] case final known?) return known;
    if (!await reader.prepare()) return null;
    final text = (await reader.read(strokes)).firstOrNull?.trim();
    if (text == null || text.isEmpty) return null;
    return _readings[key] = text;
  }

  Future<void> _updateTodos(int run, List<InkBox> boxes) async {
    final seen = {for (final box in boxes) box.id};
    // A box that was moved has a new name: it takes the place of the old one.
    final gone = [
      for (final id in _boxes.keys)
        if (!seen.contains(id)) ?_accueil.todo(_todoId(id)),
    ];
    for (final box in boxes) {
      final id = _todoId(box.id);
      final ink = compactInk(box.strokes);
      final read = await _read(box.strokes);
      if (!mounted || run != _run) return;
      TodoSource source([String? before]) => TodoSource(
        path: widget.notePath,
        noteId: widget.noteId,
        strokeId: box.id,
        read: read ?? before ?? '',
        ink: ink,
      );
      final wasTicked = _boxes[box.id];
      _boxes[box.id] = box.isTicked;
      if (_removed.remove(id)) _accueil.restoreTodo(id);
      final todo = _accueil.todo(id);
      if (todo == null) {
        if (_accueil.knowsTodo(id)) continue; // the user removed it
        final before = gone
            .where(
              (old) =>
                  read != null && old.source?.read == read ||
                  (old.source?.hasSameInk(ink) ?? false),
            )
            .firstOrNull;
        _accueil.addTodo(
          before?.text ?? read ?? Todo.placeholder(p.basename(widget.notePath)),
          id: id,
          due: before?.due,
          isDone: box.isTicked || (before?.isDone ?? false),
          isStarred: box.isStarred || (before?.isStarred ?? false),
          source: source(),
        );
        _announce(box.id);
        continue;
      }
      // The words may still be growing, unless the user typed others.
      final text = todo.hasOwnText || read == null ? todo.text : read;
      final isDone = wasTicked == null || wasTicked == box.isTicked
          ? todo.isDone
          : box.isTicked;
      final isMoved = todo.source?.path != widget.notePath;
      final hasGrown = !(todo.source?.hasSameInk(ink) ?? false);
      if (text != todo.text || isDone != todo.isDone || isMoved || hasGrown) {
        // Not for a box that was already there when the note was opened.
        if (wasTicked != null && hasGrown) _announce(box.id);
        _accueil.editTodo(
          todo,
          text: text,
          isDone: isDone,
          source: source(todo.source?.read),
        );
      }
    }
    for (final todo in gone) {
      _accueil.deleteTodo(todo);
      _removed.add(todo.id);
    }
    _boxes.removeWhere((id, _) => !seen.contains(id));
  }

  void _tick(InkBox box) {
    if (_accueil.todo(_todoId(box.id)) case final todo?) {
      _accueil.editTodo(todo, isDone: !todo.isDone);
    }
  }

  // --------------------------------------------------------------- questions

  Future<void> _ask(InkQuestion question) {
    setState(() => _offered.remove(question.id));
    final sign = question.sign;
    // Enough around it to understand what it's about.
    final area = question.bounds
        .expandToInclude(sign)
        .inflate(sign.height * 1.5);
    final wide = Rect.fromLTRB(
      area.left - sign.height * 4,
      area.top - sign.height * 6,
      math.max(area.right, area.left + sign.height * 14),
      area.bottom + sign.height * 2,
    );
    return showQuestionSheet(
      context,
      id: question.id,
      note: widget.notePath,
      spot: Offset(question.bounds.left - sign.left, sign.height * .7),
      picture: pictureOfInk(
        handwritingOf(widget.pages, area: wide),
        wide,
        results: CalcOverlay.resultsOn(widget.pages),
      ),
      reading: _read(question.strokes)
          .then((text) => text == null ? null : '$text ?'),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_signs.isEmpty) return const SizedBox.shrink();
    return Plane(children: [for (final sign in _signs) ..._widgetsOf(sign)]);
  }

  Iterable<Widget> _widgetsOf(InkSign sign) sync* {
    final colors = ColorScheme.of(context);
    final height = sign.sign.height;
    switch (sign) {
      case InkTitle(:final level):
        final line = sign.bounds;
        yield Positioned(
          left: sign.sign.left,
          top: line.expandToInclude(sign.sign).bottom + height * .18,
          width: line.right - sign.sign.left,
          height: math.max(1.5, height * (level == 1 ? .08 : .04)),
          child: IgnorePointer(
            child: ColoredBox(color: colors.primary.withValues(alpha: .7)),
          ),
        );
      case InkBox(:final isTicked):
        final todo = _accueil.todo(_todoId(sign.id));
        if (todo == null) return;
        yield Positioned.fromRect(
          rect: sign.sign.inflate(height * .25),
          child: _FingerTap(
            onTap: () => _tick(sign),
            child: Semantics(
              label: todo.text,
              checked: todo.isDone,
              // The colour says that the box is on the list.
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: colors.primary.withValues(alpha: .16),
                  borderRadius: .circular(height * .3),
                ),
                // The user's own mark is enough.
                child: todo.isDone && !isTicked
                    ? FittedBox(
                        child: Icon(Icons.check_rounded, color: colors.primary),
                      )
                    : const SizedBox.expand(),
              ),
            ),
          ),
        );
        if (!_announced.contains(sign.id)) return;
        // Under what was taken, so that a missing word is seen at once.
        final line = sign.bounds;
        final size = height.clamp(20, 200).toDouble();
        yield Positioned(
          left: line.left,
          top: line.bottom + size * .12,
          width: line.width,
          height: math.max(1.5, size * .05),
          child: IgnorePointer(
            child: ColoredBox(color: colors.primary.withValues(alpha: .7)),
          ),
        );
        yield Positioned(
          left: line.left,
          top: line.bottom + size * .3,
          height: size * .8,
          child: const IgnorePointer(child: FittedBox(child: _TodoNotice())),
        );
      case InkQuestion():
        final question = Questions.instance[sign.id];
        if (question == null && !_offered.contains(sign.id)) return;
        final size = height.clamp(22, 200).toDouble();
        yield Positioned(
          left: sign.sign.right + size * .35,
          top: sign.sign.center.dy - size * .5,
          height: size,
          child: _FingerTap(
            includesPen: true,
            onTap: () => _ask(sign),
            child: FittedBox(
              child: _QuestionButton(
                question: question,
                isOffer: question == null,
              ),
            ),
          ),
        );
        if (Questions.instance.spotOf(sign.id) case final spot?) {
          final corner = sign.sign.bottomLeft + spot;
          final scale = (height / 34).clamp(.6, 6).toDouble();
          yield Positioned(
            left: corner.dx,
            top: corner.dy,
            width: TeacherNote.width * scale,
            child: TeacherNote(
              text: question!.answer!,
              onMove: (delta, isFinal) => Questions.instance.place(
                sign.id,
                Questions.instance.spotOf(sign.id)! + delta * scale,
                isFinal: isFinal,
              ),
              onClose: () => Questions.instance.place(sign.id, null),
            ),
          );
        }
      case InkFrame():
    }
  }
}

/// A tap with a finger or the mouse: the pen goes on writing.
class const _FingerTap({
  required final VoidCallback onTap,
  required final Widget child,
  final bool includesPen = false,
}) extends StatelessWidget {
  @override
  Widget build(BuildContext context) => GestureDetector(
    behavior: .opaque,
    supportedDevices: includesPen
        ? null
        : const {PointerDeviceKind.touch, PointerDeviceKind.mouse},
    onTap: onTap,
    child: child,
  );
}

/// Says that a box is on the list.
class const _TodoNotice() extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final colors = ColorScheme.of(context);
    return DecoratedBox(
      decoration: ShapeDecoration(
        color: colors.primaryContainer,
        shape: const StadiumBorder(),
      ),
      child: Padding(
        padding: const .symmetric(horizontal: 14, vertical: 8),
        child: Row(
          spacing: 8,
          children: [
            Icon(
              Icons.playlist_add_check_rounded,
              size: 20,
              color: colors.onPrimaryContainer,
            ),
            Text(
              'Dans « À faire »',
              style: TextStyle(color: colors.onPrimaryContainer, fontSize: 16),
            ),
          ],
        ),
      ),
    );
  }
}

class const _QuestionButton({
  required final Question? question,
  required final bool isOffer,
}) extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final colors = ColorScheme.of(context);
    return DecoratedBox(
      decoration: ShapeDecoration(
        color: colors.primaryContainer,
        shape: const StadiumBorder(),
      ),
      child: Padding(
        padding: const .symmetric(horizontal: 14, vertical: 8),
        child: Row(
          spacing: 8,
          children: [
            if (question case (text: _, answer: null, problem: null))
              const SizedBox.square(
                dimension: 18,
                child: CircularProgressIndicator(strokeWidth: 2.5),
              )
            else
              Icon(
                Icons.school_outlined,
                size: 20,
                color: colors.onPrimaryContainer,
              ),
            Text(
              isOffer
                  ? 'Demander'
                  : question?.answer != null
                  ? 'Réponse'
                  : question?.problem != null
                  ? 'Réessayer'
                  : 'Il regarde…',
              style: TextStyle(color: colors.onPrimaryContainer, fontSize: 16),
            ),
          ],
        ),
      ),
    );
  }
}
