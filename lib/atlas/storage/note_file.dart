import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart' show getCrc32;
import 'package:bson/bson.dart';
import 'package:fixnum/fixnum.dart';
import 'package:saber/atlas/canvas/tile.dart';
import 'package:saber/atlas/storage/packed_points.dart';
import 'package:saber/atlas/storage/stored_note.dart';
import 'package:saber/atlas/stroke_journal.dart';

/// How a note is kept on this device, see `docs/FORMAT.md`.
///
/// A note used to be one BSON document, written again from the first stroke to
/// the last at every save. Here a save adds a *part* at the end of the file: the
/// strokes and operations that are new, and the rest of the note if it changed.
/// The first part holds everything there was when the file was made.
///
/// Only the file changes: the note is handed over as the same map as before
/// (`z` its pages, `j` its journal, `e` its erased strokes), and what goes to
/// the server and to other apps stays in the BSON format.
abstract final class NoteFile {
  static const _magic = [0x41, 0x52, 0x44, 0x4F, 0x49, 0x53, 0x45, 1];

  static bool isPacked(Uint8List bytes) {
    if (bytes.length < _magic.length) return false;
    for (final (index, byte) in _magic.indexed) {
      if (bytes[index] != byte) return false;
    }
    return true;
  }

  /// The note in [bytes], in this format or in BSON.
  static Map<String, dynamic> read(Uint8List bytes) => open(bytes).$1;

  /// The note in [bytes], and what it takes to add to the file. A BSON file has
  /// to be written again first.
  static (Map<String, dynamic> note, NoteTail? tail) open(Uint8List bytes) {
    if (isPacked(bytes)) return _Reader(bytes).read();
    return (
      Map<String, dynamic>.from(
        BsonCodec.deserialize(BsonBinary.from(bytes)) as Map,
      ),
      null,
    );
  }

  /// The rest of the note in [file], without its strokes and its journal, or
  /// null if it's not in this format. Only that is read: a long course takes no
  /// longer than a short one.
  static Uint8List? headIn(File file) {
    final input = file.openSync();
    try {
      final length = input.lengthSync();
      if (!isPacked(input.readSync(_magic.length))) return null;
      (int, int)? head;
      ByteData next(int at, int count) {
        input.setPositionSync(at);
        return ByteData.sublistView(input.readSync(count));
      }

      var at = _magic.length;
      while (at + _frame <= length) {
        final size = next(at, 4).getUint32(0, .little);
        final end = at + 8 + size;
        if (size == 0 || end + 4 > length) break;
        if (next(end, 4).getUint32(0, .little) != size) break;
        for (var section = at + 8; section < end;) {
          final start = next(section, 5);
          final size = start.getUint32(1, .little);
          if (start.getUint8(0) == _head) head = (section + 5, size);
          section += 5 + size;
        }
        at = end + 4;
      }
      if (head == null) return null;
      input.setPositionSync(head.$1);
      return input.readSync(head.$2);
    } finally {
      input.closeSync();
    }
  }

  /// A whole file with [note].
  static (Uint8List bytes, NoteTail tail) write(Map<String, dynamic> note) {
    final tail = NoteTail._();
    final writer = _Writer(tail);
    final strokes = _Bytes(), ops = _Bytes();
    for (final page in _maps(note['z'])) {
      final name = page['pid'];
      if (name is! String) continue;
      for (final stroke in _maps(page['s'])) {
        writer.stroke(strokes, stroke, writer.name(name), isErased: false);
      }
    }
    for (final stroke in _maps(note['e'])) {
      final index = stroke['i'];
      writer.stroke(strokes, stroke, index is int ? index : 0, isErased: true);
    }
    for (final op in _maps(note['j'])) writer.op(ops, op);
    final part = writer.part(_headOf(note), strokes, ops);
    final file = _Bytes(_magic.length + part.length + _frame)
      ..add(_magic)
      ..addPart(part);
    tail
      ..length = file.length
      ..firstLength = file.length;
    return (file.take(), tail);
  }

  /// [note] as one BSON document, for other apps and other devices.
  static Uint8List writeBson(Map<String, dynamic> note) => BsonCodec.serialize({
    ...note,
    'z': [
      for (final page in _maps(note['z']))
        {
          ...page,
          if (page['s'] case final List strokes)
            's': [
              for (final stroke in _maps(strokes)) StoredStroke.plain(stroke),
            ],
        },
    ],
    if (note['e'] case final List strokes)
      'e': [for (final stroke in _maps(strokes)) StoredStroke.plain(stroke)],
    if (note['j'] case final List ops)
      'j': [
        for (final op in _maps(ops)) {...op},
      ],
  }).byteList;

  /// What to add at the end of the file of [tail]: the operations written since
  /// the last time, the strokes they name that aren't in the file yet, and the
  /// rest of the note, without its strokes, if it changed.
  ///
  /// Once this is in the file, [NoteTail.length] is its new length. If it can't
  /// be written, the [tail] is of no use any more.
  static Uint8List writeNext(
    NoteTail tail, {
    required Map<String, dynamic> head,
    required Iterable<Map<String, dynamic>> strokes,
    required Iterable<Map<String, dynamic>> ops,
  }) {
    final writer = _Writer(tail);
    final newStrokes = _Bytes(), newOps = _Bytes();
    for (final stroke in strokes) {
      // the operation that adds it says where it goes
      writer.stroke(newStrokes, stroke, 0, isErased: false);
    }
    for (final op in ops) writer.op(newOps, op);
    final part = writer.part(_headOf(head), newStrokes, newOps);
    if (part.length == 0) return Uint8List(0);
    final bytes = (_Bytes(part.length + _frame)..addPart(part)).take();
    tail.length += bytes.length;
    return bytes;
  }

  /// The note without its strokes and its journal. Lists that are there but
  /// empty stay, as nothing else will bring them back.
  static Map<String, dynamic> _headOf(Map<String, dynamic> note) {
    Map<String, dynamic> without(
      Map<String, dynamic> map,
      Set<String> keys,
    ) => {
      for (final MapEntry(:key, :value) in map.entries)
        if (!keys.contains(key) || value is List && value.isEmpty) key: value,
    };
    return {
      ...without(note, const {'j', 'e'}),
      if (note['z'] != null)
        'z': [
          for (final page in _maps(note['z']))
            if (page['pid'] is! String)
              // it keeps its strokes: nothing could name it
              page
            else ...[
              {
                ...without(page, const {'s'}),
                if (page['s'] case [_, ...]) hasStrokes: true,
              },
            ],
        ],
    };
  }

  /// On a page of the rest of the note: there are strokes on it.
  static const hasStrokes = 'n';

  static List<Map<String, dynamic>> _maps(Object? list) =>
      list is List ? list.cast<Map<String, dynamic>>() : const [];

  /// What is around a part: its length and its checksum before, its length
  /// again after.
  static const _frame = 12;

  // The sections of a part.
  static const _names = 1, _styles = 2, _strokes = 3, _ops = 4, _head = 5;

  // The flags of a stroke or of an operation.
  static const _isPlain = 1, _hasPressure = 2, _isErased = 4;
  static const _hasPage = 2, _kindShift = 4;
}

/// Where the file of a note ends and what has been named in it so far: what it
/// takes to add to it.
class NoteTail {
  new _();

  /// How long the file is.
  var length = 0;

  /// How long its first part is, the one that holds the whole note.
  var firstLength = 0;

  /// What was added since the whole note was written.
  int get added => length - firstLength;

  final _names = <String, int>{};
  final _styles = <String, int>{};
  var _head = Uint8List(0);
}

// --------------------------------------------------------------------- writing

/// Bytes that are written one after the other.
class _Bytes([int size = 256]) {
  var _bytes = Uint8List(size);
  late var _data = ByteData.sublistView(_bytes);
  var length = 0;

  void _need(int count) {
    if (length + count <= _bytes.length) return;
    final larger = Uint8List((length + count) * 2)..setRange(0, length, _bytes);
    _bytes = larger;
    _data = ByteData.sublistView(larger);
  }

  void u8(int value) {
    _need(1);
    _bytes[length++] = value;
  }

  void u32(int value) {
    _need(4);
    _data.setUint32(length, value, .little);
    length += 4;
  }

  void i64(int value) {
    _need(8);
    // in two halves, as a browser has no 64 bit integers
    _data
      ..setUint32(length, value % 0x100000000, .little)
      ..setInt32(length + 4, (value / 0x100000000).floor(), .little);
    length += 8;
  }

  void add(List<int> bytes) {
    _need(bytes.length);
    _bytes.setAll(length, bytes);
    length += bytes.length;
  }

  void addBson(Map<String, dynamic> map) => add(_bson(map));

  /// Nearly all the names in a note are UUIDs: 16 bytes instead of 36.
  /// Returns whether this one is.
  static bool isUuid(String id) {
    if (id.length != 36) return false;
    for (var i = 0; i < 36; i++) {
      final unit = id.codeUnitAt(i);
      if (i == 8 || i == 13 || i == 18 || i == 23) {
        if (unit != 0x2D) return false;
      } else if (_digitOf(unit) < 0) {
        return false;
      }
    }
    return true;
  }

  static int _digitOf(int unit) => unit >= 0x30 && unit <= 0x39
      ? unit - 0x30
      : unit >= 0x61 && unit <= 0x66
      ? unit - 0x57
      : -1;

  /// A byte tells a UUID from another name.
  void id(String id) {
    if (isUuid(id)) {
      _need(17);
      _bytes[length++] = 0;
      for (var i = 0; i < 36; i += 2) {
        if (i == 8 || i == 13 || i == 18 || i == 23) i++;
        _bytes[length++] =
            _digitOf(id.codeUnitAt(i)) << 4 | _digitOf(id.codeUnitAt(i + 1));
      }
      return;
    }
    final text = utf8.encode(id);
    u8(1);
    u32(text.length);
    add(text);
  }

  void section(int kind, _Bytes content) {
    if (content.length == 0) return;
    u8(kind);
    u32(content.length);
    add(content.take());
  }

  void addPart(_Bytes part) {
    final content = part.take();
    u32(content.length);
    u32(getCrc32(content));
    add(content);
    u32(content.length);
  }

  Uint8List take() => Uint8List.sublistView(_bytes, 0, length);
}

Uint8List _bson(Map<String, dynamic> map) => BsonCodec.serialize(map).byteList;

class _Writer {
  new(this.tail);

  final NoteTail tail;
  final _newNames = _Bytes(), _newStyles = _Bytes();
  final _known = Map<Map<String, dynamic>, int>.identity();

  /// The number of a [name] that comes again and again: a page, a device.
  int name(String name) => tail._names.putIfAbsent(name, () {
    final text = utf8.encode(name);
    _newNames
      ..u32(text.length)
      ..add(text);
    return tail._names.length;
  });

  int _style(Map<String, dynamic> style) =>
      _known[style] ??= tail._styles.putIfAbsent(keyOf(style), () {
        _newStyles.addBson(style);
        return tail._styles.length;
      });

  static String keyOf(Map<String, dynamic> style) {
    final keys = style.keys.toList()..sort();
    return jsonEncode([
      for (final key in keys) ...[key, style[key]],
    ], toEncodable: _toText);
  }

  static Object _toText(Object? value) => switch (value) {
    Int64() => value.toInt(),
    BsonBinary() => value.byteList,
    _ => '$value',
  };

  void stroke(
    _Bytes to,
    Map<String, dynamic> stroke,
    int page, {
    required bool isErased,
  }) {
    final erased = isErased ? NoteFile._isErased : 0;
    final stored = StoredStroke.of(stroke);
    if (stored == null) {
      to
        ..u8(NoteFile._isPlain | erased)
        ..u32(page)
        ..addBson(StoredStroke.plain(stroke));
      return;
    }
    final points = stored.points;
    to
      ..u8(erased | (points.hasPressure ? NoteFile._hasPressure : 0))
      ..u32(page)
      ..u32(_style(stored.style))
      ..id(stored.id)
      ..u32(points.length)
      ..add(points.bytes);
  }

  void op(_Bytes to, Map<String, dynamic> map) {
    final op = StoredOp.of(map);
    if (op == null) {
      to
        ..u8(NoteFile._isPlain)
        ..addBson({...map});
      return;
    }
    final page = op.pageId;
    to
      ..u8(
        op.kind.index << NoteFile._kindShift |
            (page == null ? 0 : NoteFile._hasPage),
      )
      ..i64(op.timestamp)
      ..u32(name(op.device))
      ..u32(op.pageIndex)
      ..id(op.id)
      ..id(op.strokeId);
    if (page != null) to.u32(name(page));
  }

  _Bytes part(Map<String, dynamic> head, _Bytes strokes, _Bytes ops) {
    final bytes = _bson(head);
    final isSame = _areSame(bytes, tail._head);
    tail._head = bytes;
    return _Bytes(strokes.length + ops.length + bytes.length + 1024)
      ..section(NoteFile._names, _newNames)
      ..section(NoteFile._styles, _newStyles)
      ..section(NoteFile._strokes, strokes)
      ..section(NoteFile._ops, ops)
      ..section(NoteFile._head, isSame ? _Bytes(0) : (_Bytes()..add(bytes)));
  }

  static bool _areSame(Uint8List a, Uint8List b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}

// --------------------------------------------------------------------- reading

class _Reader {
  new(this._bytes) : _data = ByteData.sublistView(_bytes);

  final Uint8List _bytes;
  final ByteData _data;
  var _at = 0;

  final _names = <String>[];
  final _styles = <Map<String, dynamic>>[];

  /// The strokes on each page, by the name of the page.
  final _strokesOn = <String, List<Map<String, dynamic>>>{};
  final _erased = <String, Map<String, dynamic>>{};
  final _ops = <Map<String, dynamic>>[];
  (int, int)? _head;

  /// The parts that are whole. One the app had no time to finish isn't.
  Iterable<(int start, int end)> get _parts sync* {
    var at = NoteFile._magic.length;
    while (at + NoteFile._frame <= _bytes.length) {
      final length = _data.getUint32(at, .little);
      final start = at + 8, end = start + length;
      if (length == 0 || end + 4 > _bytes.length) return;
      if (_data.getUint32(end, .little) != length) return;
      final content = Uint8List.sublistView(_bytes, start, end);
      if (_data.getUint32(at + 4, .little) != getCrc32(content)) return;
      yield (start, end);
      at = end + 4;
    }
  }

  (Map<String, dynamic>, NoteTail) read() {
    final tail = NoteTail._();
    for (final (start, end) in _parts) {
      _readPart(start, end, isFirst: tail.firstLength == 0);
      tail.length = end + 4;
      if (tail.firstLength == 0) tail.firstLength = tail.length;
    }
    final head = _head;
    if (head == null)
      throw const FormatException('A note without a whole part');
    tail._head = Uint8List.sublistView(_bytes, head.$1, head.$2);
    for (final (index, name) in _names.indexed) tail._names[name] = index;
    for (final (index, style) in _styles.indexed) {
      tail._styles[_Writer.keyOf(style)] = index;
    }
    return (_note(tail._head), tail);
  }

  void _readPart(int start, int end, {required bool isFirst}) {
    _at = start;
    // The strokes that are only in this part, until an operation places them.
    final waiting = <String, Map<String, dynamic>>{};
    final before = _ops.length;
    while (_at < end) {
      final kind = _u8(), length = _u32();
      final last = _at + length;
      switch (kind) {
        case NoteFile._names:
          while (_at < last) _names.add(_text(_u32()));
        case NoteFile._styles:
          while (_at < last) _styles.add(_nextBson());
        case NoteFile._strokes:
          while (_at < last) _readStroke(isFirst ? null : waiting);
        case NoteFile._ops:
          while (_at < last) _ops.add(_readOp());
        case NoteFile._head:
          _head = (_at, last);
      }
      // what a newer version adds is skipped
      _at = last;
    }
    if (isFirst) return;
    for (final op in _ops.skip(before)) _apply(op, waiting);
    // Never lost, even if nothing says where they go.
    for (final stroke in waiting.values) {
      _erased[stroke['id'] as String] = stroke;
    }
  }

  void _readStroke(Map<String, Map<String, dynamic>>? waiting) {
    final flags = _u8(), page = _u32();
    final isErased = flags & NoteFile._isErased != 0;
    final Map<String, dynamic> stroke;
    if (flags & NoteFile._isPlain != 0) {
      stroke = _nextBson();
    } else {
      final style = _styles[_u32()], id = _id(), length = _u32();
      final points = PackedPoints(
        _data,
        _at,
        length,
        hasPressure: flags & NoteFile._hasPressure != 0,
      );
      _at += points.sizeInBytes;
      stroke = StoredStroke(id, points, style, isErased ? page : 0);
    }
    if (waiting != null) {
      waiting[stroke['id'] as String] = stroke;
    } else if (isErased) {
      _erased['${stroke['id']}'] = stroke;
    } else {
      _on(_names[page]).add(stroke);
    }
  }

  List<Map<String, dynamic>> _on(String page) => _strokesOn[page] ??= [];

  Map<String, dynamic> _readOp() {
    final flags = _u8();
    if (flags & NoteFile._isPlain != 0) return _nextBson();
    final time = _i64(), device = _names[_u32()];
    final pageIndex = _u32().toSigned(32), id = _id(), strokeId = _id();
    return StoredOp(
      JournalOp(
        id: id,
        timestamp: time,
        device: device,
        kind: JournalOpKind.values[flags >> NoteFile._kindShift],
        strokeId: strokeId,
        pageIndex: pageIndex,
        pageId: flags & NoteFile._hasPage == 0 ? null : _names[_u32()],
      ),
    );
  }

  void _apply(
    Map<String, dynamic> op,
    Map<String, Map<String, dynamic>> waiting,
  ) {
    final id = op['s'] as String, page = op['g'] as String?;
    switch (JournalOpKind.fromName(op['o'])) {
      case .add || .restore:
        final stroke = waiting.remove(id) ?? _erased.remove(id);
        if (stroke != null) _on(page ?? '').add(stroke);
      case .erase:
        // It's where the operation says, or it went somewhere else since.
        for (final strokes in [?_strokesOn[page], ..._strokesOn.values]) {
          final index = strokes.lastIndexWhere((stroke) => stroke['id'] == id);
          if (index == -1) continue;
          _erased[id] = strokes.removeAt(index);
          return;
        }
      case null:
    }
  }

  /// The note, with the strokes put back on its pages.
  Map<String, dynamic> _note(Uint8List head) {
    final note = _bsonOf(head);
    final pages = [...NoteFile._maps(note['z'])];
    final byName = {for (final page in pages) page['pid']: page};
    for (final MapEntry(key: name, value: strokes) in _strokesOn.entries) {
      if (strokes.isEmpty) continue;
      var page = byName[name];
      if (page == null) {
        // The rest of the note is written at each save, so this can't be. But
        // a stroke is never left behind.
        final tile = TileCoord.fromId(name);
        if (tile != null || pages.isEmpty) {
          pages.add(
            page = {
              'pid': name,
              if (tile != null) ...{
                'w': TileCoord.side,
                'h': TileCoord.side,
                'x': tile.x,
                'y': tile.y,
              },
            },
          );
        } else {
          page = pages.last;
        }
      }
      page['s'] = [...?(page['s'] as List?), ...strokes];
    }
    for (final (index, page) in pages.indexed) {
      page.remove(NoteFile.hasStrokes);
      for (final stroke in NoteFile._maps(page['s'])) stroke['i'] = index;
    }
    if (pages.isNotEmpty) note['z'] = pages;
    if (_erased.isNotEmpty) note['e'] = _erased.values.toList();
    if (_ops.isNotEmpty) note['j'] = _ops;
    return note;
  }

  // ------------------------------------------------------------- the bytes

  int _u8() => _bytes[_at++];

  int _u32() {
    final value = _data.getUint32(_at, .little);
    _at += 4;
    return value;
  }

  int _i64() {
    final low = _u32();
    final high = _data.getInt32(_at, .little);
    _at += 4;
    return high * 0x100000000 + low;
  }

  String _text(int length) {
    final text = utf8.decode(Uint8List.sublistView(_bytes, _at, _at + length));
    _at += length;
    return text;
  }

  static final _hex = Uint16List.fromList([
    for (var byte = 0; byte < 256; byte++)
      _digit(byte >> 4) | _digit(byte & 15) << 8,
  ]);
  static int _digit(int value) => value < 10 ? 0x30 + value : 0x57 + value;
  final _uuid = Uint8List(36)
    ..[8] = 0x2D
    ..[13] = 0x2D
    ..[18] = 0x2D
    ..[23] = 0x2D;

  String _id() {
    if (_u8() != 0) return _text(_u32());
    for (var to = 0; to < 36; to += 2) {
      if (to == 8 || to == 13 || to == 18 || to == 23) to++;
      final digits = _hex[_bytes[_at++]];
      _uuid[to] = digits & 0xFF;
      _uuid[to + 1] = digits >> 8;
    }
    return String.fromCharCodes(_uuid);
  }

  Map<String, dynamic> _nextBson() {
    final end = _at + _data.getInt32(_at, .little);
    final map = _bsonAt(_at, end);
    _at = end;
    return map;
  }

  Map<String, dynamic> _bsonAt(int start, int end) =>
      _bsonOf(Uint8List.sublistView(_bytes, start, end));

  static Map<String, dynamic> _bsonOf(Uint8List bytes) =>
      Map<String, dynamic>.from(
        BsonCodec.deserialize(BsonBinary.from(bytes)) as Map,
      );
}
