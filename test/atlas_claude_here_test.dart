import 'dart:async';
import 'dart:convert';
import 'dart:ffi' show Abi;
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:saber/atlas/harness/claude_code.dart';
import 'package:saber/atlas/harness/claude_here.dart';
import 'package:saber/atlas/harness/claude_setup.dart';
import 'package:saber/atlas/harness/provider.dart';

/// Stands for proot and for Claude Code inside.
const _proot = r'''
#!/bin/sh
while [ "$1" != "-w" ]; do [ "$1" = "-r" ] && root="$2"; shift; done
shift 2; program="$1"; shift
case "$*" in
  --version) grep -o '[0-9.]* (Claude Code)' "$root$program";;
  'auth status')
    [ -f "$root/root/in" ] && echo '{"loggedIn":true,"subscriptionType":"max"}' || echo '{"loggedIn":false}';;
  'auth login --'*)
    printf %s "$3" > "$root/how"
    printf %s "$(cat "$root/address")" > "$root/tmp/page"
    while [ ! -f "$root/finished" ]; do sleep .05; done
    touch "$root/root/in";;
  'auth logout') rm -f "$root/root/in";;
esac
''';

List<int> _tar(Map<String, List<int>> files) {
  final archive = Archive();
  files.forEach((name, bytes) => archive.add(ArchiveFile.bytes(name, bytes)));
  return gzip.encode(TarEncoder().encodeBytes(archive));
}

void main() {
  late Directory folder;
  late ClaudeHere here;
  var latest = '2.1.352';
  var free = 9000000000, memory = 8000000000;
  List<int> program(String version) =>
      utf8.encode('${'x' * 300000}\n$version (Claude Code)\n');
  late Map<String, List<int>> parcels;
  String? sum;
  final asked = <http.BaseRequest>[];

  final linux = _tar({
    'etc/resolv.conf': [],
    'bin/busybox': [1, 2, 3],
    'usr/local/bin/.keep': [],
  });

  http.StreamedResponse answer(List<int> bytes, [int status = 200]) =>
      http.StreamedResponse(
        Stream.fromIterable([
          for (var i = 0; i < bytes.length; i += 100)
            bytes.sublist(i, i + 100 > bytes.length ? bytes.length : i + 100),
        ]),
        status,
        contentLength: bytes.length,
      );

  final client = MockClient.streaming((request, _) async {
    asked.add(request);
    final url = '${request.url}';
    if (url.endsWith('/stable')) return answer(utf8.encode('$latest\n'));
    if (url.endsWith('manifest.json')) {
      final good = '${sha256.convert(program(latest))}';
      return answer(
        utf8.encode(
          jsonEncode({
            'platforms': {
              'linux-arm64-musl': {'checksum': sum ?? good},
            },
          }),
        ),
      );
    }
    if (url.contains('alpine-minirootfs')) return answer(linux);
    final bytes = parcels[latest]!;
    final from = RegExp(r'bytes=(\d+)-')
        .firstMatch(request.headers['range'] ?? '');
    if (from == null) return answer(bytes);
    final start = int.parse(from.group(1)!);
    if (start >= bytes.length) return answer([], 416);
    return answer(bytes.sublist(start), 206);
  });

  setUp(() async {
    latest = '2.1.352';
    free = 9000000000;
    memory = 8000000000;
    sum = null;
    asked.clear();
    parcels = {
      for (final version in ['2.1.352', '2.1.360'])
        version: _tar({
          'package/package.json': utf8.encode('{}'),
          'package/claude': program(version),
          'package/LICENSE.md': utf8.encode('theirs'),
        }),
    };
    folder = await Directory.systemTemp.createTemp('claude-here-');
    final proot = File('${folder.path}/programs/libardoise-proot.so');
    await proot.create(recursive: true);
    await proot.writeAsString(_proot);
    await Process.run('chmod', ['755', proot.path]);
    here = ClaudeHere(
      folder: () async => Directory('${folder.path}/claude'),
      place: () async => ClaudePlace(
        programs: proot.parent.path,
        free: free,
        memory: memory,
        names: const ['10.0.0.1'],
      ),
      client: client,
      abi: Abi.androidArm64,
      linuxSum: '${sha256.convert(linux)}',
    );
  });
  tearDown(() => folder.delete(recursive: true));

  File inside(String path) => File('${folder.path}/claude/linux/$path');

  test('is installed as it is, and says its version', () async {
    expect(await here.version, null);
    expect(await here.find(), null);
    final shown = <double?>[];
    await here.install(onProgress: shown.add);
    expect(shown.first, 0);
    expect(shown.last, null, reason: 'it was put in its place');
    expect(shown, contains(1.0));
    expect(await here.version, '2.1.352');
    expect(inside('usr/local/bin/claude').readAsBytesSync(), program(latest));
    expect(await (await here.find())!.account(), null);
    expect(inside('etc/resolv.conf').readAsStringSync(), contains('10.0.0.1'));
    expect(
      Directory('${folder.path}/claude').listSync().map((e) => e.path),
      isNot(contains(endsWith('.tgz'))),
    );
    // proot leaves such a place where it showed a folder
    final shut = Directory('${folder.path}/claude/linux/shut/in')
      ..createSync(recursive: true);
    await Process.run('chmod', ['000', shut.parent.path]);
    expect(await here.size, greaterThan(300000));
    await here.remove();
    expect(await here.version, null);
    expect(await here.size, 0);
  });

  test('goes on with a download that was stopped', () async {
    final stop = Completer<void>();
    await expectLater(
      here.install(
        stop: stop.future,
        onProgress: (done) {
          if ((done ?? 0) > .4 && !stop.isCompleted) stop.complete();
        },
      ),
      throwsA(isA<InstallStopped>()),
    );
    expect(await here.version, null);
    final part = File('${folder.path}/claude/2.1.352.tgz').lengthSync();
    expect(part, inExclusiveRange(0, parcels[latest]!.length));
    await here.install(onProgress: (_) {});
    expect(asked.last.headers['range'], 'bytes=$part-');
    expect(await here.version, '2.1.352');
  });

  test('a damaged one takes the place of nothing', () async {
    await here.install(onProgress: (_) {});
    latest = '2.1.360';
    sum = 'f' * 64;
    await expectLater(
      here.install(onProgress: (_) {}),
      throwsA(isA<ProviderRefusal>()),
    );
    expect(await here.version, '2.1.352');
    expect(
      (await (await here.find())!.run(['--version'])).said,
      startsWith('2.1.352'),
    );
    sum = null;
    await here.install(onProgress: (_) {});
    expect(await here.version, '2.1.360');
  });

  test('a parcel that was cut is said to be damaged', () async {
    parcels[latest] = parcels[latest]!.sublist(0, 200);
    await expectLater(
      here.install(onProgress: (_) {}),
      throwsA(
        isA<ProviderRefusal>().having(
          (e) => e.message,
          'why',
          contains('abîmé'),
        ),
      ),
    );
  });

  test('needs room, and says when there is little memory', () async {
    expect(await here.reserve, null);
    memory = 2000000000;
    expect(await here.reserve, contains('peu de mémoire'));
    free = 100000000;
    await expectLater(
      here.install(onProgress: (_) {}),
      throwsA(
        isA<ProviderRefusal>().having(
          (e) => e.message,
          'why',
          contains('place'),
        ),
      ),
    );
    expect(asked, isEmpty);
  });

  group('the account', () {
    setUp(() => here.install(onProgress: (_) {}));

    test('is signed in on their page', () async {
      inside('address').writeAsStringSync('https://claude.ai/oauth?x=1');
      Uri? opened;
      await here.signIn(
        stop: Completer<void>().future,
        open: (page) async {
          opened = page;
          inside('finished').createSync();
        },
      );
      expect('$opened', 'https://claude.ai/oauth?x=1');
      expect(await (await here.find())!.account(), 'max');
      await here.signOut();
      expect(await (await here.find())!.account(), null);
      expect(inside('tmp/page').existsSync(), false);
    });

    for (final address in [
      'https://claude.ai.example.com/oauth',
      'http://claude.ai/oauth',
      'https://notclaude.ai/',
    ]) {
      test('never on $address', () async {
        inside('address').writeAsStringSync(address);
        await expectLater(
          here.signIn(
            stop: Completer<void>().future,
            open: (_) async => fail('opened'),
          ),
          throwsA(isA<ProviderRefusal>()),
        );
      });
    }

    test('in any way Claude Code has', () async {
      inside('address').writeAsStringSync('https://platform.claude.com/oauth');
      for (final account in ClaudeAccount.values) {
        await here.signIn(
          stop: Completer<void>().future,
          account: account,
          open: (_) async => inside('finished').createSync(),
        );
        expect(inside('how').readAsStringSync(), account.option);
        inside('finished').deleteSync();
      }
    });

    test('can be left for later', () async {
      inside('address').writeAsStringSync('https://claude.ai/oauth');
      final stop = Completer<void>();
      await expectLater(
        here.signIn(stop: stop.future, open: (_) async => stop.complete()),
        throwsA(isA<InstallStopped>()),
      );
    });
  });

  test('all that is done to it is said while it is done', () async {
    final setup = ClaudeSetup(here: here, find: here.find, isOurs: true);
    final seen = <ClaudeJob?>{};
    var most = 0;
    setup.addListener(() => seen.add(setup.job));
    void count() {
      if (ClaudeCode.running.value > most) most = ClaudeCode.running.value;
    }

    ClaudeCode.running.addListener(count);
    addTearDown(() => ClaudeCode.running.removeListener(count));
    await setup.look();
    expect((setup.isKnown, setup.version), (true, null));
    await setup.install();
    expect((setup.version, setup.plan, setup.newer), ('2.1.352', null, null));
    inside('address').writeAsStringSync('https://claude.com/oauth');
    await setup.signIn((_) async => inside('finished').createSync());
    expect((setup.plan, setup.isReady, setup.problem), ('max', true, null));
    latest = '2.1.360';
    await setup.look();
    expect(setup.newer, '2.1.360');
    await setup.remove();
    expect((setup.version, setup.plan, setup.job), (null, null, null));
    expect(seen, {
      null,
      ClaudeJob.looking,
      ClaudeJob.installing,
      ClaudeJob.signingIn,
      ClaudeJob.removing,
    });
    expect(most, greaterThan(0));
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(ClaudeCode.running.value, 0, reason: 'nothing stays behind');
  });

  test('only a conversation the app began is deleted', () async {
    await here.install(onProgress: (_) {});
    const ours = '0b0e7f8e-5d6b-4d43-9c1c-6d0f0f6d5a11';
    const other = '1b0e7f8e-5d6b-4d43-9c1c-6d0f0f6d5a22';
    for (final id in [ours, other]) {
      inside('root/.claude/projects/-work/$id.jsonl')
          .createSync(recursive: true);
    }
    final code = (await here.find())!;
    await code.forget('../../-work/$other');
    await code.forget(ours);
    final left = Directory(inside('root/.claude/projects/-work').path)
        .listSync();
    expect(left.single.path, endsWith('$other.jsonl'));
  });
}
