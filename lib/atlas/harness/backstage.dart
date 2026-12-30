import 'dart:math';
import 'dart:typed_data';

/// The board's page on a screen nobody sees. Every script is played there
/// first, so that a student never sees a mistake, and it's where the teacher's
/// pictures of the board come from.
abstract class Backstage {
  /// A board rebuilt from its journal, then [work]. One at a time.
  Future<T> use<T>(
    BoardScene scene,
    Future<T> Function(BackstagePage page) work,
  );

  Future<void> close();
}

class const BoardScene({
  required final String board,
  required final List<Map<String, dynamic>> journal,
  required final Map<String, Object?> steps,

  /// Only what the student has seen, not what is still to come.
  final bool isLimited = false,
}) {
  Map<String, Object?> toJson() => {
    'seance': board,
    'journal': journal,
    'avances': steps,
    'limiter': isLimited,
  };
}

abstract class BackstagePage {
  /// Calls `coulisse.[name]` of the page.
  Future<Object?> call(String name, [Object? argument]);
  Future<void> resize(int width, int height);

  /// What is on the page, as a PNG.
  Future<Uint8List> shoot();
}

/// An area of the board.
class const Area(final num x, final num y, final num w, final num h) {
  new fromJson(Map<dynamic, dynamic> json)
    : this(
        json['x'] as num,
        json['y'] as num,
        json['w'] as num,
        json['h'] as num,
      );

  static Area? parse(String text) {
    final numbers = [
      for (final part in text.split(',')) num.tryParse(part.trim()),
    ];
    if (numbers.length != 4 || numbers.contains(null)) return null;
    final [x!, y!, w!, h!] = numbers;
    return w > 0 && h > 0 ? Area(x, y, w, h) : null;
  }

  bool isNear(Area other, {required num across, required num down}) =>
      other.x < x + w + across &&
      other.x + other.w > x - across &&
      other.y < y + h + down &&
      other.y + other.h > y - down;

  Area union(Area other) {
    final left = min(x, other.x), top = min(y, other.y);
    return Area(
      left,
      top,
      max(x + w, other.x + other.w) - left,
      max(y + h, other.y + other.h) - top,
    );
  }

  @override
  String toString() => 'x$x y$y $w×$h';
}

extension BoardPicture on BackstagePage {
  /// [area] with a [margin] around it, at most [longest] pixels long.
  Future<Uint8List> photograph(
    Area area, {
    num margin = 40,
    int longest = 1500,
  }) async {
    final width = area.w + 2 * margin, height = area.h + 2 * margin;
    final zoom = min(1.5, min(longest / width, longest / height));
    await resize(
      max(80, (width * zoom).ceil()),
      max(60, (height * zoom).ceil()),
    );
    await call('cadrer', {
      'x': area.x - margin,
      'y': area.y - margin,
      'z': zoom,
    });
    return shoot();
  }
}

/// The hidden page can't be used: the board can't be read nor written.
class BackstageProblem implements Exception {
  const new(this.message);
  final String message;

  @override
  String toString() => message;
}

/// What a script of the page complained of.
class ScriptError implements Exception {
  const new(this.message);
  final String message;

  @override
  String toString() => message;
}
