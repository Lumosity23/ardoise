import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:path/path.dart' as p;
import 'package:saber/atlas/accueil/accueil.dart';
import 'package:saber/atlas/accueil/course_match.dart';
import 'package:saber/atlas/accueil/french_dates.dart';
import 'package:saber/atlas/accueil/light_markdown.dart';
import 'package:saber/atlas/accueil/todo_block.dart';
import 'package:saber/atlas/files/course_folders.dart';
import 'package:saber/atlas/places.dart';
import 'package:saber/atlas/signs/ink_image.dart';
import 'package:saber/atlas/signs/signs_index.dart';
import 'package:saber/data/file_manager/file_manager.dart';
import 'package:saber/data/routes.dart';

/// A course: where the user stands, what's coming, what's to do, and the
/// summary that builds itself from the titles and framed formulas.
class CoursePage extends StatefulWidget {
  const new({super.key, required this.path});

  /// The folder of its notes, like `/Électronique`.
  final String path;

  @override
  State<CoursePage> createState() => _CoursePageState();
}

class _CoursePageState extends State<CoursePage> {
  var _notes = <NoteSummary>[];
  var _isReading = true;
  Set<String> _folders = {};
  StreamSubscription<NoteSummary>? _reading;

  String get _name => p.basename(widget.path);

  @override
  void initState() {
    super.initState();
    unawaited(Accueil.instance.refresh());
    _read();
    unawaited(_findFolders());
  }

  void _read() {
    // what was there stays until it's all read again
    final fresh = _notes.isEmpty ? _notes : <NoteSummary>[];
    _reading = SignsIndex.instance
        .read(widget.path)
        .listen(
          (note) => setState(() => fresh.add(note)),
          onDone: () => setState(() {
            _isReading = false;
            _notes = fresh;
          }),
        );
  }

  Future<void> _findFolders() async {
    final children = await FileManager.getChildrenOfDirectory(widget.path);
    if (mounted) setState(() => _folders = {...?children?.directories});
  }

  Future<void> _openFolder(String folder) async {
    final path = '${widget.path}/$folder';
    if (!_folders.contains(folder)) await FileManager.createFolder(path);
    if (mounted) context.go(HomeRoutes.browseFilePath(path));
  }

  Future<void> _open(NoteSummary note, Written written) async {
    await context.push(RoutePaths.editAt(note.path, written.strokeId));
    if (!mounted) return;
    // it may have changed
    await _reading?.cancel();
    _read();
  }

  Future<void> _hide(NoteSummary note, Written frame) async {
    setState(() => note.frames.remove(frame));
    await SignsIndex.instance.hide(frame.strokeId);
  }

  @override
  void dispose() {
    _reading?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(_name)),
    body: ListenableBuilder(
      listenable: Accueil.instance,
      builder: (context, _) {
        final left = [_places(), ?_coming(), _roadbook(), _todo()];
        final right = [_structure(), _formulas()];
        return SamePlace(
          name: 'cours:${widget.path}',
          builder: (context, controller) => SingleChildScrollView(
            controller: controller,
            padding: const .all(16),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 1200),
                child: LayoutBuilder(
                  builder: (context, constraints) => constraints.maxWidth < 760
                      ? _column([...left, ...right])
                      : Row(
                          crossAxisAlignment: .start,
                          spacing: 40,
                          children: [
                            Expanded(flex: 2, child: _column(left)),
                            if (constraints.maxWidth < 1000)
                              Expanded(flex: 3, child: _column(right))
                            else
                              for (final column in right)
                                Expanded(flex: 2, child: column),
                          ],
                        ),
                ),
              ),
            ),
          ),
        );
      },
    ),
  );

  static Widget _column(List<Widget> children) =>
      Column(crossAxisAlignment: .stretch, spacing: 32, children: children);

  Widget _section(String title, List<Widget> children) => Column(
    crossAxisAlignment: .start,
    spacing: 12,
    children: [
      Text(title, style: TextTheme.of(context).titleLarge),
      ...children,
    ],
  );

  Widget _hint(String text) => Text(
    text,
    style: TextStyle(color: ColorScheme.of(context).onSurfaceVariant),
  );

  Widget _places() => Wrap(
    spacing: 8,
    runSpacing: 8,
    children: [
      for (final folder in CourseFolders.all)
        ActionChip(
          avatar: Icon(
            _folders.contains(folder)
                ? Icons.folder_outlined
                : Icons.create_new_folder_outlined,
            size: 18,
          ),
          label: Text(folder),
          onPressed: () => _openFolder(folder),
        ),
    ],
  );

  Widget? _coming() {
    final now = Accueil.instance.clock();
    final events = [
      for (final event in Accueil.instance.events)
        if (event.end.isAfter(now) &&
            CourseMatch.isAbout(event.title, widget.path))
          event,
    ];
    if (events.isEmpty) return null;
    final exam = events.where((event) => event.kind == .exam).firstOrNull;
    return _section('Bientôt', [
      if (exam?.progress case (final done, final total)?) ...[
        LinearProgressIndicator(
          value: done / total,
          minHeight: 6,
          borderRadius: const .all(.circular(3)),
        ),
        Text('$done points maîtrisés sur $total pour l’examen'),
      ],
      for (final event in {?exam, ...events}.take(4))
        Text.rich(
          TextSpan(
            text: '${shortDay(event.start)}, ${clockTime(event.start)}  ',
            style: TextStyle(color: ColorScheme.of(context).primary),
            children: [
              TextSpan(
                text: event.kind == .exam
                    ? 'Examen : ${event.title}'
                    : event.title,
                style: TextStyle(color: ColorScheme.of(context).onSurface),
              ),
            ],
          ),
        ),
    ]);
  }

  Widget _roadbook() {
    final book = Accueil.instance.roadbooks
        .where((book) => CourseMatch.isAbout(book.course, widget.path))
        .firstOrNull;
    return _section('Où j’en suis', [
      if (book == null)
        _hint(
          'Claude écrit ce roadbook quand il prépare ta journée ou à la fin '
          'd’un cours sur l’Ardoise.',
        )
      else ...[
        LightMarkdown(book.text.replaceFirst(RegExp(r'^\s*#\s+.+\n?'), '')),
        _hint('Mis à jour ${inDays(book.changed, DateTime.now())}'),
      ],
    ]);
  }

  Widget _todo() => _section('À faire', [TodoBlock(folder: widget.path)]);

  Widget _structure() {
    final colors = ColorScheme.of(context);
    final notes = _notes.where((note) => note.titles.isNotEmpty).toList();
    return _section('Structure', [
      if (_isReading) const LinearProgressIndicator(),
      if (!_isReading && notes.isEmpty)
        _hint('Écris # devant un titre, ## devant un sous-titre.'),
      for (final note in notes) ...[
        Text(
          p.relative(note.path, from: widget.path),
          style: TextTheme.of(context).labelLarge
              ?.copyWith(color: colors.onSurfaceVariant),
        ),
        for (final title in note.titles)
          InkWell(
            onTap: () => _open(note, title),
            child: Padding(
              padding: .fromLTRB((title.level - 1) * 28, 4, 0, 4),
              child: InkView(
                title.ink,
                color: title.level == 1 ? colors.primary : colors.onSurface,
                maxHeight: title.level == 1 ? 40 : 30,
                label: 'Titre de niveau ${title.level}',
              ),
            ),
          ),
      ],
    ]);
  }

  Widget _formulas() {
    final colors = ColorScheme.of(context);
    final notes = _notes.where((note) => note.frames.isNotEmpty).toList();
    return _section('Formules', [
      if (!_isReading && notes.isEmpty)
        _hint('Encadre une formule dans une note : elle arrive ici.'),
      Wrap(
        spacing: 12,
        runSpacing: 12,
        children: [
          for (final note in notes)
            for (final frame in note.frames)
              Material(
                color: colors.surfaceContainer,
                shape: RoundedRectangleBorder(
                  side: BorderSide(color: colors.outlineVariant),
                  borderRadius: const .all(.circular(12)),
                ),
                clipBehavior: .antiAlias,
                child: InkWell(
                  onTap: () => _open(note, frame),
                  child: Padding(
                    padding: const .fromLTRB(16, 8, 4, 8),
                    child: Row(
                      mainAxisSize: .min,
                      children: [
                        Flexible(
                          child: InkView(
                            frame.ink,
                            color: colors.onSurface,
                            maxHeight: 56,
                            label: 'Formule encadrée',
                          ),
                        ),
                        IconButton(
                          tooltip: 'Retirer de la fiche',
                          iconSize: 18,
                          color: colors.outline,
                          onPressed: () => _hide(note, frame),
                          icon: const Icon(Icons.close),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
        ],
      ),
    ]);
  }
}
