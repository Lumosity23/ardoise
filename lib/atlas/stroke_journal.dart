import 'package:fixnum/fixnum.dart';
import 'package:uuid/uuid.dart';

const _uuid = Uuid();

/// A new identifier for a stroke or a journal operation. Generated on the
/// device, so that two devices never need to agree on one.
String newAtlasId() => _uuid.v4();

/// Who drew a stroke. The AI only appears from A4.
abstract final class StrokeAuthor {
  static const user = 'user';
  static const ai = 'ai';
}

/// The three things that can happen to a stroke. A stroke is never edited:
/// moving or recolouring it is an [erase] followed by an [add].
enum JournalOpKind {
  add,
  erase,
  restore;

  static JournalOpKind? fromName(Object? name) {
    for (final kind in values) {
      if (kind.name == name) return kind;
    }
    return null;
  }
}

class JournalOp {
  const new({
    required this.id,
    required this.timestamp,
    required this.device,
    required this.kind,
    required this.strokeId,
    required this.pageIndex,
    this.pageId,
  });

  final String id;

  /// Milliseconds since the epoch, UTC.
  final int timestamp;

  /// The device that wrote this operation.
  final String device;

  final JournalOpKind kind;
  final String strokeId;

  /// The index of the page when the operation was written, for reading a note
  /// without page ids. [pageId] is what to use.
  final int pageIndex;

  /// The page the stroke was on, which stays the same when pages are inserted
  /// or reordered. `null` for operations written before pages had an id.
  final String? pageId;

  Map<String, dynamic> toJson() => {
    'id': id,
    't': timestamp,
    'd': device,
    'o': kind.name,
    's': strokeId,
    'p': pageIndex,
    if (pageId != null) 'g': pageId,
  };

  /// Returns `null` for an operation this version does not understand, so that
  /// a journal written by a newer version never breaks the note.
  static JournalOp? fromJson(Map<String, dynamic> json) {
    final kind = JournalOpKind.fromName(json['o']);
    final id = json['id'];
    final strokeId = json['s'];
    if (kind == null || id is! String || strokeId is! String) return null;
    return JournalOp(
      id: id,
      timestamp: switch (json['t']) {
        (final int value) => value,
        (final Int64 value) => value.toInt(),
        _ => 0,
      },
      device: json['d'] as String? ?? '',
      kind: kind,
      strokeId: strokeId,
      pageIndex: json['p'] as int? ?? 0,
      pageId: json['g'] as String?,
    );
  }
}

/// An append-only list of [JournalOp]s. Two journals add up without any rule
/// of priority: an operation is never changed once written.
class StrokeJournal {
  new([Iterable<JournalOp> ops = const []]) : ops = [...ops];

  final List<JournalOp> ops;

  void add(JournalOp op) => ops.add(op);

  /// The ids of the strokes that are visible once every operation is applied,
  /// in the order they were first added.
  Set<String> replay() {
    final visible = <String>{};
    for (final op in ops) {
      switch (op.kind) {
        case .add || .restore:
          visible.add(op.strokeId);
        case .erase:
          visible.remove(op.strokeId);
      }
    }
    return visible;
  }

  List<Map<String, dynamic>> toJson() => [for (final op in ops) op.toJson()];

  factory fromJson(List<dynamic>? json) => StrokeJournal([
    for (final op in json ?? const [])
      ?JournalOp.fromJson(op as Map<String, dynamic>),
  ]);
}
