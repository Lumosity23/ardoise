import 'dart:ui';

import 'package:flutter/foundation.dart';

/// Where an excerpt was cut from. The excerpt itself is a frozen image; this
/// only leads back to its source as it is today.
@immutable
class ExcerptOrigin {
  const new({required this.noteId, required this.pageId, required this.area});

  final String noteId;
  final String pageId;

  /// The rectangle cut, in the coordinates of that page.
  final Rect area;

  Map<String, dynamic> toJson() => {
    'n': noteId,
    'g': pageId,
    'x': area.left,
    'y': area.top,
    'w': area.width,
    'h': area.height,
  };

  static ExcerptOrigin? fromJson(Object? json) {
    if (json is! Map) return null;
    final noteId = json['n'];
    final pageId = json['g'];
    if (noteId is! String || pageId is! String) return null;
    double read(String key) => (json[key] as num?)?.toDouble() ?? 0;
    return ExcerptOrigin(
      noteId: noteId,
      pageId: pageId,
      area: Rect.fromLTWH(read('x'), read('y'), read('w'), read('h')),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is ExcerptOrigin &&
      other.noteId == noteId &&
      other.pageId == pageId &&
      other.area == area;

  @override
  int get hashCode => Object.hash(noteId, pageId, area);
}
