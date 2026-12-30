import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:logging/logging.dart';
import 'package:perfect_freehand/perfect_freehand.dart';
import 'package:saber/atlas/files/note_bin.dart';
import 'package:saber/atlas/sync/atlas_sync_service.dart';
import 'package:saber/atlas/sync/sync_transport.dart';
import 'package:saber/components/canvas/_stroke.dart';
import 'package:saber/data/editor/editor_core_info.dart';
import 'package:saber/data/editor/page.dart';
import 'package:saber/data/file_manager/file_manager.dart';
import 'package:saber/data/flavor_config.dart';
import 'package:saber/data/tools/stroke_properties.dart';
import 'package:saber/pages/editor/editor.dart';
import 'package:sbn/has_size.dart';

import 'utils/fake_sync_server.dart';
import 'utils/sync_device.dart';
import 'utils/test_mock_channel_handlers.dart';

Stroke _stroke(double x) => Stroke(
  color: Colors.black,
  pressureEnabled: false,
  options: StrokeOptions(size: 2),
  pageIndex: 0,
  page: const HasSize(EditorPage.defaultSize),
  toolId: .fountainPen,
)..addPoints([Offset(x, 10), Offset(x + 20, 30), Offset(x + 40, 10)]);

void main() {
  Logger.root.onRecord.listen(
    (r) => debugPrint('LOG ${r.message} ${r.error ?? ''}'),
  );
  TestWidgetsFlutterBinding.ensureInitialized();
  BackgroundIsolateBinaryMessenger.ensureInitialized(
    ServicesBinding.rootIsolateToken!,
  );
  setupMockPathProvider();
  FlavorConfig.setup();
  setUpAll(() async {
    // Its own folder: syncing also goes through the notes of the other tests.
    final documents = Directory.systemTemp.createTempSync('atlas-sync-docs');
    addTearDown(() => documents.deleteSync(recursive: true));
    await FileManager.init(
      documentsDirectory: documents.path,
      shouldWatchRootDirectory: false,
    );
    StrokeOptionsExtension.setDefaults();
  });

  late FakeSyncServer server;
  final service = AtlasSyncService.instance;
  setUp(() {
    server = FakeSyncServer();
    service.transportOverride = server;
    service.stateDirectoryOverride = Directory.systemTemp.createTempSync(
      'atlas-state-',
    );
  });
  tearDown(() {
    service.transportOverride = null;
    service.stateDirectoryOverride = null;
  });

  /// A note as the editor leaves it on disk.
  Future<EditorCoreInfo> writeNote(String path, int strokes) async {
    final core = EditorCoreInfo(filePath: path)
      ..pages.addAll([EditorPage(), EditorPage()]);
    for (var i = 0; i < strokes; i++) {
      core.pages.first.insertStroke(_stroke(i * 100.0));
    }
    final (bson, _) = core.saveToBinary(currentPageIndex: 0);
    await FileManager.writeFile(
      path + Editor.extension,
      bson,
      awaitWrite: true,
      alsoUpload: false,
    );
    return core;
  }

  Future<EditorCoreInfo> readNote(String path) =>
      EditorCoreInfo.loadFromFilePath(path);

  test(
    'a note on this device reaches the server and then another device',
    () async {
      final core = await writeNote('/Maths-${DateTime.now().microsecond}', 2);

      await service.syncAll();
      expect(
        service.status.value.isError,
        isFalse,
        reason: service.status.value.message,
      );
      expect(server.storedOps(core.noteId), 2);

      final other = SyncDevice('other', server, core.noteId);
      await other.sync();
      expect(other.visibleIds(), hasLength(2));
    },
  );

  test(
    'a note only the server has appears as a file named after its title',
    () async {
      final core = await writeNote('/Cours-${DateTime.now().microsecond}', 1);
      await service.syncAll();
      // the note is deleted here, as if this were a new device
      FileManager.getFile(core.filePath + Editor.extension).deleteSync();

      await service.syncAll();

      // same title, and the old file is gone, so the same name is free
      final received = core.filePath;
      final reopened = await readNote(received);
      expect(reopened.noteId, core.noteId);
      expect(reopened.pages.first.strokes, hasLength(1));
    },
  );

  test('what is drawn on a course goes to the other devices', () async {
    final cover = await writeNote('/Cours dessiné/_couverture', 1);
    await service.syncAll();
    expect(server.storedOps(cover.noteId), 1);
    FileManager.getFile(cover.filePath + Editor.extension).deleteSync();

    await service.syncAll();
    final received = await readNote('/Cours dessiné/_couverture');
    expect(received.noteId, cover.noteId);
    expect(received.pages.first.strokes, hasLength(1));
  });

  test('the whiteboard of another device is not received', () async {
    final core = await writeNote('/Blanc-${DateTime.now().microsecond}', 1);
    await service.syncAll();
    // as if it had been made on another device, as its whiteboard
    final later = DateTime.now().millisecondsSinceEpoch + 1000;
    await server.push(
      core.noteId,
      PushBatch(meta: {'title': MetaField('_whiteboard', later)}),
    );
    FileManager.getFile(core.filePath + Editor.extension).deleteSync();

    await service.syncAll();
    await service.syncAll();

    expect([
      for (final file in Directory(FileManager.documentsDirectory).listSync())
        if (file.path.contains('_whiteboard')) file.path,
    ], isEmpty);
    expect(service.status.value.isError, isFalse);
  });

  test('coming back to the app fetches what the server got', () async {
    var now = DateTime(2027, 1, 5, 7, 30);
    service.clock = () => now;
    addTearDown(() => service.clock = DateTime.now);
    void lifecycle(List<AppLifecycleState> states) => states.forEach(
      TestWidgetsFlutterBinding.instance.handleAppLifecycleStateChanged,
    );
    void leave() => lifecycle([.inactive, .hidden, .paused]);
    void comeBack() => lifecycle([.hidden, .inactive, .resumed]);

    final core = await writeNote('/Nuit-${DateTime.now().microsecond}', 1);
    final file = FileManager.getFile(core.filePath + Editor.extension);
    service.start();
    addTearDown(service.logout);
    await service.syncAll();
    // as if another device, or the server, had made it during the night
    leave();
    file.deleteSync();

    now = now.add(const Duration(seconds: 5));
    comeBack();
    expect(service.status.value.isRunning, isFalse, reason: 'too soon');

    leave();
    now = now.add(const Duration(hours: 8));
    comeBack();
    for (var i = 0; i < 100 && !file.existsSync(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    expect((await readNote(core.filePath)).noteId, core.noteId);
  });

  test('a note that is open is left alone', () async {
    final core = await writeNote('/Ouverte-${DateTime.now().microsecond}', 1);
    final before = await File(
      FileManager.getFile(core.filePath + Editor.extension).path,
    ).readAsBytes();
    final editor = Object();
    service.editorOpened(editor, () => core.filePath);
    addTearDown(() => service.editorClosed(editor, core.filePath));

    await service.syncAll();

    expect(server.storedOps(core.noteId), 0);
    expect(
      await FileManager.getFile(core.filePath + Editor.extension).readAsBytes(),
      before,
    );
  });

  test('a refused note does not hold back the others', () async {
    final names = [for (final n in 'abc'.split('')) '/Refus-$n'];
    final notes = [for (final name in names) await writeNote(name, 1)];
    server.refusedNote = notes[1].noteId;
    await service.syncAll();
    expect(server.storedOps(notes.first.noteId), 1);
    expect(server.storedOps(notes.last.noteId), 1);
    expect(service.status.value.isError, isTrue);
    expect(service.status.value.message, contains('« Refus-b »'));

    server.refusedNote = null;
    await service.syncAll();
    expect(server.storedOps(notes[1].noteId), 1);
    expect(service.status.value.isError, isFalse);
  });

  test('offline the notes are untouched and the user is told', () async {
    final core = await writeNote('/Hors-${DateTime.now().microsecond}', 1);
    final path = FileManager.getFile(core.filePath + Editor.extension);
    final before = await path.readAsBytes();

    server.offline = true;
    await service.syncAll();

    expect(service.status.value.isError, isTrue);
    expect(service.status.value.message, contains('Hors ligne'));
    expect(await path.readAsBytes(), before);

    server.offline = false;
    await service.syncAll();
    expect(server.storedOps(core.noteId), 1);
  });

  group('between two devices', () {
    late Directory tablet, laptop, tabletState, laptopState;
    late String home;
    setUp(() {
      home = FileManager.documentsDirectory;
      Directory make(String name) =>
          Directory.systemTemp.createTempSync('atlas-$name-');
      tablet = make('tablet');
      laptop = make('laptop');
      tabletState = make('tablet-state');
      laptopState = make('laptop-state');
    });
    tearDown(() async {
      // what a test left running would write in the notes of the next one
      await service.syncAll();
      FileManager.documentsDirectory = home;
      NoteBin.instance = NoteBin();
    });

    void use(Directory device) {
      FileManager.documentsDirectory = device.path;
      service.stateDirectoryOverride = device == tablet
          ? tabletState
          : laptopState;
      NoteBin.instance = NoteBin(
        directoryOverride: Directory(
          '${service.stateDirectoryOverride!.path}/corbeille',
        ),
      );
      service.start(); // listens to deletions
    }

    Future<void> syncOn(Directory device) async {
      use(device);
      await service.syncAll();
      expect(
        service.status.value.isError,
        isFalse,
        reason: service.status.value.message,
      );
    }

    List<String> notesOn(Directory device) => [
      for (final file in device.listSync(recursive: true))
        if (file is File && file.path.endsWith(Editor.extension))
          file.path.substring(
            device.path.length,
            file.path.length - Editor.extension.length,
          ),
    ]..sort();

    Future<void> draw(String path, double x) async {
      final core = await readNote(path);
      core.pages.first.insertStroke(_stroke(x));
      final (bson, _) = core.saveToBinary(currentPageIndex: 0);
      await FileManager.writeFile(
        path + Editor.extension,
        bson,
        awaitWrite: true,
        alsoUpload: false,
      );
    }

    Future<void> type(String path, String text) async {
      final core = await readNote(path);
      core.pages.first.quill.controller.document.insert(0, text);
      final (bson, _) = core.saveToBinary(currentPageIndex: 0);
      await FileManager.writeFile(
        path + Editor.extension,
        bson,
        awaitWrite: true,
        alsoUpload: false,
      );
    }

    test('a note keeps its folder, and follows when it is moved', () async {
      use(tablet);
      await writeNote('/Maths/Analyse/Limites', 2);
      await syncOn(tablet);
      await syncOn(laptop);
      expect(notesOn(laptop), ['/Maths/Analyse/Limites']);

      await FileManager.moveFile(
        '/Maths/Analyse/Limites${Editor.extension}',
        '/Physique/Limites et continuité${Editor.extension}',
      );
      await syncOn(laptop);
      await syncOn(tablet);
      expect(notesOn(tablet), ['/Physique/Limites et continuité']);
      for (final device in [laptop, tablet, laptop]) {
        await syncOn(device);
        expect(notesOn(device), ['/Physique/Limites et continuité']);
      }
    });

    test('a deleted note is deleted everywhere and stays so', () async {
      use(tablet);
      await writeNote('/Brouillon', 1);
      await writeNote('/Gardée', 1);
      await syncOn(tablet);
      await syncOn(laptop);

      await FileManager.deleteFile('/Brouillon${Editor.extension}');
      await syncOn(laptop);
      for (final device in [tablet, laptop, tablet]) {
        await syncOn(device);
        expect(notesOn(device), ['/Gardée']);
      }
    });

    test('deleted offline, it is deleted once back online', () async {
      use(tablet);
      await writeNote('/Brouillon', 1);
      await syncOn(tablet);
      await syncOn(laptop);
      server.offline = true;
      await FileManager.deleteFile('/Brouillon${Editor.extension}');
      await service.syncAll();
      server.offline = false;
      await syncOn(laptop);
      expect(notesOn(laptop), isEmpty);
      await syncOn(tablet);
      expect(notesOn(tablet), isEmpty);
    });

    test('writing in a note deleted elsewhere brings it back', () async {
      use(tablet);
      final core = await writeNote('/Cours', 1);
      await syncOn(tablet);
      await syncOn(laptop);
      await FileManager.deleteFile('/Cours${Editor.extension}');
      await syncOn(laptop);

      use(tablet);
      await draw('/Cours', 300);
      for (final device in [tablet, laptop, tablet]) {
        await syncOn(device);
        expect(notesOn(device), ['/Cours']);
        expect((await readNote('/Cours')).pages.first.strokes, hasLength(2));
      }
      expect((await readNote('/Cours')).noteId, core.noteId);
    });

    test('a stroke written while the note is being deleted saves it', () async {
      use(tablet);
      await writeNote('/Cours', 1);
      await syncOn(tablet);
      const file = '/Cours${Editor.extension}';
      final version = FileManager.versionOf(file);
      final core = await readNote('/Cours');
      core.pages.first.insertStroke(_stroke(300));
      final (bson, _) = core.saveToBinary(currentPageIndex: 0);
      // the pen comes just before: its file isn't in place yet
      final writing = FileManager.writeFile(
        file,
        bson,
        awaitWrite: true,
        alsoUpload: false,
      );
      await Future.wait([
        writing,
        FileManager.deleteFile(
          file,
          alsoUpload: false,
          onlyIf: () => FileManager.versionOf(file) == version,
        ),
      ]);
      expect((await readNote('/Cours')).pages.first.strokes, hasLength(2));
    });

    group('the bin', () {
      Future<int> strokesOf(String path) async =>
          (await readNote(path)).pages.first.strokes.length;
      Future<void> delete(String path) =>
          FileManager.deleteFile('$path${Editor.extension}');
      Future<List<String>> binned() async => [
        for (final note in (await service.deletedNotes()).notes) note.path,
      ];

      test('gives a note back to every device', () async {
        use(tablet);
        final core = await writeNote('/Maths/Limites', 3);
        await syncOn(tablet);
        await syncOn(laptop);
        await delete('/Maths/Limites');
        expect(notesOn(laptop), isEmpty);
        for (final device in [laptop, tablet, laptop]) await syncOn(device);
        expect(notesOn(tablet), isEmpty);
        expect(await binned(), ['/Maths/Limites']);

        final sent = server.opsReceived;
        final deleted = (await service.deletedNotes()).notes.single;
        expect(await service.restore(deleted), '/Maths/Limites');
        expect(await binned(), isEmpty);
        for (final device in [laptop, tablet, laptop, tablet]) {
          await syncOn(device);
          expect(notesOn(device), ['/Maths/Limites']);
          expect(await strokesOf('/Maths/Limites'), 3);
          expect((await readNote('/Maths/Limites')).noteId, core.noteId);
          expect(await binned(), isEmpty);
        }
        expect(server.opsReceived, sent, reason: 'nothing to send again');
      });

      test('has what another device deleted', () async {
        use(tablet);
        await writeNote('/Maths/Limites', 3);
        await syncOn(tablet);
        await syncOn(laptop);
        await delete('/Maths/Limites');
        await syncOn(laptop);
        await syncOn(tablet);
        final deleted = (await service.deletedNotes()).notes.single;
        expect(deleted.files, isNull);
        expect(await service.restore(deleted), '/Maths/Limites');
        expect(await strokesOf('/Maths/Limites'), 3);
        await syncOn(laptop);
        expect(notesOn(laptop), ['/Maths/Limites']);
        expect(await NoteBin.instance.read(), isEmpty, reason: 'it lives');
        await syncOn(tablet);
        expect(notesOn(tablet), ['/Maths/Limites']);
      });

      test('gives back a note the server never had', () async {
        server.offline = true;
        use(tablet);
        await writeNote('/Brouillon', 2);
        await delete('/Brouillon');
        await service.syncAll();
        final found = await service.deletedNotes();
        expect(found.isWhole, isFalse);
        expect(await service.restore(found.notes.single), '/Brouillon');
        expect(await strokesOf('/Brouillon'), 2);
        await service.syncAll();
        server.offline = false;
        await syncOn(tablet);
        await syncOn(laptop);
        expect(notesOn(tablet), ['/Brouillon']);
        expect(notesOn(laptop), ['/Brouillon']);
      });

      test('gives the last strokes to the other devices too', () async {
        use(tablet);
        await writeNote('/Cours', 1);
        await syncOn(tablet);
        await draw('/Cours', 300);
        await delete('/Cours');
        await syncOn(tablet);
        use(laptop);
        await service.restore((await service.deletedNotes()).notes.single);
        expect(await strokesOf('/Cours'), 2);
        await syncOn(tablet);
        expect(await strokesOf('/Cours'), 2);
        expect(await NoteBin.instance.read(), isEmpty);
      });

      test('is undone at once, whatever the server is doing', () async {
        use(tablet);
        await writeNote('/Cours', 1);
        await syncOn(tablet);
        for (var i = 0; i < 4; i++) {
          final syncing = service.syncAll();
          await delete('/Cours');
          if (i.isOdd) await Future<void>.delayed(Duration.zero);
          await service.restore((await NoteBin.instance.read()).single);
          await syncing;
          for (final device in [tablet, laptop, tablet]) {
            await syncOn(device);
            expect(notesOn(device), ['/Cours'], reason: 'time $i');
            expect(await strokesOf('/Cours'), 1);
          }
        }
      });

      test('leaves alone the note that took the name', () async {
        use(tablet);
        await writeNote('/Cours', 1);
        await syncOn(tablet);
        await delete('/Cours');
        await writeNote('/Cours', 5);
        await syncOn(tablet);
        final deleted = (await service.deletedNotes()).notes.single;
        expect(await service.restore(deleted), '/Cours (2)');
        await syncOn(tablet);
        await syncOn(laptop);
        for (final device in [tablet, laptop]) {
          use(device);
          final counts = [
            for (final path in notesOn(device)) await strokesOf(path),
          ]..sort();
          expect(counts, [1, 5]);
        }
      });

      test('keeps the files of a note, even with its folder', () async {
        use(tablet);
        await writeNote('/Labos/Labo 1', 1);
        final files = {
          for (var i = 0; i < 12; i++) '$i': [i, 1, 2],
          'p': [9, 9],
        };
        for (final MapEntry(key: name, value: bytes) in files.entries) {
          File('${tablet.path}/Labos/Labo 1${Editor.extension}.$name')
              .writeAsBytesSync(bytes);
        }
        await FileManager.deleteDirectory('/Labos');
        expect(tablet.listSync(), isEmpty);
        await service.restore((await NoteBin.instance.read()).single);
        for (final MapEntry(key: name, value: bytes) in files.entries) {
          expect(
            File('${tablet.path}/Labos/Labo 1${Editor.extension}.$name')
                .readAsBytesSync(),
            bytes,
          );
        }
      });

      test('is told of the server while the note comes back', () async {
        use(tablet);
        final bin = NoteBin.instance;
        for (var i = 0; i < 40; i++) {
          await writeNote('/Cours', 1);
          await delete('/Cours');
          final note = (await bin.read()).single;
          await Future.wait([
            for (var j = 0; j < 4; j++)
              bin.markSent(note, isSent: true, sync: {'x': 'y' * 5000}),
            if (i.isEven) bin.read(),
            bin.bringBack(note),
            bin.markSent(note, isSent: true, sync: {}),
          ]);
          expect(await bin.read(), isEmpty);
          expect(notesOn(tablet), ['/Cours']);
          FileManager.getFile('/Cours${Editor.extension}').deleteSync();
        }
      });

      test('forgets a note after thirty days', () async {
        use(tablet);
        await writeNote('/Cours', 1);
        await syncOn(tablet);
        await delete('/Cours');
        await syncOn(tablet);
        addTearDown(() => service.clock = DateTime.now);
        for (final (days, isThere) in [(29, true), (31, false)]) {
          DateTime later() => DateTime.now().add(Duration(days: days));
          service.clock = later;
          NoteBin.instance.clock = later;
          expect(await binned(), isThere ? ['/Cours'] : isEmpty);
        }
        expect(Directory('${tabletState.path}/corbeille').listSync(), isEmpty);
      });

      test('a note that cannot go there stays where it is', () async {
        use(tablet);
        await writeNote('/Cours', 1);
        File('${tabletState.path}/corbeille').writeAsStringSync('in the way');
        await expectLater(
          delete('/Cours'),
          throwsA(isA<FileSystemException>()),
        );
        expect(notesOn(tablet), ['/Cours']);
      });

      test('a note the server refuses holds back nothing', () async {
        use(tablet);
        final core = await writeNote('/Refusée', 1);
        await writeNote('/Autre', 1);
        server.refusedNote = core.noteId;
        await delete('/Refusée');
        await syncOn(tablet);
        await syncOn(laptop);
        expect(notesOn(laptop), ['/Autre']);
        use(tablet);
        expect(await binned(), ['/Refusée']);
      });
    });

    test('a file that is only missing is not a deletion', () async {
      use(tablet);
      await writeNote('/Cours', 1);
      await syncOn(tablet);
      await syncOn(laptop);
      File('${tablet.path}/Cours${Editor.extension}').deleteSync();
      await syncOn(tablet);
      expect(notesOn(tablet), ['/Cours']);
      await syncOn(laptop);
      expect(notesOn(laptop), ['/Cours']);
    });

    test('a note nobody touched is not opened again', () async {
      use(tablet);
      await writeNote('/Cours', 3);
      await syncOn(tablet);
      await syncOn(laptop);
      // a date can only be put back to the second
      final time = DateTime(2026, 12, 24, 20);
      for (final device in [tablet, laptop]) {
        use(device);
        final file = FileManager.getFile('/Cours${Editor.extension}')
          ..setLastModifiedSync(time);
        await syncOn(device);
        final length = file.lengthSync();
        expect(file.lastModifiedSync(), time);
        // spoiled, but as large and as old as it was: only who opens it sees it
        final bytes = file.readAsBytesSync();
        file
          ..writeAsBytesSync(Uint8List(length))
          ..setLastModifiedSync(time);
        await syncOn(device);
        expect(service.status.value.isError, isFalse);
        file
          ..writeAsBytesSync(bytes)
          ..setLastModifiedSync(time);
      }
      // what another device writes still comes
      use(tablet);
      await draw('/Cours', 500);
      await syncOn(tablet);
      await syncOn(laptop);
      expect((await readNote('/Cours')).pages.first.strokes, hasLength(4));
    });

    test('what is received goes at the end of the file', () async {
      use(tablet);
      await writeNote('/Cours', 200);
      await syncOn(tablet);
      await syncOn(laptop);
      await syncOn(laptop);
      final file = FileManager.getFile('/Cours${Editor.extension}');
      final before = file.readAsBytesSync();
      use(tablet);
      await draw('/Cours', 500);
      await syncOn(tablet);
      await syncOn(laptop);
      final after = file.readAsBytesSync();
      expect(after.length, greaterThan(before.length));
      expect(after.length, lessThan(before.length + 5000));
      expect(after.sublist(0, before.length), before);
      expect((await readNote('/Cours')).pages.first.strokes, hasLength(201));
    });

    test('strokes made on both sides merge without a copy', () async {
      use(tablet);
      await writeNote('/Cours', 1);
      await syncOn(tablet);
      await syncOn(laptop);
      await draw('/Cours', 200);
      use(tablet);
      await draw('/Cours', 400);
      for (final device in [tablet, laptop, tablet]) {
        await syncOn(device);
      }
      for (final device in [tablet, laptop]) {
        use(device);
        expect(notesOn(device), ['/Cours']);
        expect((await readNote('/Cours')).pages.first.strokes, hasLength(3));
      }
    });

    test('text typed on both sides: both versions are kept', () async {
      use(tablet);
      await writeNote('/Cours', 1);
      await syncOn(tablet);
      await syncOn(laptop);
      await type('/Cours', 'version du PC');
      await syncOn(laptop);
      use(tablet);
      await type('/Cours', 'version de la tablette');
      for (final device in [tablet, laptop, tablet, laptop]) {
        await syncOn(device);
      }
      for (final device in [tablet, laptop]) {
        use(device);
        final notes = notesOn(device);
        expect(notes, hasLength(2), reason: '$notes');
        expect(notes.last, contains('autre version'));
        final texts = [
          for (final note in notes)
            (await readNote(note)).pages.first.quill.controller.document
                .toPlainText(),
        ].join();
        expect(texts, contains('version de la tablette'));
        expect(texts, contains('version du PC'));
      }
    });
  });
}
