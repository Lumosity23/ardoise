import 'dart:math' as math;
import 'dart:ui';

import 'package:saber/atlas/calc/ink_scan.dart';
import 'package:saber/atlas/canvas/plane.dart';
import 'package:saber/atlas/signs/ink_signs.dart';
import 'package:saber/atlas/stroke_journal.dart';
import 'package:saber/data/editor/page.dart';

/// What was written on one day of an infinite sheet.
class const SheetDay({
  required final DateTime day,

  /// Where it begins, in the coordinates of the plane.
  required final Offset place,

  /// The `# titles` of that day.
  required final List<InkTitle> titles,
});

/// Finds one's way in a sheet that goes on for months: the journal knows when
/// each stroke was written, so nobody has to mark where a lesson begins.
class SheetDays {
  new(StrokeJournal journal, this._pages) : _dates = datesOf(journal) {
    for (final page in _pages) {
      final origin = page.tile?.origin ?? Offset.zero;
      for (final stroke in page.strokes) {
        final time = _dates[stroke.id];
        final bounds = TileBounds.ofStroke(stroke);
        if (time == null || bounds == null) continue;
        _written.add((time: time, area: bounds.shift(origin)));
      }
    }
    _written.sort((a, b) => a.time.compareTo(b.time));
  }

  final _written = <({int time, Rect area})>[];
  final Iterable<EditorPage> _pages;

  /// In milliseconds, as in the journal.
  final Map<String, int> _dates;

  /// The `# titles`.
  Future<List<InkTitle>> findTitles() async {
    final signs = InkScan<InkSign>(findInkSigns, (sign) => sign.id);
    await signs.update(_pages);
    return signs.found.whereType<InkTitle>().toList();
  }

  /// A word added in an old lesson doesn't make a lesson.
  static const _enough = 20;

  /// What is this close was written together.
  static const _near = 700.0;

  /// What day it was is slow to find out, and the strokes of a day follow each
  /// other.
  DateTime _dayOf(int time) {
    if (time < _from || time >= _to) {
      final date = DateTime.fromMillisecondsSinceEpoch(time);
      _day = DateTime(date.year, date.month, date.day);
      _from = _day.millisecondsSinceEpoch;
      _to = DateTime(
        date.year,
        date.month,
        date.day + 1,
      ).millisecondsSinceEpoch;
    }
    return _day;
  }

  var _day = DateTime(0), _from = 0, _to = 0;

  /// From the first to the last, with the [titles] that were found. The last
  /// day is there even if little was written yet.
  List<SheetDay> days([List<InkTitle> titles = const []]) {
    final byDay = <DateTime, List<({int time, Rect area})>>{};
    for (final stroke in _written) {
      byDay.putIfAbsent(_dayOf(stroke.time), () => []).add(stroke);
    }
    final titlesOf = <DateTime, List<InkTitle>>{};
    for (final title in titles) {
      final time = _dates[title.id];
      if (time == null) continue;
      titlesOf.putIfAbsent(_dayOf(time), () => []).add(title);
    }
    return [
      for (final MapEntry(key: day, value: strokes) in byDay.entries)
        if (strokes.length >= _enough ||
            day == byDay.keys.last ||
            titlesOf.containsKey(day))
          SheetDay(
            day: day,
            place: _beginningOf(strokes),
            titles: [...?titlesOf[day]]
              ..sort((a, b) => _dates[a.id]!.compareTo(_dates[b.id]!)),
          ),
    ];
  }

  /// The corner of what was written first.
  static Offset _beginningOf(List<({int time, Rect area})> strokes) {
    final first = strokes.first;
    final around = first.area.inflate(_near);
    return strokes
        .takeWhile((stroke) => stroke.time - first.time < 60000)
        .where((stroke) => around.contains(stroke.area.center))
        .map((stroke) => stroke.area)
        .reduce((a, b) => a.expandToInclude(b))
        .topLeft;
  }

  /// Where the lesson of a [day] is, or null if nothing was written then.
  Offset? beginningOf(DateTime day) {
    final wanted = DateTime(day.year, day.month, day.day);
    final strokes = [
      for (final stroke in _written)
        if (_dayOf(stroke.time) == wanted) stroke,
    ];
    return strokes.isEmpty ? null : _beginningOf(strokes);
  }

  /// What to show to go on writing, on a screen that shows [size] of the
  /// plane: the last words, with the beginning of their line and room below.
  Offset? whereToGoOn(Size size) {
    if (_written.isEmpty) return null;
    final last = _written.last;
    final day = _dayOf(last.time);
    final around = Rect.fromCenter(
      center: last.area.center,
      width: size.width * 1.6,
      height: size.height,
    );
    final left = _written
        .where(
          (stroke) =>
              around.contains(stroke.area.center) && _dayOf(stroke.time) == day,
        )
        .map((stroke) => stroke.area.left)
        .reduce(math.min);
    return Offset(
      math.max(left - 60, last.area.right + 80 - size.width),
      last.area.bottom - size.height * .6,
    );
  }

  /// When each stroke was written. A stroke that is moved or recoloured is a
  /// new one for the journal, but it keeps the date of what it replaces.
  static Map<String, int> datesOf(StrokeJournal journal) {
    final dates = <String, int>{};
    var added = <String>[], erased = <String>[];
    JournalOp? previous;

    void close() {
      final time = previous?.timestamp;
      if (time == null) return;
      final before = [for (final id in erased) ?dates[id]];
      final isMove = before.isNotEmpty && added.length <= erased.length;
      final date = isMove ? before.reduce(math.min) : time;
      for (final id in added) dates.putIfAbsent(id, () => date);
      added = [];
      erased = [];
    }

    for (final op in journal.ops) {
      if (previous case final last?
          when last.device != op.device ||
              (op.timestamp - last.timestamp).abs() > 1000) {
        close();
      }
      previous = op;
      switch (op.kind) {
        case .add:
          added.add(op.strokeId);
        case .erase:
          erased.add(op.strokeId);
        case .restore:
      }
    }
    close();
    return dates;
  }
}
