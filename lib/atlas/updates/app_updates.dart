import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:logging/logging.dart';
import 'package:path_provider/path_provider.dart';
import 'package:saber/atlas/hall/ardoise_hall.dart';
import 'package:saber/atlas/updates/app_installer.dart';
import 'package:saber/atlas/updates/update_source.dart';
import 'package:saber/data/prefs.dart';
import 'package:saber/data/version.dart' as version;

/// A version of the app that isn't on this device yet.
class const AppUpdate({
  required final int number,
  required final DateTime date,

  /// In bytes.
  required final int size,
  required final String sha256,

  /// What changed since the version of this device, the newest first.
  required final List<String> news,

  /// As its source described it.
  required final Map<String, dynamic> json,
}) {
  static AppUpdate? read(Map<String, dynamic> json, {required int installed}) {
    final number = json['numero'];
    if (number is! int || number <= installed) return null;
    return AppUpdate(
      number: number,
      date: .fromMillisecondsSinceEpoch((json['date'] as num).round()),
      size: json['taille'] as int,
      sha256: json['sha256'] as String,
      news: [
        for (final version in json['nouveautes'] as List)
          if ((version['numero'] as int) > installed)
            ...(version['textes'] as List).cast<String>(),
      ],
      json: json,
    );
  }

  String get megabytes => '${(size / 1e6).round()} Mo';
}

enum AppUpdateStep { waiting, downloading, ready }

/// The updates of the app: finds them, says what they bring, and installs them
/// when the user wants to. See [UpdateSource] for where they come from, and
/// [AppInstaller] for how they are installed.
class AppUpdates extends ChangeNotifier {
  new({
    Future<int?> Function()? readInstalled,
    Future<String?> Function(File file)? install,
    UpdateSource? source,
    this.silence = const Duration(seconds: 60),
  }) : _readInstalled =
           readInstalled ??
           (() => AppInstaller.installedNumber(version.buildNumber)),
       _install = install ?? AppInstaller.install,
       _source = source ?? .usual;

  static var instance = AppUpdates();

  static final _log = Logger('AppUpdates');
  static const _pause = Duration(minutes: 15);

  final Future<int?> Function() _readInstalled;
  final Future<String?> Function(File file) _install;
  final UpdateSource _source;

  /// How long nothing may come before a download is given up.
  final Duration silence;

  /// The number of the version on this device, or null where updates don't
  /// come this way.
  int? get installed => _installed;
  int? _installed;

  AppUpdate? get update => _update;
  AppUpdate? _update;

  AppUpdateStep get step => _step;
  var _step = AppUpdateStep.waiting;

  /// From 0 to 1.
  double get progress => _progress;
  var _progress = 0.0;

  /// What went wrong, for the user.
  String? get problem => _problem;
  String? _problem;

  /// Whether the source answered since the app is open.
  bool get isKnown => _isKnown;
  var _isKnown = false;

  DateTime? _asked;

  /// Whether the home should talk about it by itself: once for a version, and
  /// once more when a download that went on alone is done.
  bool get isAnnounced => switch (_step) {
    _ when _update == null => false,
    .waiting => stows.atlasUpdateLater.value != _update!.number,
    .downloading => false,
    .ready => _isLeftAlone,
  };
  var _isLeftAlone = false;

  /// Asks if there is something new. Never throws.
  Future<void> check({bool now = false}) async {
    if (_step == .downloading) return;
    final asked = _asked;
    if (!now && asked != null && DateTime.now().difference(asked) < _pause) {
      return;
    }
    _asked = DateTime.now();
    try {
      final installed = _installed = await _readInstalled();
      if (installed == null) return;
      final json = await _source.newest();
      final before = _update?.number;
      _update = json == null
          ? null
          : AppUpdate.read(json, installed: installed);
      _isKnown = true;
      if (_update?.number != before) {
        _step = .waiting;
        _problem = null;
      }
      await _clean();
    } on ArdoiseException catch (e) {
      _asked = null; // as soon as there is a network again
      _log.info('Updates not checked: $e');
    } catch (e, st) {
      _log.warning('Updates not checked', e, st);
    }
    notifyListeners();
  }

  /// The user has seen it. The settings still have it.
  void later() {
    _isLeftAlone = false;
    stows.atlasUpdateLater.value = _update?.number ?? 0;
    notifyListeners();
  }

  Future<Directory> get _folder async =>
      Directory('${(await getTemporaryDirectory()).path}/maj')
          .create(recursive: true);

  static File _fileIn(Directory folder, AppUpdate update) =>
      File('${folder.path}/ardoise-${update.number}.${AppInstaller.extension}');

  /// Only the version that is offered stays on the disk.
  Future<void> _clean() async {
    final folder = await _folder;
    final update = _update;
    final kept = update == null ? null : _fileIn(folder, update).path;
    await for (final file in folder.list()) {
      if (kept != null && file.path.startsWith(kept)) continue;
      await file.delete();
    }
  }

  /// Downloads the version, going on from where it stopped, then installs it. Without [mayInstall], the user went on with something else:
  /// it waits for them.
  Future<void> start({bool Function()? mayInstall}) async {
    final update = _update;
    if (update == null || _step == .downloading) return;
    _step = .downloading;
    _problem = null;
    _progress = 0;
    notifyListeners();
    try {
      final file = _fileIn(await _folder, update);
      if (!file.existsSync()) await _download(update, file);
      _step = .ready;
      _isLeftAlone = !(mayInstall?.call() ?? true);
      final problem = _isLeftAlone ? null : await _install(file);
      if (problem != null) {
        _log.warning('Not installed: $problem');
        _problem = AppInstaller.restarts
            ? 'Ardoise n’a pas pu se remplacer. Télécharge la nouvelle '
                  'version sur sa page.'
            : 'Android n’a pas ouvert l’installation';
      }
    } on ArdoiseException catch (e) {
      _step = .waiting;
      _problem = e.message;
    } catch (e, st) {
      _log.warning('Update not downloaded', e, st);
      _step = .waiting;
      _problem = 'Le téléchargement s’est arrêté';
    }
    notifyListeners();
  }

  Future<void> _download(AppUpdate update, File file) async {
    final part = File('${file.path}.part');
    while (true) {
      final before = part.existsSync() ? part.lengthSync() : 0;
      if (before >= update.size) break;
      try {
        await _receive(update, part, before);
      } catch (e) {
        // the network comes and goes: as long as something arrives, go on
        if (part.existsSync() && part.lengthSync() > before) continue;
        rethrow;
      }
      // the answer ended early, and nothing came
      if (!part.existsSync() || part.lengthSync() <= before) {
        throw const ArdoiseException('Le téléchargement s’est arrêté');
      }
    }
    final hash = await sha256.bind(part.openRead()).first;
    if ('$hash' != update.sha256) {
      await part.delete();
      throw const ArdoiseException('Le fichier est arrivé abîmé');
    }
    await part.rename(file.path);
  }

  Future<void> _receive(AppUpdate update, File part, int from) async {
    final bytes = await _source.open(update.json, from: from);
    var received = from;
    final sink = part.openWrite(mode: .append);
    try {
      await for (final chunk in bytes.timeout(silence)) {
        sink.add(chunk);
        received += chunk.length;
        final progress = received / update.size;
        if (progress - _progress < 0.01 && progress < 1) continue;
        await sink.flush();
        _progress = progress.clamp(0, 1);
        notifyListeners();
      }
    } finally {
      await sink.close();
    }
  }
}
