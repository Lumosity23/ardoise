// What the user wants on all their devices, one box for each thing.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saber/atlas/atelier/host/share_choice.dart';
import 'package:saber/atlas/atelier/host/shares.dart';

void main() {
  late Set<Share> chosen;
  setUp(() => chosen = Share.values.toSet());

  Future<void> open(WidgetTester tester) => tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: StatefulBuilder(
            builder: (context, setState) => ShareChoice(
              chosen: chosen,
              onChanged: (what, isShared) => setState(
                () => isShared ? chosen.add(what) : chosen.remove(what),
              ),
            ),
          ),
        ),
      ),
    ),
  );

  Finder box(String title) => find.descendant(
    of: find.widgetWithText(CheckboxListTile, title),
    matching: find.byType(Checkbox),
  );
  Checkbox boxOf(WidgetTester tester, String title) =>
      tester.widget(box(title));

  testWidgets('each thing has its own box', (tester) async {
    await open(tester);
    expect(find.byType(Checkbox), findsNWidgets(Share.values.length));
    await tester.tap(find.text('« À faire »'));
    await tester.pump();
    expect(chosen, Share.values.toSet()..remove(Share.todo));
    expect(boxOf(tester, '« À faire »').value, isFalse);
    expect(boxOf(tester, 'Tes notes').value, isTrue);
  });

  testWidgets('the teacher and the cards wait for the boards', (tester) async {
    await open(tester);
    await tester.tap(find.text('Tes Ardoises'));
    await tester.pump();
    for (final title in ['Ton prof', 'Tes cartes de révision']) {
      expect(boxOf(tester, title).value, isFalse);
      expect(boxOf(tester, title).onChanged, isNull);
    }
    // what was chosen comes back with them
    await tester.tap(find.text('Tes Ardoises'));
    await tester.pump();
    expect(boxOf(tester, 'Ton prof').value, isTrue);
  });

  test('is said in a few words', () {
    expect(ShareChoice.summary(chosen), 'Tout');
    expect(ShareChoice.summary({}), 'Rien pour l’instant');
    expect(ShareChoice.summary({Share.notes}), '1 chose sur 7');
    expect(
      ShareChoice.summary({Share.notes, Share.teacher}),
      '1 chose sur 7',
      reason: 'no teacher without the boards',
    );
  });
}
