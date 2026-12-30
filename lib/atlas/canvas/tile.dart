import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';

/// How a note is laid out, chosen when it is created and never changed.
enum NoteLayout {
  /// Pages of a fixed size, one under the other, as in Saber.
  pages,

  /// A plane without edges, cut into invisible tiles, see [TileCoord].
  canvas;

  static NoteLayout fromName(Object? name) =>
      name == canvas.name ? canvas : pages;
}

/// A square of the canvas. A tile is a Saber page whose place is given by these
/// coordinates in the grid instead of its rank in the note.
@immutable
class TileCoord {
  const new(this.x, this.y);

  /// The width of a Saber page, so that the background stays aligned.
  static const side = 1000.0;
  static const size = Size(side, side);

  /// The tile that holds [point] of the plane.
  factory containing(Offset point) =>
      TileCoord((point.dx / side).floor(), (point.dy / side).floor());

  /// The coordinates written in [id], or `null` if it is the id of a page.
  static TileCoord? fromId(Object? id) {
    if (id is! String) return null;
    final match = _idPattern.firstMatch(id);
    if (match == null) return null;
    return TileCoord(int.parse(match[1]!), int.parse(match[2]!));
  }

  static final _idPattern = RegExp(r'^t:(-?\d+):(-?\d+)$');

  /// The server names a page by a UUID: a tile's one holds its coordinates.
  /// The third group starts with 8, so it's never the random one of a page.
  static const _uuidPrefix = 'a71a5e00-7111-8000-';

  String get uuid {
    String hex(int n) => n.toUnsigned(32).toRadixString(16).padLeft(8, '0');
    final place = '${hex(x)}${hex(y)}';
    return '$_uuidPrefix${place.substring(0, 4)}-${place.substring(4)}';
  }

  /// The tile whose [uuid] this is, or `null` if it is the one of a page.
  static TileCoord? fromUuid(Object? uuid) {
    if (uuid is! String || !uuid.startsWith(_uuidPrefix)) return null;
    final place = uuid.substring(_uuidPrefix.length).replaceAll('-', '');
    int at(int i) =>
        int.parse(place.substring(i, i + 8), radix: 16).toSigned(32);
    return TileCoord(at(0), at(8));
  }

  final int x, y;

  /// Deduced from the coordinates: two devices writing offline in the same
  /// place write in the same tile.
  String get id => 't:$x:$y';

  /// The top left corner of the tile in the plane.
  Offset get origin => Offset(x * side, y * side);

  @override
  bool operator ==(Object other) =>
      other is TileCoord && other.x == x && other.y == y;

  @override
  int get hashCode => Object.hash(x, y);

  @override
  String toString() => id;
}
