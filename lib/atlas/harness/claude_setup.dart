import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:saber/atlas/harness/claude_code.dart';
import 'package:saber/atlas/harness/claude_here.dart';
import 'package:saber/atlas/harness/provider.dart';
import 'package:saber/atlas/harness/stay_awake.dart';

/// What is being done to Claude Code itself.
enum ClaudeJob {
  looking('Vérifie ton compte'),
  installing('S’installe'),
  signingIn('Attend que tu te connectes'),
  signingOut('Se déconnecte'),
  removing('S’efface');

  const new(this.title);
  final String title;
}

/// Claude Code on this device, and the account in it. It's there once for the
/// whole app: what was begun on a page goes on when the user leaves it, and is
/// seen from the others.
class ClaudeSetup extends ChangeNotifier {
  new({ClaudeHere? here, this.find = ClaudeCode.find, bool? isOurs})
    : _here = here,
      isOurs = isOurs ?? Platform.isAndroid;

  static var instance = ClaudeSetup();

  final ClaudeHere? _here;
  ClaudeHere get here => _here ?? ClaudeHere.instance;
  final Future<ClaudeCode?> Function() find;

  /// Whether the app installs it. On a computer the user does.
  final bool isOurs;

  bool get isKnown => _isKnown;
  var _isKnown = false;

  /// Null when it isn't there.
  String? version;

  /// See [ClaudeCode.account].
  String? plan;

  /// What it takes, with its Linux.
  int? size;

  /// What should be said before installing it.
  String? reserve;

  /// A newer one than [version].
  String? newer;

  ClaudeJob? job;

  /// Of the download. Null when it isn't known.
  double? progress;
  String? problem;

  Completer<void>? _stop;

  bool get isReady => version != null && plan != null;

  Future<void> _do(ClaudeJob next, Future<void> Function() work) async {
    if (job != null) return;
    job = next;
    progress = problem = null;
    _stop = Completer<void>();
    notifyListeners();
    try {
      await switch (next) {
        .installing => StayAwake.during('Claude Code s’installe', work),
        .signingIn => StayAwake.during('Connexion à Claude', work),
        _ => work(),
      };
    } on InstallStopped {
      // as they wanted
    } on ProviderRefusal catch (e) {
      problem = e.message;
    } on Exception catch (e) {
      debugPrint('Claude Code: $e');
      problem = 'Ça n’a pas marché. Vérifie le réseau, puis recommence.';
    } finally {
      job = null;
      _stop = null;
      notifyListeners();
    }
  }

  Future<void> _read() async {
    final code = await find();
    if (isOurs) {
      version = await here.version;
      size = version == null ? null : await here.size;
      reserve = await here.reserve;
    } else {
      final said = code == null ? '' : (await code.run(['--version'])).said;
      version = code == null ? null : said.trim().split(' ').first;
    }
    plan = await code?.account();
    _isKnown = true;
  }

  Future<void> look() => _do(.looking, () async {
    await _read();
    if (!isOurs || version == null) return;
    notifyListeners();
    try {
      final latest = await here.latest();
      newer = latest == version ? null : latest;
    } on Exception {
      newer = null; // without a network there's nothing to say
    }
  });

  Future<void> install() => _do(.installing, () async {
    var shown = -1.0;
    await here.install(
      stop: _stop!.future,
      onProgress: (done) {
        if (done != null && done - shown < .005 && done > shown) return;
        shown = done ?? 2;
        progress = done;
        notifyListeners();
      },
    );
    newer = null;
    await _read();
  });

  Future<void> signIn(
    Future<void> Function(Uri page) open, [
    ClaudeAccount account = .plan,
  ]) => _do(.signingIn, () async {
    await here.signIn(open: open, stop: _stop!.future, account: account);
    await _read();
  });

  Future<void> signOut() => _do(.signingOut, () async {
    await here.signOut();
    await _read();
  });

  /// The account goes with it.
  Future<void> remove() => _do(.removing, () async {
    try {
      if (plan != null) await here.signOut();
    } on Exception catch (e) {
      debugPrint('Claude Code: not signed out ($e)'); // it's deleted anyway
    }
    await here.remove();
    newer = null;
    await _read();
  });

  /// Ends what can be.
  void stop() {
    if (_stop case final stop? when !stop.isCompleted) stop.complete();
  }

  bool get canStop => job == .installing || job == .signingIn;

  static String planName(String plan) => switch (plan) {
    'api' => 'Avec une clé : tu paies ce que tu utilises',
    'pro' => 'Abonnement Claude Pro',
    'max' => 'Abonnement Claude Max',
    'ultra' => 'Abonnement Claude Ultra',
    'team' => 'Abonnement Claude Team',
    'enterprise' => 'Abonnement Claude Enterprise',
    _ => 'Abonnement Claude',
  };
}
