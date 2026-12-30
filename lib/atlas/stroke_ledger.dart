import 'package:saber/atlas/device_id.dart';
import 'package:saber/atlas/storage/stroke_list.dart';
import 'package:saber/atlas/stroke_journal.dart';
import 'package:saber/components/canvas/_stroke.dart';
import 'package:saber/data/editor/page.dart';

/// Keeps the stroke journal of a note and the strokes that were erased.
///
/// Saber's editor adds and removes strokes in many places. Rather than
/// instrumenting each of them, [reconcile] compares the strokes on the pages
/// with the ones seen the last time, and writes the difference in the journal.
/// The editor calls it after each gesture and the note calls it before saving,
/// so the file is always coherent.
///
/// A stroke that is moved or recoloured keeps its points in place in Saber.
/// Here a stroke is never edited: it copies itself before its first change
/// ([Stroke.atlasBeforeChange]), and [reconcile] turns that into an erase of the
/// old stroke and an add of the new one, which gets a new id.
class StrokeLedger {
  new({String Function()? deviceId, DateTime Function()? clock})
    : _deviceId = deviceId ?? atlasDeviceId,
      _clock = clock ?? DateTime.now;

  final String Function() _deviceId;
  final DateTime Function() _clock;

  final journal = StrokeJournal();

  /// The strokes erased so far, which are never destroyed.
  /// No interface shows them.
  final Map<String, Stroke> _erased = {};
  Iterable<Stroke> get erasedStrokes => _erased.values;

  /// The strokes that were on the pages at the last [reconcile].
  final Map<String, Stroke> _seen = {};

  /// The page each stroke in [_seen] was on, by page id: a stroke that leaves
  /// the pages must still be journaled on the page it left.
  final Map<String, String> _pageIdOf = {};

  /// What was on each page, by page id. A page whose list says it didn't change
  /// isn't looked at: there can be thousands of strokes for the one that was
  /// just written.
  final _pages = <String, ({StrokeList list, int version, List<String> ids})>{};

  /// The strokes that changed since the last [reconcile], on whatever page.
  final _changed = <Stroke>{};

  /// Whether a stroke went to another page without a word in the journal: the
  /// journal isn't enough to know where the strokes are.
  var hasSilentMoves = false;

  /// A stroke the journal names, on a page or erased.
  Stroke? operator [](String id) => _seen[id] ?? _erased[id];

  /// The last stroke another device wrote after [time], if it's still there.
  String? writtenElsewhereSince(DateTime time) {
    var latest = time.millisecondsSinceEpoch;
    String? id;
    final here = _deviceId();
    for (final op in journal.ops) {
      if (op.timestamp > latest &&
          op.kind == .add &&
          op.device != here &&
          _seen.containsKey(op.strokeId)) {
        latest = op.timestamp;
        id = op.strokeId;
      }
    }
    return id;
  }

  /// Starts from the strokes on [pages], which were just read from a file.
  ///
  /// With [baseline], the file has no journal yet (it was written by Saber or
  /// by an earlier Atlas): every stroke gets an `add` so that replaying the
  /// journal gives back the page.
  void load({
    required List<EditorPage> pages,
    required StrokeJournal? savedJournal,
    required Iterable<Stroke> erased,
    required bool baseline,
  }) {
    journal.ops
      ..clear()
      ..addAll(savedJournal?.ops ?? const []);
    _erased
      ..clear()
      ..addEntries(erased.map((stroke) => MapEntry(stroke.id, stroke)));
    _seen.clear();
    _pageIdOf.clear();
    _pages.clear();
    _changed.clear();
    for (final page in pages) {
      for (final stroke in page.strokes) {
        _seen[stroke.id] = stroke;
        _pageIdOf[stroke.id] = page.id;
        stroke.atlasChanged = _changed;
        if (baseline) _log(.add, stroke, page.id);
      }
      _remember(page);
    }
  }

  void _remember(EditorPage page) => _pages[page.id] = (
    list: page.strokes,
    version: page.strokes.version,
    ids: [for (final stroke in page.strokes) stroke.id],
  );

  /// The pages something happened to since the last time.
  List<EditorPage> _changedPages(List<EditorPage> pages) {
    final withChanges = {for (final stroke in _changed) ?_pageIdOf[stroke.id]};
    return [
      for (final page in pages)
        if (switch (_pages[page.id]) {
              null => true,
              (:final list, :final version, ids: _) =>
                !identical(list, page.strokes) ||
                    version != page.strokes.version,
            } ||
            withChanges.contains(page.id))
          page,
    ];
  }

  void reconcile(List<EditorPage> pages) {
    final changedPages = _changedPages(pages);
    final gone = <String>{};
    if (_pages.length > pages.length - changedPages.length) {
      gone
        ..addAll(_pages.keys)
        ..removeAll(pages.map((page) => page.id));
    }
    if (changedPages.isEmpty && gone.isEmpty) return _changed.clear();
    final seen = [
      for (final id in [...changedPages.map((page) => page.id), ...gone])
        ...?_pages[id]?.ids,
    ];

    final visible = <String, Stroke>{};
    final pageIdOf = <String, String>{};
    for (final page in changedPages) {
      for (final stroke in page.strokes) {
        final before = stroke.takeAtlasPristine();
        if (before != null) {
          // moved or recoloured: the old stroke is erased, this one is new
          _erase(before);
          stroke.id = newAtlasId();
        }
        visible[stroke.id] = stroke;
        pageIdOf[stroke.id] = page.id;
      }
    }

    for (final id in seen) {
      final stroke = _seen[id];
      if (stroke == null || visible.containsKey(id)) continue;
      final before = stroke.takeAtlasPristine();
      if (before != null) {
        // changed then removed before anyone saw the change: only the stroke
        // as it was is erased, and the changed one starts over as a new stroke
        _erase(before);
        stroke
          ..id = newAtlasId()
          ..atlasChanged = null;
      } else {
        _erase(stroke);
      }
    }

    for (final stroke in visible.values) {
      final page = pageIdOf[stroke.id]!;
      if (_seen.containsKey(stroke.id)) {
        hasSilentMoves |= _pageIdOf[stroke.id] != page;
      } else {
        stroke.atlasChanged = _changed;
        _log(_erased.remove(stroke.id) == null ? .add : .restore, stroke, page);
      }
      _seen[stroke.id] = stroke;
      _pageIdOf[stroke.id] = page;
    }

    gone.forEach(_pages.remove);
    changedPages.forEach(_remember);
    _changed.clear();
  }

  void _erase(Stroke stroke) {
    _erased[stroke.id] = stroke;
    _seen.remove(stroke.id);
    _log(.erase, stroke, _pageIdOf.remove(stroke.id));
  }

  void _log(JournalOpKind kind, Stroke stroke, String? pageId) {
    journal.add(
      JournalOp(
        id: newAtlasId(),
        timestamp: _clock().toUtc().millisecondsSinceEpoch,
        device: _deviceId(),
        kind: kind,
        strokeId: stroke.id,
        pageIndex: stroke.pageIndex,
        pageId: pageId,
      ),
    );
  }
}
