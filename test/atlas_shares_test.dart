import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart' show ThemeMode;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:saber/atlas/accueil/accueil.dart';
import 'package:saber/atlas/atelier/host/atelier_host.dart';
import 'package:saber/atlas/atelier/host/devices.dart';
import 'package:saber/atlas/atelier/host/host_door.dart';
import 'package:saber/atlas/atelier/host/note_vault.dart';
import 'package:saber/atlas/atelier/host/shares.dart';
import 'package:saber/atlas/cards/card_import.dart';
import 'package:saber/atlas/cards/cards.dart';
import 'package:saber/atlas/engine/board_server.dart';
import 'package:saber/atlas/engine/board_store.dart';
import 'package:saber/atlas/hall/ardoise_hall.dart';
import 'package:saber/data/flavor_config.dart';
import 'package:saber/data/prefs.dart';

import 'utils/test_mock_channel_handlers.dart';

const _host = 'pc.tail.ts.net:10443';
const _calendar = '''
BEGIN:VCALENDAR
BEGIN:VEVENT
UID:1
SUMMARY:Chimie
DTSTART:20270104T080000Z
DTEND:20270104T100000Z
END:VEVENT
END:VCALENDAR
''';

/// The computer's door and a device that comes through it. The settings are
/// those of both: only one of them is a real app here.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setupMockPathProvider();
  FlavorConfig.setup();

  late Directory folder;
  late HostDoor door;
  late Accueil computer, device;
  late BoardServer boards;
  late HttpClient web;
  late String cookie;
  var isOff = false;
  final calendars = MockClient(
    (_) async => http.Response.bytes(utf8.encode(_calendar), 200),
  );
  Accueil open(String name) => Accueil(
    directoryOverride: Directory('${folder.path}/$name'),
    clock: () => DateTime(2027),
    calendarClient: calendars,
  );

  Future<http.Response> ask(http.Request asked) async {
    if (isOff) throw http.ClientException('off');
    final request = await web.openUrl(
      asked.method,
      Uri.parse('http://127.0.0.1:${door.port}').replace(
        path: asked.url.path,
        queryParameters: asked.url.hasQuery ? asked.url.queryParameters : null,
      ),
    );
    request.headers
      ..set('host', _host)
      ..set('cookie', cookie);
    request.add(asked.bodyBytes);
    final response = await request.close();
    return http.Response.bytes(
      await response.expand((part) => part).toList(),
      response.statusCode,
    );
  }

  setUp(() async {
    HttpOverrides.global = null;
    isOff = false;
    folder = Directory.systemTemp.createTempSync('partage');
    stows.atlasServerIsApp.value = true;
    Share.chosen = Share.values.toSet();
    boards = BoardServer(
      store: BoardStore(Directory('${folder.path}/ardoises')),
      asset: (_) async => null,
      preferredPort: 0,
    );
    final devices = HostDevices(File('${folder.path}/appareils.json'));
    door = HostDoor(
      boards: boards,
      devices: devices,
      vault: NoteVault(Directory('${folder.path}/notes')),
      onCame: () {},
      newLink: () => Uri.parse('https://$_host/entrer#x'),
      ports: const [0],
    );
    await door.open();
    door.address = Uri.parse('https://$_host');
    web = HttpClient();
    cookie = devices.enter(devices.newCode(), 'tablette')!.split(';').first;
    final hall = ArdoiseHall.instance, home = Accueil.instance;
    ArdoiseHall.instance = ArdoiseHall(
      client: MockClient(ask),
      readCookie: () async => cookie,
    );
    Accueil.instance = computer = open('pc');
    device = open('tablette');
    addTearDown(() async {
      device.dispose();
      computer.dispose();
      ArdoiseHall.instance = hall;
      Accueil.instance = home;
      stows.atlasServerIsApp.value = false;
      Share.chosen = Share.values.toSet();
      stows.appTheme.value = .system;
      web.close(force: true);
      await door.close();
      await boards.stop();
      folder.deleteSync(recursive: true);
    });
    await ArdoiseHall.instance.refresh();
    await computer.load();
    await device.load();
  });

  List<String> on(Accueil home) => [for (final one in home.todos) one.text];

  test('what there is to do goes both ways', () async {
    computer.addTodo('Du PC');
    final mine = device.addTodo('De la tablette');
    await device.refresh();
    expect(on(device), unorderedEquals(['Du PC', 'De la tablette']));
    expect(on(computer), unorderedEquals(['Du PC', 'De la tablette']));

    device.editTodo(mine, isDone: true);
    await device.refresh();
    expect(computer.todo(mine.id)!.isDone, isTrue);
    computer.deleteTodo(computer.todo(mine.id)!);
    await device.refresh();
    expect(on(device), ['Du PC']);
  });

  test('without the computer it waits, even if the app is closed', () async {
    isOff = true;
    device.addTodo('Plus tard');
    await device.refresh();
    expect(on(computer), isEmpty);
    final again = open('tablette');
    addTearDown(again.dispose);
    isOff = false;
    await again.refresh();
    expect(on(computer), ['Plus tard']);
  });

  test('what is checked again goes at once', () async {
    // the device still believes that it isn't
    Share.chosen = Share.values.toSet()..remove(Share.todo);
    device.addTodo('Reste ici');
    var asked = 0;
    final hall = ArdoiseHall.instance;
    void listen() => asked++;
    hall.addListener(listen);
    addTearDown(() => hall.removeListener(listen));
    await device.refresh();
    expect(asked, greaterThan(0), reason: 'it asks what is shared');
    expect(on(computer), isEmpty);
    Share.chosen = Share.values.toSet();
    await device.refresh();
    expect(on(computer), ['Reste ici']);
  });

  test('what is not checked stays where it is, and nothing goes', () async {
    computer.addTodo('Du PC');
    await device.refresh();
    Share.chosen = Share.values.toSet()..remove(Share.todo);
    computer.addTodo('Secret');
    device.addTodo('À moi');
    await device.refresh();
    expect(on(device), unorderedEquals(['Du PC', 'À moi']));
    expect(on(computer), unorderedEquals(['Du PC', 'Secret']));
    // asked all the same, it's refused
    final refused = await ask(
      http.Request('POST', Uri.parse('https://$_host/accueil/todo'))
        ..body = '{"elements":[]}',
    );
    expect(refused.statusCode, 422);
    expect(refused.body, isNot(contains('Secret')));

    Share.chosen = Share.values.toSet();
    await device.refresh();
    expect(on(device), unorderedEquals(['Du PC', 'À moi', 'Secret']));
    expect(on(computer), unorderedEquals(['Du PC', 'À moi', 'Secret']));
  });

  test(
    'the computer reads the calendars for all, and never gives a link',
    () async {
      await device.addCalendar(
        'École',
        'https://ecole.test/secret.ics',
        'cours',
      );
      await device.refresh();
      expect(computer.calendars.single.name, 'École');
      expect(device.calendars.single.id, computer.calendars.single.id);
      expect(device.events.single.title, 'Chimie');
      final given = await ask(
        http.Request('GET', Uri.parse('https://$_host/accueil/donnees')),
      );
      expect(given.statusCode, 200);
      expect(given.body, contains('Chimie'));
      expect(given.body, isNot(contains('secret')));

      // once apart, each has its own
      Share.chosen = Share.values.toSet()..remove(Share.calendars);
      await device.refresh();
      expect(device.events.single.title, 'Chimie');
      Share.chosen = Share.values.toSet();
      await device.refresh();
      expect(computer.calendars, hasLength(1));

      await device.removeCalendar(device.calendars.single.id);
      expect(device.calendars, isEmpty);
      expect(device.events, isEmpty);
      expect(await computer.forDevices(), containsPair('agendas', isEmpty));
    },
  );

  test('a taste is the latest that was chosen', () async {
    final time = DateTime(2027).millisecondsSinceEpoch;
    Map<String, Object> theme(String value, int changed) => {
      'id': 'r-theme',
      'maj': changed,
      'valeur': value,
    };
    await computer.take(.tastes, [theme('dark', time)]);
    expect(stows.appTheme.value, ThemeMode.dark);
    await computer.take(.tastes, [theme('light', time - 5)]);
    expect(stows.appTheme.value, ThemeMode.dark);
    // unknown to this version, or wrong: left alone
    await computer.take(.tastes, [
      theme('plaid', time + 5),
      {'id': 'r-demain', 'maj': time, 'valeur': 3},
      {'id': '../x', 'maj': time, 'valeur': 3},
      {'maj': 'x'},
    ]);
    expect(stows.appTheme.value, ThemeMode.dark);
    // a clock that is years ahead doesn't win for ever
    await computer.take(.tastes, [theme('light', time * 2)]);
    stows.appTheme.value = .dark;
    final now = await computer.forDevices();
    expect(jsonEncode(now['reglages']), contains('"valeur":"dark"'));
  });

  test('the device hears what is checked', () async {
    boards.store.create('Alcools');
    await ArdoiseHall.instance.refresh();
    expect(ArdoiseHall.instance.boards.single.name, 'Alcools');
    Share.chosen = {Share.notes, Share.teacher, Share.cards};
    final answer = await ask(
      http.Request('GET', Uri.parse('https://$_host/hall/donnees')),
    );
    final json = jsonDecode(answer.body) as Map;
    // the last two need the boards: they wait for them
    expect(json['partage'], ['notes', 'cards', 'teacher']);
    expect(json['ardoises'], isEmpty);
    for (final (path, code) in const [
      ('/notes', 200),
      ('/presence', 422),
      ('/copies/liste', 422),
      ('/claude/sessions', 422),
      ('/soul', 422),
    ]) {
      final response = await ask(
        http.Request('GET', Uri.parse('https://$_host$path')),
      );
      expect(response.statusCode, code, reason: path);
    }
    expect(ArdoiseHall.instance.hasServer, isFalse);
    expect(ArdoiseHall.instance.isJoined, isTrue);
    expect(ArdoiseHall.instance.shares(.notes), isTrue);
  });

  test('the cards and their tries go both ways, and can be changed', () async {
    final before = Cards.instance;
    final pc = Cards.instance = Cards(directory: Directory('${folder.path}/a'));
    var tablet = Cards(directory: Directory('${folder.path}/b'));
    addTearDown(() => Cards.instance = before);
    CardText text(String question, String answer) =>
        (question: question, answer: answer, hint: null);
    List<String> of(Cards cards) => [
      for (final course in cards.courses)
        for (final card in course.cards)
          '${course.name} : ${card.question} ${card.answer}',
    ];

    await pc.add('Chimie', [text('H ?', '1')]);
    await tablet.add('Chimie', [text('C ?', '6'), text('N ?', '8')]);
    await tablet.add('Math', [text('Pi ?', '3')]);
    await tablet.refresh();
    const all = ['Chimie : H ? 1', 'Chimie : C ? 6', 'Chimie : N ? 8'];
    expect(of(pc), unorderedEquals([...all, 'Math : Pi ? 3']));
    expect(of(tablet), unorderedEquals(of(pc)));

    // tried on one, changed on the other
    final card = tablet.courses.first.cards.firstWhere(
      (card) => card.question == 'H ?',
    );
    await tablet.answer(card, isRight: true);
    await tablet.refresh();
    expect(pc.progress(card).level, 1);
    await pc.add('Chimie', [text('N ?', '7')]);
    await pc.remove(pc.called('Math')!, {pc.called('Math')!.cards.single.id});
    // and kept through a restart
    await tablet.refresh();
    tablet = Cards(directory: Directory('${folder.path}/b'));
    await tablet.load();
    expect(of(tablet), contains('Chimie : N ? 7'));
    expect(of(tablet), hasLength(3));
    expect(tablet.progress(card).level, 1);

    // unchecked, each goes on alone
    Share.chosen = Share.values.toSet()..remove(Share.cards);
    await tablet.add('Chimie', [text('O ?', '8')]);
    await tablet.refresh();
    expect(of(pc), hasLength(3));
    final refused = await ask(
      http.Request('POST', Uri.parse('https://$_host/cartes/echange'))
        ..body = '{}',
    );
    expect(refused.statusCode, 422);
    Share.chosen = Share.values.toSet();
    await tablet.refresh();
    expect(of(pc), hasLength(4));
  });

  test('the teacher of the computer stays there if it is not shared', () async {
    final board = boards.store.create('Alcools');
    var calls = 0;
    boards.onSent = (_) => calls++;
    Future<void> send() => ask(
      http.Request('POST', Uri.parse('https://$_host/eleve'))
        ..body = jsonEncode({
          'seance': board.id,
          'cid': 'c',
          'entrees': [
            {'t': 'envoi'},
          ],
        }),
    );
    await send();
    expect(calls, 1);
    Share.chosen = Share.values.toSet()..remove(Share.teacher);
    await send();
    expect(calls, 1);
    expect(boards.phrase, 'Le prof reste sur ton PC');
  });

  test('joining another atelier gives it everything', () async {
    device.addTodo('Avant');
    await device.refresh();
    computer.dispose();
    Accueil.instance = computer = open('autre');
    await computer.load();
    await device.refresh();
    expect(on(computer), isEmpty);
    await device.forgetServer();
    await device.refresh();
    expect(on(computer), ['Avant']);
  });

  test('the choice is kept, before the computer is the atelier too', () async {
    final host = AtelierHost();
    addTearDown(host.dispose);
    var said = 0;
    host.addListener(() => said++);
    expect(host.chosen, Share.values.toSet());
    await host.setShare(.boards, false);
    expect(said, 1);
    expect(host.shares(.boards), isFalse);
    expect(host.shares(.cards), isFalse);
    expect(host.chosen, contains(Share.cards));
    expect(AtelierHost().chosen, host.chosen);
    await host.setShare(.boards, true);
    expect(host.shares(.cards), isTrue);
  });
}
