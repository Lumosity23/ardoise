import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:perfect_freehand/perfect_freehand.dart';
import 'package:saber/atlas/stray_ink.dart';

void main() {
  List<PointVector> stroke(List<double?> pressures) => [
    for (final (i, pressure) in pressures.indexed)
      PointVector(i * 3.0, 0, pressure),
  ];

  test('finds what a lifted pen drew', () {
    expect(pointsInTheAir(stroke([.1, .3, .4, .2, .05])), 0);
    expect(pointsInTheAir(stroke(List.filled(18, .37))), 18);
    expect(pointsInTheAir(stroke([.1, .3, .21, ...List.filled(12, .21)])), 12);
    expect(pointsInTheAir(stroke([.1, .3, .3, .3])), 0);
    expect(pointsInTheAir(stroke(List.filled(18, null))), 0);
    expect(pointsInTheAir(stroke(List.filled(18, 1))), 0);
    expect(pointsInTheAir([]), 0);
  });

  test('tells a pen that skims the tablet from a dot', () {
    bool isStray(int milliseconds, [PointerDeviceKind kind = .stylus]) {
      PenContact.handleEvent(
        PointerDownEvent(timeStamp: const Duration(seconds: 1), kind: kind),
      );
      PenContact.handleEvent(
        PointerUpEvent(
          timeStamp: Duration(milliseconds: 1000 + milliseconds),
          kind: kind,
        ),
      );
      return PenContact.isStray;
    }

    expect(isStray(0), isFalse, reason: 'unknown');
    expect(isStray(7), isTrue);
    expect(isStray(29), isTrue);
    expect(isStray(37), isFalse);
    expect(isStray(400), isFalse);
    expect(isStray(7, .mouse), isFalse);
  });
}
