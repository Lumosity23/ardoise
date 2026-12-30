import 'dart:convert';
import 'dart:io';
import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:saber/atlas/cards/card_import.dart';
import 'package:saber/atlas/cards/cards.dart';
import 'package:saber/atlas/cards/cards_page.dart';
import 'package:saber/atlas/cards/review_page.dart';
import 'package:saber/atlas/cards/scratch_sheet.dart';
import 'package:saber/atlas/hall/ardoise_hall.dart';
import 'package:saber/data/flavor_config.dart';

CourseCard _card(String id) =>
    CourseCard(id: id, question: '$id ?', answer: 'r');
CardTry _try(DateTime time, {bool isRight = true, String card = 'a'}) =>
    CardTry(id: '$card$time', cardId: card, time: time, isRight: isRight);

void main() {
  FlavorConfig.setup();
  late Directory folder;
  late List<(String, dynamic)> sent;
  var isOnline = true;
  Object answer = {'cours': <Object>[], 'essais': <Object>[]};

  setUp(() {
    folder = Directory.systemTemp.createTempSync('cartes');
    sent = [];
    isOnline = true;
    final hall = ArdoiseHall.instance;
    final cards = Cards.instance;
    ArdoiseHall.instance = ArdoiseHall(
      readCookie: () async => 'k=1',
      client: MockClient((request) async {
        if (!isOnline) throw const SocketException('offline');
        if (request.method == 'POST') {
          sent.add((request.url.path, jsonDecode(request.body)));
          return http.Response('{}', 200);
        }
        return http.Response.bytes(utf8.encode(jsonEncode(answer)), 200);
      }),
    );
    Cards.instance = Cards(directory: folder);
    addTearDown(() {
      ArdoiseHall.instance = hall;
      Cards.instance = cards;
      folder.deleteSync(recursive: true);
    });
    answer = {
      'cours': [
        {
          'id': 'chimie',
          'nom': 'Chimie',
          'cartes': [
            {'id': 'a', 'q': r'Le $C$ fait ?', 'r': 'quatre', 'indice': 'CH4'},
            {'id': 'b', 'q': 'Benzène ?', 'r': r'$C_{6}H_{6}$'},
          ],
        },
      ],
      'essais': <Object>[],
    };
  });

  test('a card known comes back later and later, a missed one at once', () {
    final monday = DateTime(2027, 1, 4, 20);
    var known = CardProgress.of([_try(monday)]);
    expect(known.due, DateTime(2027, 1, 5));
    expect(known.isDue(monday), isFalse);
    // Twice in a row the same day says no more than once.
    known = .of([_try(monday), _try(monday.add(const Duration(minutes: 5)))]);
    expect((known.level, known.due), (1, DateTime(2027, 1, 5)));
    // In whatever order they are heard of.
    known = .of([_try(DateTime(2027, 1, 5, 8)), _try(monday)]);
    expect((known.level, known.due), (2, DateTime(2027, 1, 7)));
    final missed = CardProgress.of([
      _try(monday),
      _try(DateTime(2027, 1, 5, 8), isRight: false),
    ]);
    expect((missed.level, missed.isDue(DateTime(2027, 1, 5, 8))), (0, true));
    expect(CardProgress.of(const []).isNew, isTrue);
  });

  test('a missed card leaves room for others before it comes back', () async {
    final cards = Cards.instance;
    final course = CardCourse(
      id: 'c',
      name: 'C',
      cards: [for (final id in 'abcde'.split('')) _card(id)],
    );
    expect(cards.next(course)!.id, 'a');
    await cards.answer(_card('a'), isRight: false);
    expect(cards.next(course, latest: ['a'])!.id, 'b');
    expect(cards.next(course, latest: ['a', 'b', 'c'])!.id, 'd');
    // Seen long enough ago: before the new ones.
    expect(cards.next(course, latest: ['b', 'c', 'd'])!.id, 'a');
    final alone = CardCourse(id: 'c', name: 'C', cards: [_card('a')]);
    expect(cards.next(alone, latest: ['a'])!.id, 'a');
    await cards.answer(_card('a'), isRight: true);
    expect(cards.next(alone), isNull);
    expect(cards.next(alone, isAhead: true)!.id, 'a');
  });

  test('revised offline: kept, sent once the server answers', () async {
    await Cards.instance.refresh();
    isOnline = false;
    await Cards.instance.answer(
      Cards.instance.courses.single.cards.first,
      isRight: true,
    );
    final again = Cards(directory: folder);
    await again.refresh();
    expect(again.courses.single.cards.first.hint, 'CH4');
    expect(again.due, 1);
    expect(sent, isEmpty);
    isOnline = true;
    await again.refresh();
    await again.refresh();
    final [tried as Map] = sent.single.$2['essais'] as List;
    expect((tried['carte'], tried['bon']), ('a', true));
    final last = Cards(directory: folder);
    await last.load();
    expect(last.due, 1);
    await last.refresh();
    expect(sent, hasLength(1));
  });

  test('a file that can’t be read is put aside, not erased', () async {
    File('${folder.path}/cartes.json').writeAsStringSync('{"cours": [');
    await Cards.instance.refresh();
    expect(Cards.instance.due, 2);
    final aside = folder.listSync().where((f) => f.path.contains('illisible'));
    expect((aside.single as File).readAsStringSync(), '{"cours": [');
  });

  CardText text(String question, String answer, [String? hint]) =>
      (question: question, answer: answer, hint: hint);

  test('cards made here stay here, next to those of the server', () async {
    isOnline = false;
    final cards = Cards.instance;
    expect(await cards.add('Chimie', [text('pH de l’eau ?', '7')]), (
      added: 1,
      changed: 0,
    ));
    await cards.answer(cards.courses.single.cards.single, isRight: true);
    // the same question again: another answer, but as well known
    expect(
      await cards.add('chimie', [text('PH de  l’eau ?', '7,0', 'neutre')]),
      (added: 0, changed: 1),
    );
    isOnline = true;
    final again = Cards(directory: folder);
    await again.refresh();
    expect(again.courses.single.name, 'Chimie');
    final [first, _, own] = again.courses.single.cards;
    expect((first.isOwn, own.isOwn, own.answer), (false, true, '7,0'));
    expect((again.due, again.progress(own).level), (2, 1));
    expect(sent, isEmpty); // the server doesn't know that card

    await again.change(again.courses.single, own, text('Et l’eau pure ?', '7'));
    final before = again.courses.single;
    await again.remove(before, {own.id});
    expect(again.courses.single.cards, hasLength(2));
    await again.restore(before);
    expect(again.courses.single.cards.last.question, 'Et l’eau pure ?');
    await again.remove(before, {own.id});
    final last = Cards(directory: folder);
    await last.load();
    expect(last.courses.single.cards, hasLength(2));
  });

  group('reads the lists of', () {
    void reads(String what, String source, List<CardText> cards) =>
        test(what, () => expect(readCards(source), cards));

    reads('Quizlet', 'cat\tchat\r\ndog\tchien\r\n\r\n', [
      text('cat', 'chat'),
      text('dog', 'chien'),
    ]);
    reads(
      'Anki',
      '#separator:tab\n#html:true\n#guid column:1\n#tags column:4\n'
          'x!1\t"Dérivée<br>de [\$]x^2[/\$] ?"\t\\(2x\\)&nbsp;\tmath\n'
          'x!2\t"dit ""oui"""\t<b>a</b> &lt; b[sound:a.mp3]\t\n',
      [text('Dérivée\nde \$x^2\$ ?', r'$2x$'), text('dit "oui"', 'a < b')],
    );
    reads('the teacher', 'Benzène ? :: C6H6 :: un cycle\nCH4 ? :: méthane', [
      text('Benzène ?', 'C6H6', 'un cycle'),
      text('CH4 ?', 'méthane'),
    ]);
    reads('Excel', 'Question 1;"a;b\nc"\nQuestion 2;d', [
      text('Question 1', 'a;b\nc'),
      text('Question 2', 'd'),
    ]);
    reads('a word between quotes', '"Oui" en anglais ?\tYes', [
      text('"Oui" en anglais ?', 'Yes'),
    ]);
    reads('nothing', 'Une phrase, sans plus.\nUne autre.', const []);
    test('any alphabet', () {
      expect(readCardFile(latin1.encode('é\tà')), 'é\tà');
      expect(readCards(readCardFile(utf8.encode('\u{feff}é\tà'))), [
        text('é', 'à'),
      ]);
    });
  });

  Future<void> settle(WidgetTester tester, bool Function() isDone) async {
    for (var i = 0; i < 500 && !isDone(); i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(isDone(), isTrue);
    // a dialog that closes, or a page that comes
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Finder shown(String text) => find.textContaining(text, findRichText: true);

  testWidgets('answers from memory, then says whether it was known', (
    tester,
  ) async {
    await tester.runAsync(Cards.instance.refresh);
    await tester.pumpWidget(
      const MaterialApp(home: ReviewPage(courseId: 'chimie')),
    );
    await settle(tester, () => shown('fait ?').evaluate().isNotEmpty);
    expect(shown('quatre'), findsNothing);
    await tester.tap(find.text('Un indice'));
    await tester.pump();
    expect(shown('CH4'), findsOneWidget);

    final sheet = find.byType(ScratchSheet), top = tester.getTopLeft(sheet);
    final pen = await tester.startGesture(
      tester.getCenter(sheet),
      kind: PointerDeviceKind.stylus,
    );
    await pen.moveBy(const Offset(30, 10));
    await pen.up();
    await tester.tap(find.text('Voir la réponse'));
    await tester.pump();
    expect(shown('quatre'), findsOneWidget);
    expect(tester.getTopLeft(sheet), top);
    await tester.tap(find.text('Je savais'));
    await settle(tester, () => sent.isNotEmpty);
    // how the card went, and nothing of the writing
    expect(sent.single.$1, '/cartes/essais');
    expect(jsonEncode(sent.single.$2), isNot(contains('strokes')));

    // no need to write; what was missed comes back
    expect(shown('Benzène ?'), findsOneWidget);
    await tester.tap(find.text('Voir la réponse'));
    await tester.pump();
    await tester.tap(find.text('À revoir'));
    await tester.pump();
    expect(shown('Benzène ?'), findsOneWidget);
    await tester.tap(find.text('Voir la réponse'));
    await tester.pump();
    await tester.tap(find.text('Je savais'));
    await tester.pump();
    expect(shown('Tout est revu'), findsOneWidget);
    expect(shown('Tu savais 2 fois sur 3'), findsOneWidget);
    await settle(tester, () => sent.length > 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the other end of the pen erases', (tester) async {
    final scratch = Scratch();
    await tester.pumpWidget(MaterialApp(home: ScratchSheet(scratch)));
    final center = tester.getCenter(find.byType(ScratchSheet));
    Future<void> draw(Offset from, Offset by, PointerDeviceKind kind) async {
      final pen = await tester.startGesture(from, kind: kind);
      await pen.moveBy(by);
      await pen.up();
      await tester.pump();
    }

    await draw(center, const Offset(80, 0), .stylus);
    expect(scratch.isEmpty, isFalse);
    // the hand that rests there
    await draw(center + const Offset(0, 90), const Offset(9, 0), .touch);
    await draw(
      center + const Offset(0, 60),
      const Offset(80, 0),
      .invertedStylus,
    );
    expect(scratch.isEmpty, isFalse);
    // Across the stroke, in one fast move.
    await draw(
      center + const Offset(40, -40),
      const Offset(0, 80),
      .invertedStylus,
    );
    expect(scratch.isEmpty, isTrue);
  });

  for (final size in const [Size(360, 700), Size(740, 360), Size(1280, 800)]) {
    testWidgets('writes, imports and revises on $size', (tester) async {
      answer = {'cours': <Object>[], 'essais': <Object>[]};
      tester.view
        ..physicalSize = size
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(const MaterialApp(home: CardsPage()));
      await tester.pump();
      Future<void> tap(Finder what) async {
        await tester.ensureVisible(what);
        await tester.pump();
        await tester.tap(what);
        await tester.pump(const Duration(milliseconds: 400));
      }

      Finder field(String label) => find.widgetWithText(TextField, label);
      await tester.scrollUntilVisible(find.text('En écrire une'), 80);
      await tap(find.text('En écrire une'));
      await tester.enterText(field('Cours'), 'Physique');
      await tester.enterText(field('Question'), 'Unité de la force ?');
      await tester.enterText(field('Réponse'), 'le newton');
      await tester.pump();
      await tap(find.text('Encore une'));
      await settle(
        tester,
        () => find.text('1 carte écrite').evaluate().isNotEmpty,
      );
      await tap(find.text('Fermer'));
      await settle(tester, () => find.text('Réviser').evaluate().isNotEmpty);
      expect(find.text('1 carte · 1 à revoir'), findsOneWidget);

      await tap(find.byTooltip('Importer des cartes'));
      await tester.enterText(field('Cours'), 'physique');
      await tester.enterText(
        find.byType(TextField).last,
        'Énergie ? :: le joule\n'
        r'Loi d’Ohm ? :: $U = \frac{R}{1} I$',
      );
      await tester.pump();
      expect(find.text('2 cartes trouvées'), findsOneWidget);
      await tap(find.text('Importer'));
      await settle(
        tester,
        () => find.text('3 cartes · 3 à revoir').evaluate().isNotEmpty,
      );
      await settle(tester, () => find.byType(AlertDialog).evaluate().isEmpty);
      await tap(find.widgetWithText(ListTile, 'Physique'));
      await settle(tester, () => shown('le joule').evaluate().isNotEmpty);
      await tap(find.byTooltip('Supprimer la carte').first);
      await settle(tester, () => shown('le newton').evaluate().isEmpty);
      expect(find.text('Carte supprimée'), findsOneWidget);

      await tester.pumpWidget(
        MaterialApp(key: UniqueKey(), home: const ReviewPage()),
      );
      await settle(tester, () => shown('Énergie ?').evaluate().isNotEmpty);
      await tap(find.text('Voir la réponse'));
      expect(find.text('Je savais').hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
