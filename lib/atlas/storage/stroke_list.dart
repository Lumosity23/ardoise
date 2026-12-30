import 'dart:collection';

import 'package:saber/components/canvas/_stroke.dart';

/// The strokes of a page. It counts its changes, so that nobody has to go
/// through a year of lessons to find the stroke that was just written.
class StrokeList extends ListBase<Stroke> {
  new([List<Stroke> strokes = const []]) : _strokes = [...strokes];

  /// [strokes] itself if it already counts its changes.
  factory of(List<Stroke> strokes) =>
      strokes is StrokeList ? strokes : StrokeList(strokes);

  final List<Stroke> _strokes;

  /// Another number after each change to the list. What changes in a stroke
  /// doesn't count.
  int get version => _version;
  var _version = 0;

  @override
  int get length => _strokes.length;
  @override
  set length(int length) {
    _version++;
    _strokes.length = length;
  }

  @override
  Stroke operator [](int index) => _strokes[index];
  @override
  void operator []=(int index, Stroke stroke) {
    _version++;
    _strokes[index] = stroke;
  }

  @override
  Iterator<Stroke> get iterator => _strokes.iterator;

  @override
  void add(Stroke element) {
    _version++;
    _strokes.add(element);
  }

  @override
  void addAll(Iterable<Stroke> iterable) {
    _version++;
    _strokes.addAll(iterable);
  }

  @override
  void insert(int index, Stroke element) {
    _version++;
    _strokes.insert(index, element);
  }

  @override
  bool remove(Object? element) {
    final isThere = _strokes.remove(element);
    if (isThere) _version++;
    return isThere;
  }

  @override
  Stroke removeAt(int index) {
    _version++;
    return _strokes.removeAt(index);
  }

  @override
  void sort([int Function(Stroke a, Stroke b)? compare]) {
    _version++;
    _strokes.sort(compare);
  }
}
