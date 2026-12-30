import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:saber/atlas/cards/card_import.dart';
import 'package:saber/atlas/cards/cards.dart';
import 'package:saber/atlas/engine/board_server.dart';
import 'package:saber/atlas/engine/board_store.dart';
import 'package:saber/atlas/harness/agent.dart';
import 'package:saber/atlas/harness/backstage.dart';
import 'package:saber/atlas/harness/board_script.dart';
import 'package:saber/atlas/harness/course_files.dart';
import 'package:saber/atlas/harness/model.dart';
import 'package:saber/atlas/harness/provider.dart';
import 'package:saber/atlas/harness/stay_awake.dart';
import 'package:saber/atlas/harness/student.dart';
import 'package:saber/atlas/harness/teacher_guide.dart';
import 'package:saber/atlas/harness/work_log.dart';

/// The teacher of one board, with a conversation of its own: the ideas of a
/// course don't fill the memory of another. It's kept beside the board by the
/// [Mind], and goes on where it was when the board opens again.
class BoardTeacher extends ChangeNotifier {
  new({
    required this.server,
    required this.board,
    required this.backstage,
    required this.student,
    required this.drawing,
    required this.guide,
    required MindMaker mind,
    this.files,
    this.log,
    this.who = '',
    this.where = '',
  }) {
    final course = server.store.courseOf(board).course;
    this.course = course;
    system = [
      guide.text(tools: drawing.list, hasCourse: course != null),
      'Board: « ${_board.name} »'
          '${course == null ? '' : ', course: « $course »'}.',
      student.about(course),
    ].join('\n\n');
    // what isn't of use here isn't sent: it's read with every message
    tools = [
      ..._tools,
      if (course != null) ..._courseTools,
      if (course != null) ?_courseTool,
    ];
    this.mind = mind(
      system: system,
      tools: log?.watch(tools, () => _turn) ?? tools,
      folder: _board.folder,
    );
    this.mind.onNews = (kind, text) {
      if (_turn case final turn?) log?.add(turn, kind, text);
    };
  }

  final BoardServer server;

  /// The id of the board. The board itself is asked for every time: another
  /// one may have taken its place in memory.
  final String board;
  late final String? course;
  final Backstage backstage;
  final Student student;
  final DrawingTools drawing;
  final TeacherGuide guide;
  final CourseFiles? files;
  late final String system;
  late final List<Tool> tools;
  late final Mind mind;

  /// Where the student sees all that it does, and who it is there.
  final WorkLog? log;
  final String who, where;
  WorkTurn? _turn;

  Board get _board => server.store.board(board);
  bool get _isShown => server.store.open?.id == board;

  /// Why it stopped, in words for the student.
  String? get problem => _problem;
  String? _problem;

  /// Where a conversation starts when the student hasn't written anything.
  static const hello =
      'L’élève t’appelle. S’il y a déjà quelque chose au tableau, regarde-le '
      'avec « voir ». Sinon, dis-lui bonjour au tableau en une phrase et '
      'demande-lui ce qu’il veut travailler.';

  Future<void>? _work;

  /// Calls the teacher, who answers what the student sent, or says hello.
  Future<void> call() => _work ??=
      StayAwake.during(
        'Le prof travaille : ${_board.name}',
        _answerAll,
      ).whenComplete(() {
        _work = null;
        notifyListeners();
      });

  bool get isWorking => _work != null;

  void stop() => mind.stop();

  Future<void> _answerAll() async {
    _problem = null;
    notifyListeners();
    try {
      var isFirst = true;
      while (isFirst || _board.isWaiting) {
        isFirst = false;
        _show('regarde');
        final (text, images) = _board.isWaiting
            ? await _readStudent()
            : _sayHello();
        _show('prepare');
        await _answer(text, images);
      }
      _show('attend', mind.isBlind ? _blind : '');
    } on TurnStopped {
      _show('attend');
    } on ProviderRefusal catch (e) {
      _fail(e.message);
    } on BackstageProblem catch (e) {
      _fail('$e');
    }
  }

  (String, List<Uint8List>) _sayHello() {
    _asks = false;
    _aside = null;
    return (hello, const []);
  }

  Future<void> _answer(String text, List<Uint8List> images) async {
    final before = mind.spent;
    final turn = _turn = log?.begin(
      session: board,
      who: who,
      where: where,
      asked: text == hello ? 'Tu appelles le prof.' : text,
      images: images.length,
      stop: stop,
    );
    var answer = '', isStopped = false;
    String? problem;
    try {
      answer = await mind.answer(text, images: images);
    } on TurnStopped {
      isStopped = true;
      rethrow;
    } on ProviderRefusal catch (e) {
      problem = e.message;
      rethrow;
    } catch (e) {
      problem = '$e';
      rethrow;
    } finally {
      _turn = null;
      if (turn != null) {
        unawaited(
          log!.end(
            turn,
            usage: mind.spent - before,
            answer: answer,
            problem: problem,
            isStopped: isStopped,
          ),
        );
      }
    }
  }

  /// Said to the student, who can choose another model.
  static const _blind =
      'Ce modèle ne voit pas les images : réponds-lui au clavier';

  void _fail(String why) {
    _problem = why;
    _show('absent', why.length > 140 ? '${why.substring(0, 139)}…' : why);
  }

  void _show(String state, [String phrase = '']) {
    if (_isShown) server.show(state, phrase);
  }

  // ------------------------------------------------------- what the student did

  BoardScene _scene({bool isLimited = false, List<String> cut = const []}) =>
      BoardScene(
        board: board,
        journal: [..._board.journal, ..._cuts(cut)],
        steps: _board.steps,
        isLimited: isLimited,
      );

  List<Map<String, dynamic>> _cuts(List<String> scripts) => [
    for (final id in scripts)
      {'t': 'coupe', 'id': id, 'n': _board.steps[id]?['n'] ?? 0},
  ];

  static String _writing(Map<dynamic, dynamic> group) {
    final strokes = group['traits'] as int? ?? 0;
    final near = (group['pres'] as List? ?? const []).join(', ');
    return [
      if (group['texte'] case final String text)
        '  • écrit au clavier : « $text »'
      else
        '  • $strokes trait${strokes > 1 ? 's' : ''} à la main (à lire sur '
            'l’image)',
      if (group['calculs'] case final List<dynamic> results)
        ', et la calculatrice lui affiche en vert '
            '${results.map((r) => '« ${r['latex']} ${r['texte']} »').join(', ')}',
      ' — ${Area.fromJson(group['boite'] as Map)}',
      if (near.isNotEmpty) ' — $near',
    ].join();
  }

  /// Whether the student asked something, and the answer that goes before the
  /// steps they haven't seen.
  var _asks = false;
  int? _aside;

  /// What was sent since the last time, with pictures of the handwriting.
  Future<(String, List<Uint8List>)> _readStudent() async {
    final board = _board, journal = board.journal, from = board.read;
    final news = journal.sublist(from);
    final before = journal
        .sublist(0, from)
        .lastIndexWhere((entry) => entry['t'] == 'envoi');
    final since = journal.sublist(before + 1);
    board.read = journal.length;

    final sent = news.lastWhere((e) => e['t'] == 'envoi', orElse: () => {});
    final lines = [
      for (final entry in news)
        if (entry['t'] == 'signal')
          'Signal de ${entry['de']} : ${entry['data']}'
        else if (entry['t'] == 'erreur')
          'Erreur chez l’élève (${entry['de']}) : ${entry['message']}',
    ];
    final ids = {
      for (final entry in since)
        if (entry['t'] == 'trait' || entry['t'] == 'texte') entry['id'],
    };
    final images = <Uint8List>[];
    var groupsSent = false;
    await backstage.use(_scene(isLimited: true), (page) async {
      final groups = await page('decrire', ids.toList()) as List;
      groupsSent = groups.isNotEmpty;
      if (groups.isNotEmpty) {
        lines.addAll(['L’élève t’envoie :', ...groups.map((g) => _writing(g))]);
      } else if (sent.isNotEmpty && !journal.any((e) => e['t'] == 'code')) {
        lines.add(hello);
      } else if (sent.isNotEmpty) {
        lines.add(
          'L’élève appuie sur Envoyer sans rien ajouter : il continue.',
        );
      }
      final areas = <Area>[];
      for (final group in groups) {
        final area = Area.fromJson(group['boite'] as Map);
        final index = areas.indexWhere(
          (other) => other.isNear(area, across: 450, down: 300),
        );
        if (index < 0) {
          areas.add(area);
        } else {
          areas[index] = areas[index].union(area);
        }
      }
      if (areas.isEmpty && sent['vue'] is Map) {
        areas.add(.fromJson(sent['vue'] as Map));
      }
      if (mind.isBlind) {
        if (groups.any((group) => group['texte'] == null)) {
          lines.add(
            'Tu ne vois pas les images : tu ne peux pas lire son écriture à la '
            'main. Dis-le-lui au tableau et demande-lui de répondre au '
            'clavier. Ne devine pas.',
          );
        }
        return;
      }
      final start = areas.length > 3 ? areas.length - 3 : 0;
      for (final area in areas.skip(start)) {
        images.add(
          await page.photograph(area, margin: groups.isEmpty ? 0 : 170),
        );
      }
    });
    // what the student asks in the middle of a lesson is answered at once
    final playing = board.unfinished;
    _asks = groupsSent || news.any((e) => e['t'] == 'signal');
    _aside = _asks && playing.isNotEmpty ? board.read : null;
    if (playing.isNotEmpty) {
      lines.add(
        'Il n’a pas encore tout vu de ${playing.join(', ')} : '
        '${_asks ? 'ta réponse passe avant, puis il reprend.' : 'ce que tu joues viendra après.'}',
      );
    }
    return (lines.join('\n'), images);
  }

  // -------------------------------------------------------------- on the board

  static String _object(dynamic object) {
    final said = object['apercu'] as String? ?? '';
    return '  ${object['id']} ${object['type']} '
        '${Area.fromJson(object as Map)}${said.isEmpty ? '' : '  « $said »'}';
  }

  /// The last ones, and those the teacher gave a name.
  static List<String> _objects(List<dynamic> all, int most) {
    final unnamed = RegExp(r'^s\d+\.\d+$');
    final numbered = [
      for (final o in all)
        if (unnamed.hasMatch(o['id'] as String)) o,
    ];
    final kept = {
      ...numbered.skip(numbered.length > most ? numbered.length - most : 0),
      ...all.where((o) => !unnamed.hasMatch(o['id'] as String)),
    };
    final others = all.length - kept.length;
    return [
      if (others > 0) '  … $others autres',
      for (final object in all)
        if (kept.contains(object)) _object(object),
    ];
  }

  Future<ToolResult> _play(Map<String, dynamic> asked) async {
    final code = asked['code'] as String? ?? '';
    if (code.trim().isEmpty) throw const BoardRefusal('Aucun code reçu.');
    final eaten = eatenBackslashes(code);
    if (eaten.isNotEmpty) {
      throw BoardRefusal(
        'Rien n’est affiché. LaTeX hors gabarit brut (JavaScript mange les '
        '« \\ ») ; écris L`…` :\n  ${eaten.take(6).join('\n  ')}',
      );
    }
    final unseen = _board.unfinished;
    // nobody loses steps they haven't seen without having asked for it
    final cut = asked['coupe'] == true && _asks ? unseen : <String>[];
    var last = 0;
    for (final entry in _board.journal) {
      if (entry['t'] != 'code') continue;
      final number = int.tryParse('${entry['id']}'.substring(1)) ?? 0;
      if (number > last) last = number;
    }
    final id = 's${last + 1}', used = drawing.usedBy(code);
    final entry = <String, dynamic>{
      't': 'code',
      'id': id,
      'v': 2,
      'code': code,
      if (used.isNotEmpty) 'outils': used,
      if (_aside != null && unseen.isNotEmpty && cut.isEmpty)
        'aparte': {'tour': _aside},
    };
    final programme = course == null ? null : student.programme(course!);
    final (result, image) = await backstage.use(_scene(cut: cut), (page) async {
      final result = await page('repeter', {
        ...entry,
        'prog': programme == null
            ? null
            : [
                for (final point in programme.points)
                  {
                    'n': point.number,
                    'texte': point.text,
                    'etoile': point.isStarred,
                  },
              ],
      }) as Map;
      final frame = result['cadre'];
      return (
        result,
        // it shows the layout: a small one is enough. Of a text there's
        // nothing to see that the warnings don't say.
        frame is Map && !mind.isBlind && _hasDrawing(result)
            ? await page.photograph(.fromJson(frame), longest: 900)
            : null,
      );
    });
    if (!_isShown) {
      throw const BoardRefusal(
        'Rien n’est affiché : l’élève vient d’ouvrir une autre Ardoise.',
      );
    }
    if (result['erreur'] case final String error) {
      throw BoardRefusal('Rien n’est affiché à l’élève. Erreur : $error');
    }
    final warnings = result['alertes'] as List;
    final images = [?image];
    if (warnings.isNotEmpty && asked['tel_quel'] != true) {
      return ToolResult(
        [
          'Rien n’est affiché à l’élève, la mise en page a un défaut :',
          ...warnings.map((w) => '  ⚠ $w'),
          'Corrige (place avec { pres: … }, t.page(…), ou sans rien préciser), '
              'ou rejoue avec tel_quel si l’image est bonne.',
        ].join('\n'),
        images: images,
      );
    }
    server.write(_board, [
      ..._cuts(cut),
      {
        ...entry,
        if (entry['aparte'] case final Map<String, Object?> aside)
          'aparte': {...aside, ...?result['depart'] as Map?},
        'decisions': result['decisions'],
        'tailles': result['tailles'],
      },
    ]);
    _show('prepare');
    return ToolResult(
      [
        '$id joué.',
        ...(result['notes'] as List).map((note) => '✓ $note'),
        'Objets :',
        ..._objects(result['objets'] as List, 12),
        if (warnings.isEmpty)
          'Mise en page : rien à signaler.'
        else
          ...warnings.map((w) => '  ⚠ $w'),
        ...(result['conseils'] as List).map((advice) => '  · $advice'),
        if (_board.isWaiting) '⚠ L’élève t’a envoyé quelque chose entre-temps.',
      ].join('\n'),
      images: images,
    );
  }

  static bool _hasDrawing(Map<dynamic, dynamic> played) =>
      (played['alertes'] as List).isNotEmpty ||
      (played['objets'] as List).any(
        (object) => !const {
          'texte', 'formule', 'place', 'étiquette', //
        }.contains(object['type']),
      );

  Future<ToolResult> _look(Map<String, dynamic> asked) {
    final where = '${asked['zone'] ?? ''}'.trim();
    if (where.isEmpty || mind.isBlind) return _describe();
    return backstage.use(_scene(isLimited: where != 'tout'), (page) async {
      final area =
          Area.parse(where) ??
          .fromJson(
            (where == 'tout'
                    ? await page('etendue')
                    : await page('boite', where))
                as Map,
          );
      return ToolResult(
        'Le tableau, $area',
        images: [await page.photograph(area)],
      );
    });
  }

  Future<ToolResult> _describe() =>
      backstage.use(_scene(isLimited: true), (page) async {
        final map = await page('carte') as Map;
        final theirs = map['eleve'] as List;
        return ToolResult(
          [
            'Tes objets visibles :',
            ..._objects(map['claude'] as List, 8),
            'L’élève :',
            if (theirs.isEmpty) '  (rien)',
            for (final group in theirs.skip(
              theirs.length > 8 ? theirs.length - 8 : 0,
            ))
              _writing(group as Map),
          ].join('\n'),
        );
      });

  // ------------------------------------------------------------ what it retains

  String get _course =>
      course ??
      (throw const BoardRefusal(
        'Ce tableau n’est pas dans un cours : l’élève peut le ranger dans un '
        'dossier.',
      ));

  ToolResult _retain(Map<String, dynamic> asked) {
    final where = asked['ou'], text = asked['texte'] as String? ?? '';
    if (where == 'cours') {
      student.addNote(_course, text);
    } else {
      student.addToSoul('$where', text);
    }
    return const ToolResult('Noté.');
  }

  ToolResult _programme(Map<String, dynamic> asked) {
    if (asked['n'] case final num number when number >= 1) {
      return _mark(number.toInt(), asked['etat']);
    }
    final text = asked['contenu'] as String? ?? '';
    final programme = text.trim().isEmpty
        ? student.programme(_course)
        : student.writeProgramme(_course, text);
    if (programme == null) {
      return const ToolResult(
        'Pas encore de programme pour ce cours. Écris-le avec « contenu » : '
        '« # Titre », « ## Chapitre », puis « - [ ] Un point ★ » (★ = tombe '
        'souvent).',
      );
    }
    if (_isShown) server.showProgramme(programme.toJson());
    return ToolResult('$programme');
  }

  ToolResult _mark(int number, Object? to) {
    final state = switch (to) {
      'vu' => PointState.seen,
      'a_voir' => PointState.unseen,
      _ => PointState.mastered,
    };
    final programme = student.markPoint(_course, number, state);
    if (_isShown) {
      server.showProgramme({
        ...programme.toJson(),
        'coche': {'n': number, 'etat': state.mark},
      });
    }
    return ToolResult('n°$number ${state.label}. ${programme.summary}');
  }

  /// A board that isn't in a course has cards of its own.
  Future<ToolResult> _cards(Map<String, dynamic> asked) async {
    final name = course ?? _board.name, cards = Cards.instance;
    await cards.load();
    final given = asked['cartes'];
    if (given is List && given.isNotEmpty) {
      final written = <CardText>[];
      for (final card in given) {
        final question = card is Map ? '${card['q'] ?? ''}'.trim() : '';
        final answer = card is Map ? '${card['r'] ?? ''}'.trim() : '';
        if (question.isEmpty || answer.isEmpty) {
          throw const BoardRefusal('Il faut « q » et « r » à chaque carte.');
        }
        final hint = '${card['indice'] ?? ''}'.trim();
        written.add((
          question: question,
          answer: answer,
          hint: hint.isEmpty ? null : hint,
        ));
      }
      final (:added, :changed) = await cards.add(name, written);
      return ToolResult(
        '$added de plus, $changed corrigées, dans « $name ». L’élève les '
        'trouve dans l’accueil, sous « Cartes » : dis-le-lui.',
      );
    }
    final deck = cards.called(name);
    if (deck == null) return const ToolResult('Pas encore de cartes.');
    // the newest: a long list would be read with every message to come
    final shown = deck.cards.reversed.take(60).toList().reversed;
    return ToolResult(
      [
        if (deck.cards.length > shown.length)
          '${deck.cards.length} cartes, les ${shown.length} dernières :',
        for (final card in shown)
          '${switch (cards.progress(card)) {
            CardProgress(isNew: true) => 'nouvelle',
            CardProgress(level: 0) => 'ratée',
            CardProgress(:final level) => 'sue $level fois',
          }} : ${card.question} → ${card.answer}',
      ].join('\n'),
    );
  }

  /// A page of the course is also put with the pictures of the board.
  Tool? get _courseTool => switch (files?.tool) {
    null => null,
    final tool => Tool(tool.spec, (asked) async {
      final result = await tool.run(asked);
      if (result.images.isEmpty) return result;
      final png = result.images.single as Uint8List;
      final id = BoardStore.idOf('${asked['id']}-p${asked['image']}');
      // the page may change: a picture that was shown doesn't
      final name = '$id-${png.length.toRadixString(16)}.png';
      await (await File('${_board.folder.path}/fichiers/$name')
              .create(recursive: true))
          .writeAsBytes(png, flush: true);
      final size = ByteData.sublistView(png, 16, 24);
      final width = size.getUint32(0), height = size.getUint32(4);
      return ToolResult(
        '${result.text}\nPour la montrer : t.image(\'$name\', '
        '{ w: 640, h: ${(640 * height / width).round()} })',
        images: result.images,
      );
    }),
  };

  static Map<String, Object?> _shape(
    Map<String, Object?> properties, [
    List<String>? required,
  ]) => {'type': 'object', 'properties': properties, 'required': ?required};
  static const _text = {'type': 'string'}, _yes = {'type': 'boolean'};

  // Few tools, in few words: they're read with every message.
  late final _tools = [
    Tool(
      ToolSpec(
        name: 'joue',
        description:
            'Play a script on the board. It is rehearsed first: on an error '
            'nothing is shown. coupe: drop the steps they have not seen, only '
            'if they ask you to. tel_quel: show '
            'in spite of a layout warning, once you saw the picture.',
        parameters: _shape(
          {'code': _text, 'coupe': _yes, 'tel_quel': _yes},
          ['code'],
        ),
      ),
      _play,
    ),
    Tool(
      ToolSpec(
        name: 'voir',
        description:
            'What is on the board, with ids and places. zone: a picture '
            'instead, of « x,y,w,h », an id, or « tout ».',
        parameters: _shape({'zone': _text}),
      ),
      _look,
    ),
    Tool(
      ToolSpec(
        name: 'aide',
        description: 'How to use a drawing tool, or a chapter.',
        parameters: _shape({'sujet': _text}, ['sujet']),
      ),
      (asked) async {
        final about = '${asked['sujet']}'.replaceFirst('t.', '');
        return ToolResult(
          guide.chapters[about] ??
              drawing.manual(about) ??
              'Il y a : ${guide.chapters.keys.join(', ')}, ${drawing.list}',
        );
      },
    ),
    Tool(
      ToolSpec(
        name: 'retiens',
        description:
            'Remember one short thing you really saw about the student. fais: '
            'works for them, evite: bothers them, sait: a fact, cours: a skill '
            'or a mistake in this course.',
        parameters: _shape(
          {
            'ou': {
              ..._text,
              'enum': ['fais', 'evite', 'sait', if (course != null) 'cours'],
            },
            'texte': _text,
          },
          ['ou', 'texte'],
        ),
      ),
      (asked) async => _retain(asked),
    ),
    Tool(
      ToolSpec(
        name: 'cartes',
        description:
            'Revision cards of the student, when they want some. One idea '
            'each, from what they saw or missed; r is a few words, formulas '
            r'between $. The same q again corrects it. Empty: the list, and '
            'what they missed.',
        parameters: _shape({
          'cartes': {
            'type': 'array',
            'items': _shape(
              {'q': _text, 'r': _text, 'indice': _text},
              ['q', 'r'],
            ),
          },
        }),
      ),
      _cards,
    ),
  ];

  late final _courseTools = [
    Tool(
      ToolSpec(
        name: 'programme',
        description:
            'What to know for the exam. n + etat: mark a point. contenu: write '
            'the list (« ## Chapitre », « - [ ] Point ★ »).',
        parameters: _shape({
          'n': {'type': 'integer'},
          'etat': {
            ..._text,
            'enum': ['maitrise', 'vu', 'a_voir'],
          },
          'contenu': _text,
        }),
      ),
      (asked) async => _programme(asked),
    ),
  ];
}
