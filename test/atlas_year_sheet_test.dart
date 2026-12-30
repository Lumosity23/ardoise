import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saber/atlas/calc/ink_lines.dart';
import 'package:saber/atlas/calc/ink_scan.dart';
import 'package:saber/atlas/canvas/mini_map.dart';
import 'package:saber/atlas/canvas/tile.dart';
import 'package:saber/atlas/signs/ink_signs.dart';
import 'package:saber/atlas/storage/note_file.dart';
import 'package:saber/atlas/storage/note_store.dart';
import 'package:saber/components/canvas/_stroke.dart';
import 'package:saber/data/editor/editor_core_info.dart';
import 'package:saber/data/file_manager/file_manager.dart';
import 'package:saber/data/flavor_config.dart';
import 'package:saber/data/tools/stroke_properties.dart';

import 'utils/canvas_note.dart';
import 'utils/test_mock_channel_handlers.dart';

/// What was read since the last time it was emptied, as numbers of strokes.
final _reads = <int>[];

List<InkSign> _findSigns(List<InkStroke> strokes) {
  _reads.add(strokes.length);
  return findInkSigns(strokes);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setupMockPathProvider();
  FlavorConfig.setup();
  setUpAll(FileManager.init);
  setUp(() {
    StrokeOptionsExtension.setDefaults();
    _reads.clear();
  });

  Stroke path(EditorCoreInfo core, List<Offset> corners) {
    final tile = TileCoord.containing(corners.first);
    final index = core.tileIndexAt(tile);
    final page = core.pages[index];
    final stroke = testStroke(page, index)..points.clear();
    for (var i = 1; i < corners.length; i++) {
      final count = math.max(1, (corners[i] - corners[i - 1]).distance ~/ 4);
      for (var j = i == 1 ? 0 : 1; j <= count; j++) {
        stroke.addPoint(
          Offset.lerp(corners[i - 1], corners[i], j / count)! - tile.origin,
        );
      }
    }
    page.insertStroke(stroke);
    return stroke;
  }

  void word(EditorCoreInfo core, Offset at) {
    for (var i = 0; i < 5; i++) {
      final left = at + Offset(i * 17.0, 0);
      path(
        core,
        i.isOdd
            ? [left, left + const Offset(2, 28)]
            : [
                for (var a = 0; a <= 12; a++)
                  left +
                      Offset(
                        6 + math.cos(a * .5) * 5,
                        20 + math.sin(a * .5) * 8,
                      ),
              ],
      );
    }
  }

  /// `# title`; returns the first stroke of the `#`.
  Stroke title(EditorCoreInfo core, Offset at) {
    final first = path(core, [
      at + const Offset(10, 0),
      at + const Offset(6, 30),
    ]);
    path(core, [at + const Offset(22, 0), at + const Offset(18, 30)]);
    path(core, [at + const Offset(0, 10), at + const Offset(30, 10)]);
    path(core, [at + const Offset(-2, 20), at + const Offset(28, 19)]);
    word(core, at + const Offset(45, 0));
    return first;
  }

  /// `1 1 =`
  void sum(EditorCoreInfo core, Offset at, [double slope = 0]) {
    Offset p(double x, double y) => at + Offset(x, y + x * slope);
    path(core, [p(0, 0), p(2, 40)]);
    path(core, [p(20, 0), p(22, 40)]);
    path(core, [p(50, 14), p(76, 14)]);
    path(core, [p(50, 26), p(76, 26)]);
  }

  /// Titles and calculations, some of them on the edge of a row of tiles.
  EditorCoreInfo year() {
    final core = newCanvas();
    for (final (index, y) in [
      -2010.0, -40.0, 985.0, 2400.0, 2990.0, 3060.0, 6500.0, 9999.0, //
    ].indexed) {
      title(core, Offset(100 + index * 30, y));
      sum(core, Offset(700, y + 5), index.isEven ? 0 : .4);
    }
    return core;
  }

  String signOf(InkSign sign) =>
      '${sign.id} ${sign.sign} ${sign.strokes.map((s) => s.id)}';

  test('row by row, the same things are found', () async {
    final core = year();
    final signs = InkScan<InkSign>(findInkSigns, (sign) => sign.id);
    final lines = InkScan<InkLine>(findInkLines, (line) => line.ids.first);
    await signs.update(core.pages);
    await lines.update(core.pages);
    final ink = handwritingOf(core.pages);
    expect(signs.found, hasLength(8));
    expect(
      {for (final sign in signs.found) signOf(sign)},
      {for (final sign in findInkSigns(ink)) signOf(sign)},
    );
    expect(lines.found, hasLength(8));
    expect(
      {for (final line in lines.found) (line.key, line.angle)},
      {for (final line in findInkLines(ink)) (line.key, line.angle)},
    );
    for (final line in lines.found) {
      expect({for (final stroke in line.strokes) stroke.id}, line.ids);
    }
    await lines.update(const []);
    expect(lines.found, isEmpty);
  });

  test('a stroke makes only what is around it be read again', () async {
    final core = year();
    final scan = InkScan<InkSign>(_findSigns, (sign) => sign.id);
    await scan.update(core.pages);
    expect(_reads.length, greaterThan(6));
    _reads.clear();
    final version = scan.version;
    await scan.update(core.pages);
    expect(_reads, isEmpty);
    expect(scan.version, version);

    final added = title(core, const Offset(100, 6700));
    await scan.update(core.pages);
    expect(_reads, hasLength(1));
    expect(scan.version, isNot(version));
    expect(scan.found.map((sign) => sign.id), contains(added.id));

    core.atlas.reconcile(core.pages);
    added.shift(const Offset(0, 1));
    core.atlas.reconcile(core.pages);
    _reads.clear();
    await scan.update(core.pages);
    expect(_reads, hasLength(1), reason: 'a stroke that was moved');
    expect(scan.found, hasLength(9));

    for (final page in core.pages) {
      if (page.tile!.y == 6) page.strokes.length = 0;
    }
    await scan.update(core.pages);
    expect(scan.found, hasLength(7));
  });

  test('a long lesson is read on another processor', () async {
    final core = newCanvas();
    for (var i = 0; i < 60; i++) {
      title(core, Offset(100 + (i % 3) * 800, i ~/ 3 * 70));
    }
    final scan = InkScan<InkSign>(_findSigns, (sign) => sign.id);
    final first = scan.update(core.pages);
    title(core, const Offset(100, 1900));
    final second = scan.update(core.pages);
    await first;
    await second;
    expect(_reads, isEmpty, reason: 'nothing was read here');
    expect(scan.found, hasLength(61));
    expect(
      {for (final sign in scan.found) signOf(sign)},
      {
        for (final sign in findInkSigns(handwritingOf(core.pages)))
          signOf(sign),
      },
    );
  });

  test('the map shows a part of a sheet that is too large', () {
    const size = Size(224, 119), ink = Rect.fromLTRB(0, 0, 5000, 300000);
    expect(MapPlace.fit(ink, size).scale, lessThan(MapPlace.least));
    final top = MapPlace.near(ink, size, const Offset(600, 200));
    expect(top.window.top, closeTo(-MapPlace.margin / MapPlace.least, .1));
    expect(top.window.center.dx, closeTo(ink.center.dx, .1));
    final middle = MapPlace.near(ink, size, const Offset(600, 150000));
    expect(middle.window.center.dy, closeTo(150000, .1));
    expect(middle.window.height, closeTo(11900, .1));
    final frame = middle.frame(const Rect.fromLTWH(0, 149600, 1200, 800));
    expect(frame.center.dy, closeTo(size.height / 2, .1));
    final end = MapPlace.near(ink, size, const Offset(600, 400000));
    expect(end.window.bottom, greaterThan(ink.bottom));
    expect(end.window.top, lessThan(ink.bottom));
  });

  test('a file with a lot added to it is tidied once closed', () async {
    final core = EditorCoreInfo(filePath: '/Rangée', layout: .canvas);
    for (var i = 0; i < 40; i++) {
      word(core, Offset(i * 100, 0));
    }
    await NoteStore.save(core, currentPageIndex: null);
    final file = FileManager.getFile('/Rangée.sbn2');
    for (var round = 0; core.tail!.added < 1 << 20; round++) {
      core.atlas.reconcile(core.pages);
      for (final page in core.pages) {
        for (final stroke in page.strokes) {
          stroke.shift(const Offset(1, 0));
        }
      }
      await NoteStore.save(core, currentPageIndex: null);
      if (round == 0) {
        await NoteStore.tidy(core);
        expect(core.tail!.length, file.lengthSync(), reason: 'not worth it');
      }
    }
    final before = file.lengthSync();
    await NoteStore.tidy(core);
    expect(file.lengthSync(), lessThan(before));
    final again = await EditorCoreInfo.loadFromFilePath('/Rangée');
    expect(again.atlas.journal.ops, hasLength(core.atlas.journal.ops.length));
    expect(
      again.atlas.erasedStrokes,
      hasLength(core.atlas.erasedStrokes.length),
    );
    expect(
      {
        for (final page in again.pages)
          for (final stroke in page.strokes) (stroke.id, stroke.points.first),
      },
      {
        for (final page in core.pages)
          for (final stroke in page.strokes) (stroke.id, stroke.points.first),
      },
    );

    // written again since: the tidied one would be too old
    final stale = await EditorCoreInfo.loadFromFilePath('/Rangée');
    title(again, const Offset(0, 500));
    await NoteStore.save(again, currentPageIndex: null);
    final kept = file.readAsBytesSync();
    stale.tail = core.tail;
    await NoteStore.tidy(stale);
    expect(file.readAsBytesSync(), kept);
  });

  test('a save and a tidying at the same time lose nothing', () async {
    final core = EditorCoreInfo(filePath: '/Ensemble', layout: .canvas);
    final file = FileManager.getFile('/Ensemble.sbn2');
    word(core, Offset.zero);
    await NoteStore.save(core, currentPageIndex: null);
    for (var round = 0; round < 12; round++) {
      core.atlas.reconcile(core.pages);
      // from another pen each time, so that the file has something to name
      title(core, Offset(100, 100 + round * 1000.0)).color = Color(
        0xFF000000 + round,
      );
      final (tidied, _) = NoteFile.write(NoteFile.read(file.readAsBytesSync()));
      Future<void> replace() =>
          FileManager.replaceFile('/Ensemble.sbn2', tidied, onlyIf: () => true);
      Future<void> save() => NoteStore.save(core, currentPageIndex: null);
      if (round.isEven) {
        await Future.wait([replace(), save()]);
      } else {
        // the save comes when the other one has just begun
        final replaced = replace();
        await Future<void>.delayed(Duration(microseconds: round * 40));
        await Future.wait([replaced, save()]);
      }
      // what is saved after a replacement that came last is whole again
      await save();
      final again = await EditorCoreInfo.loadFromFilePath('/Ensemble');
      if (again.atlas.journal.ops.length < core.atlas.journal.ops.length) {
        // the old one won: the next save notices, whatever it saves
        core.pages.first.insertStroke(testStroke(core.pages.first, 0));
        await save();
      }
      final kept = await EditorCoreInfo.loadFromFilePath('/Ensemble');
      Set<(String, Color)> inkOf(EditorCoreInfo note) => {
        for (final page in note.pages)
          for (final stroke in page.strokes) (stroke.id, stroke.color),
      };
      expect(inkOf(kept), inkOf(core), reason: 'round $round');
    }
  });
}
