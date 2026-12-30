import 'dart:ui' show Offset;

import 'package:perfect_freehand/perfect_freehand.dart';

extension PointExtensions on PointVector {
  @Deprecated(
    'Use PackedPoints instead; fromJson is only for backward compatibility',
  )
  static Point fromJson({
    required Map<String, dynamic> json,
    Offset offset = .zero,
  }) => Point(json['x'] + offset.dx, json['y'] + offset.dy, json['p']);

  PointVector operator +(Offset offset) =>
      PointVector(x + offset.dx, y + offset.dy, pressure);
}
