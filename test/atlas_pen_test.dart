import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saber/atlas/pen/board_pen.dart';
import 'package:saber/atlas/pen/pen_drawing.dart';
import 'package:saber/atlas/pen/pen_inputs.dart';
import 'package:saber/atlas/pen/pen_kind.dart';
import 'package:saber/atlas/pen/pen_page.dart';
import 'package:saber/data/flavor_config.dart';
import 'package:saber/data/prefs.dart';

import 'utils/test_mock_channel_handlers.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  FlavorConfig.setup();
  setupMockPathProvider();
  final pen = PenInputs.instance;

  setUp(() {
    pen.reset();
    stows.atlasPenHeard.value = [];
    stows.atlasPenKind.value = '';
  });

  group('what is pressed', () {
    test('is heard once, whichever ways the pen says it', () async {
      final heard = <PenInput>[];
      final listening = pen.pressed.listen(heard.add);
      addTearDown(listening.cancel);
      PointerEvent hover(int buttons) =>
          PointerHoverEvent(kind: .stylus, buttons: buttons);

      pen
        ..onSignal('+button1')
        ..onPointer(hover(kPrimaryStylusButton))
        ..onSignal('-button1');
      expect(pen.down, {PenInput.button1}, reason: 'it still is over there');
      pen.onPointer(hover(0));
      expect(pen.down, isEmpty);
      expect(heard, [PenInput.button1]);

      // it touches, and leaves, with the button held all along
      pen
        ..onPointer(hover(kSecondaryStylusButton))
        ..onPointer(
          const PointerUpEvent(kind: .stylus, buttons: kSecondaryStylusButton),
        )
        ..onPointer(hover(kSecondaryStylusButton))
        ..onPointer(const PointerRemovedEvent(kind: .stylus));
      expect(heard, [PenInput.button1, PenInput.button2]);
      expect(pen.down, isEmpty);

      pen
        ..onSignal('doubleTap')
        ..onSignal('squeeze')
        ..onSignal('somethingElse')
        ..onSignal(null)
        ..onPointer(const PointerHoverEvent(buttons: 2)); // a mouse
      expect(heard, hasLength(4));
      expect(stows.atlasPenHeard.value, [
        'button1',
        'button2',
        'doubleTap',
        'squeeze',
      ]);
    });

    test('is the eraser when the pen is upside down', () {
      pen.onPointer(const PointerHoverEvent(kind: .invertedStylus));
      expect(pen.down, {PenInput.tail});
      expect(pen.held, PenAction.eraser);
    });
  });

  test('each brand has its pen', () {
    expect(PenKind.of('samsung samsung'), PenKind.samsung);
    expect(PenKind.of('OnePlus OnePlus'), PenKind.onePlus);
    expect(PenKind.of('Xiaomi Redmi'), PenKind.xiaomi);
    expect(PenKind.of('HUAWEI HUAWEI'), PenKind.huawei);
    expect(PenKind.of('HONOR HONOR'), PenKind.honor);
    expect(PenKind.of('Google google'), PenKind.other);
  });

  test('the board is told what the pen does', () {
    final said = <String>[];
    final board = BoardPen(said.add)..start();
    addTearDown(board.stop);
    board.say();
    expect(said.single, contains("b1: 'gomme', b2: 'glisse', bout: 'gomme'"));
    said.clear();
    pen
      ..onSignal('+button1')
      ..onSignal('-button1')
      ..onSignal('doubleTap')
      ..onSignal('squeeze');
    expect(said, [
      "window.ardoiseTenu = 'gomme'",
      "window.ardoiseTenu = ''",
      "window.ardoiseStylet?.('gomme')",
      "window.ardoiseStylet?.('annuler')",
    ]);
  });

  test('the board has the lasso and the highlighter, and the shapes', () {
    final said = <String>[];
    final button = stows.atlasPen[PenInput.button1]!;
    final tap = stows.atlasPen[PenInput.doubleTap]!;
    final before = (button.value, tap.value);
    addTearDown(() {
      button.value = before.$1;
      tap.value = before.$2;
      stows.atlasHoldToShape.value = true;
    });
    button.value = .select;
    tap.value = .highlighter;
    final board = BoardPen(said.add)..start();
    addTearDown(board.stop);
    stows.atlasHoldToShape.value = false;
    expect(said.single, contains("b1: 'lasso'"));
    expect(said.single, contains('{ tenir: false, droites: true }'));
    pen.onSignal('doubleTap');
    expect(said.last, "window.ardoiseStylet?.('surligneur')");
  });

  testWidgets('the drawing lights up, and a button gets another role', (
    tester,
  ) async {
    tester.view
      ..physicalSize = const Size(420, 900)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final button1 = stows.atlasPen[PenInput.button1]!;
    addTearDown(() => button1.value = .eraser);
    stows.atlasPenKind.value = 'samsung';
    await tester.pumpWidget(const MaterialApp(home: PenPage()));
    await tester.pumpAndSettle();
    Set<PenInput> lit() =>
        tester.widget<PenDrawing>(find.byType(PenDrawing)).lit;
    expect(find.text('Bouton 1'), findsOneWidget);
    expect(find.text('Bouton 2'), findsNothing);
    expect(lit(), isEmpty);

    pen.onSignal('+button1');
    await tester.pump();
    expect(lit(), {PenInput.button1});
    expect(find.text('Bouton 1 : ça marche'), findsOneWidget);
    pen.onSignal('-button1');
    await tester.pump();
    expect(lit(), isEmpty);

    // one that nobody knew this pen had
    pen.onSignal('doubleTap');
    await tester.pump();
    expect(lit(), {PenInput.doubleTap});
    expect(find.text('Double tap'), findsOneWidget);
    await tester.pump(const Duration(seconds: 1));
    expect(lit(), isEmpty);

    await tester.tap(find.text('Gomme').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Surligneur').last);
    await tester.pumpAndSettle();
    expect(button1.value, PenAction.highlighter);

    // how hard it presses
    final gesture = await tester.createGesture(kind: .stylus);
    await gesture.down(tester.getCenter(find.byType(PenDrawing)));
    await tester.pump();
    expect(find.textContaining('Tu appuies à'), findsOneWidget);
    await gesture.up();
    await tester.pumpAndSettle();
  });
}
