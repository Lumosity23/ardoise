import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:saber/atlas/engine/board_engine.dart';
import 'package:saber/atlas/engine/board_server.dart';
import 'package:saber/atlas/engine/board_store.dart';
import 'package:saber/atlas/harness/backstage.dart';
import 'package:saber/atlas/harness/board_script.dart';
import 'package:saber/atlas/harness/board_teacher.dart';
import 'package:saber/atlas/harness/claude_code.dart';
import 'package:saber/atlas/harness/course_documents.dart';
import 'package:saber/atlas/harness/course_files.dart';
import 'package:saber/atlas/harness/hidden_page.dart';
import 'package:saber/atlas/harness/model.dart';
import 'package:saber/atlas/harness/student.dart';
import 'package:saber/atlas/harness/teacher_choice.dart';
import 'package:saber/atlas/harness/teacher_guide.dart';
import 'package:saber/atlas/harness/work_log.dart';
import 'package:saber/data/prefs.dart';

/// The teachers of the boards kept on this device: one for each board, who
/// comes when the student sends something or calls.
class Teachers extends ChangeNotifier {
  new({
    required this.server,
    required this.backstage,
    required this.student,
    required this.drawing,
    required this.guide,
    this.open,
  }) {
    server
      ..isCallable = true
      ..programmeOf = _programmeOf
      ..onOpened = ((_) => _leave())
      ..onSent = ((board) {
        if (TeacherChoice.current != null && stows.atlasTeacherAnswers.value) {
          unawaited(call(board.id));
        } else if (TeacherChoice.current != null) {
          server.show('absent', 'Appelle-le quand tu veux une réponse');
        }
      });
    stows.atlasTeacher.addListener(_onChoice);
  }

  final BoardServer server;
  final Backstage backstage;
  final Student student;
  final DrawingTools drawing;
  final TeacherGuide guide;

  /// Another way to a model, for the tests.
  final Model Function(TeacherChoice choice)? open;

  static Teachers? instance;

  /// Has the teachers come when the boards are first needed.
  static void prepare() =>
      BoardEngine.onStart = (server, engine) => _coming = _come(server, engine);

  static Future<void>? _coming;

  /// Once the boards are there.
  static Future<Teachers?> get ready async {
    await BoardEngine.instance.server;
    await _coming;
    return instance;
  }

  static Future<void> _come(BoardServer server, BoardEngine engine) async {
    // said at once, for a board that opens before the rest is read
    server.isCallable = true;
    const folder = 'assets/ardoise/outils/';
    final manifest = await AssetManifest.loadFromAssetBundle(rootBundle);
    final tools = {
      for (final path in manifest.listAssets())
        if (path.startsWith(folder) &&
            path.endsWith('.js') &&
            !path.substring(folder.length).contains('/'))
          path.substring(folder.length, path.length - '.js'.length):
              await rootBundle.loadString(path),
    };
    final support = await getApplicationSupportDirectory();
    instance = Teachers(
      server: server,
      backstage: HiddenPage(() => engine.backstage),
      student: Student(Directory('${support.path}/eleve')),
      drawing: DrawingTools(tools),
      guide: TeacherGuide(
        await rootBundle.loadString('assets/ardoise/GUIDE.md'),
      ),
    );
  }

  BoardTeacher? _teacher;

  /// The one of the board on the screen, if they were called.
  BoardTeacher? of(String board) => _teacher?.board == board ? _teacher : null;

  Map<String, Object?>? _programmeOf(Board board) =>
      switch (server.store.courseOf(board.id).course) {
        final course? => student.programme(course)?.toJson(),
        null => null,
      };

  /// The teacher goes, and the board stays.
  void leave() {
    _leave();
    server.show('absent');
  }

  /// The conversation is in a file: a teacher that goes loses nothing.
  void _leave() {
    _teacher
      ?..stop()
      ..removeListener(notifyListeners);
    _teacher = null;
    notifyListeners();
  }

  void _onChoice() => leave();

  /// Has the teacher of [board] answer. Without a [TeacherChoice] there's
  /// nobody to call.
  Future<void> call(String board) async {
    final choice = TeacherChoice.current;
    if (choice == null) return;
    if (_teacher?.board != board) {
      _leave();
      final course = server.store.courseOf(board).course;
      _teacher = BoardTeacher(
        server: server,
        board: board,
        backstage: backstage,
        student: student,
        drawing: drawing,
        guide: guide,
        log: WorkLog.instance,
        who: choice.name,
        where: choice.provider.title,
        mind: ({required system, required tools, required folder}) => choice
            .think(system: system, tools: tools, folder: folder, open: open),
        files: course == null
            ? null
            : CourseFiles(
                course: course,
                documents: () => courseDocuments(
                  course,
                  boards: server.store,
                  backstage: backstage,
                  except: board,
                ),
              ),
      )..addListener(notifyListeners);
    }
    await _teacher!.call();
  }

  /// The teacher of [board] forgets what was said, and begins again with what's
  /// on it. The board itself stays as it is.
  Future<void> restart(String board) async {
    if (_teacher?.board == board) {
      leave();
    }
    if (!server.store.exists(board)) return;
    for (final file in server.store.board(board).folder.listSync()) {
      final name = file.uri.pathSegments.last;
      if (file is File && name == 'prof-claude.json') {
        // Claude Code has the conversation itself
        try {
          final kept = jsonDecode(file.readAsStringSync()) as Map;
          await (await ClaudeCode.find())?.forget(kept['session'] as String);
        } on Object catch (e) {
          debugPrint('Conversation not deleted: $e');
        }
      }
      if (file is File &&
          (name == 'prof-claude.json' || name.startsWith('prof.jsonl'))) {
        file.deleteSync();
      }
    }
  }

  @override
  void dispose() {
    stows.atlasTeacher.removeListener(_onChoice);
    _leave();
    super.dispose();
  }
}
