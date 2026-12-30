import 'dart:io';
import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:saber/atlas/calc/ink_lines.dart';
import 'package:saber/atlas/signs/ink_signs.dart';
import 'package:saber/data/editor/editor_core_info.dart';
import 'package:saber/data/flavor_config.dart';

/// Draws signs with a hand that trembles.
class Hand {
  new([int seed = 1]) : random = math.Random(seed);
  final math.Random random;
  final strokes = <InkStroke>[];

  double get _shake => (random.nextDouble() - .5) * 1.6;

  void path(List<Offset> corners) {
    final points = <Offset>[];
    for (var i = 1; i < corners.length; i++) {
      final count = math.max(1, (corners[i] - corners[i - 1]).distance ~/ 4);
      for (var j = i == 1 ? 0 : 1; j <= count; j++) {
        points.add(
          Offset.lerp(corners[i - 1], corners[i], j / count)! +
              Offset(_shake, _shake),
        );
      }
    }
    strokes.add(InkStroke('s${strokes.length}', points));
  }

  void hash(double x, double y, [double h = 30]) {
    path([Offset(x + h * .35, y), Offset(x + h * .2, y + h)]);
    path([Offset(x + h * .75, y), Offset(x + h * .6, y + h)]);
    path([Offset(x, y + h * .35), Offset(x + h, y + h * .33)]);
    path([Offset(x - 2, y + h * .68), Offset(x + h * .95, y + h * .65)]);
  }

  /// Letters: loops and stems.
  void word(double x, double y, int letters, [double h = 28]) {
    for (var i = 0; i < letters; i++) {
      final left = x + i * h * .6;
      if (i.isEven) {
        path([
          for (var a = 0; a <= 12; a++)
            Offset(
              left + h * .22 + math.cos(a * .5) * h * .2,
              y + h * .7 + math.sin(a * .5) * h * .3,
            ),
        ]);
      } else {
        path([Offset(left, y), Offset(left + 2, y + h)]);
      }
    }
  }

  void rect(Rect r) =>
      path([r.topLeft, r.bottomLeft, r.bottomRight, r.topRight, r.topLeft]);

  void question(double x, double y, [double h = 34]) {
    path([
      Offset(x, y + h * .2),
      Offset(x + h * .12, y + h * .03),
      Offset(x + h * .32, y),
      Offset(x + h * .5, y + h * .15),
      Offset(x + h * .45, y + h * .35),
      Offset(x + h * .25, y + h * .5),
      Offset(x + h * .22, y + h * .75),
    ]);
    path([Offset(x + h * .22, y + h * .95), Offset(x + h * .25, y + h * .97)]);
  }

  List<InkSign> get signs => findInkSigns(strokes);
}

void main() {
  FlavorConfig.setup();
  for (var seed = 0; seed < 12; seed++) {
    group('hand $seed', () {
      test('titles', () {
        final hand = Hand(seed)
          ..hash(50, 100)
          ..word(100, 100, 6)
          ..hash(50, 200)
          ..hash(84, 202)
          ..word(135, 200, 4)
          ..word(50, 300, 9);
        final titles = hand.signs.cast<InkTitle>();
        expect(titles.map((t) => t.level), [1, 2]);
        expect(titles.map((t) => t.strokes.length), [6, 4]);
      });

      test('boxes', () {
        final hand = Hand(seed)
          ..rect(const Rect.fromLTWH(50, 100, 28, 30))
          ..word(95, 100, 5)
          ..rect(const Rect.fromLTWH(50, 200, 30, 27))
          ..word(95, 200, 5)
          ..path(const [Offset(56, 212), Offset(63, 222), Offset(84, 194)]);
        final boxes = hand.signs.cast<InkBox>();
        expect(boxes.map((b) => b.isTicked), [false, true]);
        expect(boxes.map((b) => b.strokes.length), [5, 5]);
        expect(boxes.map((b) => b.isStarred), [false, false]);
      });

      test('a long line that goes on below', () {
        const box = Rect.fromLTWH(50, 100, 28, 30);
        InkBox first(void Function(Hand hand) below) {
          final hand = Hand(seed)
            ..rect(box)
            ..word(95, 100, 18);
          below(hand);
          return hand.signs.whereType<InkBox>().first;
        }

        expect(first((h) => h.word(96, 145, 7)).strokes, hasLength(25));
        expect(
          first(
            (h) => h
              ..word(96, 145, 7)
              ..word(94, 190, 3),
          ).strokes,
          hasLength(28),
        );
        // under the box, far below, or another box
        expect(first((h) => h.word(50, 145, 7)).strokes, hasLength(18));
        expect(first((h) => h.word(96, 210, 7)).strokes, hasLength(18));
        expect(
          first(
            (h) => h
              ..rect(const Rect.fromLTWH(90, 145, 28, 30))
              ..word(135, 145, 5),
          ).strokes,
          hasLength(18),
        );
      });

      test('a box in two strokes, and a star', () {
        final hand = Hand(seed)
          ..path(const [Offset(50, 100), Offset(50, 130), Offset(80, 130)])
          ..path(const [Offset(51, 101), Offset(80, 100), Offset(81, 129)])
          ..path([
            for (var i = 0; i <= 5; i++)
              const Offset(105, 115) +
                  Offset.fromDirection(-math.pi / 2 + i * math.pi * .8, 13),
          ])
          ..word(130, 100, 5);
        final box = hand.signs.single as InkBox;
        expect(box.isStarred, isTrue);
        expect(box.isTicked, isFalse);
        expect(box.strokes, hasLength(5));
      });

      test('a round box, but not the D of a word', () {
        void round(Hand hand, double x, double y) => hand.path([
          Offset(x, y),
          Offset(x, y + 28),
          for (var i = 0; i <= 8; i++)
            Offset(x + 15, y + 14) +
                Offset.fromDirection(math.pi / 2 - i * math.pi / 8, 14),
          Offset(x, y),
        ]);
        final box = Hand(seed);
        round(box, 50, 100);
        box.word(100, 100, 5);
        expect(box.signs.single, isA<InkBox>());

        final word = Hand(seed);
        round(word, 50, 100);
        word.word(84, 100, 5);
        expect(word.signs, isEmpty);
      });

      test('a frame and a question', () {
        final hand = Hand(seed)
          ..word(100, 100, 6)
          ..rect(const Rect.fromLTWH(80, 85, 150, 60))
          ..word(50, 300, 6)
          ..question(165, 296);
        final [frame, question] = hand.signs;
        expect(frame, isA<InkFrame>());
        expect(frame.strokes, hasLength(6));
        expect(question, isA<InkQuestion>());
        expect(question.strokes, hasLength(6));
      });

      test('what is not a sign', () {
        final hand = Hand(seed)
          // a word, a block of a diagram, a table, an equals sign, 1/2
          ..word(50, 100, 9)
          ..rect(const Rect.fromLTWH(50, 200, 160, 90))
          ..word(90, 230, 2)
          ..path(const [Offset(400, 100), Offset(400, 300)])
          ..path(const [Offset(460, 100), Offset(460, 300)])
          ..path(const [Offset(380, 150), Offset(520, 150)])
          ..path(const [Offset(380, 200), Offset(520, 200)])
          ..path(const [Offset(380, 250), Offset(520, 250)])
          ..path(const [Offset(50, 410), Offset(80, 410)])
          ..path(const [Offset(50, 420), Offset(80, 421)]);
        expect(hand.signs, isEmpty);
      });
    });
  }

  // Real handwriting, if there's a page of it at hand.
  final folder = Platform.environment['REAL_INK'];
  test('real pages', skip: folder == null, () async {
    for (final file in Directory(folder!).listSync().whereType<File>()) {
      if (!file.path.endsWith('.sbn2')) continue;
      final note = await EditorCoreInfo.loadFromFileContents(
        bsonBytes: file.readAsBytesSync(),
        path: '/real',
        onlyFirstPage: false,
      );
      for (final (i, page) in note.pages.indexed) {
        final strokes = [
          for (final stroke in page.strokes)
            if (stroke.length > 0) InkStroke(stroke.id, [...stroke.path]),
        ];
        // ignore: avoid_print
        print('${file.path} $i: ${strokes.length} strokes');
        for (final sign in findInkSigns(strokes)) {
          // ignore: avoid_print
          print('  ${sign.runtimeType} ${sign.sign} ${sign.strokes.length}');
        }
      }
    }
  });
}
