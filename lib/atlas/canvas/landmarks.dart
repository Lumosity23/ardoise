import 'dart:ui';

import 'package:collection/collection.dart';
import 'package:saber/atlas/canvas/bson_numbers.dart';
import 'package:saber/atlas/stroke_journal.dart';

/// A named place of a canvas.
class Landmark {
  const new({
    required this.id,
    required this.name,
    required this.position,
    required this.createdAt,
    required this.modifiedAt,
    this.author = StrokeAuthor.user,
    this.deleted = false,
  });

  final String id;
  final String name;

  /// In the coordinates of the plane.
  final Offset position;

  /// [StrokeAuthor.user] or [StrokeAuthor.ai].
  final String author;

  /// Milliseconds since the epoch. The landmarks in this order are the thread
  /// of the course.
  final int createdAt;

  /// Between two devices, the most recent change wins.
  final int modifiedAt;

  /// A deletion is only a mark: nothing written is destroyed.
  final bool deleted;

  Landmark copyWith({
    String? name,
    Offset? position,
    bool? deleted,
    required int modifiedAt,
  }) => Landmark(
    id: id,
    name: name ?? this.name,
    position: position ?? this.position,
    author: author,
    createdAt: createdAt,
    modifiedAt: modifiedAt,
    deleted: deleted ?? this.deleted,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'n': name,
    'x': position.dx,
    'y': position.dy,
    'au': author,
    'c': createdAt,
    'm': modifiedAt,
    if (deleted) 'del': true,
  };

  factory fromJson(Map<String, dynamic> json) => Landmark(
    id: json['id'] as String,
    name: json['n'] as String? ?? '',
    position: Offset(
      (json['x'] as num?)?.toDouble() ?? 0,
      (json['y'] as num?)?.toDouble() ?? 0,
    ),
    author: json['au'] as String? ?? StrokeAuthor.user,
    createdAt: readInt(json['c']),
    modifiedAt: readInt(json['m']),
    deleted: json['del'] == true,
  );
}

/// A line between two landmarks: it follows them when they move.
class LandmarkLink {
  const new({
    required this.id,
    required this.from,
    required this.to,
    required this.createdAt,
    required this.modifiedAt,
    this.label = '',
    this.deleted = false,
  });

  final String id;

  /// The ids of the two landmarks.
  final String from, to;

  /// Empty when the link has none.
  final String label;

  final int createdAt, modifiedAt;
  final bool deleted;

  LandmarkLink copyWith({
    String? label,
    bool? deleted,
    required int modifiedAt,
  }) => LandmarkLink(
    id: id,
    from: from,
    to: to,
    label: label ?? this.label,
    createdAt: createdAt,
    modifiedAt: modifiedAt,
    deleted: deleted ?? this.deleted,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'a': from,
    'b': to,
    if (label.isNotEmpty) 'n': label,
    'c': createdAt,
    'm': modifiedAt,
    if (deleted) 'del': true,
  };

  factory fromJson(Map<String, dynamic> json) => LandmarkLink(
    id: json['id'] as String,
    from: json['a'] as String? ?? '',
    to: json['b'] as String? ?? '',
    label: json['n'] as String? ?? '',
    createdAt: readInt(json['c']),
    modifiedAt: readInt(json['m']),
    deleted: json['del'] == true,
  );
}

/// The landmarks of a note and the links between them.
class CanvasMap {
  new({int Function()? clock})
    : clock = clock ?? (() => DateTime.now().millisecondsSinceEpoch);

  /// Reads the lists written in a note under `rep` and `lien`.
  factory fromJson(List<dynamic>? landmarks, List<dynamic>? links) {
    final map = CanvasMap();
    for (final json in landmarks ?? const []) {
      final landmark = Landmark.fromJson(json as Map<String, dynamic>);
      map._landmarks[landmark.id] = landmark;
    }
    for (final json in links ?? const []) {
      final link = LandmarkLink.fromJson(json as Map<String, dynamic>);
      map._links[link.id] = link;
    }
    return map;
  }

  int Function() clock;

  final _landmarks = <String, Landmark>{};
  final _links = <String, LandmarkLink>{};

  /// Every landmark, deleted ones included, in the order they were created.
  List<Landmark> get landmarks {
    final list = _landmarks.values.toList();
    mergeSort(list, compare: _byCreation);
    return list;
  }

  List<Landmark> get visibleLandmarks => [
    for (final landmark in landmarks)
      if (!landmark.deleted) landmark,
  ];

  List<LandmarkLink> get links => _links.values.toList();

  /// The links to draw: neither them nor their two ends are deleted.
  List<LandmarkLink> get visibleLinks => [
    for (final link in _links.values)
      if (!link.deleted && _isVisible(link.from) && _isVisible(link.to)) link,
  ];

  Landmark? landmark(String id) => _landmarks[id];

  bool get isEmpty => _landmarks.values.every((landmark) => landmark.deleted);

  Landmark addLandmark(
    String name,
    Offset position, {
    String author = StrokeAuthor.user,
  }) {
    // strictly after the last one, so that the order survives a fast clock
    final last = _landmarks.values.map((l) => l.createdAt).maxOrNull ?? 0;
    final now = _after(last);
    final landmark = Landmark(
      id: newAtlasId(),
      name: name,
      position: position,
      author: author,
      createdAt: now,
      modifiedAt: now,
    );
    return _landmarks[landmark.id] = landmark;
  }

  void renameLandmark(String id, String name) =>
      _change(id, (old, now) => old.copyWith(name: name, modifiedAt: now));

  void moveLandmark(String id, Offset position) => _change(
    id,
    (old, now) => old.copyWith(position: position, modifiedAt: now),
  );

  void removeLandmark(String id) =>
      _change(id, (old, now) => old.copyWith(deleted: true, modifiedAt: now));

  void restoreLandmark(String id) =>
      _change(id, (old, now) => old.copyWith(deleted: false, modifiedAt: now));

  LandmarkLink addLink(String from, String to, {String label = ''}) {
    final now = clock();
    final link = LandmarkLink(
      id: newAtlasId(),
      from: from,
      to: to,
      label: label,
      createdAt: now,
      modifiedAt: now,
    );
    return _links[link.id] = link;
  }

  void renameLink(String id, String label) => _changeLink(
    id,
    (old, now) => old.copyWith(label: label, modifiedAt: now),
  );

  void removeLink(String id) => _changeLink(
    id,
    (old, now) => old.copyWith(deleted: true, modifiedAt: now),
  );

  void restoreLink(String id) => _changeLink(
    id,
    (old, now) => old.copyWith(deleted: false, modifiedAt: now),
  );

  List<Map<String, dynamic>> landmarksToJson() => [
    for (final landmark in _landmarks.values) landmark.toJson(),
  ];

  List<Map<String, dynamic>> linksToJson() => [
    for (final link in _links.values) link.toJson(),
  ];

  bool _isVisible(String id) => _landmarks[id]?.deleted == false;

  /// Now, and in any case after [previous].
  int _after(int previous) {
    final now = clock();
    return now > previous ? now : previous + 1;
  }

  void _change(String id, Landmark Function(Landmark old, int now) change) {
    final old = _landmarks[id];
    if (old == null) return;
    _landmarks[id] = change(old, _after(old.modifiedAt));
  }

  void _changeLink(
    String id,
    LandmarkLink Function(LandmarkLink old, int now) change,
  ) {
    final old = _links[id];
    if (old == null) return;
    _links[id] = change(old, _after(old.modifiedAt));
  }

  static int _byCreation(Landmark a, Landmark b) =>
      a.createdAt.compareTo(b.createdAt);
}
