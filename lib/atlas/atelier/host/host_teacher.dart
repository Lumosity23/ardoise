import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:saber/atlas/engine/board_server.dart';
import 'package:saber/atlas/engine/board_store.dart';
import 'package:saber/atlas/harness/student.dart';
import 'package:saber/atlas/harness/teacher_choice.dart';
import 'package:saber/atlas/harness/teachers.dart';
import 'package:saber/atlas/signs/questions.dart';

/// The teacher of this computer, for the user's other devices: what
/// `atelier/claude.js` answers, whoever the teacher is.
class HostTeacher {
  new(this.boards, {Future<Teachers?> Function()? teachers})
    : _teachers = teachers ?? (() => Teachers.ready);

  final BoardServer boards;
  final Future<Teachers?> Function() _teachers;

  static const _nobody = BoardRefusal(
    'Choisis d’abord ton prof, dans Ardoise sur ton PC.',
  );

  /// Since when a teacher is there, as far as was seen.
  final _since = Expando<int>();

  /// The questions written in the notes, and what became of them.
  final _answers = <String, ({String? text, String? problem})?>{};

  Future<Object?> answer(String what, Map<String, dynamic> body) async {
    final teachers = await _teachers();
    if (teachers == null) throw const BoardRefusal('Le prof n’est pas là.');
    const done = <String, Object?>{};
    switch (what) {
      case 'sessions':
        return {
          'presence': boards.presence,
          'branche': true,
          'connecte': TeacherChoice.current != null,
          'sessions': _sessions(teachers),
        };
      case 'modeles':
        return [
          if (TeacherChoice.current case final choice?)
            {'valeur': 'pc', 'nom': choice.name, 'ancien': false},
        ];
      case 'consignes':
        return [
          {
            'nom': 'Le guide du prof',
            'quand': 'À chaque leçon',
            'texte': teachers.guide.text(
              tools: teachers.drawing.list,
              hasCourse: true,
            ),
          },
        ];
      case 'lancer' || 'relancer':
        if (TeacherChoice.current == null) throw _nobody;
        final board = boards.store.open?.id;
        if (board == null) {
          throw const BoardRefusal('Ouvre d’abord une Ardoise.');
        }
        if (what == 'relancer') await teachers.restart(board);
        unawaited(teachers.call(board)); // the board shows the rest
        return done;
      case 'fermer':
        teachers.leave();
        return done;
      case 'supprimer':
        final board = '${body['cours'] ?? ''}';
        if (!boards.store.exists(board)) {
          throw const BoardRefusal('Cette Ardoise n’existe plus.');
        }
        await teachers.restart(board);
        return done;
      case 'question':
        _ask(body);
        return done;
      case 'reponse':
        final id = '${body['id']}';
        if (!_answers.containsKey(id)) {
          return {
            'etat': 'perdu',
            'texte': 'La question s’est perdue : pose-la encore.',
          };
        }
        return switch (_answers[id]) {
          null => {'etat': 'attend'},
          (text: final text?, problem: _) => {'etat': 'pret', 'texte': text},
          (:final problem, text: _) => {'etat': 'rate', 'texte': problem},
        };
    }
    throw const BoardRefusal('Cet atelier ne sait pas faire ça.');
  }

  /// There is a conversation wherever the teacher left its file.
  List<Map<String, Object?>> _sessions(Teachers teachers) {
    final sessions = <Map<String, Object?>>[];
    for (final id in boards.store.ids) {
      final folder = '${boards.store.root.path}/$id';
      final file = [
        for (final name in const ['prof-claude.json', 'prof.jsonl'])
          if (File('$folder/$name') case final file when file.existsSync())
            file,
      ].firstOrNull;
      final teacher = teachers.of(id);
      if (file == null && teacher == null) continue;
      sessions.add({
        'cours': id,
        'marche': teacher != null,
        'vu': file?.lastModifiedSync().millisecondsSinceEpoch,
        if (teacher != null) ...{
          'modele': teacher.who,
          'depuis': _since[teacher] ??= DateTime.now().millisecondsSinceEpoch,
        },
      });
    }
    return sessions;
  }

  static final _id = RegExp(r'^[\w-]{1,64}$');

  void _ask(Map<String, dynamic> body) {
    final id = '${body['id'] ?? ''}';
    final text = '${body['texte'] ?? ''}'.trim(), image = body['image'];
    if (!_id.hasMatch(id)) throw const BoardRefusal('Question illisible.');
    if (text.isEmpty && image == null) {
      throw const BoardRefusal('La question est vide.');
    }
    final choice = TeacherChoice.current;
    if (choice == null) throw _nobody;
    final note = '${body['note'] ?? ''}';
    final thought = Questions.think(
      choice,
      text: text.length > 4000 ? text.substring(0, 4000) : text,
      image: image is String ? base64Decode(image) : null,
      note: note.length > 300 ? note.substring(0, 300) : note,
    );
    _answers[id] = null;
    unawaited(
      thought.then(
        (answer) => _answers[id] = answer,
        onError: (Object e) => _answers[id] = (
          text: null,
          problem: 'Le prof n’a pas pu répondre.',
        ),
      ),
    );
  }

  /// How the user likes to be taught, read or written.
  Future<Object?> soul(Map<String, dynamic>? body) async {
    final student = (await _teachers())?.student;
    if (student == null) throw const BoardRefusal('Le prof n’est pas là.');
    if (body != null) {
      if (body['version'] != student.soul) {
        throw const BoardRefusal(
          'Le prof vient d’y écrire : relis avant d’enregistrer.',
        );
      }
      student.writeSoul('${body['texte'] ?? ''}');
    }
    return {
      'texte': student.soul,
      'version': student.soul,
      'max': Student.longestSoul,
    };
  }
}
