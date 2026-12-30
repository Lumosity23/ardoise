import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:logging/logging.dart';
import 'package:path_provider/path_provider.dart';
import 'package:saber/atlas/accueil/accueil.dart';
import 'package:saber/atlas/accueil/day_events.dart';
import 'package:saber/atlas/hall/folders.dart';
import 'package:saber/atlas/rappels/bell.dart';
import 'package:saber/atlas/rappels/rappel.dart';
import 'package:saber/data/prefs.dart';
import 'package:workmanager/workmanager.dart';

/// Reminds the user of what's planned when they didn't open the app.
///
/// The messages of the next evenings are left with Android in advance, so
/// they come without a network. Each time the app is used they are written
/// again, and the one of an evening goes away once the app was open then.
/// A few times a day, [wake] asks the user's own server what's new.
class Rappels extends ChangeNotifier {
  @visibleForTesting
  new({
    Bell? bell,
    this._directoryOverride,
    DateTime Function()? clock,
    bool? isPhone,
    this._accueilOverride,
  }) : _bell = bell ?? (Platform.isAndroid ? AndroidBell() : null),
       _isPhoneOverride = isPhone,
       clock = clock ?? DateTime.now;

  static var instance = Rappels();
  static final _log = Logger('Rappels');

  static const _evenings = 30, _trialId = 1, _firstEveningId = 100;
  static const _task = 'ardoise-rappels', _cookieKey = 'ardoiseRappels';

  final Bell? _bell;
  final Directory? _directoryOverride;
  final Accueil? _accueilOverride;
  final bool? _isPhoneOverride;
  final DateTime Function() clock;

  Accueil get _accueil => _accueilOverride ?? Accueil.instance;

  /// Whether this device can ring while the app is closed.
  bool get canRemind => _bell != null;

  /// Null until the user chose: only a phone rings by itself, or every device
  /// would at once.
  bool? _isActive;
  bool get isActive => canRemind && (_isActive ?? false);
  set isActive(bool isActive) {
    _isActive = isActive;
    _changed();
    unawaited(_keepKey());
    if (isActive) unawaited(_ask());
  }

  var _hour = 19;
  int get hour => _hour;
  set hour(int hour) {
    _hour = hour;
    _changed();
  }

  var _kinds = {...RappelKind.values};
  Set<RappelKind> get kinds => _kinds;
  void turn(RappelKind kind, {required bool isOn}) {
    _kinds = isOn ? {..._kinds, kind} : ({..._kinds}..remove(kind));
    _changed();
  }

  /// Whether the system lets messages through, once known.
  bool? isAllowed;

  var _wasAsked = false;
  DateTime? _seen;
  var _names = <String, String>{};

  Timer? _soon, _evening;
  AppLifecycleListener? _lifecycle;

  /// Null as long as there is no screen to measure.
  bool? get _isPhone {
    if (_isPhoneOverride case final isPhone?) return isPhone;
    final view = PlatformDispatcher.instance.views.firstOrNull;
    if (view == null || view.physicalSize.isEmpty) return null;
    return view.physicalSize.shortestSide / view.devicePixelRatio < 600;
  }

  RappelRules get _rules => RappelRules(
    events: _accueil.events,
    todos: _accueil.todos,
    kinds: _kinds,
    hour: _hour,
    nameOf: _nameOf,
  );
  String _nameOf(String title) => _names[title] ?? title;

  /// The next evening that has something to say.
  Rappel? get next {
    final now = clock();
    for (var i = 0; i < _evenings; i++) {
      final day = DateTime(now.year, now.month, now.day + i);
      final rappel = _rules.evening(day);
      if (rappel != null && rappel.at.isAfter(now)) return rappel;
    }
    return null;
  }

  // ------------------------------------------------------------- the app is on

  /// [openDay] shows the day of a message that was touched.
  Future<void> start({required void Function(DateTime day) openDay}) async {
    try {
      await load();
      final bell = _bell;
      if (bell == null) return;
      await bell.prepare(openDay);
      if (await bell.openedBy() case final day?) openDay(day);
      await _accueil.load();
      _accueil.addListener(_replanSoon);
      _lifecycle = AppLifecycleListener(
        onShow: () => unawaited(appShown()),
        onHide: () => unawaited(appHidden()),
      );
      await appShown();
      await _askOnce();
    } catch (e, st) {
      _log.warning('No reminders', e, st);
    }
  }

  /// The user is here: they need no message about what they see.
  Future<void> appShown() async {
    _isActive ??= _isPhone;
    _markSeen();
    await _guard(() async {
      await _bell?.cancel(_trialId);
      final now = clock();
      for (var i = -1; i <= 0; i++) {
        await _bell?.cancel(_idOf(DateTime(now.year, now.month, now.day + i)));
      }
    });
    isAllowed = await _bell?.canRing();
    notifyListeners();
    await _keepKey();
    await replan();
    await _wakeLater();
  }

  Future<void> appHidden() async {
    _markSeen();
    _evening?.cancel();
    _soon?.cancel();
    await replan();
  }

  void _markSeen() {
    final now = clock();
    _seen = now;
    unawaited(_save());
    // the app may stay open until the evening
    _evening?.cancel();
    final evening = _rules.eveningStart(now);
    if (evening.isAfter(now)) {
      _evening = Timer(evening.difference(now), () {
        _markSeen();
        unawaited(replan());
      });
    }
  }

  void _changed() {
    notifyListeners();
    unawaited(_save());
    _replanSoon();
    unawaited(_wakeLater());
  }

  void _replanSoon() {
    if (_soon?.isActive ?? false) return;
    _soon = Timer(const Duration(seconds: 2), () {
      unawaited(replan());
      if (_lifecycle != null) unawaited(_guard(_askOnce));
    });
  }

  /// The phone asks if it may ring when there is a first thing to say.
  Future<void> _askOnce() async {
    if (isActive && !_wasAsked && next != null) await _ask();
  }

  Future<void> _ask() async {
    _wasAsked = true;
    await _save();
    isAllowed = await _bell?.askToRing();
    notifyListeners();
  }

  /// Shows how a message looks, with what is really planned.
  Future<void> tryOut() async {
    await _ask();
    final now = clock();
    await _bell?.ring(
      _trialId,
      Rappel(
        at: now,
        title: next?.title ?? 'Les rappels marchent',
        body: next?.body ?? 'Rien n’est prévu ces jours-ci.',
        day: next?.day ?? now,
      ),
    );
  }

  // ------------------------------------------------------------------ messages

  static int _idOf(DateTime day) =>
      _firstEveningId +
      DateTime.utc(day.year, day.month, day.day).millisecondsSinceEpoch ~/
          Duration.millisecondsPerDay %
          60;

  Future<void>? _planning;
  var _mustPlanAgain = false;

  /// Leaves the messages of the next evenings with the system.
  Future<void> replan() {
    if (_planning case final planning?) {
      _mustPlanAgain = true;
      return planning;
    }
    return _planning = _guard(() async {
      do {
        _mustPlanAgain = false;
        await _plan();
      } while (_mustPlanAgain);
    }).whenComplete(() => _planning = null);
  }

  Future<void> _plan() async {
    if (_bell == null) return;
    _readNames();
    await _planWith(_rules, clock());
  }

  Future<void> _planWith(RappelRules rules, DateTime now) async {
    for (var i = 0; i < _evenings; i++) {
      final day = DateTime(now.year, now.month, now.day + i);
      // one that came already stays until the user has seen it
      if (!DateTime(day.year, day.month, day.day, _hour).isAfter(now)) continue;
      final rappel = isActive && !rules.isSeen(day, _seen)
          ? rules.evening(day)
          : null;
      await (rappel == null
          ? _bell?.cancel(_idOf(day))
          : _bell?.ring(_idOf(day), rappel));
    }
  }

  /// Courses are called as in the app. The folders can't be read while the app
  /// is closed, so the names are kept.
  void _readNames() {
    if (!Folders.instance.isRead) return;
    final names = {
      for (final event in _accueil.events)
        if (event.isFromSchool) event.title: event.name,
    };
    if (mapEquals(names, _names) || names.isEmpty) return;
    _names = names;
    unawaited(_save());
  }

  // -------------------------------------------------------------------- server

  /// What authorises this device is in the web view, out of reach while the
  /// app is closed: a copy goes in the safe of the system.
  Future<void> _keepKey() async {
    if (!Platform.isAndroid) return;
    await _guard(() async {
      final url = stows.ardoiseUrl.value;
      final cookie = url.isEmpty
          ? null
          : await const MethodChannel('ardoise/web')
                .invokeMethod<String>('cookie', {'url': url});
      const safe = FlutterSecureStorage();
      await (cookie == null || !isActive
          ? safe.delete(key: _cookieKey)
          : safe.write(
              key: _cookieKey,
              value: jsonEncode({'url': url, 'cookie': cookie}),
            ));
    });
  }

  Future<void> _wakeLater() async {
    if (!Platform.isAndroid) return;
    await _guard(() async {
      if (!isActive) return Workmanager().cancelByUniqueName(_task);
      await Workmanager().initialize(wakeRappels);
      await Workmanager().registerPeriodicTask(
        _task,
        _task,
        frequency: const Duration(hours: 1),
        constraints: Constraints(networkType: .connected),
        existingWorkPolicy: .keep,
      );
    });
  }

  /// Whether what is new now could still change a message.
  static bool isWorthWaking(DateTime now, int hour) =>
      now.hour >= 6 && now.hour < 12 || now.hour >= hour - 3 && now.hour < hour;

  /// While the app is closed: asks the server what's new. Here nothing of the
  /// app is written, as it may start at any time.
  Future<void> wake({http.Client? client, Map<String, String>? key}) async {
    await load();
    final now = clock();
    if (!isActive || !isWorthWaking(now, _hour)) return;
    await _bell?.prepare();
    await _accueil.load();
    var events = _accueil.events;
    final todos = {for (final todo in _accueil.todos) todo.id: todo};
    key ??= await _readKey();
    if (key case {'url': final url, 'cookie': final cookie}) {
      final web = client ?? http.Client();
      Future<dynamic> ask(String path) async {
        final response = await web
            .get(
              Uri.parse(url).replace(path: path),
              headers: {'cookie': cookie, 'x-ardoise': '1'},
            )
            .timeout(const Duration(seconds: 20));
        if (response.statusCode != 200) {
          throw http.ClientException('${response.statusCode}');
        }
        return jsonDecode(utf8.decode(response.bodyBytes));
      }

      try {
        final json = await ask('/accueil/donnees');
        events = [
          for (final event in json['evenements'] as List) .fromJson(event),
        ];
        for (final item in json['todo'] as List) {
          final todo = Todo.fromJson(item);
          final mine = todos[todo.id];
          if (mine == null && _accueil.knowsTodo(todo.id)) continue; // removed
          if (mine != null && mine.changed >= todo.changed) continue;
          todo.isDeleted ? todos.remove(todo.id) : todos[todo.id] = todo;
        }
      } catch (e) {
        _log.info('Nothing new, the server is away: $e');
      }
    }

    final rules = RappelRules(
      events: events,
      todos: [...todos.values],
      kinds: _kinds,
      hour: _hour,
      nameOf: _nameOf,
    );
    await _planWith(rules, now);
  }

  Future<Map<String, String>?> _readKey() async {
    final kept = await const FlutterSecureStorage().read(key: _cookieKey);
    return kept == null ? null : (jsonDecode(kept) as Map).cast();
  }

  // ---------------------------------------------------------------------- disk

  /// The app alone writes it, never [wake].
  Future<File> _file(String name) async {
    final directory =
        _directoryOverride ??
        Directory('${(await getApplicationSupportDirectory()).path}/ardoise');
    await directory.create(recursive: true);
    return File('${directory.path}/$name.json');
  }

  Future<void>? _loading;
  Future<void> load() => _loading ??= _load();

  Future<void> _load() async {
    await _guard(() async {
      final file = await _file('rappels');
      if (!file.existsSync()) return;
      final json = jsonDecode(await file.readAsString());
      _isActive = json['actif'] as bool?;
      _hour = json['heure'] as int;
      _kinds = {
        for (final kind in RappelKind.values)
          if (!(json['sans'] as List).contains(kind.id)) kind,
      };
      _wasAsked = json['demande'] == true;
      _seen = switch (json['vu']) {
        final int seen => .fromMillisecondsSinceEpoch(seen),
        _ => null,
      };
      _names = (json['noms'] as Map).cast();
    });
    notifyListeners();
  }

  Future<void> _save() => _write(
    'rappels',
    () => {
      'actif': _isActive,
      'heure': _hour,
      'sans': [
        for (final kind in RappelKind.values)
          if (!_kinds.contains(kind)) kind.id,
      ],
      'demande': _wasAsked,
      'vu': _seen?.millisecondsSinceEpoch,
      'noms': _names,
    },
  );

  Future<void> _writing = Future.value();

  @visibleForTesting
  Future<void> get saved => _writing;
  Future<void> _write(String name, Map<String, Object?> Function() json) =>
      _writing = _writing.then(
        (_) => _guard(() async {
          final file = await _file(name);
          final next = File('${file.path}.part');
          await next.writeAsString(jsonEncode(json()), flush: true);
          await next.rename(file.path);
        }),
      );

  /// Reminders are a help: when they fail, the app goes on.
  Future<void> _guard(Future<void> Function() what) async {
    try {
      await what();
    } catch (e, st) {
      _log.warning('Reminders', e, st);
    }
  }

  @override
  void dispose() {
    _soon?.cancel();
    _evening?.cancel();
    _lifecycle?.dispose();
    _accueil.removeListener(_replanSoon);
    super.dispose();
  }
}

@pragma('vm:entry-point')
void wakeRappels() => Workmanager().executeTask((_, _) async {
  await Rappels.instance.wake();
  return true;
});
