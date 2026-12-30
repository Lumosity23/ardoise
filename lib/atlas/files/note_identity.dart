import 'package:saber/atlas/canvas/bson_numbers.dart';
import 'package:saber/atlas/canvas/tile.dart';
import 'package:saber/atlas/device_id.dart';
import 'package:saber/atlas/stroke_journal.dart';

/// Makes [doc], a note as it is stored, a note of its own.
///
/// The server knows a note by its id and a stroke by its own: a copy that kept
/// them would be taken for the note it comes from. The journal starts over with
/// the strokes that are visible, since it is what the synchronisation sends.
void renewIdentity(Map<String, dynamic> doc, {DateTime? now}) {
  doc
    ..remove('nid')
    ..remove('j')
    ..remove('e');
  // Before that the strokes have no id: they get one when the note is read.
  if (((doc['v'] as num?) ?? 0) < 20) return;

  doc['nid'] = newAtlasId();
  final time = (now ?? DateTime.now()).toUtc().millisecondsSinceEpoch;
  final journal = <Map<String, dynamic>>[];
  for (final (index, page) in _maps(doc['z']).indexed) {
    final pageId = page['x'] == null
        ? page['pid'] as String?
        : TileCoord(readInt(page['x']), readInt(page['y'])).id;
    for (final stroke in _maps(page['s'])) {
      final id = stroke['id'] = newAtlasId();
      journal.add(
        JournalOp(
          id: newAtlasId(),
          timestamp: time,
          device: atlasDeviceId(),
          kind: .add,
          strokeId: id,
          pageIndex: index,
          pageId: pageId,
        ).toJson(),
      );
    }
  }
  if (journal.isNotEmpty) doc['j'] = journal;
}

Iterable<Map<dynamic, dynamic>> _maps(Object? list) =>
    (list as List? ?? const []).cast();
