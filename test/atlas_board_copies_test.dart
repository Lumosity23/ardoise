import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:saber/atlas/hall/ardoise_hall.dart';
import 'package:saber/atlas/prof/board_copies.dart';
import 'package:saber/data/file_manager/file_manager.dart';
import 'package:saber/data/flavor_config.dart';

import 'utils/test_mock_channel_handlers.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setupMockPathProvider();
  FlavorConfig.setup();

  test('the boards are copied when something changed, and only then', () async {
    final notes = Directory.systemTemp.createTempSync('atlas-copies-');
    await FileManager.init(
      documentsDirectory: notes.path,
      shouldWatchRootDirectory: false,
    );
    var last = 1, isOnline = true, works = true;
    var now = DateTime(2027, 1, 4, 9, 5);
    final before = ArdoiseHall.instance;
    addTearDown(() {
      ArdoiseHall.instance = before;
      notes.deleteSync(recursive: true);
    });
    final hall = ArdoiseHall.instance = ArdoiseHall(
      readCookie: () async => 'k=1',
      client: MockClient((request) async {
        if (!isOnline) throw const SocketException('offline');
        return http.Response(
          '{"dossiers":[],"ardoises":'
          '[{"id":"ohm","nom":"Ohm","dans":null,"fin":$last}]}',
          200,
        );
      }),
    );
    final pages = <Uri>[];
    final copies = BoardCopies(
      clock: () => now,
      load: (page) async {
        pages.add(page);
        return works;
      },
    );
    Future<int> look() async {
      await hall.refresh();
      await copies.refresh();
      return pages.length;
    }

    expect(await look(), 1);
    expect(pages.single.path, '/copies');
    expect(await look(), 1, reason: 'nothing new');
    last = 2;
    expect(await look(), 2);
    works = false;
    now = now.add(const Duration(hours: 1));
    expect(await look(), 3, reason: 'the teacher may have written');
    works = true;
    expect(await look(), 4, reason: 'it did not work the time before');
    isOnline = false;
    last = 3;
    expect(await look(), 4, reason: 'no network, nothing to ask');
  });
}
