import 'dart:async';
import 'dart:convert';
import 'dart:ffi' show Abi;
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:saber/atlas/harness/claude_code.dart';
import 'package:saber/atlas/harness/provider.dart';

/// What the system says of this device, see `ClaudePlace.kt`.
class const ClaudePlace({
  /// The only folder an app may start programs from.
  required final String programs,

  /// In bytes.
  required final int free,
  required final int memory,

  /// Who tells the addresses on this network.
  final List<String> names = const [],
}) {
  static const _channel = MethodChannel('ardoise/claude');

  static Future<ClaudePlace> read() async {
    final said = (await _channel.invokeMapMethod<String, Object?>('place'))!;
    return ClaudePlace(
      programs: said['programs']! as String,
      free: said['free']! as int,
      memory: said['memory']! as int,
      names: (said['names']! as List).cast(),
    );
  }
}

/// The ways Claude Code has to sign in: all of them are the user's to choose.
enum ClaudeAccount {
  plan('--claudeai'),
  console('--console'),
  school('--sso');

  const ClaudeAccount(this.option);
  final String option;
}

/// The user doesn't want it any more, for now.
class InstallStopped implements Exception {
  const new();
}

/// Claude Code on an Android device, as Anthropic makes it for Linux and as it
/// is: the app fetches it from them, and starts it in a small Linux that only
/// it sees. Android doesn't start what was downloaded, but `proot`, which comes
/// in the app, loads it (android/app/src/main/cpp).
///
/// The user signs in to Claude Code, on Anthropic's page. What proves who they
/// are goes from there to Claude Code: the app doesn't see it.
class ClaudeHere {
  new({
    Future<Directory> Function()? folder,
    this.place = ClaudePlace.read,
    this.client,
    Abi? abi,
    @visibleForTesting this._linuxSum,
  }) : _folder = folder ?? _ownFolder,
       _abi = abi ?? Abi.current();

  static var instance = ClaudeHere();

  static Future<Directory> _ownFolder() async =>
      Directory('${(await getApplicationSupportDirectory()).path}/claude');

  final Future<Directory> Function() _folder;
  final Future<ClaudePlace> Function() place;
  final http.Client? client;
  final Abi _abi;
  final String? _linuxSum;

  /// Claude Code isn't made for the older processors of 32 bits.
  static bool get isPossible =>
      Platform.isAndroid && _systems.containsKey(Abi.current());

  static const _systems = {
    Abi.androidArm64: ('arm64', 'aarch64', _alpineArm),
    Abi.androidX64: ('x64', 'x86_64', _alpineIntel),
  };
  (String, String, String) get _system =>
      _systems[_abi] ??
      (throw const ProviderRefusal(
        'Claude Code n’existe pas pour cet appareil.',
      ));

  // -------------------------------------------------------------- what's needed

  /// The smallest Linux that Claude Code is made for.
  static const _alpine = '3.25.1';
  static const _alpineArm =
      'ec3045bc27d4fdb0a6f4405f7f8a71058477832225c03f853f062e949d442964';
  static const _alpineIntel =
      'b1382140c8e6c1b83d2aa7a1e2f1ea96d049110e9e75f79ea64af63ec0fa5a53';

  static const _releases = 'https://downloads.claude.ai/claude-code-releases';
  static const _packages = 'https://registry.npmjs.org/@anthropic-ai';

  /// What it weighs, to tell the user beforehand: to download, then to keep.
  static const downloadSize = 170, keptSize = 350;
  static const _roomNeeded = 700 * 1000 * 1000;

  /// Anthropic says 4 GB, of which the system keeps a part for itself.
  static const _memoryWanted = 3400 * 1000 * 1000;

  static String _linuxIn(String folder) => '$folder/linux';
  static const _program = '/usr/local/bin/claude';

  /// Which one is there, null when none is.
  Future<String?> get version async {
    final folder = (await _folder()).path;
    try {
      if (!File('${_linuxIn(folder)}$_program').existsSync()) return null;
      return File('$folder/version').readAsStringSync();
    } on FileSystemException {
      return null; // it wasn't done
    }
  }

  Future<ClaudeCode?> find() async => await version == null ? null : _code();

  Future<ClaudeCode> _code([String program = _program]) async => _ClaudeInside(
    program,
    linux: _linuxIn((await _folder()).path),
    place: await place(),
  );

  /// Said before anything is downloaded. Null when all is well.
  Future<String?> get reserve async => (await place()).memory < _memoryWanted
      ? 'Cet appareil a peu de mémoire : Claude Code risque d’être lent, ou de '
            's’arrêter.'
      : null;

  // -------------------------------------------------------------- installing it

  /// The one Anthropic recommends now.
  Future<String> latest() async {
    final said = await _text('$_releases/stable');
    if (!RegExp(r'^\d+\.\d+\.\d+$').hasMatch(said)) {
      throw const FormatException('Not a version');
    }
    return said;
  }

  /// Fetches it and tries it. [onProgress] goes from 0 to 1, then is null while
  /// it's put in its place. What is there already works until the end.
  Future<void> install({
    required void Function(double? done) onProgress,
    Future<void>? stop,
  }) async {
    final (name, alpineName, alpineSum) = _system;
    final folder = await _folder();
    await folder.create(recursive: true);
    if ((await place()).free < _roomNeeded) {
      throw const ProviderRefusal(
        'Il n’y a pas assez de place : libère environ 700 Mo.',
      );
    }
    var isStopped = false;
    unawaited(stop?.then((_) => isStopped = true));
    onProgress(0);

    final fetched = await latest();
    final manifest =
        jsonDecode(await _text('$_releases/$fetched/manifest.json')) as Map;
    final sum =
        ((manifest['platforms'] as Map)['linux-$name-musl'] as Map)['checksum']
            as String;

    final linux = Directory(_linuxIn(folder.path));
    if (!File('${linux.path}/.ready-$_alpine').existsSync()) {
      final bytes = await _bytes(
        'https://dl-cdn.alpinelinux.org/alpine/v3.25/releases/$alpineName/'
        'alpine-minirootfs-$_alpine-$alpineName.tar.gz',
      );
      if ('${sha256.convert(bytes)}' != (_linuxSum ?? alpineSum))
        throw _damaged;
      await _unpackLinux(bytes, linux);
    }

    // the same file as on their other page, half as big to download
    final package = 'claude-code-linux-$name-musl';
    final parcel = File('${folder.path}/$fetched.tgz');
    await for (final old in folder.list()) {
      if (old.path.endsWith('.tgz') && old.path != parcel.path) {
        await old.delete();
      }
    }
    await _download(
      Uri.parse('$_packages/$package/-/$package-$fetched.tgz'),
      parcel,
      onProgress: onProgress,
      isStopped: () => isStopped,
    );
    onProgress(null);
    const fresh = '$_program.new';
    final program = '${linux.path}$fresh';
    await Directory(File(program).parent.path).create(recursive: true);
    final got = await Isolate.run(_unpacking(parcel.path, program));
    await parcel.delete();
    if (got != sum) {
      await File(program).delete();
      throw _damaged;
    }
    await _allow(program);
    if (isStopped) throw const InstallStopped();

    final tried = await (await _code(fresh)).run(['--version']);
    if (!tried.said.startsWith(fetched)) {
      throw ProviderRefusal(
        'Claude Code ne démarre pas sur cet appareil. '
                '${tried.wrong.trim().split('\n').last}'
            .trim(),
      );
    }
    await File(program).rename('${linux.path}$_program');
    await File('${folder.path}/version').writeAsString(fetched, flush: true);
  }

  static const _damaged = ProviderRefusal(
    'Le téléchargement est abîmé. Recommence.',
  );

  // outside of the method above, or the isolate would take all it knows along
  static Future<String> Function() _unpacking(String from, String to) =>
      () => unpackProgram(File(from), File(to));

  Future<String> _text(String url) async =>
      utf8.decode(await _bytes(url)).trim();

  Future<Uint8List> _bytes(String url) async {
    final own = client == null ? http.Client() : null;
    try {
      final response = await (client ?? own!)
          .get(Uri.parse(url))
          .timeout(const Duration(seconds: 60));
      if (response.statusCode != 200) {
        throw HttpException('${response.statusCode}', uri: Uri.parse(url));
      }
      return response.bodyBytes;
    } finally {
      own?.close();
    }
  }

  /// Goes on where it stopped, if it did.
  Future<void> _download(
    Uri from,
    File to, {
    required void Function(double done) onProgress,
    required bool Function() isStopped,
  }) async {
    final own = client ?? http.Client();
    IOSink? sink;
    try {
      final had = to.existsSync() ? to.lengthSync() : 0;
      final response = await own
          .send(
            http.Request('GET', from)
              ..headers.addAll({if (had > 0) 'range': 'bytes=$had-'}),
          )
          .timeout(const Duration(seconds: 60));
      // it was whole already
      if (response.statusCode == HttpStatus.requestedRangeNotSatisfiable) {
        await response.stream.drain<void>();
        return;
      }
      final goesOn = response.statusCode == HttpStatus.partialContent;
      if (!goesOn && response.statusCode != 200) {
        throw HttpException('${response.statusCode}', uri: from);
      }
      var done = goesOn ? had : 0;
      final all = done + (response.contentLength ?? downloadSize * 1000000);
      sink = to.openWrite(mode: goesOn ? .append : .write);
      var shown = -1;
      await for (final part in response.stream.timeout(
        const Duration(seconds: 60),
      )) {
        if (isStopped()) throw const InstallStopped();
        sink.add(part);
        done += part.length;
        // not at each part, there are thousands
        final percent = done * 100 ~/ all;
        if (percent != shown) {
          shown = percent;
          await sink.flush();
          onProgress((done / all).clamp(0, 1).toDouble());
        }
      }
    } finally {
      await sink?.close();
      if (client == null) own.close();
    }
  }

  /// Puts the only program of an npm package [from] in [to], and tells its
  /// SHA-256. It's too big to be held in memory.
  @visibleForTesting
  static Future<String> unpackProgram(File from, File to) async {
    const block = 512;
    final sink = to.openSync(mode: .write);
    late Digest sum;
    final summing = sha256.startChunkedConversion(
      ChunkedConversionSink.withCallback((all) => sum = all.single),
    );
    // of the entry that is being read
    var left = 0, padding = 0, isIt = false, wasFound = false;
    final head = BytesBuilder();
    try {
      await for (final part in from.openRead().transform(gzip.decoder)) {
        final bytes = part is Uint8List ? part : Uint8List.fromList(part);
        var at = 0;
        while (at < bytes.length) {
          final rest = bytes.length - at;
          if (left > 0) {
            final taken = rest < left ? rest : left;
            if (isIt) {
              sink.writeFromSync(bytes, at, at + taken);
              summing.addSlice(bytes, at, at + taken, false);
            }
            left -= taken;
            at += taken;
          } else if (padding > 0) {
            final skipped = rest < padding ? rest : padding;
            padding -= skipped;
            at += skipped;
          } else {
            final wanted = block - head.length;
            final taken = rest < wanted ? rest : wanted;
            head.add(Uint8List.sublistView(bytes, at, at + taken));
            at += taken;
            if (head.length < block) continue;
            final entry = head.takeBytes();
            if (entry[0] == 0) continue; // the end
            String field(int start, int length) => String.fromCharCodes(
              entry.skip(start).take(length).takeWhile((byte) => byte != 0),
            ).trim();
            left = int.parse(field(124, 12), radix: 8);
            padding = (block - left % block) % block;
            isIt = !wasFound && field(0, 100) == 'package/claude';
            wasFound |= isIt;
          }
        }
      }
    } on FormatException {
      throw _damaged; // cut in the middle
    } finally {
      sink.closeSync();
    }
    summing.close();
    if (!wasFound || left > 0) throw _damaged;
    return '$sum';
  }

  static Future<void> _unpackLinux(Uint8List bytes, Directory to) async {
    final fresh = Directory('${to.path}.new');
    if (fresh.existsSync()) await _delete(fresh);
    final entries = TarDecoder().decodeBytes(gzip.decode(bytes));
    for (final entry in entries) {
      final path = '${fresh.path}/${entry.name}';
      if (entry.name.split('/').contains('..')) throw _damaged;
      if (entry.isSymbolicLink) {
        // they are for those who are inside, and lead nowhere from here
        await Link(path).create(entry.symbolicLink!, recursive: true);
      } else if (entry.isFile) {
        final file = await File(path).create(recursive: true);
        await file.writeAsBytes(entry.content);
      } else {
        await Directory(path).create(recursive: true);
      }
    }
    for (final folder in ['dev', 'proc', 'sys', 'tmp', 'root']) {
      await Directory('${fresh.path}/$folder').create(recursive: true);
    }
    final opener = File('${fresh.path}$_opener');
    await opener.create(recursive: true);
    await opener.writeAsString('#!/bin/sh\nprintf %s "\$1" > $_page\n');
    await _allow(fresh.path);
    await File('${fresh.path}/.ready-$_alpine').create();
    // a newer Linux takes nothing of the user's away
    for (final kept in ['root', 'usr/local/bin/claude']) {
      final old = '${to.path}/$kept';
      if (Directory(old).existsSync()) {
        await Directory('${fresh.path}/$kept').delete(recursive: true);
        await Directory(old).rename('${fresh.path}/$kept');
      } else if (File(old).existsSync()) {
        await File(old).rename('${fresh.path}/$kept');
      }
    }
    if (to.existsSync()) await _delete(to);
    await fresh.rename(to.path);
  }

  static Future<void> _allow(String path) => Process.run(
    Platform.isAndroid ? '/system/bin/chmod' : 'chmod',
    ['-R', '755', path],
  );

  /// The bytes it takes here, with the conversations it keeps.
  Future<int> get size async {
    final folder = await _folder();
    if (!folder.existsSync()) return 0;
    var bytes = 0;
    final left = [folder];
    while (left.isNotEmpty) {
      try {
        await for (final entry in left.removeLast().list(followLinks: false)) {
          if (entry is Directory) left.add(entry);
          if (entry is File) bytes += await entry.length();
        }
      } on FileSystemException {
        continue; // gone meanwhile, or a place that `proot` keeps shut
      }
    }
    return bytes;
  }

  /// `proot` leaves folders that nobody may open, not even to delete them.
  static Future<void> _delete(Directory folder) async {
    await _allow(folder.path);
    await folder.delete(recursive: true);
  }

  /// Gives the place back, and forgets the account with it.
  Future<void> remove() async {
    final folder = await _folder();
    if (folder.existsSync()) await _delete(folder);
  }

  // ------------------------------------------------------------- the user's own

  /// Claude Code opens a browser with this, and we put its page there.
  static const _opener = '/usr/local/bin/ardoise-page', _page = '/tmp/page';

  /// Starts Claude Code's own sign-in. Its page comes back to it by itself, at
  /// an address of this device; nothing of it comes by here.
  Future<void> signIn({
    required Future<void> Function(Uri page) open,
    required Future<void> stop,
    ClaudeAccount account = .plan,
    Duration patience = const Duration(minutes: 15),
  }) async {
    final code = await _code();
    final page = File('${_linuxIn((await _folder()).path)}$_page');
    if (page.existsSync()) await page.delete();
    final process = await code.start(
      ['auth', 'login', account.option],
      environment: {'BROWSER': _opener},
    );
    final said = StringBuffer();
    for (final stream in [process.stdout, process.stderr]) {
      stream
          .transform(const Utf8Decoder(allowMalformed: true))
          .listen(said.write);
    }
    var isOver = false, isStopped = false;
    final over = process.exitCode.whenComplete(() => isOver = true);
    unawaited(
      stop.then((_) {
        isStopped = true;
        code.stop(process);
      }),
    );
    try {
      while (!isOver && !page.existsSync()) {
        await Future<void>.delayed(const Duration(milliseconds: 150));
      }
      if (!isOver) {
        // written at once, but not in no time
        await Future<void>.delayed(const Duration(milliseconds: 100));
        final address = Uri.parse(await page.readAsString());
        final isTheirs = const [
          'claude.ai',
          'claude.com',
          'anthropic.com',
        ].any((o) => address.host == o || address.host.endsWith('.$o'));
        if (address.scheme != 'https' || !isTheirs) {
          throw const ProviderRefusal(
            'La page de connexion n’est pas la leur.',
          );
        }
        await open(address);
      }
      final result = await over.timeout(patience);
      if (isStopped) throw const InstallStopped();
      if (result != 0) {
        debugPrint('Claude Code: the sign-in ended with $result');
        throw const ProviderRefusal(
          'La connexion n’a pas marché. Il faut un abonnement Claude, ou une '
          'clé d’API.',
        );
      }
    } on TimeoutException {
      throw const ProviderRefusal('La connexion a pris trop de temps.');
    } finally {
      code.stop(process);
      if (page.existsSync()) await page.delete();
    }
  }

  Future<void> signOut() async => (await _code()).run(['auth', 'logout']);
}

/// Started in its Linux, where it sees nothing of the app but the folders it's
/// told about.
class _ClaudeInside extends ClaudeCode {
  const new(super.path, {required this.linux, required this.place});

  final String linux;
  final ClaudePlace place;

  @override
  bool get isInside => true;

  @override
  Directory get memory => Directory('$linux/root/.claude');

  @override
  Future<Process> launch(
    List<String> arguments, {
    required Directory? folder,
    required List<Directory> shows,
    required Map<String, String> environment,
  }) async {
    final names = place.names.isEmpty
        ? const ['1.1.1.1', '8.8.8.8']
        : place.names;
    await File('$linux/etc/resolv.conf').writeAsString(
      [for (final name in names.take(3)) 'nameserver $name\n'].join(),
    );
    final work = await Directory('${File(linux).parent.path}/proot').create();
    return Process.start(
      '${place.programs}/libardoise-proot.so',
      [
        '--kill-on-exit', '-0', '-r', linux, //
        for (final path in [
          '/dev',
          '/proc',
          '/sys',
          ?folder?.path,
          for (final folder in shows) folder.path,
        ]) ...['-b', path],
        '-w', folder?.path ?? '/root',
        path,
        ...arguments,
      ],
      environment: {
        'PROOT_LOADER': '${place.programs}/libardoise-loader.so',
        'PROOT_TMP_DIR': work.path,
        // some systems forbid what makes it faster
        'PROOT_NO_SECCOMP': '1',
        'HOME': '/root',
        'PATH': '/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin',
        'TMPDIR': '/tmp',
        'LANG': 'C.UTF-8',
        // it's the app that does it: a program can't take its own place here
        'DISABLE_AUTOUPDATER': '1',
        ...environment,
      },
      includeParentEnvironment: false,
    );
  }

  /// `proot` doesn't hear a polite word. What it runs goes with it.
  @override
  void stop(Process process) => process.kill(ProcessSignal.sigkill);
}
