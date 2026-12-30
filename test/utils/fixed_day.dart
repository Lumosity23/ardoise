import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:saber/atlas/accueil/accueil.dart';

/// The home is always seen on the same day, at the same hour, or its pictures
/// would be out of date tomorrow.
void useFixedDay() {
  late Directory directory;
  late Accueil before;
  setUp(() {
    before = Accueil.instance;
    directory = Directory.systemTemp.createTempSync('atlas-jour-');
    Accueil.instance = Accueil(
      directoryOverride: directory,
      clock: () => DateTime(2027, 1, 5, 9, 40),
    );
  });
  tearDown(() {
    Accueil.instance = before;
    directory.deleteSync(recursive: true);
  });
}
