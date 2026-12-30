import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:saber/atlas/cards/cards.dart';
import 'package:saber/atlas/engine/board_server.dart';
import 'package:saber/atlas/engine/board_store.dart';
import 'package:saber/atlas/harness/agent.dart';
import 'package:saber/atlas/harness/backstage.dart';
import 'package:saber/atlas/harness/board_script.dart';
import 'package:saber/atlas/harness/board_teacher.dart';
import 'package:saber/atlas/harness/course_files.dart';
import 'package:saber/atlas/harness/model.dart';
import 'package:saber/atlas/harness/provider.dart';
import 'package:saber/atlas/harness/student.dart';
import 'package:saber/atlas/harness/teacher_guide.dart';

const _frame = {'x': 0, 'y': 0, 'w': 100, 'h': 50};

/// A page that answers what it's told to.
class _Backstage implements Backstage, BackstagePage {
  var played = <String, Object?>{};
  final scenes = <BoardScene>[];
  final asked = <(String, Object?)>[];

  @override
  Future<T> use<T>(BoardScene scene, Future<T> Function(BackstagePage) work) {
    scenes.add(scene);
    return work(this);
  }

  @override
  Future<Object?> call(String name, [Object? argument]) async {
    asked.add((name, argument));
    return switch (name) {
      'repeter' => {
        'decisions': <Object>[],
        'tailles': <Object>[],
        'notes': <Object>[],
        'conseils': <Object>[],
        'erreur': null,
        'objets': [
          {'id': 's1.1', 'type': 'texte', 'apercu': 'Oui', ..._frame},
        ],
        'alertes': <Object>[],
        'cadre': _frame,
        ...played,
      },
      'decrire' => [
        for (final _ in argument! as List)
          {'traits': 1, 'boite': _frame, 'pres': <Object>[]},
      ],
      'carte' => {'claude': <Object>[], 'eleve': <Object>[]},
      _ => true,
    };
  }

  @override
  Future<void> resize(int width, int height) async {}
  @override
  Future<Uint8List> shoot() async => Uint8List.fromList([1, 2, 3]);
  @override
  Future<void> close() async {}
}

/// Says what it's told to, and keeps what it was sent.
class _Mind {
  final replies = <Map<String, Object?>>[];
  final asked = <Map<String, dynamic>>[];
  var isBlind = false;

  void plays(String code, [Map<String, Object?> more = const {}]) =>
      calls('joue', {'code': code, ...more});
  void calls(String tool, Map<String, Object?> arguments) => replies.add({
    'tool_calls': [
      {
        'index': 0,
        'id': 'c${replies.length}',
        'function': {'name': tool, 'arguments': jsonEncode(arguments)},
      },
    ],
  });
  void says(String text) => replies.add({'content': text});

  late final model = Model(
    ProviderClient(
      const Provider(
        id: 'p',
        title: 'P',
        description: '',
        url: 'https://p.test',
      ),
      pass: () async => const {},
      client: MockClient((request) async {
        asked.add(jsonDecode(request.body) as Map<String, dynamic>);
        if (isBlind && request.body.contains('image_url')) {
          return http.Response(
            '{"error":{"message":"No endpoints that support image input"}}',
            404,
          );
        }
        if (replies.isEmpty) return http.Response('{"error":"fini"}', 400);
        final event = {
          'choices': [
            {'delta': replies.removeAt(0), 'finish_reason': 'stop'},
          ],
        };
        return http.Response.bytes(
          utf8.encode('data: ${jsonEncode(event)}\n\n'),
          200,
        );
      }),
    ),
    'm',
  );
}

void main() {
  final guide = TeacherGuide(
    File('assets/ardoise/GUIDE.md').readAsStringSync(),
  );
  final drawing = DrawingTools({
    for (final file in Directory('assets/ardoise/outils').listSync())
      if (file is File && file.path.endsWith('.js'))
        file.uri.pathSegments.last.replaceAll('.js', ''): file
            .readAsStringSync(),
  });

  late Directory folder;
  late BoardServer server;
  late _Backstage backstage;
  late _Mind mind;
  setUp(() {
    folder = Directory.systemTemp.createTempSync('teacher');
    server = BoardServer(
      store: BoardStore(folder),
      asset: (_) async => null,
      preferredPort: 0,
    );
    backstage = _Backstage();
    mind = _Mind();
  });
  tearDown(() => folder.deleteSync(recursive: true));

  Student student() => Student(Directory('${folder.path}/.eleve'));
  BoardTeacher teacherOf(String board) => BoardTeacher(
    server: server,
    board: board,
    backstage: backstage,
    student: student(),
    drawing: drawing,
    guide: guide,
    files: CourseFiles(course: 'Chimie', documents: () async => []),
    mind: ({required system, required tools, required folder}) => Agent(
      system: system,
      tools: tools,
      model: mind.model,
      file: File('${folder.path}/prof.jsonl'),
      pause: (_) => Duration.zero,
    ),
  );

  Board inCourse(String name) {
    server.store.act({'quoi': 'dossier', 'nom': 'Chimie'});
    final course = (server.store.hall()['dossiers']! as List).first as Map;
    return server.store.create(name, folder: course['id']);
  }

  test('makes cards for the course, and sees what was missed', () async {
    final before = Cards.instance;
    final cards = Cards.instance = Cards(directory: folder);
    addTearDown(() => Cards.instance = before);
    final board = inCourse('Les alcanes');
    final tool = teacherOf(board.id).tools
        .singleWhere((tool) => tool.spec.name == 'cartes');
    expect((await tool.run({})).text, contains('Pas encore de cartes'));
    final made = await tool.run({
      'cartes': [
        {'q': 'CH4 ?', 'r': 'méthane'},
        {'q': 'Alcane ?', 'r': r'$C_nH_{2n+2}$', 'indice': 'saturé'},
      ],
    });
    expect(made.text, contains('2 de plus'));
    expect(cards.courses.single.name, 'Chimie');
    await cards.answer(cards.courses.single.cards.first, isRight: false);
    final seen = (await tool.run({})).text;
    expect(seen, contains('ratée : CH4 ? → méthane'));
    expect(seen, contains('nouvelle : Alcane ?'));
    expect(
      () => tool.run({
        'cartes': [
          {'q': 'Seule ?'},
        ],
      }),
      throwsA(isA<BoardRefusal>()),
    );
  });

  test('plays on the board what went well backstage', () async {
    final board = inCourse('Les alcanes');
    mind
      ..plays('t.molecule("CC")')
      ..says('À toi.');
    final teacher = teacherOf(board.id);
    await teacher.call();
    expect(teacher.problem, isNull);
    final script = board.journal.single;
    expect((script['t'], script['id']), ('code', 's1'));
    expect(
      (script['outils'] as List).map((tool) => (tool as List).first),
      contains('molecule'),
      reason: 'the tool stays with the lesson',
    );
    // a text has nothing to show
    expect(backstage.asked.map((e) => e.$1), isNot(contains('cadrer')));
    expect(File('${board.folder.path}/prof.jsonl').existsSync(), isTrue);
  });

  test('a mistake never reaches the student', () async {
    final board = server.store.create('Un');
    mind
      ..plays(r"t.math('\frac{1}{2}')")
      ..says('…');
    await teacherOf(board.id).call();
    expect(jsonEncode(mind.asked.last), contains('Rien n’est affiché'));

    backstage.played = {'erreur': 'x is not defined'};
    mind
      ..plays('x')
      ..says('…');
    await teacherOf(board.id).call();
    expect(jsonEncode(mind.asked.last), contains('x is not defined'));

    backstage.played = {
      'alertes': ['s1.1 chevauche s1.2'],
    };
    mind
      ..plays('t.ecrire("a")')
      ..says('…');
    await teacherOf(board.id).call();
    expect(board.journal, isEmpty);
    expect(backstage.asked.map((e) => e.$1), contains('cadrer'));

    mind
      ..plays('t.ecrire("a")', {'tel_quel': true})
      ..says('…');
    await teacherOf(board.id).call();
    expect(board.journal, hasLength(1));
  });

  test('« Envoyer » with nothing written: says hello, then goes on', () async {
    final board = server.store.create('Un');
    String asked() => jsonEncode(mind.asked.last['messages'].last);
    board.receive([
      {'t': 'envoi'},
    ]);
    mind.says('…');
    await teacherOf(board.id).call();
    expect(asked(), contains('dis-lui bonjour'));

    server.write(board, [
      {'t': 'code', 'id': 's1', 'code': 't.ecrire("On continue ?")'},
    ]);
    board.receive([
      {'t': 'envoi'},
    ]);
    mind.says('…');
    await teacherOf(board.id).call();
    expect(asked(), contains('il continue'));
    expect(asked(), isNot(contains('dis-lui bonjour')));
  });

  test('steps not seen yet stay, and an answer goes before them', () async {
    final board = server.store.create('Un');
    Future<Map<String, dynamic>> plays(
      List<Map<String, dynamic>> sent, [
      Map<String, Object?> more = const {},
    ]) async {
      board.receive(sent);
      mind
        ..plays('t.ecrire("a")', more)
        ..says('…');
      await teacherOf(board.id).call();
      return board.journal.last;
    }

    final asks = [
      {'t': 'trait', 'id': 'a'},
      {'t': 'envoi'},
    ];
    backstage.played = {
      'depart': {'x': 0, 'y': 300},
    };
    final lesson = await plays([]);
    expect(lesson['id'], 's1');
    expect(lesson, isNot(contains('aparte')));

    // nothing written: it comes after, even if the teacher would drop the rest
    final after = await plays(
      [
        {'t': 'envoi'},
      ],
      {'coupe': true},
    );
    expect(after, isNot(contains('aparte')));
    expect(board.unfinished, ['s1', 's2']);

    // a question: the answer goes before
    final answer = await plays(asks);
    expect(answer['aparte'], {'tour': board.read, 'x': 0, 'y': 300});
    expect(board.unfinished, ['s1', 's2', 's3']);
    expect(jsonEncode(mind.asked), contains('ta réponse passe avant'));

    // asked for: the rest is dropped
    final instead = await plays(
      [
        {'t': 'trait', 'id': 'b'},
        {'t': 'envoi'},
      ],
      {'coupe': true},
    );
    expect(instead, isNot(contains('aparte')));
    expect(board.unfinished, ['s4']);

    // everything was seen: an answer like any other
    board.advance('s4', 1, isDone: true);
    final plain = await plays([
      {'t': 'trait', 'id': 'c'},
      {'t': 'envoi'},
    ]);
    expect(plain, isNot(contains('aparte')));
  });

  test('answers what the student sends, even during its answer', () async {
    final board = server.store.create('Un');
    board.receive([
      {'t': 'trait', 'id': 'a'},
      {'t': 'envoi'},
    ]);
    mind
      ..says('Bien.')
      ..says('Encore mieux.');
    final teacher = teacherOf(board.id);
    final work = teacher.call();
    expect(teacher.call(), work, reason: 'one answer at a time');
    board.receive([
      {'t': 'trait', 'id': 'b'},
      {'t': 'envoi'},
    ]);
    await work;
    expect(board.isWaiting, isFalse);
    expect(board.read, 4);
    final first = mind.asked.first['messages'].last['content'] as List;
    expect(first.first['text'], contains('à la main'));
    expect(first.last['type'], 'image_url');
  });

  test('says why it can’t answer, and nothing is lost', () async {
    final board = server.store.create('Un');
    final teacher = teacherOf(board.id);
    await teacher.call();
    expect(teacher.problem, 'P : fini');
    expect(server.phrase, 'P : fini');
    mind.says('Me voilà.');
    await teacher.call();
    expect(teacher.problem, isNull);
  });

  test('another board was opened: nothing is written on it', () async {
    final first = server.store.create('Un'),
        second = server.store.create('Deux');
    mind
      ..plays('t.ecrire("a")')
      ..says('…');
    await teacherOf(first.id).call();
    expect(server.store.board(first.id).journal, isEmpty);
    expect(server.store.board(second.id).journal, isEmpty);
  });

  test('knows its course, and nothing of the others', () async {
    student()
      ..addToSoul('fais', 'Un schéma d’abord')
      ..addNote('Chimie', 'Confond C=O et C=C')
      ..addNote('Physique', 'Oublie les unités');
    final board = inCourse('Un');
    mind
      ..calls('retiens', {'ou': 'cours', 'texte': 'Sait nommer un alcane'})
      ..says('…');
    await teacherOf(board.id).call();
    final sent = jsonEncode(mind.asked.first);
    expect(sent, contains('Confond C=O'));
    expect(sent, contains('Un schéma d’abord'));
    expect(sent, isNot(contains('unités')));
    expect(student().notes('Chimie'), contains('Sait nommer'));

    // a board that is in no course has no use for the tools of a course
    final alone = teacherOf(server.store.create('Seule').id);
    final names = [for (final tool in alone.tools) tool.spec.name];
    expect(names, contains('joue'));
    expect(names, isNot(anyOf(contains('programme'), contains('cours'))));
  });

  test('what every message costs stays small', () {
    final teacher = teacherOf(inCourse('Un').id);
    final tools = jsonEncode([
      for (final tool in teacher.tools)
        [tool.spec.name, tool.spec.description, tool.spec.parameters],
    ]);
    final tokens = (teacher.system.length + tools.length) ~/ 4;
    printOnFailure('$tokens tokens');
    // ignore: avoid_print
    print(
      'Poids de départ : $tokens tokens '
      '(guide ${teacher.system.length ~/ 4}, '
      'outils ${tools.length ~/ 4})',
    );
    expect(tokens, lessThan(1100));
    expect(
      teacher.system,
      teacherOf(teacher.board).system,
      reason: 'the provider finds it in its cache',
    );
  });

  test('a model that sees no pictures says so instead of guessing', () async {
    final board = server.store.create('Un');
    void sends(String id) => board.receive([
      {'t': 'trait', 'id': id},
      {'t': 'envoi'},
    ]);
    mind.isBlind = true;
    sends('a');
    mind.says('…');
    final teacher = teacherOf(board.id);
    await teacher.call();
    expect(teacher.problem, isNull);
    expect(teacher.mind.isBlind, isTrue);
    expect(server.phrase, contains('clavier'));

    // from now on it knows, and no picture is made for nothing
    backstage.asked.clear();
    sends('b');
    backstage.played = {
      'objets': [
        {'id': 's1.1', 'type': 'figure', ..._frame},
      ],
    };
    mind
      ..plays('t.ecrire("Écris au clavier")')
      ..says('…');
    await teacher.call();
    expect(jsonEncode(mind.asked.last), contains('Tu ne vois pas les images'));
    expect(backstage.asked.map((e) => e.$1), isNot(contains('cadrer')));
  });

  test('a long conversation goes on from its summary', () async {
    final file = File('${folder.path}/prof.jsonl');
    Agent agent() => Agent(
      model: mind.model,
      system: 'Tu es le prof.',
      tools: const [],
      file: file,
      preferred: 50,
    );
    mind
      ..says('x' * 400)
      ..says('On en était aux alcanes.')
      ..says('Oui.');
    await agent().answer('Bonjour');
    final again = agent();
    expect(await again.answer('Et maintenant ?'), 'Oui.');
    final sent = mind.asked.last['messages'] as List;
    expect(sent, hasLength(4));
    expect(sent[1]['content'], contains('alcanes'));
    expect(jsonEncode(sent), isNot(contains('xxxx')));
    expect(File('${file.path}.1').readAsStringSync(), contains('xxxx'));
  });
}
