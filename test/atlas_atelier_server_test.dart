// Two devices and a real atelier (`atelier/`). Skipped unless it's there:
//   ATELIER=http://localhost:7420 ATELIER_LIEN=<link of `bin/inviter.js`>
// (`docker compose exec ardoise node bin/inviter.js` gives the link)
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:perfect_freehand/perfect_freehand.dart';
import 'package:saber/atlas/atelier/atelier.dart';
import 'package:saber/atlas/hall/ardoise_hall.dart';
import 'package:saber/atlas/sync/http_sync_transport.dart';
import 'package:saber/components/canvas/_stroke.dart';
import 'package:saber/components/canvas/image/editor_image.dart';
import 'package:saber/data/editor/editor_core_info.dart';
import 'package:saber/data/editor/page.dart';
import 'package:saber/data/file_manager/file_manager.dart';
import 'package:saber/data/flavor_config.dart';
import 'package:saber/data/prefs.dart';
import 'package:saber/data/tools/stroke_properties.dart';
import 'package:sbn/has_size.dart';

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
  final url = Platform.environment['ATELIER'];
  final link = Platform.environment['ATELIER_LIEN'];
  final skip = url == null || link == null
      ? 'ATELIER and ATELIER_LIEN are not set'
      : null;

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

  test('two devices through the real server', () async {
    // a real socket: `flutter test` answers 400 to everything by default
    HttpOverrides.global = null;
    expect(await Atelier.answers(Atelier.linkOf(link!)!), isTrue);
    stows.ardoiseUrl.value = url!;
    expect(await _refusals(), isTrue, reason: 'not authorised yet');
    final cookie = await _enter(link);
    final hall = ArdoiseHall(readCookie: () async => cookie);
    await hall.refresh();
    expect(hall.state, ArdoiseHallState.ready);
    final transport = HttpSyncTransport.through(hall.exchange);

    final first = EditorCoreInfo(filePath: '/tmp/atlas-integration')
      ..pages.addAll([EditorPage(), EditorPage()]);
    final tablet = SyncDevice('tablet', transport, first.noteId)..core = first;
    final laptop = SyncDevice('laptop', transport, first.noteId);

    first.pages.first.insertStroke(_stroke(0));
    first.pages.first.insertStroke(_stroke(100));
    final pdf = Uint8List.fromList(List.generate(5000, (i) => i % 253));
    tablet.assets.files.add(pdf);
    final doc = tablet.currentDoc();
    ((doc['z'] as List).first as Map<String, dynamic>)['b'] = {
      'id': 0,
      'e': '.pdf',
      'i': 0,
      'a': 0,
      'x': 0.0,
      'y': 0.0,
      'w': 1000.0,
      'h': 1400.0,
      'nw': 1000.0,
      'nh': 1400.0,
    };
    expect(
      await tablet.engine.sync(doc, tablet.assets, title: 'Cours'),
      isFalse,
    );

    await laptop.sync();
    expect(laptop.core!.noteId, first.noteId);
    expect(laptop.visibleIds(), tablet.visibleIds());
    expect(laptop.assets.files.single, pdf);

    // the laptop erases one, the tablet follows
    final victim = laptop.page(0).strokes.first;
    laptop.page(0).strokes.remove(victim);
    await laptop.sync();
    await tablet.sync();
    expect(tablet.visibleIds(), isNot(contains(victim.id)));
    expect(tablet.visibleIds(), laptop.visibleIds());

    // nothing is sent twice
    final again = await transport.pull(first.noteId, since: 0);
    expect(again.ops.length, 3);
    await tablet.sync();
    expect((await transport.pull(first.noteId, since: 0)).ops.length, 3);

    // a board, made here, seen there
    final id = await hall.create('Limites', '/Maths');
    final other = ArdoiseHall(readCookie: () async => cookie);
    await other.refresh();
    expect(
      other.boards.map((board) => (board.id, board.folder)),
      contains((id, '/Maths')),
    );
  }, skip: skip);
}

/// What the page of the server does when the user agrees.
Future<String> _enter(String link) async {
  final uri = Uri.parse(link);
  final response = await http.post(
    uri.removeFragment(),
    body: jsonEncode({'code': uri.fragment}),
  );
  expect(response.statusCode, 200, reason: response.body);
  return response.headers['set-cookie']!.split(';').first;
}

Future<bool> _refusals() async {
  final hall = ArdoiseHall(readCookie: () async => 'ardoise=non');
  await hall.refresh();
  return hall.state == .notPaired;
}
