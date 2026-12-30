import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:perfect_freehand/perfect_freehand.dart';
import 'package:saber/atlas/stroke_journal.dart';
import 'package:saber/components/canvas/_stroke.dart';
import 'package:saber/components/canvas/image/editor_image.dart';
import 'package:saber/data/editor/editor_core_info.dart';
import 'package:saber/data/editor/page.dart';
import 'package:saber/data/file_manager/file_manager.dart';
import 'package:saber/data/flavor_config.dart';
import 'package:saber/data/tools/stroke_properties.dart';
import 'package:sbn/has_size.dart';

import 'utils/test_mock_channel_handlers.dart';

Stroke _stroke(double x, {int pageIndex = 0}) => Stroke(
  color: Colors.black,
  pressureEnabled: false,
  options: StrokeOptions(size: 2),
  pageIndex: pageIndex,
  page: const HasSize(EditorPage.defaultSize),
  toolId: .fountainPen,
)..addPoints([Offset(x, 10), Offset(x + 20, 30), Offset(x + 40, 10)]);

List<String> _ids(Iterable<Stroke> strokes) => [
  for (final stroke in strokes) stroke.id,
];

List<JournalOpKind> _kinds(EditorCoreInfo core) => [
  for (final op in core.atlas.journal.ops) op.kind,
];

Future<EditorCoreInfo> _saveAndReload(EditorCoreInfo core) async {
  final (bson, _) = core.saveToBinary(currentPageIndex: 0);
  return EditorCoreInfo.loadFromFileContents(
    bsonBytes: bson,
    path: core.filePath,
    onlyFirstPage: false,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  BackgroundIsolateBinaryMessenger.ensureInitialized(
    ServicesBinding.rootIsolateToken!,
  );
  setupMockPathProvider();
  FlavorConfig.setup();

  setUpAll(() async {
    await FileManager.init();
    StrokeOptionsExtension.setDefaults();
    FileManager.shouldUseRawFilePath = true;
    EditorImage.shouldLoadOutImmediately = true;
  });
  tearDownAll(() {
    FileManager.shouldUseRawFilePath = false;
    EditorImage.shouldLoadOutImmediately = false;
  });

  late EditorCoreInfo core;
  late EditorPage page;
  setUp(() {
    core = EditorCoreInfo(filePath: '/tmp/atlas-journal-test');
    page = EditorPage();
    core.pages.add(page);
  });

  group('Atlas: an old note gets identifiers', () {
    late EditorCoreInfo old;
    setUp(() async {
      const path = 'test/sbn_examples/v19_pens.sbn2';
      old = await EditorCoreInfo.loadFromFileContents(
        bsonBytes: File(path).readAsBytesSync(),
        path: path.substring(0, path.lastIndexOf('.')),
        onlyFirstPage: false,
      );
    });

    test('every stroke has its own id and the journal replays the page', () {
      final strokes = [for (final page in old.pages) ...page.strokes];
      expect(strokes, isNotEmpty);
      expect(_ids(strokes).toSet(), hasLength(strokes.length));
      expect(old.atlas.journal.replay(), _ids(strokes).toSet());
      expect(old.atlas.erasedStrokes, isEmpty);
    });

    test('it is saved as version 21 and reopens with the same ids', () async {
      final before = [for (final page in old.pages) ...page.strokes];
      final reopened = await _saveAndReload(old);
      final after = [for (final page in reopened.pages) ...page.strokes];

      expect(_ids(after), _ids(before));
      expect(reopened.atlas.journal.ops.length, old.atlas.journal.ops.length);
      expect(reopened.atlas.journal.replay(), _ids(after).toSet());
      expect(EditorCoreInfo.sbnVersion, 21);

      // the second opening does not add anything: the journal is in the file
      final again = await _saveAndReload(reopened);
      expect(again.atlas.journal.ops.length, old.atlas.journal.ops.length);
    });
  });

  test('draw, erase, undo, redo: add, erase, restore, in order', () {
    final stroke = _stroke(0);

    page.insertStroke(stroke);
    core.atlas.reconcile(core.pages);

    page.strokes.remove(stroke);
    core.atlas.reconcile(core.pages);
    expect(core.atlas.journal.replay(), isEmpty);

    page.insertStroke(stroke);
    core.atlas.reconcile(core.pages);

    expect(_kinds(core), [
      JournalOpKind.add,
      JournalOpKind.erase,
      JournalOpKind.restore,
    ]);
    expect(core.atlas.journal.ops.map((op) => op.strokeId).toSet(), {
      stroke.id,
    });
    expect(core.atlas.journal.replay(), {stroke.id});
    expect(core.atlas.erasedStrokes, isEmpty);
  });

  test('an erased stroke is kept in the file', () async {
    final kept = _stroke(0);
    final erased = _stroke(100);
    page.insertStroke(kept);
    page.insertStroke(erased);
    core.atlas.reconcile(core.pages);
    page.strokes.remove(erased);

    // saving journals the erase by itself
    final reopened = await _saveAndReload(core);

    expect(_ids(reopened.pages.first.strokes), [kept.id]);
    expect(_ids(reopened.atlas.erasedStrokes), [erased.id]);
    expect(reopened.atlas.erasedStrokes.single.length, erased.length);
    expect(reopened.atlas.journal.replay(), {kept.id});

    // and it can come back after the reopening
    final restored = reopened.atlas.erasedStrokes.single;
    reopened.pages.first.insertStroke(restored);
    reopened.atlas.reconcile(reopened.pages);
    expect(reopened.atlas.journal.ops.last.kind, JournalOpKind.restore);
    expect(reopened.atlas.erasedStrokes, isEmpty);
  });

  test('moving a stroke erases the old one and adds a new one', () {
    final stroke = _stroke(0);
    page.insertStroke(stroke);
    core.atlas.reconcile(core.pages);
    final oldId = stroke.id;
    final oldFirstPoint = stroke.highQualityPolygon.first;

    stroke.shift(const Offset(50, 0));
    stroke.shift(const Offset(0, 25)); // a drag shifts many times
    core.atlas.reconcile(core.pages);

    expect(stroke.id, isNot(oldId));
    expect(_kinds(core), [
      JournalOpKind.add,
      JournalOpKind.erase,
      JournalOpKind.add,
    ]);
    final old = core.atlas.erasedStrokes.single;
    expect(old.id, oldId);
    expect(old.highQualityPolygon.first, oldFirstPoint);
    expect(core.atlas.journal.replay(), {stroke.id});

    // moving it back is again an erase and an add, never a change
    stroke.shift(const Offset(-50, -25));
    core.atlas.reconcile(core.pages);
    expect(core.atlas.erasedStrokes, hasLength(2));
    expect(_kinds(core), [
      JournalOpKind.add,
      JournalOpKind.erase,
      JournalOpKind.add,
      JournalOpKind.erase,
      JournalOpKind.add,
    ]);
    expect(core.atlas.journal.replay(), {stroke.id});
  });

  test('changing the colour of a stroke is an erase and an add', () {
    final stroke = _stroke(0);
    page.insertStroke(stroke);
    core.atlas.reconcile(core.pages);
    final oldId = stroke.id;

    stroke.color = Colors.red;
    core.atlas.reconcile(core.pages);

    expect(stroke.id, isNot(oldId));
    expect(core.atlas.erasedStrokes.single.color, Colors.black);
    expect(_kinds(core), [
      JournalOpKind.add,
      JournalOpKind.erase,
      JournalOpKind.add,
    ]);
  });

  test('a move that was erased before anyone saw it leaves the old stroke', () {
    final stroke = _stroke(0);
    page.insertStroke(stroke);
    core.atlas.reconcile(core.pages);
    final oldId = stroke.id;

    stroke.shift(const Offset(50, 0));
    page.strokes.remove(stroke);
    core.atlas.reconcile(core.pages);

    expect(core.atlas.erasedStrokes.single.id, oldId);
    expect(core.atlas.journal.replay(), isEmpty);

    // bringing it back later is a new stroke
    page.insertStroke(stroke);
    core.atlas.reconcile(core.pages);
    expect(stroke.id, isNot(oldId));
    expect(core.atlas.journal.replay(), {stroke.id});
  });

  test('a stroke that never reached the ledger leaves no trace', () {
    final stroke = _stroke(0);
    stroke.shift(const Offset(5, 5));
    page.insertStroke(stroke);
    page.strokes.remove(stroke);
    core.atlas.reconcile(core.pages);

    expect(core.atlas.journal.ops, isEmpty);
    expect(core.atlas.erasedStrokes, isEmpty);
  });

  test('a duplicated stroke gets a new id', () {
    final stroke = _stroke(0);
    page.insertStroke(stroke);
    core.atlas.reconcile(core.pages);

    final copy = stroke.copy()..shift(const Offset(25, -25));
    page.strokes.add(copy);
    core.atlas.reconcile(core.pages);

    expect(copy.id, isNot(stroke.id));
    expect(core.atlas.erasedStrokes, isEmpty);
    expect(core.atlas.journal.replay(), {stroke.id, copy.id});
  });

  test('replaying the journal gives the strokes on the pages', () async {
    final strokes = [for (var i = 0; i < 6; i++) _stroke(i * 10)];
    strokes.forEach(page.insertStroke);
    core.atlas.reconcile(core.pages);

    page.strokes.remove(strokes[0]);
    core.atlas.reconcile(core.pages);
    strokes[1].shift(const Offset(3, 3));
    strokes[2].color = Colors.blue;
    core.atlas.reconcile(core.pages);
    page.strokes.remove(strokes[3]);
    page.insertStroke(strokes[0]); // undo of the first erase
    core.atlas.reconcile(core.pages);

    expect(core.atlas.journal.replay(), _ids(page.strokes).toSet());

    final reopened = await _saveAndReload(core);
    expect(
      reopened.atlas.journal.replay(),
      _ids(reopened.pages.first.strokes).toSet(),
    );
    expect(
      _ids(reopened.pages.first.strokes).toSet(),
      _ids(page.strokes).toSet(),
    );
  });

  test(
    'page and note ids survive a save, and the journal names the page',
    () async {
      final second = EditorPage();
      core.pages.add(second);
      final first = _stroke(0);
      final other = _stroke(5, pageIndex: 1);
      page.insertStroke(first);
      second.insertStroke(other);
      core.atlas.reconcile(core.pages);
      second.strokes.remove(other);
      core.atlas.reconcile(core.pages);

      expect(
        [for (final op in core.atlas.journal.ops) op.pageId],
        [
          page.id,
          second.id,
          second.id, // the erase names the page the stroke left
        ],
      );

      final reopened = await _saveAndReload(core);
      expect([for (final p in reopened.pages) p.id], [page.id, second.id]);
      expect(reopened.noteId, core.noteId);
      expect(
        [for (final op in reopened.atlas.journal.ops) op.pageId],
        [for (final op in core.atlas.journal.ops) op.pageId],
      );
    },
  );

  test('a journal written by a newer version does not break the note', () {
    final journal = StrokeJournal.fromJson([
      {'id': 'a', 's': 'x', 'o': 'add', 'p': 0, 't': 1, 'd': 'dev'},
      {'id': 'b', 's': 'x', 'o': 'teleport'},
      {'nonsense': true},
    ]);
    expect(journal.ops, hasLength(1));
    expect(journal.replay(), {'x'});
  });
}
