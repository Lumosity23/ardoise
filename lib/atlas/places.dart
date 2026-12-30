import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:logging/logging.dart';
import 'package:path_provider/path_provider.dart';
import 'package:saber/data/extensions/matrix4_extensions.dart';

/// Where one was in a note: how large the sheet was, what point of it was in
/// the corner of the screen, and when.
class Place {
  const new({
    required this.scale,
    required this.left,
    required this.top,
    required this.width,
    required this.time,
  });

  /// What [transform] shows on a sheet [width] wide.
  new of(Matrix4 transform, {required this.width, DateTime? time})
    : scale = transform.approxScale,
      left = transform.entry(0, 3),
      top = transform.entry(1, 3),
      time = time ?? DateTime.now();

  static Place? fromJson(dynamic json) => switch (json) {
    [
      final num scale,
      final num left,
      final num top,
      final num? width,
      final int time,
    ]
        when scale > 0 =>
      Place(
        scale: scale.toDouble(),
        left: left.toDouble(),
        top: top.toDouble(),
        width: width?.toDouble(),
        time: .fromMillisecondsSinceEpoch(time),
      ),
    _ => null,
  };

  final double scale, left, top;

  /// How wide the sheet was: pages shrink to fit. `null` if it wasn't known.
  final double? width;
  final DateTime time;

  Matrix4 get transform => Matrix4.identity()
    ..setTranslationRaw(left, top, 0)
    ..scaleByDouble(scale, scale, scale, 1);

  List<num?> toJson() => [
    double.parse(scale.toStringAsFixed(5)),
    double.parse(left.toStringAsFixed(1)),
    double.parse(top.toStringAsFixed(1)),
    width?.roundToDouble(),
    time.millisecondsSinceEpoch,
  ];
}

/// Where one was in each note, on this device: a note opens again where it was
/// left, even after the app was closed.
///
/// A note is known by its id. It keeps its place when it is renamed, moved, or
/// comes back from the bin.
class Places {
  @visibleForTesting
  new({this._directory, this._delay = const Duration(seconds: 2)});
  static var instance = Places();
  static final _log = Logger('Places');

  /// The ones that weren't opened for the longest time are forgotten.
  static const most = 500;

  final Directory? _directory;
  final Duration _delay;
  final _places = <String, Place>{};
  Timer? _timer;
  Future<void> _writing = .value();

  Future<File> get _file async {
    final directory =
        _directory ??
        Directory('${(await getApplicationSupportDirectory()).path}/ardoise');
    await directory.create(recursive: true);
    return File('${directory.path}/endroits.json');
  }

  /// To call before the first note is opened.
  Future<void> load() async {
    try {
      final file = await _file;
      if (!file.existsSync()) return;
      final json = jsonDecode(await file.readAsString()) as Map;
      for (final MapEntry(:key, :value) in json.entries) {
        if (Place.fromJson(value) case final place?) {
          _places.putIfAbsent(key as String, () => place);
        }
      }
    } catch (e, st) {
      _log.warning('Places not read', e, st);
    }
  }

  Place? operator [](String noteId) => _places[noteId];

  /// Called at every step while the sheet moves: it is written a bit later.
  void keep(String noteId, Place place) {
    _places
      ..remove(noteId)
      ..[noteId] = place;
    if (_places.length > most) _places.remove(_places.keys.first);
    _timer ??= Timer(_delay, flush);
  }

  /// Writes what isn't yet: the app may be closed at any time.
  Future<void> flush() {
    if (_timer == null) return _writing;
    _timer!.cancel();
    _timer = null;
    return _writing = _writing.then((_) => _write());
  }

  Future<void> _write() async {
    try {
      final file = await _file;
      final next = File('${file.path}.tmp');
      await next.writeAsString(jsonEncode(_places), flush: true);
      await next.rename(file.path);
    } catch (e, st) {
      _log.warning('Places not written', e, st);
    }
  }
}

/// A list that is found again where it was left, as long as the app is open.
class SamePlace extends StatefulWidget {
  const new({super.key, required this.name, required this.builder});

  /// What is shown: each folder has its own place.
  final String name;
  final Widget Function(BuildContext context, ScrollController controller)
  builder;

  static final _offsets = <String, double>{};

  @visibleForTesting
  static void forgetAll() => _offsets.clear();

  @override
  State<SamePlace> createState() => _SamePlaceState();
}

class _SamePlaceState extends State<SamePlace> {
  late ScrollController _controller;

  /// Where to go back to, while the page isn't long enough: what it shows may
  /// still have to be read.
  double? _wanted;

  @override
  void initState() {
    super.initState();
    _start();
  }

  void _start() {
    final before = SamePlace._offsets[widget.name] ?? 0;
    _wanted = before > 0 ? before : null;
    _controller = ScrollController(initialScrollOffset: before)
      ..addListener(_keep);
  }

  @override
  void didUpdateWidget(SamePlace old) {
    super.didUpdateWidget(old);
    if (old.name == widget.name) return;
    // the list is another one, and lets go of the old controller by itself
    final before = _controller;
    WidgetsBinding.instance.addPostFrameCallback((_) => before.dispose());
    before.removeListener(_keep);
    _start();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _keep() {
    if (_wanted != null || !_controller.hasClients) return;
    SamePlace._offsets[widget.name] = _controller.offset;
  }

  bool _onMetrics(ScrollMetricsNotification change) {
    final wanted = _wanted;
    if (wanted == null || change.depth != 0 || !_controller.hasClients) {
      return false;
    }
    final position = _controller.position;
    if (position.maxScrollExtent >= wanted) _wanted = null;
    final now = wanted.clamp(0.0, position.maxScrollExtent);
    if (now != position.pixels) _controller.jumpTo(now);
    return false;
  }

  /// Whoever scrolls knows better.
  bool _onUser(UserScrollNotification change) {
    if (change.depth == 0) _wanted = null;
    return false;
  }

  @override
  Widget build(BuildContext context) =>
      NotificationListener<ScrollMetricsNotification>(
        onNotification: _onMetrics,
        child: NotificationListener<UserScrollNotification>(
          onNotification: _onUser,
          child: KeyedSubtree(
            key: ValueKey(widget.name),
            child: widget.builder(context, _controller),
          ),
        ),
      );
}

/// Texts that were typed and not sent yet: they are still there when one comes
/// back, as long as the app is open.
abstract final class Drafts {
  static final _texts = <String, String>{};

  /// The field called [name], as it was left.
  static TextEditingController field(String name) {
    final field = TextEditingController(text: _texts[name]);
    return field..addListener(() => _texts[name] = field.text);
  }

  @visibleForTesting
  static void forgetAll() => _texts.clear();
}
