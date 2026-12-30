import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:logging/logging.dart';

/// Where the user is with Tailscale on this computer.
enum TailscaleState {
  /// It isn't installed.
  missing,

  /// It's installed, but nobody is signed in.
  signedOut,

  /// It's switched off, or it hasn't started yet.
  stopped,
  ready,
}

/// Why this computer can't be reached yet, in words for the user.
class const TailscaleProblem(
  final String message, {

  /// A page of Tailscale where the user can put it right.
  final Uri? page,
}) implements Exception {
  @override
  String toString() => message;
}

/// The Tailscale the user installed on this computer. The app only starts its
/// command line: it never sees the account.
class Tailscale {
  new(this.path, {Future<ProcessResult> Function(List<String>)? run})
    : _given = run;

  final String path;
  final Future<ProcessResult> Function(List<String>)? _given;
  static final _log = Logger('Tailscale');

  /// Where to get it: the store of a phone or a tablet opens by itself.
  static Uri get downloadPage => Uri.parse(switch (defaultTargetPlatform) {
    .android =>
      'https://play.google.com/store/apps/details?id=com.tailscale.ipn',
    .iOS => 'https://apps.apple.com/app/tailscale/id1470499037',
    _ => 'https://tailscale.com/download',
  });

  /// Where the installers of Tailscale put it.
  static List<String> get _places => switch (Platform.operatingSystem) {
    'windows' => [
      for (final name in const ['ProgramW6432', 'ProgramFiles'])
        if (Platform.environment[name] case final folder?)
          '$folder\\Tailscale\\tailscale.exe',
      r'C:\Program Files\Tailscale\tailscale.exe',
    ],
    'macos' => const [
      '/usr/local/bin/tailscale',
      '/opt/homebrew/bin/tailscale',
      '/Applications/Tailscale.app/Contents/MacOS/Tailscale',
    ],
    _ => const [
      '/usr/bin/tailscale',
      '/usr/local/bin/tailscale',
      '/snap/bin/tailscale',
    ],
  };

  static Tailscale? find() {
    for (final path in _places) {
      if (File(path).existsSync()) return Tailscale(path);
    }
    return null;
  }

  // the app of macOS is also its command line, when it's told so
  static const _environment = {'TAILSCALE_BE_CLI': '1'};

  Future<ProcessResult> _run(List<String> arguments) =>
      (_given?.call(arguments) ??
              Process.run(
                path,
                arguments,
                environment: _environment,
                stdoutEncoding: utf8,
                stderrEncoding: utf8,
              ))
          .timeout(const Duration(seconds: 20));

  /// What it says of itself, and the name this computer has for the others,
  /// like `pc-de-lea.tail1.ts.net`.
  Future<({TailscaleState state, String? name})> look() async {
    try {
      final result = await _run(const ['status', '--json', '--peers=false']);
      final json = jsonDecode('${result.stdout}') as Map;
      final name = (json['Self'] as Map?)?['DNSName'] as String? ?? '';
      return (
        state: switch (json['BackendState']) {
          'Running' => TailscaleState.ready,
          'NeedsLogin' ||
          'NoState' ||
          'NeedsMachineAuth' => TailscaleState.signedOut,
          _ => TailscaleState.stopped,
        },
        name: name.isEmpty ? null : name.replaceFirst(RegExp(r'\.$'), ''),
      );
    } on Exception catch (e) {
      _log.info('No status: $e');
      return (state: TailscaleState.stopped, name: null); // it isn't running
    }
  }

  static const _ports = [443, 8443, 10443, 20443];

  /// Has the other devices of the user, and nobody else, reach the [port] of
  /// this computer over https. Returns the address. What the user already
  /// serves at another port stays as it is.
  ///
  /// Tailscale asks once for its https to be allowed: [onPage] is given where,
  /// and this goes on by itself once it's done there.
  Future<Uri> serve(
    int port, {
    required String name,
    void Function(Uri page)? onPage,
  }) async {
    final target = 'http://127.0.0.1:$port';
    final taken = await _served();
    final outside =
        [
          for (final MapEntry(:key, :value) in taken.entries)
            if (value == target) key,
        ].firstOrNull ??
        _ports.where((port) => !taken.containsKey(port)).firstOrNull;
    if (outside == null) {
      throw const TailscaleProblem(
        'Tailscale sert déjà trop d’autres choses sur ce PC.',
      );
    }
    if (taken[outside] != target) {
      await _serve(['serve', '--bg', '--https=$outside', target], onPage);
    }
    return Uri(
      scheme: 'https',
      host: name,
      port: outside == 443 ? null : outside,
    );
  }

  /// What is served at the root of every port, to leave it alone.
  Future<Map<int, String?>> _served() async {
    try {
      final result = await _run(const ['serve', 'status', '--json']);
      final json = jsonDecode('${result.stdout}');
      if (json is! Map) return const {};
      return {
        for (final port in (json['TCP'] as Map? ?? const {}).keys)
          int.parse('$port'): null,
        for (final MapEntry(:key, :value)
            in (json['Web'] as Map? ?? const {}).entries)
          int.parse('$key'.split(':').last):
              ((value as Map)['Handlers'] as Map?)?['/']?['Proxy'] as String?,
      };
    } on Exception catch (e) {
      _log.info('Nothing served: $e');
      return const {};
    }
  }

  static final _page = RegExp(r'https://login\.tailscale\.com/\S+');

  Future<void> _serve(
    List<String> arguments,
    void Function(Uri page)? onPage,
  ) async {
    final process = await Process.start(
      path,
      arguments,
      environment: _environment,
    );
    _waiting = process;
    final said = StringBuffer();
    Uri? page;
    void hear(String text) {
      said.write(text);
      final found = _page.firstMatch('$said')?[0];
      if (page != null || found == null || !'$said'.contains('\n')) return;
      page = Uri.parse(found);
      onPage?.call(page!);
    }

    const decoder = Utf8Decoder(allowMalformed: true);
    final heard = Future.wait([
      process.stdout.transform(decoder).forEach(hear),
      process.stderr.transform(decoder).forEach(hear),
    ]);
    unawaited(process.stdin.close().then((_) {}, onError: (_) {}));
    try {
      final code = await process.exitCode.timeout(const Duration(minutes: 10));
      await heard;
      if (code == 0) return;
      _log.warning('serve: $code');
      if (page != null) {
        throw TailscaleProblem(
          'Tailscale attend que tu actives le https.',
          page: page,
        );
      }
      if ('$said'.toLowerCase().contains('denied')) {
        throw TailscaleProblem(
          Platform.isLinux
              ? 'Tailscale ne laisse pas encore Ardoise s’en servir. Dans un '
                    'terminal : sudo tailscale set --operator=\$USER'
              : 'Tailscale ne laisse pas Ardoise s’en servir : il a été '
                    'installé par un autre compte de ce PC.',
        );
      }
      throw TailscaleProblem(
        'Tailscale a refusé : ${'$said'.trim().split('\n').first}',
      );
    } on TimeoutException {
      throw TailscaleProblem(
        'Tailscale attend que tu actives le https.',
        page: page,
      );
    } finally {
      _waiting = null;
      process.kill();
    }
  }

  Process? _waiting;

  /// Stops waiting for the user.
  void giveUp() => _waiting?.kill();

  /// The other devices don't reach [port] any more.
  Future<void> unserve(int port) async {
    for (final MapEntry(key: outside, value: target)
        in (await _served()).entries) {
      if (target != 'http://127.0.0.1:$port') continue;
      final result = await _run(['serve', '--https=$outside', 'off']);
      if (result.exitCode != 0) _log.warning('Still served: ${result.stderr}');
    }
  }

  /// Has the user sign in: Tailscale gives the page, and this opens nothing by
  /// itself. Null where its own window asks for it.
  Future<Uri?> signInPage() async {
    final process = await Process.start(path, const [
      'login',
    ], environment: _environment);
    final found = Completer<Uri?>();
    void hear(String line) {
      final page = _page.firstMatch(line)?[0];
      if (page != null && !found.isCompleted) found.complete(Uri.parse(page));
    }

    const decoder = Utf8Decoder(allowMalformed: true);
    for (final stream in [process.stdout, process.stderr]) {
      stream
          .transform(decoder)
          .transform(const LineSplitter())
          .listen(hear, onError: (_) {});
    }
    unawaited(
      process.exitCode.then((_) {
        if (!found.isCompleted) found.complete(null);
      }),
    );
    // it goes on until the user is signed in
    Timer(const Duration(minutes: 10), process.kill);
    return found.future.timeout(
      const Duration(seconds: 15),
      onTimeout: () => null,
    );
  }
}
