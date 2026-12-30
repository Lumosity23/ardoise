import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:ffi/ffi.dart';
import 'package:flutter/material.dart' hide Size;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:saber/atlas/calc/ink_lines.dart';
import 'package:saber/atlas/calc/ink_reader.dart';
import 'package:saber/atlas/calc/inktex/ink_features.dart';
import 'package:saber/atlas/calc/inktex/inktex.dart';
import 'package:saber/atlas/calc/inktex/local_reader.dart';
import 'package:saber/atlas/calc/inktex/local_reader_setting.dart';
import 'package:saber/atlas/hall/ardoise_hall.dart';
import 'package:saber/data/flavor_config.dart';
import 'package:saber/data/prefs.dart';

class _Server implements FormulaReader {
  @override
  Future<bool> knows(List<InkStroke> strokes) async => false;
  @override
  Future<String?> read(List<InkStroke> strokes) async => 'server';
}

List<Xy> _ink(dynamic strokes) => [
  for (final stroke in strokes as List)
    Xy.fromList([for (final number in stroke as List) (number as num) * 1.0]),
];

void _expectClose(Iterable<double> actual, List expected, double tolerance) {
  final list = actual.toList();
  expect(list, hasLength(expected.length));
  for (final (i, value) in list.indexed) {
    expect(value, closeTo(expected[i] as num, tolerance), reason: 'at $i');
  }
}

void main() {
  FlavorConfig.setup();

  // Made with InkTeX's own preparation, from invented strokes.
  final reference =
      jsonDecode(File('test/inktex/reference.json').readAsStringSync()) as Map;

  test('handwriting is prepared as the model learned it', () {
    final ink = InkFeatures.of(_ink(reference['strokes']));
    final pieces = reference['pieces'] as int;
    expect(ink.count, reference['count']);
    expect(ink.mask.where((m) => m == 0), hasLength(pieces));
    expect(
      ink.pointMask.where((m) => m == 1),
      hasLength(reference['pointMask']),
    );
    _expectClose(
      ink.meta.take(pieces * InkFeatures.metaWidth),
      reference['meta'],
      2e-4,
    );
    const width = InkFeatures.pointWidth;
    final everyThird = [
      for (var i = 0; i < pieces * InkFeatures.size; i++)
        if (i % InkFeatures.size % 3 == 0)
          ...ink.points.getRange(i * width, (i + 1) * width),
    ];
    _expectClose(
      [for (var i = 0; i < everyThird.length; i += 7) everyThird[i]],
      reference['points'],
      2e-4,
    );
  });

  test('and drawn as the model saw it', () {
    final strip = InkStrip.of(_ink(reference['strokes']));
    expect(strip.width, reference['width']);
    expect(strip.usedWidth, reference['usedWidth']);
    for (final (channel, name) in const [(0, 'ink'), (1, 'when')]) {
      final start = channel * strip.width * InkStrip.height;
      _expectClose(
        [
          for (var x = 0; x < strip.width; x += 4)
            [
                  for (var y = 0; y < InkStrip.height; y++)
                    strip.pixels[start + y * strip.width + x],
                ].reduce((a, b) => a + b) /
                InkStrip.height,
        ],
        reference[name],
        .012, // the edge of a stroke may be a third of a pixel away
      );
    }
  });

  // The model isn't in the repository: `INKTEX` is its folder, `ONNX` the
  // library, `INKTEX_INK` strokes by name, a name ending with what they say.
  final model = Platform.environment['INKTEX'];
  test('reads handwriting on this device', () async {
    // The app takes the language of the system, where 0.5 may be 0,5.
    final french = 'fr_FR.UTF-8'.toNativeUtf8();
    addTearDown(() => malloc.free(french));
    DynamicLibrary.process().lookupFunction<
      Pointer<Utf8> Function(Int, Pointer<Utf8>),
      Pointer<Utf8> Function(int, Pointer<Utf8>)
    >('setlocale')(6, french);
    final worker = InkTexWorker(model!, library: Platform.environment['ONNX']);
    addTearDown(worker.stop);
    // ignore: avoid_print
    print('before: ${ProcessInfo.currentRss ~/ (1 << 20)} MB');
    final file = Platform.environment['INKTEX_INK'];
    final ink = file == null
        ? {'12+0.=': reference['strokes']}
        : jsonDecode(File(file).readAsStringSync()) as Map;
    for (final MapEntry(:key, :value) in ink.entries) {
      final time = Stopwatch()..start();
      final (:latex, :confidence, :weakest) = await worker.read(_ink(value));
      // ignore: avoid_print
      print(
        '$key → $latex  ${confidence.toStringAsFixed(3)} '
        '${weakest.toStringAsFixed(3)}  ${time.elapsedMilliseconds} ms  '
        '${ProcessInfo.currentRss ~/ (1 << 20)} MB',
      );
      if (file != null) expect(key, endsWith(' $latex'));
    }
    worker.stop();
    await Future<void>.delayed(const Duration(seconds: 1));
    // ignore: avoid_print
    print('let go: ${ProcessInfo.currentRss ~/ (1 << 20)} MB');
  }, skip: model == null ? 'the model isn’t here' : false);

  group('the files', () {
    late Directory folder;
    late InkTexFiles files;
    var isDamaged = false;
    final asked = <String>[];
    final contents = {
      for (final name in InkTex.modelNames) name: utf8.encode('model $name'),
    };

    setUp(() {
      isDamaged = false;
      asked.clear();
      folder = Directory.systemTemp.createTempSync('inktex');
      files = InkTexFiles(directory: Directory('${folder.path}/inktex'));
      stows.atlasLocalReader.value = true;
      final before = ArdoiseHall.instance;
      final filesBefore = InkTexFiles.instance;
      InkTexFiles.instance = files;
      ArdoiseHall.instance = ArdoiseHall(
        readCookie: () async => 'k=1',
        client: MockClient((request) async {
          final name = request.url.pathSegments.last;
          asked.add(name);
          if (name == 'manifest.json') {
            return http.Response(
              jsonEncode({
                'files': {
                  for (final MapEntry(:key, :value) in contents.entries)
                    key: {
                      'file': '$key.onnx',
                      'bytes': value.length,
                      'sha256': '${sha256.convert(value)}',
                    },
                },
              }),
              200,
            );
          }
          final bytes = contents[name.replaceAll('.onnx', '')]!;
          return http.Response.bytes(
            isDamaged ? Uint8List(bytes.length) : bytes,
            200,
          );
        }),
      );
      addTearDown(() {
        ArdoiseHall.instance = before;
        InkTexFiles.instance = filesBefore;
        folder.deleteSync(recursive: true);
      });
    });

    test('come once, whole, and leave when they aren’t wanted', () async {
      await files.fetch();
      expect(files.problem, isNull);
      expect(files.isReady, isTrue);
      expect(asked, hasLength(5));
      await files.fetch();
      expect(asked, hasLength(5));

      final again = InkTexFiles(directory: Directory('${folder.path}/inktex'));
      await again.load();
      expect(again.isReady, isTrue);

      await again.remove();
      expect(again.isReady, isFalse);
      expect(Directory('${folder.path}/inktex').existsSync(), isFalse);
    });

    test('are refused if they’re damaged, and can be asked again', () async {
      isDamaged = true;
      await files.fetch();
      expect(files.isReady, isFalse);
      expect(files.problem, contains('abîmé'));
      isDamaged = false;
      await files.fetch();
      expect(files.isReady, isTrue);
    });

    test(
      'until they’re here, or if they don’t work, the server reads',
      () async {
        final reader = LocalFormulaReader(
          server: _Server(),
          files: files,
          library: '/nowhere.so',
        );
        final strokes = [
          InkStroke('a', const [Offset.zero, Offset(9, 9)]),
        ];
        expect(await reader.read(strokes), 'server');
        await files.fetch();
        expect(files.isReady, isTrue);
        expect(await reader.read(strokes), 'server');
      },
    );

    test('keep what was read, for the next time the app is open', () async {
      await files.fetch();
      final key = sha1.convert(utf8.encode('a b'));
      File('${folder.path}/inktex/readings.jsonl').writeAsStringSync(
        '["$key","2+2="]\n["${sha1.convert(utf8.encode('c'))}",null]\n["cut',
      );
      final reader = LocalFormulaReader(
        server: _Server(),
        files: files,
        library: '/nowhere.so',
      );
      InkStroke stroke(String id) =>
          InkStroke(id, const [Offset.zero, Offset(9, 9)]);
      expect(await reader.read([stroke('a'), stroke('b')]), '2+2=');
      expect(await reader.read([stroke('c')]), null);
      expect(await reader.read([stroke('d')]), 'server');
    });

    group('without a server', () {
      late List<int> zip;
      late http.Client client;
      setUp(() {
        ArdoiseHall.instance = ArdoiseHall();
        expect(ArdoiseHall.instance.hasWholeServer, isFalse);
        final archive = Archive();
        for (final (name, bytes) in [
          ('manifest.json', utf8.encode('{}')),
          for (final MapEntry(:key, :value) in contents.entries)
            ('$key.onnx', value),
        ]) {
          // as it was made, on Windows
          archive.addFile(ArchiveFile.bytes('bundle-v2\\$name', bytes));
        }
        zip = ZipEncoder().encodeBytes(archive);
        client = MockClient((request) async {
          asked.add('${request.url}');
          return http.Response.bytes(
            isDamaged ? (zip.toList()..[40] ^= 1) : zip,
            200,
          );
        });
      });
      InkTexFiles release({bool isCounted = false}) => InkTexFiles(
        isCounted: () async => isCounted,
        directory: Directory('${folder.path}/inktex'),
        client: client,
        release: (
          url: 'https://example.com/inktex.zip',
          sha256: '${sha256.convert(zip)}',
          bytes: zip.length,
        ),
      );
      List<String> kept() => [
        for (final file in Directory('${folder.path}/inktex').listSync())
          file.uri.pathSegments.last,
      ]..sort();

      test('come from those who made InkTeX', () async {
        final files = release();
        await files.fetch();
        expect(files.problem, isNull);
        expect(files.isReady, isTrue);
        expect(asked, ['https://example.com/inktex.zip']);
        expect(
          kept(),
          [for (final name in contents.keys) '$name.onnx', 'manifest.json']
            ..sort(),
        );
        for (final MapEntry(:key, :value) in contents.entries) {
          expect(
            File('${folder.path}/inktex/$key.onnx').readAsBytesSync(),
            value,
          );
        }
      });

      test('are refused if they’re not the ones expected', () async {
        isDamaged = true;
        final files = release();
        await files.fetch();
        expect(files.isReady, isFalse);
        expect(files.problem, contains('abîmé'));
        expect(kept(), isEmpty);
      });

      test('don’t come alone through a network that is counted', () async {
        final files = release(isCounted: true);
        await files.fetchAlone();
        expect(asked, isEmpty);
        await files.fetch(); // the user asked for them
        expect(files.isReady, isTrue);
        expect(asked, hasLength(1));
      });

      test('come alone through another network', () async {
        final files = release();
        await files.fetchAlone();
        expect(files.isReady, isTrue);
      });

      test('aren’t asked for if nothing can use them here', () async {
        final reader = LocalFormulaReader(
          server: _Server(),
          files: release(),
          library: '/nowhere.so',
        );
        final stroke = InkStroke('a', const [Offset.zero, Offset(9, 9)]);
        expect(await reader.read([stroke]), 'server');
        await Future<void>.delayed(const Duration(milliseconds: 100));
        expect(asked, isEmpty);
      });
    });

    testWidgets('the setting fetches and deletes them', (tester) async {
      stows.atlasLocalReader.value = false;
      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: LocalReaderSetting())),
      );
      expect(find.textContaining('Ton serveur les lit'), findsOneWidget);
      Future<void> press(String text) async {
        await tester.tap(find.byType(Switch));
        for (
          var i = 0;
          i < 500 && find.textContaining(text).evaluate().isEmpty;
          i++
        ) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)),
          );
          await tester.pump();
        }
        expect(find.textContaining(text), findsOneWidget);
      }

      await press('InkTeX est sur cet appareil');
      await press('Ton serveur les lit');
      // the text is there at once, the disk takes its time
      final kept = Directory('${folder.path}/inktex');
      for (var i = 0; i < 500 && kept.existsSync(); i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump();
      }
      expect(kept.existsSync(), isFalse);
    });
  });
}
