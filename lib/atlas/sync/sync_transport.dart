import 'dart:typed_data';

/// One value of a note's settings and the instant it last changed (ms).
/// The most recent wins, key by key, see `app/notes/routes.py` on the server.
class MetaField {
  const new(this.value, this.timestamp);

  final Object? value;
  final int timestamp;

  Map<String, dynamic> toJson() => {'v': value, 't': timestamp};

  factory fromJson(Map<String, dynamic> json) =>
      MetaField(json['v'], (json['t'] as num).toInt());
}

class PushBatch {
  const new({
    this.ops = const [],
    this.strokes = const {},
    this.meta = const {},
  });

  /// Journal operations as written in the note (`j`).
  final List<Map<String, dynamic>> ops;

  /// Stroke id to the BSON of the stroke.
  final Map<String, Uint8List> strokes;
  final Map<String, MetaField> meta;
}

class PullPage {
  const new({
    required this.ops,
    required this.strokes,
    required this.meta,
    required this.cursor,
    required this.hasMore,
  });

  /// Operations in the server's order, in the journal format of the note.
  final List<Map<String, dynamic>> ops;
  final Map<String, Uint8List> strokes;
  final Map<String, MetaField> meta;
  final int cursor;
  final bool hasMore;
}

/// What a note needs from the server. The device never waits for it to write:
/// when a call throws, the operations stay in the journal and go next time.
abstract interface class SyncTransport {
  Future<Map<String, MetaField>> push(String noteId, PushBatch batch);

  Future<PullPage> pull(String noteId, {required int since, int limit = 500});

  /// The notes the server has, with their settings.
  Future<Map<String, Map<String, MetaField>>> listNotes();

  Future<void> putAsset(String noteId, String sha256, Uint8List bytes);

  Future<Uint8List> getAsset(String noteId, String sha256);
}

/// The server could not be reached or refused. Never shown to the editor.
class SyncException implements Exception {
  const new(this.message, {this.statusCode});

  final String message;
  final int? statusCode;

  @override
  String toString() => 'SyncException($statusCode): $message';
}
