import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:saber/atlas/accueil/accueil.dart';
import 'package:saber/atlas/rappels/bell.dart';
import 'package:saber/atlas/rappels/rappel.dart';
import 'package:saber/atlas/rappels/rappels.dart';
import 'package:saber/data/flavor_config.dart';

import 'utils/test_mock_channel_handlers.dart';

/// Keeps the messages like Android does.
class _Bell extends Bell {
  final waiting = <int, Rappel>{};
  void Function(DateTime day)? onTap;
  DateTime? opened;
  var asked = 0;

  List<Rappel> get inOrder =>
      [...waiting.values]..sort((a, b) => a.at.compareTo(b.at));

  @override
  Future<void> prepare([void Function(DateTime day)? onTap]) async =>
      this.onTap = onTap;
  @override
  Future<DateTime?> openedBy() async => opened;
  @override
  Future<bool> askToRing() async => ++asked > 0;
  @override
  Future<bool> canRing() async => true;
  @override
  Future<void> ring(int id, Rappel rappel) async => waiting[id] = rappel;
  @override
  Future<void> cancel(int id) async => waiting.remove(id);
}

Map<String, Object?> _event(
  String kind,
  String title,
  DateTime start, [
  int hours = 2,
]) => {
  'id': '$title $start',
  'titre': title,
  'lieu': 'A12',
  'debut': start.millisecondsSinceEpoch,
  'fin': start.add(Duration(hours: hours)).millisecondsSinceEpoch,
  'jour': false,
  'genre': kind,
};

Map<String, Object?> _todo(
  String id,
  String text,
  String? due, {
  bool isDone = false,
  bool isDeleted = false,
  int changed = 1,
}) => {
  'id': id,
  'maj': changed,
  'texte': text,
  'fait': isDone,
  'efface': isDeleted,
  'pour': ?due,
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setupMockPathProvider();
  setupMockFlutterSecureStorage();
  FlavorConfig.setup();

  // a Monday
  final monday = DateTime(2027, 2, 1);
  DateTime at(int day, [int hour = 0, int minute = 0]) =>
      DateTime(2027, 2, 1 + day, hour, minute);

  RappelRules rules(
    List<Map<String, Object?>> events, {
    List<Map<String, Object?>> todos = const [],
    Set<RappelKind>? kinds,
  }) => RappelRules(
    events: [for (final event in events) .fromJson(event)],
    todos: [for (final todo in todos) .fromJson(todo)],
    kinds: kinds ?? {...RappelKind.values},
    nameOf: (title) => title == 'Electromagn. 2' ? 'Électromagnétisme' : title,
  );

  group('an evening', () {
    test('with nothing planned is silent', () {
      expect(rules([]).evening(monday), null);
      final others = [
        _event('autre', 'Dentiste', at(1, 9)),
        _event('anniversaire', 'Zoé', at(1)),
        _event('cours', 'Chimie', at(2, 9)),
        _event('cours', 'Physique', at(0, 9)),
      ];
      final todos = [
        _todo('a', 'Fait', '2027-02-02', isDone: true),
        _todo('b', 'Sans date', null),
        _todo('c', 'Plus tard', '2027-02-09'),
      ];
      expect(rules(others, todos: todos).evening(monday), null);
    });

    test('says all there is, once', () {
      final rappel = rules(
        [
          _event('exercices', 'Electromagn. 2', at(1, 10, 30)),
          _event('labo', 'Chimie', at(1, 8, 30)),
          _event('labo', 'Physique', at(2, 13)),
          _event('examen', 'Dessin', at(7, 13, 30)),
        ],
        todos: [
          _todo('a', 'Rendre le rapport', '2027-02-02'),
          _todo('b', 'Imprimer', '2027-02-01'),
        ],
      ).evening(monday)!;
      expect(rappel.at, at(0, 19));
      expect(rappel.day, at(1));
      expect(rappel.title, 'Demain : 2 séances, dès 8:30');
      expect(rappel.body.split('\n'), [
        '8:30 · Labo · Chimie · A12',
        '10:30 · Exercices · Électromagnétisme · A12',
        'Après-demain : Labo · Physique, à préparer',
        'Dans 7 jours : Examen · Dessin',
        'Encore aujourd’hui : Imprimer',
        'Pour demain : Rendre le rapport',
      ]);
    });

    test('before an exam starts with it', () {
      final rappel = rules([_event('examen', 'Chimie', at(1, 13, 30))])
          .evening(monday)!;
      expect(rappel.title, 'Examen demain');
      expect(rappel.body, '13:30 · Examen · Chimie · A12');
    });

    test('with only something for today opens today', () {
      final rappel = rules(
        [],
        todos: [for (var i = 1; i < 7; i++) _todo('$i', 'T$i', '2027-02-01')],
      ).evening(monday)!;
      expect(rappel.day, monday);
      expect(rappel.body, 'Encore aujourd’hui : T1, T2, T3 et 3 autres');
    });

    test('comes back until a thing to do is ticked', () {
      Rappel? on(int day, {bool isDone = false, bool hasClass = false}) =>
          rules(
            [if (hasClass) _event('cours', 'Chimie', at(day + 1, 8))],
            todos: [
              _todo('a', 'Rapport', '2027-02-02', isDone: isDone),
              _todo('b', 'Plus tard', '2027-06-01'),
            ],
          ).evening(at(day));
      expect(on(-1), null);
      expect(on(0)!.body, 'Pour demain : Rapport');
      expect(on(1)!.body, 'Encore aujourd’hui : Rapport');
      expect(on(2)!.title, 'Toujours à faire');
      expect(on(2)!.body, 'En retard : Rapport');
      expect(on(2)!.day, at(1), reason: 'where it can be ticked');
      expect(on(2, isDone: true), null);
      expect(
        [
          for (var day = 0; day < 30; day++)
            if (on(day) != null) day,
        ],
        [0, 1, 2, 3, 4, 5, 6, 7, 8, 15, 22, 29],
        reason: 'each evening for a week, then once a week',
      );
      // on another evening it's only added to what there is
      final other = on(11, hasClass: true)!;
      expect(other.title, 'Demain à 8:00');
      expect(other.body, endsWith('En retard : Rapport'));
    });

    test('leaves out what the user turned off', () {
      final events = [
        _event('cours', 'Chimie', at(1, 8)),
        _event('labo', 'Physique', at(1, 10)),
        _event('examen', 'Dessin', at(1, 13)),
      ];
      List<String>? lines(Set<RappelKind> kinds) =>
          rules(events, kinds: kinds).evening(monday)?.body.split('\n');
      expect(lines({}), null);
      expect(lines({.exams}), ['13:00 · Examen · Dessin · A12']);
      expect(lines({.prepare}), ['10:00 · Labo · Physique · A12']);
      expect(lines({.sessions}), hasLength(2));
    });
  });

  group('on the phone', () {
    late Directory directory;
    late _Bell bell;
    late DateTime now;
    late Map<String, Object?> home;
    setUp(() {
      directory = Directory.systemTemp.createTempSync('rappels');
      bell = _Bell();
      now = at(0, 9);
      home = {
        'evenements': [
          for (var day = 1; day < 5; day++)
            _event('cours', 'Chimie', at(day, 8 + day)),
        ],
        'agendas': <Object?>[],
        'todo': <Object?>[],
        'blocs': <Object?>[],
      };
    });
    tearDown(() => directory.deleteSync(recursive: true));

    /// What the app received before it was closed.
    void keep({List<Object?> todos = const []}) =>
        File('${directory.path}/accueil.json').writeAsStringSync(
          jsonEncode({
            'todo': todos,
            'blocs': <Object?>[],
            'aEnvoyer': <Object?>[],
            'recu': home,
          }),
        );
    Rappels phone({bool isPhone = true}) {
      final rappels = Rappels(
        bell: bell,
        directoryOverride: directory,
        clock: () => now,
        isPhone: isPhone,
        accueilOverride: Accueil(
          directoryOverride: directory,
          clock: () => now,
        ),
      );
      addTearDown(rappels.dispose);
      return rappels;
    }

    Future<Rappels> start({bool isPhone = true}) async {
      final rappels = phone(isPhone: isPhone);
      await rappels.start(openDay: (_) {});
      await rappels.saved;
      return rappels;
    }

    Future<List<String>> wake(DateTime time, {bool isOffline = false}) async {
      now = time;
      final asked = <String>[];
      final rappels = phone();
      await rappels.wake(
        key: {'url': 'https://example.com', 'cookie': 'c=1'},
        client: MockClient((request) async {
          if (isOffline) throw http.ClientException('offline');
          asked.add(request.url.path);
          expect(request.headers['cookie'], 'c=1');
          return http.Response.bytes(utf8.encode(jsonEncode(home)), 200);
        }),
      );
      await rappels.saved;
      return asked;
    }

    test('the next evenings wait, and one ends once the app is open', () async {
      keep();
      await start();
      expect(bell.asked, 1);
      expect(
        [for (final rappel in bell.inOrder) rappel.at],
        [for (var day = 0; day < 4; day++) at(day, 19)],
      );

      now = at(0, 16); // too early to know what the evening will be
      await start();
      expect(bell.asked, 1, reason: 'only asked once');
      expect(bell.inOrder.first.at, at(0, 19));

      now = at(0, 17, 30);
      await start();
      expect(bell.inOrder.first.at, at(1, 19));

      // it came, nobody saw it: the app closed doesn't take it away
      await wake(at(1, 19, 30));
      await wake(at(2, 8));
      expect(bell.inOrder.first.at, at(1, 19));
      now = at(2, 9);
      await start();
      expect(bell.inOrder.first.at, at(2, 19));
    });

    test('a tablet is silent until the user wants it', () async {
      keep();
      final rappels = await start(isPhone: false);
      expect(rappels.isActive, false);
      expect(bell.waiting, isEmpty);
      expect(bell.asked, 0);

      rappels.isActive = true;
      await rappels.replan();
      await rappels.saved;
      expect(bell.waiting, hasLength(4));
      expect((await start(isPhone: false)).isActive, true, reason: 'kept');
    });

    test('settings are kept, and change what waits', () async {
      keep();
      final rappels = await start();
      rappels.hour = 21;
      rappels.turn(.exams, isOn: false);
      await rappels.replan();
      await rappels.saved;
      expect(bell.inOrder.first.at, at(0, 21));
      final again = await start();
      expect(again.hour, 21);
      expect(again.kinds, isNot(contains(RappelKind.exams)));
      again.turn(.sessions, isOn: false);
      await again.replan();
      expect(bell.waiting, isEmpty);
    });

    test(
      'while closed, it learns what is new and writes nothing of the app',
      () async {
        keep(
          todos: [
            _todo('gone', 'Retirée ici', '2027-02-02', isDeleted: true),
            _todo('mine', 'Changée ici', '2027-02-02', changed: 5),
          ],
        );
        await start();
        final before = File('${directory.path}/accueil.json')
            .readAsStringSync();

        home['evenements'] = [_event('labo', 'Physique', at(1, 13))];
        home['todo'] = [
          _todo('gone', 'Retirée ici', '2027-02-02'),
          _todo('mine', 'Vieille version', '2027-02-02'),
          _todo('new', 'Écrite sur le PC', '2027-02-02'),
        ];
        expect(await wake(at(0, 14)), isEmpty, reason: 'not worth it');
        expect(await wake(at(0, 17)), ['/accueil/donnees']);
        final rappel = bell.inOrder.first;
        expect(rappel.body, contains('Labo · Physique'));
        expect(rappel.body, contains('Changée ici, Écrite sur le PC'));
        expect(rappel.body, isNot(contains('Retirée')));
        expect(
          File('${directory.path}/accueil.json').readAsStringSync(),
          before,
        );
      },
    );

    test('without a network, what is kept is enough', () async {
      keep();
      await start();
      bell.waiting.clear();
      await wake(at(1, 8), isOffline: true);
      expect(bell.inOrder.first.at, at(1, 19));
    });
  });
}
