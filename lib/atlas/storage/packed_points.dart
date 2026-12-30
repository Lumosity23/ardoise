import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

import 'package:bson/bson.dart';
import 'package:perfect_freehand/perfect_freehand.dart';

/// The points of a stroke as they are in the file, one after the other: `x y`
/// or `x y pressure`, in 32 bits each. They are read where they are, so that a
/// sheet with a year of lessons opens without unfolding millions of points
/// nobody looks at.
class PackedPoints {
  const new(this._data, this.start, this.length, {required this.hasPressure});

  factory of(Iterable<PointVector> points) {
    final finite = [
      for (final point in points)
        if (point.isFinite) point,
    ];
    final hasPressure = finite.any((point) => point.pressure != null);
    final width = hasPressure ? 3 : 2;
    final data = ByteData(finite.length * width * 4);
    var at = 0;
    void write(double value) {
      data.setFloat32(at, value, .little);
      at += 4;
    }

    for (final point in finite) {
      write(point.x);
      write(point.y);
      if (hasPressure) write(point.pressure ?? double.nan);
    }
    return PackedPoints(data, 0, finite.length, hasPressure: hasPressure);
  }

  /// The points of a stroke in BSON, each in a little box of its own, or null
  /// if they aren't written that way.
  static PackedPoints? ofBson(Object? points) {
    if (points is PackedPoints) return points;
    if (points is! List) return null;
    var hasPressure = false;
    for (final point in points) {
      if (point is! BsonBinary) return null;
      final size = point.byteList.length;
      if (size != 8 && size != 12) return null;
      hasPressure |= size == 12;
    }
    final width = hasPressure ? 12 : 8;
    final bytes = Uint8List(points.length * width);
    final data = ByteData.sublistView(bytes);
    var at = 0;
    for (final point in points.cast<BsonBinary>()) {
      bytes.setAll(at, point.byteList);
      if (hasPressure && point.byteList.length == 8) {
        data.setFloat32(at + 8, double.nan, .little);
      }
      at += width;
    }
    return PackedPoints(data, 0, points.length, hasPressure: hasPressure);
  }

  final ByteData _data;

  /// Where the first point is in the data.
  final int start;
  final int length;

  /// A point without one among others that have one is `NaN`.
  final bool hasPressure;

  int get _width => hasPressure ? 12 : 8;
  int get sizeInBytes => length * _width;

  Uint8List get bytes =>
      Uint8List.sublistView(_data, start, start + sizeInBytes);

  double x(int index) => _data.getFloat32(start + index * _width, .little);
  double y(int index) => _data.getFloat32(start + index * _width + 4, .little);
  double? pressure(int index) {
    if (!hasPressure) return null;
    final value = _data.getFloat32(start + index * _width + 8, .little);
    return value.isNaN ? null : value;
  }

  Iterable<Offset> get path =>
      Iterable.generate(length, (index) => Offset(x(index), y(index)));

  /// What is around the points, or null if there are none.
  Rect? get bounds {
    if (length == 0) return null;
    var left = double.infinity, top = double.infinity;
    var right = double.negativeInfinity, bottom = double.negativeInfinity;
    for (var index = 0; index < length; index++) {
      final x = this.x(index), y = this.y(index);
      left = math.min(left, x);
      right = math.max(right, x);
      top = math.min(top, y);
      bottom = math.max(bottom, y);
    }
    return Rect.fromLTRB(left, top, right, bottom);
  }

  List<PointVector> unpack() => [
    for (var index = 0; index < length; index++)
      PointVector(x(index), y(index), pressure(index)),
  ];

  List<BsonBinary> toBson() => [
    for (var index = 0; index < length; index++)
      BsonBinary.from(
        Uint8List.fromList(
          Uint8List.sublistView(
            _data,
            start + index * _width,
            start + index * _width + (pressure(index) == null ? 8 : _width),
          ),
        ),
      ),
  ];
}
