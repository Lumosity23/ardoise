import 'dart:collection';

import 'package:saber/atlas/storage/packed_points.dart';
import 'package:saber/atlas/stroke_journal.dart';

/// A stroke as it is in a file: a map like the one of the BSON format, but
/// thousands of strokes share one [style], and the points under `p` stay
/// packed.
class StoredStroke extends MapBase<String, dynamic> {
  new(this.id, this.points, this.style, [this.pageIndex = 0]);

  /// The stroke in [map], or null if it can't be kept that way.
  static StoredStroke? of(Map<String, dynamic> map) {
    if (map is StoredStroke) return map;
    final id = map['id'];
    final points = PackedPoints.ofBson(map['p']);
    final pageIndex = map['i'] ?? 0;
    if (id is! String || points == null || pageIndex is! int) return null;
    return StoredStroke(
      id,
      points,
      {...map}..removeWhere((key, _) => _own.contains(key)),
      pageIndex,
    );
  }

  static const _own = {'id', 'p', 'i'};

  String id;
  PackedPoints points;
  int pageIndex;

  /// Everything else: the pen, its colour, its size… Never changed in place.
  Map<String, dynamic> style;

  /// The stroke as it goes to the server and in the BSON format.
  Map<String, dynamic> toBson() => {...this, 'p': points.toBson()};

  /// [stroke], whatever it's kept in, as it goes to the server.
  static Map<String, dynamic> plain(Map<String, dynamic> stroke) =>
      switch (stroke) {
        StoredStroke() => stroke.toBson(),
        {'p': final PackedPoints points} => {...stroke, 'p': points.toBson()},
        _ => stroke,
      };

  @override
  Iterable<String> get keys => ['id', 'p', 'i', ...style.keys];

  @override
  Object? operator [](Object? key) => switch (key) {
    'id' => id,
    'p' => points,
    'i' => pageIndex,
    _ => style[key],
  };

  @override
  void operator []=(String key, dynamic value) {
    switch (key) {
      case 'id':
        id = value as String;
      case 'p':
        points = PackedPoints.ofBson(value)!;
      case 'i':
        pageIndex = value as int;
      default:
        style = {...style, key: value};
    }
  }

  @override
  Object? remove(Object? key) {
    final value = this[key];
    if (style.containsKey(key)) style = {...style}..remove(key);
    return value;
  }

  @override
  void clear() => throw UnsupportedError('A stroke is never emptied');
}

/// An operation of the journal, as a map like the one of the BSON format.
class StoredOp extends MapBase<String, dynamic> {
  const new(this.op);
  final JournalOp op;

  /// The operation in [map], or null if it holds something [JournalOp] doesn't.
  static JournalOp? of(Map<String, dynamic> map) {
    if (map is StoredOp) return map.op;
    if (map.keys.any((key) => !_keys.contains(key))) return null;
    if (map['p'] is! int || map['d'] is! String) return null;
    if (map.containsKey('g') && map['g'] is! String) return null;
    return JournalOp.fromJson(map);
  }

  static const _keys = {'id', 't', 'd', 'o', 's', 'p', 'g'};

  @override
  Iterable<String> get keys => [
    'id', 't', 'd', 'o', 's', 'p', if (op.pageId != null) 'g', //
  ];

  @override
  Object? operator [](Object? key) => switch (key) {
    'id' => op.id,
    't' => op.timestamp,
    'd' => op.device,
    'o' => op.kind.name,
    's' => op.strokeId,
    'p' => op.pageIndex,
    'g' => op.pageId,
    _ => null,
  };

  @override
  void operator []=(String key, dynamic value) =>
      throw UnsupportedError('An operation is never changed');
  @override
  Object? remove(Object? key) =>
      throw UnsupportedError('An operation is never changed');
  @override
  void clear() => throw UnsupportedError('An operation is never changed');
}
