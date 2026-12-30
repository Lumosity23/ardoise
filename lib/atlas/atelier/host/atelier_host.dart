import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:logging/logging.dart';
import 'package:path_provider/path_provider.dart';
import 'package:saber/atlas/atelier/host/background.dart';
import 'package:saber/atlas/atelier/host/devices.dart';
import 'package:saber/atlas/atelier/host/host_door.dart';
import 'package:saber/atlas/atelier/host/note_vault.dart';
import 'package:saber/atlas/atelier/host/shares.dart';
import 'package:saber/atlas/atelier/host/tailscale.dart';
import 'package:saber/atlas/engine/board_engine.dart';
import 'package:saber/atlas/hall/ardoise_hall.dart';
import 'package:saber/atlas/sync/atlas_sync_service.dart';
import 'package:saber/data/prefs.dart';

/// How far this computer is from being reached by the user's other devices.
enum HostState {
  /// The user didn't ask for it.
  off,

  /// It's being prepared. The first time takes up to a minute.
  starting,

  /// Tailscale is missing, signed out or stopped: see [AtelierHost.tailscale].
  needsTailscale,

  /// Tailscale wants the user to allow its https: see [AtelierHost.page].
  needsHttps,

  /// The other devices can come.
  ready,

  /// See [AtelierHost.problem].
  stuck,
}

/// This computer as the atelier of the user's other devices: they write on the
/// boards that are here, the teacher chosen here answers, and the notes go from
/// one to the other. Nothing is on the internet: they come through Tailscale,
/// the user's own private network.
class AtelierHost extends ChangeNotifier {
  @visibleForTesting
  new({
    Tailscale? Function()? find,
    Future<Directory> Function()? folder,
    http.Client Function()? web,
    this.background = const Background(),
  }) : _find = find ?? Tailscale.find,
       _folder = folder ?? _ownFolder,
       _web = web ?? http.Client.new;

  static var instance = AtelierHost();
  static final _log = Logger('AtelierHost');

  /// Whether this device can be one: a computer that isn't itself a guest of
  /// another atelier.
  static bool get isPossible =>
      (Platform.isWindows || Platform.isMacOS || Platform.isLinux) &&
      !ArdoiseHall.instance.isJoined;

  final Tailscale? Function() _find;
  final Future<Directory> Function() _folder;
  final http.Client Function() _web;
  final Background background;

  static Future<Directory> _ownFolder() async =>
      Directory('${(await getApplicationSupportDirectory()).path}/atelier');

  HostState _state = .off;
  HostState get state => _state;

  /// Whether the user asked for it, reached or not.
  bool get isOn => stows.atlasHosts.value;

  /// Null until it was looked for.
  TailscaleState? get tailscale => _tailscale;
  TailscaleState? _tailscale;

  /// Why it's stuck, in words for the user.
  String? get problem => _problem;
  String? _problem;

  /// Where the user allows what Tailscale waits for.
  Uri? get page => _page;
  Uri? _page;

  /// Where the other devices find this computer.
  Uri? get address => _address;
  Uri? _address;

  List<HostDevice> get devices => _devices?.all ?? const [];
  HostDevices? _devices;

  /// The last device that came in, to say so on the page that shows the code.
  HostDevice? get newcomer => _newcomer;
  HostDevice? _newcomer;

  /// The notes of all the devices, once it's on.
  NoteVault? get vault => _vault;
  NoteVault? _vault;

  HostDoor? _door;
  Tailscale? _tool;
  Timer? _again;
  Future<void>? _working;
  var _attempt = 0;

  /// Whether the app opens by itself, without a window, with the computer.
  bool get startsWithComputer => stows.atlasStartsWithComputer.value;
  Future<void> setStartsWithComputer(bool value) async {
    await background.startWithComputer(value);
    stows.atlasStartsWithComputer.value = value;
    notifyListeners();
  }

  /// What the user checked, and what of it does go to the other devices.
  Set<Share> get chosen => Share.chosen;
  bool shares(Share what) => what.isIn(chosen);

  /// Whether the devices have [what] in common, which can be said before this
  /// computer is the atelier. Nothing is deleted anywhere: each keeps what it
  /// has.
  Future<void> setShare(Share what, bool value) async {
    if (chosen.contains(what) == value) return;
    Share.chosen = value ? {...chosen, what} : chosen.difference({what});
    // a board that is open there is closed, or comes back
    if (what == .boards || what == .teacher) _door?.hangUp();
    notifyListeners();
    if (what == .notes && isOn) AtlasSyncService.instance.start();
  }

  /// Makes this computer the atelier. Safe to call again, to try again.
  Future<void> turnOn() async {
    stows.atlasHosts.value = true;
    await background.stay();
    await _prepare();
  }

  /// Nobody reaches this computer any more. What is on it stays, and so do the
  /// copies on the other devices.
  Future<void> turnOff() async {
    _attempt++;
    stows.atlasHosts.value = false;
    _again?.cancel();
    _tool?.giveUp();
    final door = _door;
    _door = null;
    if (door != null) {
      await _tool?.unserve(door.port);
      await door.close();
    }
    if (startsWithComputer) await setStartsWithComputer(false);
    await background.leave();
    _vault = null;
    _address = _page = null;
    _problem = null;
    _say(.off);
    AtlasSyncService.instance.start();
  }

  /// When the app opens: goes on being the atelier, if it was.
  Future<void> resume() async {
    if (!isOn) return;
    if (!isPossible) return turnOff();
    await background.stay();
    await _prepare();
  }

  void _say(HostState state) {
    _state = state;
    notifyListeners();
  }

  /// Looks again at once: the user has just done something in Tailscale.
  Future<void> look() async {
    if (!isOn) {
      final tool = _find();
      _tailscale = tool == null ? .missing : (await tool.look()).state;
      return notifyListeners();
    }
    if (_state != .ready) await _prepare();
  }

  /// The page where the user signs in to Tailscale, to open in their browser.
  /// Null where Tailscale's own window has to be opened instead.
  Future<Uri?> signInPage() async {
    try {
      return await (_find()?.signInPage() ?? Future.value());
    } on Exception catch (e) {
      _log.info('No page to sign in: $e');
      return null;
    }
  }

  Future<void> _prepare() =>
      _working ??= _reach(_attempt).whenComplete(() => _working = null);

  Future<void> _reach(int attempt) async {
    bool isOver() => attempt != _attempt;
    _again?.cancel();
    if (_state == .off || _state == .stuck) _say(.starting);
    try {
      await _openDoor();
      final tool = _tool = _find();
      final seen = await tool?.look();
      if (isOver()) return;
      _tailscale = seen?.state ?? .missing;
      final name = seen?.name;
      if (tool == null || _tailscale != .ready || name == null) {
        _say(.needsTailscale);
        return _later(const Duration(seconds: 4));
      }
      if (_state == .needsTailscale) _say(.starting);
      final address = await tool.serve(
        _door!.port,
        name: name,
        onPage: (page) {
          if (isOver()) return;
          _page = page;
          _say(.needsHttps);
        },
      );
      if (isOver()) return;
      _page = null;
      if (_state != .ready) _say(.starting);
      _door!.address = _address = address;
      // its certificate is made the first time somebody asks
      if (!await _answers(address, isOver)) {
        if (isOver()) return;
        throw const TailscaleProblem(
          'Tailscale est prêt, mais l’adresse de ce PC ne répond pas encore. '
          'J’essaie de nouveau tout seul.',
        );
      }
      _problem = null;
      _say(.ready);
      // it may be switched off, or change its name
      _later(const Duration(minutes: 5));
    } on TailscaleProblem catch (e) {
      if (isOver()) return;
      _page = e.page;
      _problem = e.message;
      _say(e.page == null ? .stuck : .needsHttps);
      _later(const Duration(seconds: 30));
    } catch (e, st) {
      if (isOver()) return;
      _log.severe('Not reached', e, st);
      _problem = 'Ce PC n’arrive pas à devenir ton atelier.';
      _say(.stuck);
      _later(const Duration(seconds: 30));
    }
  }

  void _later(Duration wait) {
    _again?.cancel();
    _again = Timer(wait, () {
      if (isOn) unawaited(_prepare());
    });
  }

  Future<bool> _answers(Uri address, bool Function() isOver) async {
    final web = _web();
    try {
      for (var i = 0; i < 8 && !isOver(); i++) {
        try {
          final response = await web
              .get(address.replace(path: '/atelier'))
              .timeout(const Duration(seconds: 15));
          if (response.statusCode == 200) return true;
        } on Exception catch (e) {
          _log.info('Not yet: $e');
        }
        await Future<void>.delayed(const Duration(seconds: 2));
      }
      return false;
    } finally {
      web.close();
    }
  }

  Future<void> _openDoor() async {
    if (_door != null) return;
    final folder = await (await _folder()).create(recursive: true);
    final devices = _devices ??= HostDevices(
      File('${folder.path}/appareils.json'),
    );
    final vault = _vault ??= NoteVault(Directory('${folder.path}/notes'));
    final door = HostDoor(
      boards: await BoardEngine.instance.server,
      devices: devices,
      vault: vault,
      onCame: () {
        _newcomer = devices.all.last;
        notifyListeners();
      },
      newLink: newLink,
    );
    await door.open();
    _door = door;
    // the notes of this computer go in the vault too
    AtlasSyncService.instance.start();
  }

  /// The link that authorises one more device, once, for [HostDevices.codeLife].
  /// To show as a QR code. Only when it's [HostState.ready].
  Uri newLink() =>
      _address!.replace(path: '/entrer', fragment: _devices!.newCode());

  void removeDevice(String id) {
    _devices?.remove(id);
    _door?.hangUp();
    notifyListeners();
  }
}
