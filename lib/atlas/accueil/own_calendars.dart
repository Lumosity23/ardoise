import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:logging/logging.dart';
import 'package:saber/atlas/accueil/accueil.dart';
import 'package:saber/atlas/accueil/ics.dart';
import 'package:saber/atlas/hall/ardoise_hall.dart';

class _Calendar {
  new({
    required this.id,
    required this.name,
    required this.link,
    required this.kind,
  });

  factory fromJson(dynamic json) =>
      _Calendar(
          id: json['id'] as String,
          name: json['nom'] as String,
          link: Uri.parse(json['url'] as String),
          kind: json['sorte'] as String,
        )
        ..asked = json['vu'] as int? ?? 0
        ..read = json['bon'] as int?
        ..problem = json['souci'] as String?
        ..sharedAs = json['partage'] as String?
        ..events = [
          for (final event in json['l'] as List? ?? const [])
            CalendarEvent.fromJson(event),
        ];

  final String id, name, kind;
  final Uri link;

  /// When it was last asked for, and when it last answered.
  var asked = 0;
  int? read;
  String? problem;
  var events = const <CalendarEvent>[];

  /// Its id on the server that reads it too.
  String? sharedAs;

  Map<String, Object?> toJson() => {
    'id': id,
    'nom': name,
    'url': '$link',
    'sorte': kind,
    'vu': asked,
    'bon': read,
    'souci': problem,
    'partage': ?sharedAs,
    'l': events,
  };
}

/// The calendars this device reads by itself, for those who have no server.
///
/// A link opens the whole calendar to whoever has it: it's kept in a file of
/// its own, never shown again, and never written in a log.
class OwnCalendars {
  new(this._directory, {required this.clock, http.Client? client})
    : _client = client ?? http.Client();

  static final _log = Logger('OwnCalendars');
  static const _maximum = 12, _maxBytes = 20000000, _maxEvents = 4000;
  static const _patience = Duration(seconds: 20);

  final Future<Directory> Function() _directory;
  final DateTime Function() clock;
  final http.Client _client;

  var _calendars = <_Calendar>[];
  Future<void>? _loading;

  List<CalendarEvent> get events => [
    for (final calendar in _calendars) ...calendar.events,
  ];

  /// Without those the server reads too, if [withoutShared].
  Iterable<CalendarEvent> eventsHere(bool withoutShared) => [
    for (final calendar in _calendars)
      if (!withoutShared || calendar.sharedAs == null) ...calendar.events,
  ];

  bool isShared(String id) => _calendars.any(
    (calendar) => calendar.id == id && calendar.sharedAs != null,
  );

  /// Those the server doesn't have, and what to tell it.
  List<({String id, Map<String, String> body})> get unshared => [
    for (final calendar in _calendars)
      if (calendar.sharedAs == null)
        (
          id: calendar.id,
          body: {
            'nom': calendar.name,
            'url': '${calendar.link}',
            'sorte': calendar.kind,
          },
        ),
  ];

  Future<void> setShared(String id, String there) async {
    for (final calendar in _calendars) {
      if (calendar.id == id) calendar.sharedAs = there;
    }
    await _save();
  }

  /// The server is another one.
  Future<void> forgetShares() async {
    await load();
    for (final calendar in _calendars) calendar.sharedAs = null;
    await _save();
  }

  /// The user took it off the server, under the id [there].
  Future<void> removeShared(String there) async {
    final kept = [
      for (final calendar in _calendars)
        if (calendar.sharedAs != there) calendar,
    ];
    if (kept.length == _calendars.length) return;
    _calendars = kept;
    await _save();
  }

  /// The one that is read from [link].
  String? idOf(String link) {
    final uri = _linkOf(link);
    return _calendars.where((one) => one.link == uri).firstOrNull?.id;
  }

  List<CalendarSource> get sources => [
    for (final calendar in _calendars)
      (
        id: calendar.id,
        name: calendar.name,
        kind: calendar.kind,
        host: calendar.link.host,
        lastRead: switch (calendar.read) {
          final time? => .fromMillisecondsSinceEpoch(time),
          null => null,
        },
        problem: calendar.problem,
        count: calendar.events.length,
      ),
  ];

  bool has(String id) => _calendars.any((calendar) => calendar.id == id);

  Future<File> get _file async =>
      File('${(await _directory()).path}/agendas.json');

  Future<void> load() => _loading ??= _load();

  Future<void> _load() async {
    try {
      final file = await _file;
      if (!file.existsSync()) return;
      _calendars = [
        for (final json in jsonDecode(await file.readAsString()) as List)
          _Calendar.fromJson(json),
      ];
    } catch (e) {
      _log.warning('Calendars not read: ${e.runtimeType}');
    }
  }

  Future<void> _saving = Future.value();

  Future<void> _save() => _saving = _saving.then((_) async {
    try {
      final file = await _file;
      final next = File('${file.path}.part');
      await next.writeAsString(jsonEncode(_calendars), flush: true);
      await next.rename(file.path);
    } catch (e) {
      _log.warning('Calendars not kept: ${e.runtimeType}');
    }
  });

  /// Reads those that weren't for half an hour, or all of them. One that
  /// doesn't answer keeps what it said. Never throws.
  Future<void> refresh({bool fresh = false, bool withoutShared = false}) async {
    await load();
    final now = clock().millisecondsSinceEpoch;
    final old = [
      for (final calendar in _calendars)
        if (fresh || now - calendar.asked > 30 * 60000)
          if (!withoutShared || calendar.sharedAs == null) calendar,
    ];
    if (old.isEmpty) return;
    await Future.wait([
      for (final calendar in old)
        () async {
          calendar.asked = now;
          try {
            calendar
              ..events = await _read(calendar)
              ..read = now
              ..problem = null;
          } on ArdoiseException catch (e) {
            calendar.problem = e.message;
          }
        }(),
    ]);
    await _save();
  }

  /// Throws an [ArdoiseException] that says why, if it can't be read.
  Future<void> add(String name, String link, String kind) async {
    await load();
    if (_calendars.length >= _maximum) {
      throw const ArdoiseException('Douze agendas, c’est le maximum.');
    }
    final uri = _linkOf(link);
    if (_calendars.any((calendar) => calendar.link == uri)) {
      throw const ArdoiseException('Cet agenda est déjà là.');
    }
    final now = clock().millisecondsSinceEpoch;
    final random = Random.secure();
    final calendar = _Calendar(
      id: 'ici-${[for (var i = 0; i < 12; i++) random.nextInt(16).toRadixString(16)].join()}',
      name: name.trim().isEmpty ? 'Agenda' : name.trim(),
      link: uri,
      kind: kind,
    );
    calendar
      ..events = await _read(calendar)
      ..asked = now
      ..read = now;
    _calendars = [..._calendars, calendar];
    await _save();
  }

  Future<void> remove(String id) async {
    _calendars = [
      for (final calendar in _calendars)
        if (calendar.id != id) calendar,
    ];
    await _save();
  }

  static Uri _linkOf(String text) {
    final uri = Uri.tryParse(
      text.trim().replaceFirst(
        RegExp('^(webcals?|http):', caseSensitive: false),
        'https:',
      ),
    );
    if (uri == null || !uri.isScheme('https') || !uri.host.contains('.')) {
      throw const ArdoiseException(
        'Ce n’est pas un lien. Il commence par https ou webcal.',
      );
    }
    return uri;
  }

  Future<List<CalendarEvent>> _read(_Calendar calendar) async {
    final String text;
    try {
      text = await _fetch(calendar.link).timeout(_patience);
    } on ArdoiseException {
      rethrow;
    } on TimeoutException {
      throw const ArdoiseException('Ce lien ne répond pas.');
    } on SocketException {
      throw const ArdoiseException('Ce lien ne répond pas. Tu as internet ?');
    } catch (e) {
      // its text would have the link
      _log.info('Calendar not fetched: ${e.runtimeType}');
      throw const ArdoiseException('Ce lien ne répond pas.');
    }
    final now = clock(), kind = calendar.kind;
    try {
      return await _parse(text, now, kind);
    } on NotACalendar {
      throw const ArdoiseException(
        'Ce lien ne donne pas un agenda. Il faut le lien « iCal » (ou ICS).',
      );
    } catch (e) {
      _log.warning('Calendar not read: ${e.runtimeType}');
      throw const ArdoiseException('Je n’arrive pas à lire cet agenda.');
    }
  }

  /// Away from the screen: a year of courses is long to read.
  static Future<List<CalendarEvent>> _parse(
    String text,
    DateTime now,
    String kind,
  ) => Isolate.run(
    () => readIcs(
      text,
      from: now.subtract(const Duration(days: 30)),
      to: now.add(const Duration(days: 200)),
      kind: kind,
    ).take(_maxEvents).toList(),
  );

  Future<String> _fetch(Uri link) async {
    var uri = link;
    for (var turn = 0; turn < 5; turn++) {
      final request = http.Request('GET', uri)
        ..followRedirects = false
        ..headers['accept'] = 'text/calendar, */*';
      final response = await _client.send(request);
      final next = response.headers['location'];
      if (response.statusCode ~/ 100 == 3 && next != null) {
        unawaited(response.stream.drain<void>().catchError((_) {}));
        uri = _linkOf('${uri.resolve(next)}'); // still https
        continue;
      }
      if (response.statusCode != 200) {
        unawaited(response.stream.drain<void>().catchError((_) {}));
        throw ArdoiseException(switch (response.statusCode) {
          401 || 403 => 'Cet agenda est privé : il faut son adresse secrète.',
          404 || 410 =>
            'Cet agenda est introuvable. S’il est privé, il faut son adresse '
                'secrète.',
          final code => 'L’agenda répond $code.',
        });
      }
      final bytes = BytesBuilder(copy: false);
      await for (final chunk in response.stream) {
        bytes.add(chunk);
        if (bytes.length > _maxBytes) {
          throw const ArdoiseException('Cet agenda est trop gros.');
        }
      }
      return utf8.decode(bytes.takeBytes(), allowMalformed: true);
    }
    throw const ArdoiseException('Ce lien tourne en rond.');
  }
}
