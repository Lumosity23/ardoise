import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saber/atlas/canvas/phone_reads.dart';
import 'package:saber/data/flavor_config.dart';
import 'package:saber/data/prefs.dart';

void main() {
  FlavorConfig.setup();

  /// Opens a note on a screen of [size], in logical pixels.
  Future<void> open(WidgetTester tester, Size size) async {
    tester.view.display.devicePixelRatio = 2;
    tester.view.display.size = size * 2;
    addTearDown(tester.view.display.reset);
    late BuildContext context;
    await tester.pumpWidget(
      Builder(
        builder: (c) {
          context = c;
          return const SizedBox();
        },
      ),
    );
    await letPhoneRead(context);
  }

  setUp(() {
    stows.phoneReads.value = false;
    stows.editorFingerDrawing.value = true;
  });

  testWidgets(
    'On a phone the finger moves the sheet, until one asks to write',
    (tester) async {
      await open(tester, const Size(412, 915));
      expect(stows.editorFingerDrawing.value, isFalse);

      stows.editorFingerDrawing.value = true; // the hand button
      await open(tester, const Size(412, 915));
      expect(stows.editorFingerDrawing.value, isTrue);
    },
  );

  testWidgets('A phone held sideways is still a phone', (tester) async {
    await open(tester, const Size(915, 412));
    expect(stows.editorFingerDrawing.value, isFalse);
  });

  testWidgets('A tablet keeps writing with the finger', (tester) async {
    await open(tester, const Size(1280, 800));
    expect(stows.editorFingerDrawing.value, isTrue);
  });

  testWidgets('A computer is left alone', (tester) async {
    await open(tester, const Size(412, 915));
    expect(stows.editorFingerDrawing.value, isTrue);
    expect(stows.phoneReads.value, isFalse);
  }, variant: const TargetPlatformVariant({TargetPlatform.linux}));
}
