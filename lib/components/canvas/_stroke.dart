import 'dart:math';

import 'package:collection/collection.dart';
import 'package:fixnum/fixnum.dart';
import 'package:flutter/material.dart';
import 'package:logging/logging.dart';
import 'package:one_dollar_unistroke_recognizer/one_dollar_unistroke_recognizer.dart';
import 'package:perfect_freehand/perfect_freehand.dart';
import 'package:saber/atlas/storage/packed_points.dart';
import 'package:saber/atlas/storage/stored_note.dart';
import 'package:saber/atlas/stray_ink.dart';
import 'package:saber/atlas/stroke_journal.dart';
import 'package:saber/components/canvas/_circle_stroke.dart';
import 'package:saber/components/canvas/_rectangle_stroke.dart';
import 'package:saber/data/extensions/list_extensions.dart';
import 'package:saber/data/extensions/point_extensions.dart';
import 'package:sbn/has_size.dart';
import 'package:sbn/tool_id.dart';

class Stroke {
  static final log = Logger('Stroke');

  /// Atlas: they stay packed as they are in the file until someone needs them
  /// one by one, which is when the stroke is on the screen.
  @visibleForTesting
  @protected
  List<PointVector> get points {
    if (_packed case final packed?) {
      _points = packed.unpack();
      _packed = null;
    }
    return _points ??= [];
  }

  List<PointVector>? _points;
  PackedPoints? _packed;

  /// Atlas: the points as they go to the file.
  PackedPoints get packedPoints => _packed ?? PackedPoints.of(points);

  bool get isEmpty => length == 0;
  int get length => _packed?.length ?? points.length;

  /// Atlas: where the pen went, to read the handwriting.
  Iterable<Offset> get path =>
      _packed?.path ?? points.map((point) => Offset(point.dx, point.dy));
  Iterable<double?> get pressures => switch (_packed) {
    final packed? => Iterable.generate(packed.length, packed.pressure),
    null => points.map((point) => point.pressure),
  };

  /// Atlas: what is around the middle of the line, or null without points.
  Rect? get inkBounds {
    if (_packed case final packed?) return packed.bounds;
    if (points.isEmpty) return null;
    var left = double.infinity, top = double.infinity;
    var right = double.negativeInfinity, bottom = double.negativeInfinity;
    for (final point in points) {
      left = min(left, point.dx);
      right = max(right, point.dx);
      top = min(top, point.dy);
      bottom = max(bottom, point.dy);
    }
    return Rect.fromLTRB(left, top, right, bottom);
  }

  int pageIndex;
  HasSize page;
  final ToolId toolId;

  /// Atlas: identifies this stroke across devices and in the journal.
  /// It changes only when the stroke is moved or recoloured, see
  /// `StrokeLedger`.
  String id;

  /// Atlas: [StrokeAuthor.user] or [StrokeAuthor.ai].
  final String author;

  /// Atlas: what the pen that drew this stroke means (a title, a definition),
  /// or `null`.
  String? role;

  /// Atlas: where to say that this stroke changes, once the ledger has seen it
  /// and a change to it must be journaled.
  Set<Stroke>? atlasChanged;
  Stroke? _atlasPristine;

  /// Atlas: called before the first change to this stroke since the ledger saw
  /// it. Keeps a copy of the stroke as it was, with the same id.
  @protected
  void atlasBeforeChange() {
    if (atlasChanged == null || _atlasPristine != null) return;
    _atlasPristine = copy()..id = id;
    atlasChanged!.add(this);
  }

  /// Atlas: the copy made by [atlasBeforeChange], or `null` if the stroke was
  /// not changed. Taking it forgets it.
  Stroke? takeAtlasPristine() {
    final pristine = _atlasPristine;
    _atlasPristine = null;
    return pristine;
  }

  /// Atlas: a stroke like this one with one width, through [path] exactly.
  Stroke atlasThrough(List<Offset> path, {String? id}) {
    final pressures = [for (final point in points) ?point.pressure]..sort();
    // Without a pen, the pressure is simulated and mostly low.
    final pressure = pressures.isEmpty
        ? (pressureEnabled ? 0.2 : 0.5)
        : pressures[pressures.length ~/ 2];
    return Stroke(
        color: color,
        pressureEnabled: pressureEnabled,
        options: options.copyWith(
          isComplete: true,
          smoothing: 0,
          streamline: 0,
          simulatePressure: false,
          // copies, as the pen shares these with all its strokes
          start: options.start.copyWith(taperEnabled: false, customTaper: null),
          end: options.end.copyWith(taperEnabled: false, customTaper: null),
        ),
        pageIndex: pageIndex,
        page: page,
        toolId: toolId,
        id: id,
      )
      ..points.addAll([
        for (final point in path) PointVector(point.dx, point.dy, pressure),
      ]);
  }

  static const defaultColor = Colors.black;
  static const defaultPressureEnabled = true;

  Color _color;
  Color get color => _color;
  set color(Color value) {
    if (value == _color) return;
    atlasBeforeChange();
    _color = value;
  }

  bool pressureEnabled;
  final StrokeOptions options;

  List<Offset>? _lowQualityPolygon, _highQualityPolygon;
  List<Offset> get lowQualityPolygon =>
      _lowQualityPolygon ??= getPolygon(quality: .low);
  List<Offset> get highQualityPolygon =>
      _highQualityPolygon ??= getPolygon(quality: .high);

  Path? _lowQualityPath, _highQualityPath;
  Path get lowQualityPath =>
      _lowQualityPath ??= getPath(lowQualityPolygon, smooth: false);
  Path get highQualityPath => _highQualityPath ??= getPath(highQualityPolygon);

  void shift(Offset offset) {
    if (offset == .zero) return;

    atlasBeforeChange();
    points.shift(offset);
    _lowQualityPolygon?.shift(offset);
    _highQualityPolygon?.shift(offset);
    _lowQualityPath = _lowQualityPath?.shift(offset);
    _highQualityPath = _highQualityPath?.shift(offset);
  }

  /// Atlas: removes what a pen drew without touching the tablet.
  void removePointsInTheAir() {
    final count = pointsInTheAir(points);
    if (count == 0) return;
    points.length -= count;
    markPolygonNeedsUpdating();
  }

  void markPolygonNeedsUpdating() {
    _lowQualityPolygon = null;
    _highQualityPolygon = null;
    _lowQualityPath = null;
    _highQualityPath = null;
  }

  new({
    required Color color,
    required this.pressureEnabled,
    required this.options,
    required this.pageIndex,
    required this.page,
    required this.toolId,
    String? id,
    this.author = StrokeAuthor.user,
    this.role,
    // ignore: prefer_initializing_formals
  }) : _color = color,
       id = id ?? newAtlasId();

  factory fromJson(
    Map<String, dynamic> json, {
    required int fileVersion,
    required int pageIndex,
    required HasSize page,
  }) {
    assert(json['i'] == pageIndex || json['i'] == null);
    if (json is StoredStroke &&
        fileVersion >= 13 &&
        json['shape'] == null &&
        json['ox'] == null &&
        json['oy'] == null) {
      return Stroke._fromStored(
        json,
        fileVersion: fileVersion,
        pageIndex: pageIndex,
        page: page,
      );
    }
    switch (json['shape'] as String?) {
      case null:
        break;
      case 'circle':
        return CircleStroke.fromJson(
          json,
          fileVersion: fileVersion,
          pageIndex: pageIndex,
          page: page,
        );
      case 'rect':
        return RectangleStroke.fromJson(
          json,
          fileVersion: fileVersion,
          pageIndex: pageIndex,
          page: page,
        );
      default:
        log.severe('Unknown shape: ${json['shape']}');
    }

    final ToolId toolId = .parsePenType(json['ty'], fallback: .fountainPen);

    final options = StrokeOptions.fromJson(json);
    final pressureEnabled = json['pe'] ?? defaultPressureEnabled;
    if (toolId == .shapePen) {
      // Set smoothing and streamline to 0 for ShapePen
      // to mitigate https://github.com/saber-notes/saber/issues/1587
      options.smoothing = 0;
      options.streamline = 0;
    }

    final Color color;
    switch (json['c']) {
      case (final int value):
        color = Color(value);
      case (final Int64 value):
        color = Color(value.toInt());
      case null:
        color = defaultColor;
      default:
        throw Exception(
          'Invalid color value: (${json['c'].runtimeType}) ${json['c']}',
        );
    }

    final offset = Offset(json['ox'] ?? 0, json['oy'] ?? 0);
    PackedPoints? packed;
    Iterable<PointVector> points = const [];
    if (fileVersion >= 13) {
      packed = PackedPoints.ofBson(json['p']);
      if (packed == null) throw FormatException('Points of ${json['id']}');
      if (offset != .zero) {
        points = packed.unpack().map((point) => point + offset);
        packed = null;
      }
    } else {
      points = (json['p'] as List<dynamic>).map(
        // ignore: deprecated_member_use_from_same_package
        (point) => PointExtensions.fromJson(
          json: Map<String, dynamic>.from(point),
          offset: offset,
        ),
      );
    }

    final stroke = Stroke(
      color: color,
      pressureEnabled: pressureEnabled,
      options: options,
      pageIndex: pageIndex,
      page: page,
      toolId: toolId,
      id: json['id'] as String?,
      author: json['au'] as String? ?? StrokeAuthor.user,
      role: json['ro'] as String?,
    );
    if (packed == null) return stroke..points.addAll(points);
    return stroke.._packed = packed;
  }

  /// Atlas: a stroke of each style, to make the thousands of others from.
  static final _models = Expando<Stroke>();

  factory _fromStored(
    StoredStroke stored, {
    required int fileVersion,
    required int pageIndex,
    required HasSize page,
  }) {
    final model = _models[stored.style] ??= Stroke.fromJson(
      {...stored.style, 'p': const <Object>[]},
      fileVersion: fileVersion,
      pageIndex: pageIndex,
      page: page,
    );
    return Stroke(
      color: model.color,
      pressureEnabled: model.pressureEnabled,
      options: model.options.copyWith(),
      pageIndex: pageIndex,
      page: page,
      toolId: model.toolId,
      id: stored.id,
      author: model.author,
      role: model.role,
    ).._packed = stored.points;
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'p': packedPoints.toBson(),
    'i': pageIndex,
    ..._styleJson(),
  };

  // these json keys should not be the same as the ones in [StrokeOptions.toJson]
  Map<String, dynamic> _styleJson() => {
    ...atlasJson()..remove('id'),
    'shape': null,
    'ty': toolId.id,
    'pe': pressureEnabled,
    'c': color.toARGB32(),
    ...options.toJson(),
  };

  /// Atlas: this stroke as it goes to the file, with one of the [styles] or a
  /// new one.
  Map<String, dynamic> toStored(Map<Object, Map<String, dynamic>> styles) {
    if (this is CircleStroke || this is RectangleStroke) return toJson();
    final StrokeOptions(:start, :end) = options;
    final key = (
      (author, role, toolId, pressureEnabled, color.toARGB32()),
      (options.size, options.thinning, options.smoothing, options.streamline),
      (options.simulatePressure, options.isComplete),
      (start.taperEnabled, start.customTaper, start.cap),
      (end.taperEnabled, end.customTaper, end.cap),
    );
    return StoredStroke(
      id,
      packedPoints,
      styles[key] ??= _styleJson(),
      pageIndex,
    );
  }

  void addPoint(Offset point, [double? pressure]) {
    if (!pressureEnabled) {
      pressure = null;
    } else if (pressure != null) {
      options.simulatePressure = false;
    }

    points.add(PointVector(point.dx, point.dy, pressure));
    markPolygonNeedsUpdating();
  }

  void addPoints(List<Offset> points) {
    for (final point in points) {
      addPoint(point);
    }
  }

  void popFirstPoint() {
    points.removeAt(0);
    markPolygonNeedsUpdating();
  }

  /// Points that are closer than this
  /// threshold multiplied by the stroke's size
  /// will be counted as duplicates.
  static const _optimisePointsThreshold = 0.1;

  /// Removes points that are too close together. See [_optimisePointsThreshold].
  ///
  /// This function is idempotent, so running it multiple times
  /// will not change the result.
  ///
  /// This function does not change [_polygonNeedsUpdating].
  void optimisePoints({double thresholdMultiplier = _optimisePointsThreshold}) {
    if (points.length <= 3) return;

    final minDistance = options.size * thresholdMultiplier;

    // Remove points with null pressure because they were duplicates
    points.removeWhere((point) => point.pressure == null);

    for (int i = 1; i < points.length - 1; i++) {
      final point = points[i];
      final prev = points[i - 1];
      final next = points[i + 1];

      if (prev.distanceSquaredTo(point) < minDistance * minDistance &&
          point.distanceSquaredTo(next) < minDistance * minDistance) {
        points.removeAt(i);
        i--;
      }
    }
  }

  @protected
  List<Offset> getPolygon({required StrokeQuality quality}) {
    if (!pressureEnabled) {
      options.simulatePressure = false;
    }
    final rememberSimulatedPressure =
        quality == .high && options.simulatePressure && options.isComplete;

    final polygon = getStroke(
      skipPoints(points, quality.N),
      options: switch (quality) {
        .low => options.copyWith(
          simulatePressure: false,
          smoothing: 0,
          streamline: 0,
        ),
        .high => options,
      },
      rememberSimulatedPressure: rememberSimulatedPressure,
    );

    if (rememberSimulatedPressure) {
      // Ensure we don't simulate pressure again
      options.simulatePressure = false;
      // Remove points that are too close together
      optimisePoints();
    }

    return polygon;
  }

  /// Returns a [Path] that represents the stroke.
  ///
  /// If [smooth] is true, and the stroke is complete,
  /// the path will be a smooth curve between the points in [polygon].
  ///
  /// Otherwise, the path will use straight lines between each point
  /// in [polygon] for performance.
  @protected
  Path getPath(List<Offset> polygon, {bool smooth = true}) {
    if (smooth && options.isComplete) {
      return smoothPathFromPolygon(polygon);
    }

    return Path()..addPolygon(polygon, true);
  }

  /// Returns a list with every Nth point in [points].
  static List<PointVector> skipPoints(List<PointVector> points, int N) {
    // Nothing is being skipped, just return [points].
    if (N <= 1) return points;

    // If we have too few points, skip less points
    final divided = points.length / N;
    const minDivided = 8;
    if (divided < minDivided) {
      N = (N * divided / minDivided).floor();
      if (N <= 1) return points;
    }

    return [
      for (int i = 0; i < points.length - 1; i += N) points[i],
      points.last,
    ];
  }

  static Path smoothPathFromPolygon(List<Offset> polygon) {
    final path = Path();
    path.moveTo(polygon.first.dx, polygon.first.dy);
    for (int i = 1; i < polygon.length - 1; i++) {
      final p1 = polygon[i];
      final p2 = polygon[i + 1];
      final mid = (p1 + p2) / 2;
      path.quadraticBezierTo(p1.dx, p1.dy, mid.dx, mid.dy);
    }
    return path..close();
  }

  String toSvgPath() {
    String toSvgPoint(Offset point) {
      return '${point.dx} '
          '${page.size.height - point.dy}';
    }

    // Remove NaN points, and convert to SVG coordinates
    final svgPoints = highQualityPolygon
        .where((offset) => offset.isFinite)
        .map(toSvgPoint);

    return svgPoints.isNotEmpty ? 'M${svgPoints.join('L')}' : '';
  }

  double get maxY => inkBounds?.bottom ?? 0;

  RecognizedUnistroke? detectShape() {
    if (points.length < 3) return null;
    return recognizeUnistroke(points);
  }

  /// Uses the one_dollar_unistroke_recognizer package
  /// only to recognize straight lines.
  ///
  /// In addition, the line must be sufficiently long
  /// relative to [options.size].
  bool isStraightLine([int minLength = 5]) {
    if (points.length < 3) return false;

    final recognized = recognizeUnistroke(
      points,
      overrideReferenceUnistrokes: default$1Unistrokes
          .where((unistroke) => unistroke.name == DefaultUnistrokeNames.line)
          .toList(),
    );
    if (recognized == null) return false;
    assert(recognized.name == DefaultUnistrokeNames.line);
    if (recognized.score < 0.7) return false;

    final sqrLength = points.first.distanceSquaredTo(points.last);
    final sqrMinLength = minLength * minLength * options.size * options.size;
    return sqrLength >= sqrMinLength;
  }

  /// Replaces the points in this stroke with a straight line.
  ///
  /// If the resulting line is close to horizontal or vertical,
  /// it will be snapped to be exactly horizontal or vertical.
  void convertToLine() {
    assert(points.length >= 2);

    // Use the average pressure
    final pressure = points.map((point) => point.pressure ?? 0.5).average;
    var firstPoint = PointVector.fromOffset(
      offset: points.first,
      pressure: pressure,
    );
    var lastPoint = PointVector.fromOffset(
      offset: points.last,
      pressure: pressure,
    );

    // Snap to the horizontal or vertical axis
    (firstPoint, lastPoint) = snapLine(firstPoint, lastPoint);

    points.clear();
    points.add(firstPoint);
    points.add(lastPoint);
    points.add(lastPoint);
    options.isComplete = true;
    options.start.taperEnabled = false;
    options.end.taperEnabled = false;
  }

  /// Snaps a line to either horizontal or vertical
  /// if the angle is close enough.
  static (PointVector firstPoint, PointVector lastPoint) snapLine(
    PointVector firstPoint,
    PointVector lastPoint,
  ) {
    final dx = (lastPoint.dx - firstPoint.dx).abs();
    final dy = (lastPoint.dy - firstPoint.dy).abs();
    final angle = atan2(dy, dx);

    const snapAngle = 5 * pi / 180; // 5 degrees
    if (angle < snapAngle) {
      // snap to horizontal
      return (
        firstPoint,
        PointVector(lastPoint.dx, firstPoint.dy, lastPoint.pressure),
      );
    } else if (angle > pi / 2 - snapAngle) {
      // snap to vertical
      return (
        firstPoint,
        PointVector(firstPoint.dx, lastPoint.dy, lastPoint.pressure),
      );
    } else {
      return (firstPoint, lastPoint);
    }
  }

  /// Atlas: the json keys that identify this stroke, see [id].
  Map<String, dynamic> atlasJson() => {
    'id': id,
    if (author != StrokeAuthor.user) 'au': author,
    if (role != null) 'ro': role,
  };

  Stroke copy() {
    final copy = Stroke(
      color: color,
      pressureEnabled: pressureEnabled,
      options: options.copyWith(),
      pageIndex: pageIndex,
      page: page,
      toolId: toolId,
      author: author,
      role: role,
    );
    if (_packed case final packed?) return copy.._packed = packed;
    return copy..points.addAll(points);
  }
}

enum StrokeQuality(
  /// We use every Nth point for this quality level.
  final int N,
) {
  low(4),
  high(1),
}
