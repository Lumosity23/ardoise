import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saber/atlas/canvas/excerpt_origin.dart';
import 'package:saber/atlas/canvas/tile.dart';
import 'package:saber/components/canvas/image/editor_image.dart';
import 'package:saber/data/editor/editor_core_info.dart';
import 'package:saber/data/editor/page.dart';
import 'package:saber/data/file_manager/file_manager.dart';
import 'package:saber/data/flavor_config.dart';
import 'package:saber/data/tools/stroke_properties.dart';

import 'utils/canvas_note.dart';
import 'utils/fake_sync_server.dart';
import 'utils/sync_device.dart';
import 'utils/test_mock_channel_handlers.dart';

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

  group('tiles', () {
    test('a point of the plane names its tile, negative sides included', () {
      expect(TileCoord.containing(const Offset(10, 10)).id, 't:0:0');
      expect(TileCoord.containing(const Offset(1000, 999)).id, 't:1:0');
      expect(TileCoord.containing(const Offset(-1, -1000.5)).id, 't:-1:-2');
      expect(TileCoord.fromId('t:-3:7'), const TileCoord(-3, 7));
      expect(TileCoord.fromId('b1c2d3e4'), isNull);
      expect(TileCoord.fromId('t:1'), isNull);
      expect(const TileCoord(-1, 2).origin, const Offset(-1000, 2000));
    });
  });

  group('the file', () {
    test('a v20 note opens as a note with pages, strokes and journal '
        'unchanged', () async {
      final original = EditorCoreInfo(filePath: '/tmp/atlas-canvas-v20')
        ..pages.add(EditorPage());
      original.pages.first.insertStroke(testStroke(original.pages.first, 0));
      final doc = documentOf(original)
        ..['v'] = 20
        ..remove('layout');

      final core = await openDocument(doc);

      expect(core.isCanvas, isFalse);
      expect(core.readOnly, isFalse);
      expect(
        core.pages.first.strokes.single.id,
        original.pages.first.strokes.single.id,
      );
      expect(core.atlas.journal.toJson(), doc['j']);
      expect(core.pages.first.tile, isNull);
    });

    test(
      'a canvas note keeps its tiles, landmarks, links and excerpts',
      () async {
        final core = newCanvas();
        drawAt(core, const Offset(-1500, -20));
        drawAt(core, const Offset(2500, 3100));
        final figure = addImage(core, const Offset(100, 100))
          ..origin = const ExcerptOrigin(
            noteId: 'note-du-prof',
            pageId: 'page-7',
            area: Rect.fromLTWH(10, 20, 300, 200),
          );
        final ipp = core.map.addLandmark('IPP', const Offset(-1480, 0));
        final derivee = core.map.addLandmark(
          'Dérivée',
          const Offset(2500, 3000),
        );
        final link = core.map.addLink(ipp.id, derivee.id, label: 'sert à');

        final reopened = await reopen(core);

        expect(reopened.isCanvas, isTrue);
        expect(tileIds(reopened), {'t:-2:-1', 't:2:3', 't:0:0'});
        for (final page in reopened.pages) {
          expect(page.size, const Size(1000, 1000));
          expect(page.tile!.id, page.id);
        }
        expect(planePoints(reopened), planePoints(core));
        expect(reopened.atlas.journal.replay(), core.atlas.journal.replay());
        expect(reopened.map.landmarks.map((l) => (l.id, l.name, l.position)), [
          (ipp.id, 'IPP', const Offset(-1480, 0)),
          (derivee.id, 'Dérivée', const Offset(2500, 3000)),
        ]);
        expect(reopened.map.links.single.id, link.id);
        expect(reopened.map.links.single.label, 'sert à');
        final image = reopened.pages.expand((p) => p.images).single;
        expect(image.origin, figure.origin);
        expect(image.copy().origin, figure.origin);
      },
    );

    test('writing at a point creates its tile and no other, and an empty tile '
        'is not saved', () {
      final core = newCanvas();
      expect(documentOf(core)['z'], isEmpty);

      core.tileIndexAt(const TileCoord(5, 5));
      drawAt(core, const Offset(-10, 10));

      final saved = (documentOf(core)['z'] as List).cast<Map>();
      expect(saved.map((p) => p['pid']), ['t:-1:0']);
      expect((saved.single['x'], saved.single['y']), (-1, 0));
      expect((saved.single['s'] as List).single['i'], 0);
    });

    test('erased strokes survive when their tile is no longer saved', () async {
      final core = newCanvas();
      drawAt(core, const Offset(5200, 10));
      final stroke = drawAt(core, const Offset(-10, 10));
      core.atlas.reconcile(core.pages);
      core.pages[stroke.pageIndex].strokes.remove(stroke);

      final reopened = await openDocument(documentOf(core));

      expect(reopened.atlas.erasedStrokes.single.id, stroke.id);
      expect(reopened.atlas.journal.replay(), hasLength(1));
    });

    test('asking twice for a tile gives the same one', () {
      final core = newCanvas();
      final first = core.tileIndexAt(const TileCoord(3, -2));
      expect(core.tileIndexAt(const TileCoord(3, -2)), first);
      expect(core.pages[first].id, 't:3:-2');
    });
  });

  group('landmarks', () {
    test('deleting a landmark or a link only marks it', () async {
      final core = newCanvas();
      final a = core.map.addLandmark('A', Offset.zero);
      final b = core.map.addLandmark('B', const Offset(50, 50));
      final link = core.map.addLink(a.id, b.id);

      core.map.removeLandmark(a.id);
      expect(core.map.visibleLandmarks.map((l) => l.id), [b.id]);
      expect(
        core.map.visibleLinks,
        isEmpty,
        reason: 'a link to a deleted landmark is not drawn',
      );

      final reopened = await openDocument(documentOf(core));
      expect(reopened.map.landmarks.map((l) => l.deleted), [true, false]);
      expect(reopened.map.links.single.id, link.id);
    });

    test('a note with only a landmark is not empty', () {
      final core = newCanvas();
      expect(core.isEmpty, isTrue);
      core.map.addLandmark('A', Offset.zero);
      expect(core.isEmpty, isFalse);
    });
  });

  group('two devices', () {
    late FakeSyncServer server;
    late SyncDevice tablet, laptop;
    setUp(() {
      server = FakeSyncServer();
      final first = newCanvas();
      tablet = SyncDevice('canvas-tablet', server, first.noteId)..core = first;
      laptop = SyncDevice('canvas-laptop', server, first.noteId);
    });

    Future<void> rounds([int count = 2]) async {
      for (var i = 0; i < count; i++) {
        await tablet.sync();
        await laptop.sync();
      }
    }

    test('writing in the same tile offline gives one tile with both '
        'strokes', () async {
      await rounds(1);
      drawAt(tablet.core!, const Offset(3100, -50));
      drawAt(laptop.core!, const Offset(3300, -80));

      await tablet.sync();
      await laptop.sync();
      await tablet.sync();

      for (final device in [tablet, laptop]) {
        final tiles = device.core!.pages.where((p) => p.id == 't:3:-1');
        expect(tiles.single.strokes, hasLength(2), reason: device.name);
      }
      expect(planePoints(laptop.core!), planePoints(tablet.core!));
    });

    for (final tabletFirst in [true, false]) {
      test('writing in different tiles offline gives both on both '
          '(${tabletFirst ? 'tablet' : 'laptop'} first)', () async {
        await rounds(1);
        drawAt(tablet.core!, const Offset(1500, 10));
        drawAt(laptop.core!, const Offset(10, -1500));

        final order = tabletFirst ? [tablet, laptop] : [laptop, tablet];
        for (final device in [...order, ...order]) {
          await device.sync();
        }

        expect(drawnTiles(tablet.core!), {'t:1:0', 't:0:-2'});
        expect(drawnTiles(laptop.core!), drawnTiles(tablet.core!));
        expect(planePoints(laptop.core!), planePoints(tablet.core!));
      });
    }

    test(
      'tiles, landmarks, links and excerpts reach the other device',
      () async {
        drawAt(tablet.core!, const Offset(-2500, 700));
        addImage(
          tablet.core!,
          const Offset(4100, 100),
        ).origin = const ExcerptOrigin(
          noteId: 'note-du-prof',
          pageId: 'page-7',
          area: Rect.fromLTWH(10, 20, 300, 200),
        );
        final a = tablet.core!.map.addLandmark('A', const Offset(1, 2));
        final b = tablet.core!.map.addLandmark('B', const Offset(300, 4));
        tablet.core!.map.addLink(a.id, b.id, label: 'puis');
        await rounds(1);

        expect(laptop.core!.isCanvas, isTrue);
        expect(planePoints(laptop.core!), planePoints(tablet.core!));
        final image = laptop.core!.pages.expand((p) => p.images).single;
        expect(image.origin?.noteId, 'note-du-prof');
        expect(
          laptop.core!.pages.firstWhere((p) => p.images.isNotEmpty).id,
          't:4:0',
        );
        expect(laptop.core!.map.visibleLandmarks.map((l) => l.name), [
          'A',
          'B',
        ]);
        expect(laptop.core!.map.visibleLinks.single.label, 'puis');

        laptop.core!.map.removeLandmark(a.id);
        await laptop.sync();
        await tablet.sync();
        expect(tablet.core!.map.visibleLandmarks.map((l) => l.name), ['B']);
        expect(
          tablet.core!.map.landmarks.firstWhere((l) => l.id == a.id).deleted,
          isTrue,
        );
      },
    );

    for (final laptopFirst in [true, false]) {
      test('a landmark renamed on both sides keeps the last name given '
          '(${laptopFirst ? 'laptop' : 'tablet'} syncs first)', () async {
        final landmark = tablet.core!.map.addLandmark('Début', Offset.zero);
        await rounds(1);

        final soon = DateTime.now().millisecondsSinceEpoch + 1000;
        tablet.core!.map.clock = () => soon;
        tablet.core!.map.renameLandmark(landmark.id, 'Ancien');
        laptop.core!.map.clock = () => soon + 1000;
        laptop.core!.map.renameLandmark(landmark.id, 'Récent');

        final order = laptopFirst ? [laptop, tablet] : [tablet, laptop];
        for (final device in [...order, ...order]) {
          await device.sync();
        }

        expect(tablet.core!.map.landmarks.single.name, 'Récent');
        expect(laptop.core!.map.landmarks.single.name, 'Récent');
      });
    }

    test('a note with a background colour can be sent as JSON', () async {
      tablet.core!.backgroundColor = const Color(0xFFFFF8E1);
      drawAt(tablet.core!, const Offset(10, 10));
      await rounds(1);

      expect(laptop.core!.backgroundColor, const Color(0xFFFFF8E1));
    });

    test('an image removed from a tile disappears from the other', () async {
      addImage(tablet.core!, const Offset(100, 100));
      await rounds(1);
      expect(laptop.core!.pages.expand((p) => p.images), hasLength(1));

      for (final page in tablet.core!.pages) {
        page.images.clear();
      }
      await rounds(1);

      expect(laptop.core!.pages.expand((p) => p.images), isEmpty);
      expect(tablet.core!.pages.expand((p) => p.images), isEmpty);
    });

    test('writing in a tile does not undo the image another device put '
        'there', () async {
      await rounds(1);
      addImage(laptop.core!, const Offset(100, 100));
      drawAt(tablet.core!, const Offset(500, 500));

      await laptop.sync();
      await tablet.sync();
      await laptop.sync();

      for (final device in [tablet, laptop]) {
        expect(
          device.core!.pages.expand((p) => p.images),
          hasLength(1),
          reason: device.name,
        );
        expect(
          device.core!.pages.expand((p) => p.strokes),
          hasLength(1),
          reason: device.name,
        );
      }
    });

    test('once both agree, nothing more is sent', () async {
      drawAt(tablet.core!, const Offset(1500, 10));
      addImage(tablet.core!, const Offset(-900, 10));
      await rounds(1);
      drawAt(laptop.core!, const Offset(10, -1500));
      addImage(laptop.core!, const Offset(8100, 10));
      await rounds(3);

      final sent = server.pushCount;
      final settings = server.metaSnapshot(tablet.noteId);
      await rounds(2);

      expect(server.metaSnapshot(tablet.noteId), settings);
      expect(server.pushCount, sent);
    });
  });
}
