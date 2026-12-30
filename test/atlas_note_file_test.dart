import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:bson/bson.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:perfect_freehand/perfect_freehand.dart';
import 'package:saber/atlas/canvas/tile.dart';
import 'package:saber/atlas/files/note_kind.dart';
import 'package:saber/atlas/storage/note_file.dart';
import 'package:saber/atlas/storage/packed_points.dart';
import 'package:saber/atlas/storage/stored_note.dart';
import 'package:saber/atlas/stroke_journal.dart';
import 'package:saber/components/canvas/_circle_stroke.dart';
import 'package:saber/components/canvas/_stroke.dart';
import 'package:saber/data/editor/editor_core_info.dart';
import 'package:saber/data/editor/page.dart';
import 'package:saber/data/file_manager/file_manager.dart';
import 'package:saber/data/flavor_config.dart';
import 'package:saber/data/tools/stroke_properties.dart';
import 'package:sbn/tool_id.dart';

import 'utils/test_mock_channel_handlers.dart';

/// Writes in a note, whatever its layout, as the editor would.
class _Hand {
  new(this.note, int seed) : random = math.Random(seed);

  final EditorCoreInfo note;
  final math.Random random;

  Stroke stroke(Offset at, {ToolId tool = .ballpointPen, String? id}) {
    final index = note.isCanvas
        ? note.tileIndexAt(TileCoord.containing(at))
        : at.dy ~/ 1400;
    while (index >= note.pages.length) note.pages.add(EditorPage());
    final page = note.pages[index];
    final origin = page.tile?.origin ?? Offset(0, index * 1400);
    final stroke = Stroke(
      color: random.nextBool() ? const Color(0xFF123456) : _red,
      pressureEnabled: tool == .fountainPen,
      options: StrokeOptions(size: 3, isComplete: true),
      pageIndex: index,
      page: page,
      toolId: tool,
      id: id,
    );
    for (var i = 0; i < 3 + random.nextInt(30); i++) {
      stroke.addPoint(
        at - origin + Offset(i * 3.3, random.nextDouble() * 40),
        tool == .fountainPen ? random.nextDouble() : null,
      );
    }
    page.insertStroke(stroke);
    return stroke;
  }

  Iterable<(EditorPage, Stroke)> get written => [
    for (final page in note.pages)
      for (final stroke in page.strokes) (page, stroke),
  ];

  /// Something one does between two saves.
  void gesture() {
    final strokes = written.toList();
    final (page, stroke) = strokes.isEmpty
        ? (null, null)
        : strokes[random.nextInt(strokes.length)];
    switch (random.nextInt(8)) {
      case 0 when page != null:
        page.strokes.remove(stroke);
        if (random.nextBool()) break;
        // changed one's mind
        note.atlas.reconcile(note.pages);
        page.insertStroke(stroke!);
      case 1 when stroke != null:
        stroke.shift(const Offset(12, 7));
      case 2 when stroke != null:
        stroke.color = const Color(0xFF00FF00);
      default:
        this.stroke(
          Offset(random.nextDouble() * 2500, random.nextDouble() * 4000),
          tool: random.nextBool() ? .fountainPen : .ballpointPen,
        );
    }
    note.atlas.reconcile(note.pages);
  }
}

const _red = Color(0xFFFF0000);

/// What a note holds, whatever file it comes from.
Map<String, Object?> contentOf(Map<String, dynamic> note) {
  Object? plain(Object? value) => switch (value) {
    PackedPoints() => plain(value.toBson()),
    BsonBinary() => value.byteList.toList(),
    Map() => {
      for (final MapEntry(:key, :value) in value.entries)
        if (value != null) key: plain(value),
    },
    List() => [for (final item in value) plain(item)],
    num() => value,
    null || String() || bool() => value,
    _ => int.parse('$value'),
  };
  List<Object?> byId(Object? strokes) => [
    for (final stroke
        in (strokes as List? ?? const []).cast<Map>().toList()
          ..sort((a, b) => '${a['id']}'.compareTo('${b['id']}')))
      plain({...stroke}..remove('i')),
  ];
  return {
    for (final MapEntry(:key, :value) in note.entries)
      if (value != null)
        key: switch (key) {
          'z' => [
            // a blank page is added at the end each time the note is opened
            for (final page in (value as List).cast<Map>().take(
              value.lastIndexWhere(
                    (page) =>
                        ((page as Map)['s'] as List?)?.isNotEmpty ?? false,
                  ) +
                  1,
            ))
              {
                ...plain({...page}..remove('s')) as Map,
                's': byId(page['s']),
              },
          ],
          'e' => byId(value),
          _ => plain(value),
        },
  };
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setupMockPathProvider();
  FlavorConfig.setup();
  StrokeOptionsExtension.setDefaults();

  late Directory folder;
  setUp(() async {
    folder = await Directory.systemTemp.createTemp('ardoise-format');
    await FileManager.init(
      documentsDirectory: folder.path,
      shouldWatchRootDirectory: false,
    );
  });
  tearDown(() => folder.delete(recursive: true));

  EditorCoreInfo blank(NoteLayout layout) =>
      EditorCoreInfo(filePath: '/Note', layout: layout);

  Map<String, dynamic> wholeOf(EditorCoreInfo note) =>
      NoteFile.read(note.saveToBinary(currentPageIndex: null).$1);

  Future<EditorCoreInfo> open(Uint8List bytes) =>
      EditorCoreInfo.loadFromFileContents(
        bsonBytes: bytes,
        path: '/Note',
        onlyFirstPage: false,
      );

  group('A whole note', () {
    for (final layout in NoteLayout.values) {
      test('comes back as it was, ${layout.name}', () {
        final hand = _Hand(blank(layout), 1);
        for (var i = 0; i < 60; i++) hand.gesture();
        final note = wholeOf(hand.note);

        final (bytes, _) = NoteFile.write(note);
        expect(NoteFile.isPacked(bytes), isTrue);
        expect(contentOf(NoteFile.read(bytes)), contentOf(note));
        // and goes back to BSON for the others
        final bson = NoteFile.writeBson(NoteFile.read(bytes));
        expect(NoteFile.isPacked(bson), isFalse);
        expect(contentOf(NoteFile.read(bson)), contentOf(note));
        expect(bytes.length, lessThan(bson.length / 2));
      });
    }

    test('keeps what it does not understand', () {
      final note = {
        'v': 21,
        'nid': 'pas un uuid',
        'plus tard': {'a': 1},
        'z': [
          {
            'pid': 'page',
            'neuf': true,
            's': [
              {'id': 'cercle', 'shape': 'circle', 'cx': 1.5, 'r': 2.0, 'i': 0},
              {
                'id': 'trait',
                'p': [
                  BsonBinary.from(
                    Float32List.fromList([1, 2]).buffer.asUint8List(),
                  ),
                  BsonBinary.from(
                    Float32List.fromList([3, 4, .5]).buffer.asUint8List(),
                  ),
                ],
                'i': 0,
                'inconnu': 'gardé',
              },
            ],
          },
        ],
        'j': [
          {'id': 'x', 'o': 'tourne', 's': 'trait', 't': 5, 'd': 'a', 'p': 0},
          {
            'id': 'y',
            'o': 'add',
            's': 'trait',
            't': 1798098827130,
            'd': 'a', //
            'p': 0, 'g': 'page', 'neuf': 1,
          },
        ],
      };
      final (bytes, _) = NoteFile.write(note);
      expect(contentOf(NoteFile.read(bytes)), contentOf(note));
    });

    test('is not read further than its last whole part', () async {
      final hand = _Hand(blank(.canvas), 2)..gesture();
      final whole = hand.note
          .prepareSave(currentPageIndex: null, fileLength: null)
          .bytes;
      final before = contentOf(NoteFile.read(whole));
      hand
        ..stroke(const Offset(10, 10))
        ..stroke(const Offset(4000, 10));
      final next = hand.note.prepareSave(
        currentPageIndex: null,
        fileLength: whole.length,
      );
      expect(next.isNext, isTrue);
      final file = Uint8List.fromList([...whole, ...next.bytes]);
      expect(contentOf(NoteFile.read(file)), contentOf(wholeOf(hand.note)));
      // The device stopped in the middle, or wrote zeros instead.
      for (final cut in [1, 5, 9, 40, next.bytes.length - 1]) {
        final torn = Uint8List.sublistView(file, 0, whole.length + cut);
        expect(contentOf(NoteFile.read(torn)), before);
        final zeros = Uint8List(file.length)..setAll(0, torn);
        // the last byte may be a zero anyway: then nothing is missing
        if (cut < next.bytes.length - 4) {
          expect(contentOf(NoteFile.read(zeros)), before);
        }
        final note = await open(torn);
        expect(note.tail!.length, whole.length);
        expect(
          note
              .prepareSave(currentPageIndex: null, fileLength: torn.length)
              .isNext,
          isFalse,
          reason: 'nothing is added after what was cut',
        );
      }
    });
  });

  group('Saves that add to the file', () {
    for (final layout in NoteLayout.values) {
      for (var seed = 0; seed < 6; seed++) {
        test('make the same note, ${layout.name} $seed', () async {
          final file = File('${folder.path}/Note.sbn2');
          var hand = _Hand(blank(layout), seed);
          var nexts = 0;
          for (var save = 0; save < 25; save++) {
            for (var i = 0; i < hand.random.nextInt(6); i++) hand.gesture();
            final NoteSaveView(:bytes, :isNext) = NoteSaveView.of(
              hand.note,
              file,
            );
            file.writeAsBytesSync(
              bytes,
              mode: isNext ? FileMode.append : FileMode.write,
            );
            if (isNext) nexts++;
            expect(
              contentOf(NoteFile.read(file.readAsBytesSync())),
              contentOf(wholeOf(hand.note)),
              reason: 'save $save',
            );
            // Closed, and opened again.
            if (save % 7 == 6) {
              final again = await open(file.readAsBytesSync());
              expect(contentOf(wholeOf(again)), contentOf(wholeOf(hand.note)));
              expect(again.atlas.journal.replay(), {
                for (final (_, stroke) in _Hand(again, 0).written) stroke.id,
              });
              hand = _Hand(again, seed * 100 + save);
            }
          }
          expect(nexts, 24);
        });
      }
    }

    test('are short, however long the note is', () {
      final hand = _Hand(blank(.canvas), 3);
      for (var i = 0; i < 2000; i++) {
        hand.stroke(Offset(i % 50 * 40, (i ~/ 50) * 60));
      }
      final whole = hand.note.prepareSave(
        currentPageIndex: null,
        fileLength: null,
      );
      expect(whole.bytes.length, greaterThan(100000));
      hand.stroke(const Offset(100, 100));
      final next = hand.note.prepareSave(
        currentPageIndex: null,
        fileLength: whole.bytes.length,
      );
      expect(next.isNext, isTrue);
      expect(next.bytes.length, lessThan(600));
    });

    test('write everything again if the file is not the one it knows', () {
      final hand = _Hand(blank(.canvas), 4)..gesture();
      hand.note.prepareSave(currentPageIndex: null, fileLength: null);
      hand.gesture();
      final save = hand.note.prepareSave(
        currentPageIndex: null,
        fileLength: 12,
      );
      expect(save.isNext, isFalse);
      expect(
        contentOf(NoteFile.read(save.bytes)),
        contentOf(wholeOf(hand.note)),
      );
    });

    test('write everything again after a stroke changed page in silence', () {
      final hand = _Hand(blank(.pages), 5)
        ..stroke(const Offset(10, 10))
        ..stroke(const Offset(10, 1500));
      final whole = hand.note.prepareSave(
        currentPageIndex: null,
        fileLength: null,
      );
      final pages = hand.note.pages;
      pages[1].insertStroke(pages[0].strokes.removeAt(0));
      final save = hand.note.prepareSave(
        currentPageIndex: null,
        fileLength: whole.bytes.length,
      );
      expect(save.isNext, isFalse);
      expect(
        contentOf(NoteFile.read(save.bytes)),
        contentOf(wholeOf(hand.note)),
      );
    });
  });

  test('A stroke stays packed until someone needs its points', () async {
    final hand = _Hand(blank(.canvas), 6)
      ..stroke(const Offset(50, 60), tool: .fountainPen);
    final before = hand.written.single.$2;
    final note = await open(
      hand.note.prepareSave(currentPageIndex: null, fileLength: null).bytes,
    );
    final stroke = _Hand(note, 0).written.single.$2;
    final far = [for (final p in before.path) p.dx].reduce(math.max);
    expect(stroke.length, before.length);
    expect(stroke.inkBounds!.right, closeTo(far, .001));
    expect(stroke.path.length, before.length);
    expect(stroke.pressures.first, closeTo(before.pressures.first!, 1e-6));
    expect(stroke.copy().toJson()..remove('id'), isNotEmpty);
    // a change is journaled with the stroke as it was
    stroke.shift(const Offset(5, 0));
    expect(stroke.inkBounds!.right, closeTo(far + 5, .001));
    note.atlas.reconcile(note.pages);
    expect(
      note.atlas.erasedStrokes.single.inkBounds!.right,
      closeTo(far, .001),
    );
    expect(
      [for (final op in note.atlas.journal.ops) op.kind],
      [JournalOpKind.add, JournalOpKind.erase, JournalOpKind.add],
    );
  });

  test('A circle is still a circle', () async {
    final note = blank(.canvas);
    final page = note.pages.single;
    page.insertStroke(
      CircleStroke(
        color: _red,
        pressureEnabled: false,
        options: StrokeOptions(size: 3),
        pageIndex: 0,
        page: page,
        toolId: .shapePen,
        center: const Offset(40, 50),
        radius: 12,
      ),
    );
    final again = await open(
      note.prepareSave(currentPageIndex: null, fileLength: null).bytes,
    );
    final circle = again.pages.single.strokes.single as CircleStroke;
    expect((circle.center, circle.radius), (const Offset(40, 50), 12.0));
  });

  test('The card of a note only reads its last page list', () {
    final file = File('${folder.path}/Note.sbn2');
    final hand = _Hand(blank(.pages), 7)..stroke(const Offset(10, 10));
    void save() {
      final NoteSaveView(:bytes, :isNext) = NoteSaveView.of(hand.note, file);
      file.writeAsBytesSync(
        bytes,
        mode: isNext ? FileMode.append : FileMode.write,
      );
    }

    save();
    expect(NoteInfo.read(NoteFile.headIn(file)!).pages, 1);
    hand.stroke(const Offset(10, 1500));
    save();
    expect(NoteInfo.read(NoteFile.headIn(file)!).pages, 2);
    // the start of a part the app had no time to finish
    file.writeAsBytesSync([90, 0, 0, 0, 1, 2], mode: FileMode.append);
    expect(NoteInfo.read(NoteFile.headIn(file)!).pages, 2);

    file.writeAsBytesSync(hand.note.saveToBinary(currentPageIndex: null).$1);
    expect(NoteFile.headIn(file), isNull);
  });

  test('A long name is a name', () {
    final op = JournalOp(
      id: 'a' * 36,
      timestamp: -5,
      device: 'é',
      kind: .erase,
      strokeId: '3beeab8e-47a5-43f5-b2f2-df2fdb3ed030',
      pageIndex: -1,
    );
    final (bytes, _) = NoteFile.write({
      'z': <Object>[],
      'j': [StoredOp(op)],
    });
    final [read] = NoteFile.read(bytes)['j'] as List;
    expect({...read as Map}, op.toJson());
  });

  test('the script reads it without the app', () async {
    for (final layout in NoteLayout.values) {
      final hand = _Hand(blank(layout), 5);
      for (var i = 0; i < 40; i++) hand.gesture();
      var save = hand.note.prepareSave(currentPageIndex: 2, fileLength: null);
      final file = File('${folder.path}/note-${layout.name}.sbn2')
        ..writeAsBytesSync(save.bytes);
      for (var round = 0; round < 6; round++) {
        for (var i = 0; i < 5; i++) hand.gesture();
        save = hand.note.prepareSave(
          currentPageIndex: round,
          fileLength: file.lengthSync(),
        );
        expect(save.isNext, isTrue);
        file.writeAsBytesSync(save.bytes, mode: .append);
      }
      // the app was closed while it wrote
      file.writeAsBytesSync([9, 0, 0, 0, 1, 2], mode: .append);

      final result = await Process.run('python3', [
        'scripts/ardoise/note.py', 'ancien', file.path, '${file.path}.bson', //
      ]);
      expect(result.exitCode, 0, reason: '${result.stderr}');
      final old = File('${file.path}.bson').readAsBytesSync();
      expect(NoteFile.isPacked(old), isFalse);
      expect(contentOf(NoteFile.read(old)), contentOf(wholeOf(hand.note)));
      expect(
        contentOf(NoteFile.read(old)),
        contentOf(NoteFile.read(file.readAsBytesSync())),
      );
    }
  }, skip: Platform.isLinux ? null : 'It needs Python');
}

/// A save of [note] in [file], as `NoteStore` asks for it.
class const NoteSaveView(final Uint8List bytes, {required final bool isNext}) {
  factory of(EditorCoreInfo note, File file) {
    final save = note.prepareSave(
      currentPageIndex: null,
      fileLength: file.existsSync() ? file.lengthSync() : null,
    );
    return NoteSaveView(save.bytes, isNext: save.isNext);
  }
}
