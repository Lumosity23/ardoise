import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:perfect_freehand/perfect_freehand.dart';
import 'package:saber/atlas/sync/note_sync.dart';
import 'package:saber/atlas/sync/sync_transport.dart';
import 'package:saber/components/canvas/_stroke.dart';
import 'package:saber/components/canvas/image/editor_image.dart';
import 'package:saber/data/editor/editor_core_info.dart';
import 'package:saber/data/editor/page.dart';
import 'package:saber/data/file_manager/file_manager.dart';
import 'package:saber/data/flavor_config.dart';
import 'package:saber/data/tools/stroke_properties.dart';
import 'package:sbn/has_size.dart';

import 'utils/fake_sync_server.dart';
import 'utils/sync_device.dart';
import 'utils/test_mock_channel_handlers.dart';

Stroke _stroke(double x, int pageIndex) => Stroke(
  color: Colors.black,
  pressureEnabled: false,
  options: StrokeOptions(size: 2),
  pageIndex: pageIndex,
  page: const HasSize(EditorPage.defaultSize),
  toolId: .fountainPen,
)..addPoints([Offset(x, 10), Offset(x + 20, 30), Offset(x + 40, 10)]);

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

  late FakeSyncServer server;
  late String noteId;
  late SyncDevice tablet, laptop;
  setUp(() async {
    server = FakeSyncServer();
    final first = EditorCoreInfo(filePath: '/tmp/atlas-sync-tablet')
      ..pages.add(EditorPage());
    noteId = first.noteId;
    tablet = SyncDevice('tablet', server, noteId)..core = first;
    laptop = SyncDevice('laptop', server, noteId);
  });

  void draw(SyncDevice device, int pageIndex, double x) {
    device.page(pageIndex).insertStroke(_stroke(x, pageIndex));
  }

  test('a note written on the tablet opens on the laptop', () async {
    draw(tablet, 0, 0);
    draw(tablet, 0, 100);
    await tablet.sync();
    await laptop.sync();

    expect(laptop.core!.noteId, noteId);
    expect(laptop.layout(), tablet.layout());
    expect(laptop.visibleIds(), hasLength(2));
    expect(
      laptop.core!.atlas.journal.replay(),
      laptop.visibleIds(),
      reason: 'the journal of the laptop gives back its page',
    );
  });

  for (final tabletFirst in [true, false]) {
    test('two devices writing on their own end with the same strokes '
        '(${tabletFirst ? 'tablet' : 'laptop'} syncs first)', () async {
      await tablet.sync();
      await laptop.sync();
      draw(tablet, 0, 0);
      draw(laptop, 0, 200);
      draw(laptop, 0, 300);

      final order = tabletFirst ? [tablet, laptop] : [laptop, tablet];
      for (final device in [...order, ...order]) {
        await device.sync();
      }

      expect(tablet.visibleIds(), hasLength(3));
      expect(laptop.visibleIds(), tablet.visibleIds());
      expect(
        tablet.core!.atlas.journal.replay(),
        laptop.core!.atlas.journal.replay(),
      );
    });
  }

  test('erasing on one device erases on the other, and restoring brings it '
      'back', () async {
    draw(tablet, 0, 0);
    draw(tablet, 0, 100);
    await tablet.sync();
    await laptop.sync();
    final victim = tablet.page(0).strokes.first;

    tablet.page(0).strokes.remove(victim);
    await tablet.sync();
    await laptop.sync();
    expect(laptop.visibleIds(), isNot(contains(victim.id)));
    expect(laptop.core!.atlas.erasedStrokes.map((s) => s.id), [victim.id]);

    final erased = tablet.core!.atlas.erasedStrokes.single;
    tablet.page(0).insertStroke(erased);
    await tablet.sync();
    await laptop.sync();
    expect(laptop.visibleIds(), contains(victim.id));
    expect(laptop.core!.atlas.erasedStrokes, isEmpty);
  });

  test('moving a stroke moves it on the other device', () async {
    draw(tablet, 0, 0);
    await tablet.sync();
    await laptop.sync();
    final before = laptop.visibleIds().single;

    tablet.page(0).strokes.single.shift(const Offset(40, 40));
    await tablet.sync();
    await laptop.sync();

    expect(laptop.visibleIds(), hasLength(1));
    expect(laptop.visibleIds().single, isNot(before));
    expect(laptop.visibleIds(), tablet.visibleIds());
  });

  test(
    'a page inserted in the middle leaves the strokes on their pages',
    () async {
      tablet.page(0);
      tablet.core!.pages.add(EditorPage());
      draw(tablet, 0, 0);
      draw(tablet, 1, 100);
      await tablet.sync();
      await laptop.sync();
      final firstPage = tablet.page(0).id, secondPage = tablet.page(1).id;

      // the tablet inserts a page between the two and writes on it
      tablet.core!.pages.insert(1, EditorPage());
      for (var i = 0; i < tablet.core!.pages.length; i++) {
        tablet.page(i).updatePageIndex(i);
      }
      draw(tablet, 1, 300);
      await tablet.sync();
      await laptop.sync();
      await tablet.sync();

      expect(laptop.layout(), tablet.layout());
      final ids = laptop.core!.pages.map((p) => p.id).toList();
      expect(ids[0], firstPage);
      expect(ids[2], secondPage, reason: 'the inserted page is in between');
      expect(laptop.page(0).strokes, hasLength(1));
      expect(laptop.page(1).strokes, hasLength(1));
      expect(laptop.page(2).strokes, hasLength(1));
    },
  );

  test('the style of the note follows, the most recent winning', () async {
    await tablet.sync();
    await laptop.sync();
    tablet.core!.lineHeight = 77;
    await tablet.sync();
    await laptop.sync();
    expect(laptop.core!.lineHeight, 77);

    laptop.core!.lineHeight = 55;
    await Future<void>.delayed(const Duration(milliseconds: 2));
    await laptop.sync();
    await tablet.sync();
    expect(tablet.core!.lineHeight, 55);
  });

  test('offline nothing is lost and nothing is sent twice', () async {
    draw(tablet, 0, 0);
    await tablet.sync();
    draw(tablet, 0, 100);

    server.offline = true;
    await expectLater(tablet.sync(), throwsA(isA<SyncException>()));
    expect(tablet.visibleIds(), hasLength(2), reason: 'the note is untouched');

    server.offline = false;
    await tablet.sync();
    await tablet.sync();
    await laptop.sync();
    expect(server.storedOps(noteId), 2);
    expect(laptop.visibleIds(), hasLength(2));
    // the second operation crossed the network once
    expect(server.opsReceived, 2);
  });

  test('a PDF on a page reaches the other device', () async {
    final pdf = Uint8List.fromList(List.generate(2000, (i) => i % 251));
    tablet.assets.files.add(pdf);
    // a page the way the note stores it: a background PDF pointing at file 0
    final doc = tablet.currentDoc();
    (doc['z'] as List).cast<Map<String, dynamic>>().first['b'] = {
      'id': 3,
      'e': '.pdf',
      'i': 0,
      'a': 0,
      'x': 0.0,
      'y': 0.0,
      'w': 1000.0,
      'h': 1400.0,
    };
    final changed = await tablet.engine.sync(
      doc,
      tablet.assets,
      title: 'Cours',
    );
    expect(changed, isFalse);

    final received = NoteSync.newDocument(noteId);
    await laptop.engine.sync(received, laptop.assets, title: 'Cours');

    final background =
        (received['z'] as List).cast<Map<String, dynamic>>().first['b']
            as Map<String, dynamic>;
    expect(background.containsKey('sha'), isFalse);
    expect(laptop.assets.files[background['a'] as int], pdf);
    expect(background['e'], '.pdf');
    expect(received['ni'], 4, reason: 'new images get ids after the PDF');
  });
}
