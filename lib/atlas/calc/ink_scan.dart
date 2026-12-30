import 'dart:isolate';
import 'dart:typed_data';
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:saber/atlas/calc/ink_lines.dart';
import 'package:saber/components/canvas/_stroke.dart';
import 'package:saber/data/editor/page.dart';
import 'package:sbn/tool_id.dart';

/// Highlighting and shapes aren't handwriting.
bool _isWriting(Stroke stroke) =>
    stroke.length > 0 &&
    switch (stroke.toolId) {
      ToolId.fountainPen || ToolId.ballpointPen || ToolId.pencil => true,
      _ => false,
    };

/// The handwriting of [pages], or only what touches an [area] of it.
List<InkStroke> handwritingOf(Iterable<EditorPage> pages, {Rect? area}) => [
  for (final page in pages)
    for (final stroke in page.strokes)
      if (_isWriting(stroke) &&
          (area == null ||
              area
                  .shift(-(page.tile?.origin ?? Offset.zero))
                  .overlaps(stroke.inkBounds!.inflate(1))))
        InkStroke(stroke.id, [
          for (final point in stroke.path)
            point + (page.tile?.origin ?? Offset.zero),
        ]),
];

/// Looks for something in the handwriting, and looks again only where it
/// changed: there may be a year of lessons on a sheet.
///
/// What is looked for is made of strokes that are close to each other. So the
/// sheet is read one row of tiles at a time, with those above and below.
class InkScan<T> {
  new(this._find, this._idOf);

  /// Goes to another processor, so it has to be static.
  final List<T> Function(List<InkStroke> strokes) _find;

  /// One of the strokes, always the same: it says on which row the thing is.
  final String Function(T found) _idOf;

  final _rows = <int, ({int stamp, List<T> found})>{};
  var _run = 0;

  /// Another number each time something was read again.
  int get version => _version;
  var _version = 0;

  /// What was found, row by row.
  Iterable<T> get found => [
    for (final row in _rows.keys.toList()..sort()) ..._rows[row]!.found,
  ];

  /// What the last [update] that read something found: it's near what was just
  /// written.
  Iterable<T> get latest => [
    for (final row in _latest.toList()..sort()) ...?_rows[row]?.found,
  ];
  var _latest = <int>{};

  /// Up to this many strokes it takes a few milliseconds: another processor
  /// would only make it later.
  static const _few = 300;

  /// As many strokes as one sends to another processor without being noticed.
  static const _many = 4000;

  /// Reads again the rows of [pages] that changed. When this is called again
  /// before the end, the first one stops there.
  Future<void> update(Iterable<EditorPage> pages) async {
    final run = ++_run;
    final stamps = <int, List<int>>{};
    final sizes = <int, int>{};
    for (final page in pages) {
      if (page.strokes.isEmpty) continue;
      final row = _rowOf(page);
      // Moving strokes gives them new ids, so the ids say if anything changed.
      final ids = Object.hashAll(page.strokes.map((stroke) => stroke.id));
      stamps.putIfAbsent(row, () => []).add(Object.hash(page.id, ids));
      sizes[row] = (sizes[row] ?? 0) + page.strokes.length;
    }
    int stampOf(int row) => Object.hashAll([
      for (final near in [row - 1, row, row + 1])
        Object.hashAll(stamps[near] ?? const []),
    ]);

    final before = _rows.length;
    _rows.removeWhere((row, _) => !stamps.containsKey(row));
    if (_rows.length != before) _version++;
    final changed = [
      for (final row in stamps.keys.toList()..sort())
        if (_rows[row]?.stamp != stampOf(row)) row,
    ];
    if (changed.isNotEmpty) _latest = {...changed};

    while (changed.isNotEmpty) {
      final rows = <int>{};
      var size = 0;
      while (changed.isNotEmpty && (rows.isEmpty || size < _many)) {
        final row = changed.removeAt(0);
        rows.add(row);
        size += sizes[row]!;
      }
      final newStamps = {for (final row in rows) row: stampOf(row)};
      final ink = _Ink.of(pages, {
        for (final row in rows) ...[row - 1, row, row + 1],
      });
      final find = _find, idOf = _idOf;
      final found = ink.length <= _few
          ? _read(ink, rows, find, idOf)
          : await _readElsewhere(ink, rows, find, idOf);
      if (run != _run) return;
      for (final row in rows) {
        _rows[row] = (stamp: newStamps[row]!, found: found[row] ?? const []);
      }
      _version++;
    }
  }

  static int _rowOf(EditorPage page) => page.tile?.y ?? 0;

  /// On its own: what a closure sees goes to the other processor with it.
  static Future<Map<int, List<T>>> _readElsewhere<T>(
    _Ink ink,
    Set<int> rows,
    List<T> Function(List<InkStroke>) find,
    String Function(T) idOf,
  ) => Isolate.run(() => _read(ink, rows, find, idOf));

  static Map<int, List<T>> _read<T>(
    _Ink ink,
    Set<int> rows,
    List<T> Function(List<InkStroke>) find,
    String Function(T) idOf,
  ) {
    final strokes = ink.unpack();
    final rowOf = {
      for (final (index, stroke) in strokes.indexed) stroke.id: ink.rows[index],
    };
    return {
      for (final row in rows)
        row: [
          for (final thing in find([
            for (final (index, stroke) in strokes.indexed)
              if ((ink.rows[index] - row).abs() <= 1) stroke,
          ]))
            if (rowOf[idOf(thing)] == row) thing,
        ],
    };
  }
}

/// Strokes ready to go to another processor: numbers go fast, a list of points
/// doesn't. A stroke that was read from a file would even take the whole file
/// with it.
class _Ink {
  new _(this.ids, this.rows, this.lengths, this.points);

  factory of(Iterable<EditorPage> pages, Set<int> rows) {
    final strokes = [
      for (final page in pages)
        if (rows.contains(InkScan._rowOf(page)))
          for (final stroke in page.strokes)
            if (_isWriting(stroke)) (page, stroke),
    ];
    final points = Float64List(
      strokes.fold(0, (sum, stroke) => sum + stroke.$2.length * 2),
    );
    var at = 0;
    for (final (page, stroke) in strokes) {
      final origin = page.tile?.origin ?? Offset.zero;
      for (final point in stroke.path) {
        points[at++] = point.dx + origin.dx;
        points[at++] = point.dy + origin.dy;
      }
    }
    return _Ink._(
      [for (final (_, stroke) in strokes) stroke.id],
      [for (final (page, _) in strokes) InkScan._rowOf(page)],
      [for (final (_, stroke) in strokes) stroke.length],
      points,
    );
  }

  final List<String> ids;
  final List<int> rows, lengths;
  final Float64List points;

  int get length => ids.length;

  List<InkStroke> unpack() {
    var at = 0;
    return [
      for (final (index, id) in ids.indexed)
        InkStroke(id, [
          for (var i = 0; i < lengths[index]; i++)
            Offset(points[at++], points[at++]),
        ]),
    ];
  }
}
