import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_sharing_intent/model/sharing_file.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:saber/atlas/tabs/notes_page.dart';
import 'package:saber/components/canvas/image/editor_image.dart';
import 'package:saber/data/file_manager/file_manager.dart';
import 'package:saber/data/flavor_config.dart';
import 'package:saber/data/prefs.dart';
import 'package:saber/i18n/strings.g.dart';
import 'package:saber/main.dart';
import 'package:saber/pages/editor/editor.dart';
import 'package:saber/pages/home/home.dart';

import 'utils/canvas_note.dart';
import 'utils/test_mock_channel_handlers.dart';

/// What another app of the phone opens with this one.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setupMockPathProvider();
  FlavorConfig.setup();
  stows.sentryConsent.value = .granted;
  EditorImage.shouldLoadOutImmediately = true;

  late Directory notes, outside;
  setUpAll(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      ..setMockStreamHandler(
        const EventChannel('ardoise/stylet'),
        MockStreamHandler.inline(onListen: (_, _) {}),
      )
      ..setMockMethodCallHandler(
        const MethodChannel('window_manager'),
        (call) async => null,
      );
    notes = Directory.systemTemp.createTempSync('atlas-recus-');
    outside = Directory.systemTemp.createTempSync('atlas-dehors-');
    await FileManager.init(
      documentsDirectory: notes.path,
      shouldWatchRootDirectory: false,
    );
  });
  tearDownAll(() {
    notes.deleteSync(recursive: true);
    outside.deleteSync(recursive: true);
  });

  Future<void> settle(WidgetTester tester, bool Function() isDone) async {
    for (var i = 0; i < 1000; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 50));
      if (i >= 12 && isDone()) return;
    }
    fail('It never came');
  }

  bool has(Finder finder) => finder.evaluate().isNotEmpty;

  testWidgets('is a note, a message, or nothing, never a page of error', (
    tester,
  ) async {
    stows.atlasTourSeen.value = true;
    await tester.pumpWidget(TranslationProvider(child: const App()));
    await settle(tester, () => has(find.byType(HomePage)));
    final router = GoRouter.of(tester.element(find.byType(HomePage)));

    // an address that isn't a page
    for (final address in ['content://media/external/file/19', '/inconnue']) {
      router.go(address);
      await settle(tester, () => has(find.byType(HomePage)));
      expect(router.state.uri.toString(), App.initialLocation);
    }

    // the link that opened the app isn't a file
    await App.openFiles([
      SharedFile(value: 'https://exemple.be/entrer', type: .URL),
    ]);
    await tester.pump();
    expect(find.byType(SnackBar), findsNothing);

    await App.openFiles([SharedFile(value: 'Bonjour', type: .TEXT)]);
    await settle(tester, () => has(find.textContaining('pas un texte seul')));

    final picture = File('${outside.path}/Schéma.png')
      ..writeAsBytesSync(onePixelPng);
    // it ends when the note is closed, and what goes wrong is seen here
    unawaited(App.openFiles([SharedFile(value: picture.path, type: .IMAGE)]));
    await settle(
      tester,
      () =>
          has(find.byType(NotesPage)) &&
          !tester.state<EditorState>(find.byType(Editor)).coreInfo.readOnly,
    );
    // the note is made before it's opened: coming back never adds it twice
    expect(router.state.uri.queryParameters, {'path': '/Schéma'});
    expect(FileManager.doesFileExist('/Schéma.sbn2'), isTrue);

    router.pop();
    await settle(tester, () => !has(find.byType(NotesPage)));
    expect(find.byType(HomePage), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 10));
  });
}
