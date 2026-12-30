import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:saber/atlas/cards/card_import.dart';
import 'package:saber/atlas/cards/card_words.dart';
import 'package:saber/atlas/cards/cards.dart';
import 'package:saber/atlas/hall/folders.dart';

/// Writes a new card, or [card] again. With a new one, the next can follow.
Future<void> showCardForm(
  BuildContext context, {
  CardCourse? course,
  CourseCard? card,
}) => showDialog(
  context: context,
  builder: (context) => _CardForm(course: course, card: card),
);

/// Brings the cards of a list or of a file.
Future<void> showCardImport(BuildContext context, {CardCourse? course}) =>
    showDialog(
      context: context,
      builder: (context) => _CardImport(course: course),
    );

/// Which course cards go to: one of those there are, or another name.
class _CourseField extends StatefulWidget {
  const new(this.name);
  final TextEditingController name;

  @override
  State<_CourseField> createState() => _CourseFieldState();
}

class _CourseFieldState extends State<_CourseField> {
  @override
  void initState() {
    super.initState();
    if (!Folders.instance.isRead) unawaited(Folders.instance.read());
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: .stretch,
    spacing: 8,
    children: [
      TextField(
        controller: widget.name,
        textCapitalization: .sentences,
        decoration: const InputDecoration(
          labelText: 'Cours',
          helperText: 'Où les ranger',
        ),
      ),
      ListenableBuilder(
        listenable: Listenable.merge([Folders.instance, widget.name]),
        builder: (context, _) {
          final names = {
            for (final course in Cards.instance.courses) course.name,
            for (final folder in Folders.instance.root.folders) folder.name,
          }..remove(widget.name.text);
          return Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final name in names.take(6))
                ActionChip(
                  label: Text(name),
                  onPressed: () => widget.name.text = name,
                ),
            ],
          );
        },
      ),
    ],
  );
}

class _CardForm extends StatefulWidget {
  const new({this.course, this.card});
  final CardCourse? course;
  final CourseCard? card;

  @override
  State<_CardForm> createState() => _CardFormState();
}

class _CardFormState extends State<_CardForm> {
  late final _course = TextEditingController(text: widget.course?.name);
  late final _question = TextEditingController(text: widget.card?.question);
  late final _answer = TextEditingController(text: widget.card?.answer);
  late final _hint = TextEditingController(text: widget.card?.hint);
  late final _all = [_course, _question, _answer, _hint];
  final _first = FocusNode();
  var _written = 0;

  @override
  void dispose() {
    for (final one in _all) one.dispose();
    _first.dispose();
    super.dispose();
  }

  bool get _isReady => [
    _course,
    _question,
    _answer,
  ].every((field) => field.text.trim().isNotEmpty);

  Future<void> _save({required bool isLast}) async {
    final hint = _hint.text.trim();
    final CardText text = (
      question: _question.text.trim(),
      answer: _answer.text.trim(),
      hint: hint.isEmpty ? null : hint,
    );
    if (widget.card case final card?) {
      await Cards.instance.change(widget.course!, card, text);
    } else {
      await Cards.instance.add(_course.text.trim(), [text]);
    }
    if (!mounted) return;
    if (isLast) return Navigator.pop(context);
    setState(() => _written++);
    _question.clear();
    _answer.clear();
    _hint.clear();
    _first.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    final isNew = widget.card == null;
    return AlertDialog(
      scrollable: true,
      title: Text(switch (_written) {
        _ when !isNew => 'Changer la carte',
        0 => 'Nouvelle carte',
        1 => '1 carte écrite',
        final count => '$count cartes écrites',
      }),
      content: SizedBox(
        width: 460,
        child: Column(
          mainAxisSize: .min,
          crossAxisAlignment: .stretch,
          spacing: 14,
          children: [
            if (widget.course == null) _CourseField(_course),
            TextField(
              controller: _question,
              focusNode: _first,
              autofocus: true,
              minLines: 1,
              maxLines: 4,
              textCapitalization: .sentences,
              decoration: const InputDecoration(labelText: 'Question'),
            ),
            TextField(
              controller: _answer,
              minLines: 1,
              maxLines: 6,
              textCapitalization: .sentences,
              decoration: const InputDecoration(labelText: 'Réponse'),
            ),
            TextField(
              controller: _hint,
              decoration: const InputDecoration(
                labelText: 'Indice, si tu veux',
                helperText: r'Une formule s’écrit entre deux $',
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(_written > 0 ? 'Fermer' : 'Annuler'),
        ),
        if (isNew)
          ListenableBuilder(
            listenable: Listenable.merge(_all),
            builder: (context, _) => TextButton(
              onPressed: _isReady ? () => _save(isLast: false) : null,
              child: const Text('Encore une'),
            ),
          ),
        ListenableBuilder(
          listenable: Listenable.merge(_all),
          builder: (context, _) => FilledButton(
            onPressed: _isReady ? () => _save(isLast: true) : null,
            child: const Text('Garder'),
          ),
        ),
      ],
    );
  }
}

class _CardImport extends StatefulWidget {
  const new({this.course});
  final CardCourse? course;

  @override
  State<_CardImport> createState() => _CardImportState();
}

class _CardImportState extends State<_CardImport> {
  late final _course = TextEditingController(text: widget.course?.name);
  final _text = TextEditingController();
  List<CardText> _found = const [];
  String? _problem;

  @override
  void initState() {
    super.initState();
    _text.addListener(() {
      final found = readCards(_text.text);
      setState(() => _found = found);
    });
  }

  @override
  void dispose() {
    _course.dispose();
    _text.dispose();
    super.dispose();
  }

  Future<void> _pick() async {
    final path = (await FilePicker.pickFile())?.path;
    if (path == null || !mounted) return;
    final name = path.split(RegExp(r'[/\\]')).last;
    if (RegExp(r'\.(apkg|colpkg)$', caseSensitive: false).hasMatch(name)) {
      return setState(
        () => _problem =
            'Ce fichier est fermé. Dans Anki : Fichier → Exporter → « Notes '
            'en texte brut (.txt) ».',
      );
    }
    String? problem;
    try {
      final file = File(path);
      if (await file.length() > 5000000) {
        problem = 'Ce fichier est trop gros pour une liste de cartes.';
      } else {
        _text.text = readCardFile(await file.readAsBytes());
        if (_found.isEmpty) problem = 'Pas de cartes dans « $name ».';
      }
    } on FileSystemException {
      problem = '« $name » ne se lit pas.';
    }
    if (!mounted) return;
    setState(() => _problem = problem);
    if (_course.text.isEmpty && problem == null) {
      _course.text = name.replaceFirst(RegExp(r'\.\w+$'), '');
    }
  }

  Future<void> _save() async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    final (:added, :changed) = await Cards.instance.add(
      _course.text.trim(),
      _found,
    );
    if (mounted) Navigator.pop(context);
    messenger?.showSnackBar(
      SnackBar(
        content: Text(
          [
            if (added > 0 || changed == 0)
              added == 1 ? '1 carte ajoutée' : '$added cartes ajoutées',
            if (changed > 0)
              changed == 1 ? '1 mise à jour' : '$changed mises à jour',
          ].join(', '),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final styles = TextTheme.of(context), colors = ColorScheme.of(context);
    final first = _found.firstOrNull;
    return AlertDialog(
      scrollable: true,
      title: const Text('Importer des cartes'),
      content: SizedBox(
        width: 460,
        child: Column(
          mainAxisSize: .min,
          crossAxisAlignment: .stretch,
          spacing: 14,
          children: [
            const Text(
              'Colle ta liste, une carte par ligne. Celles de Quizlet et '
              'd’Anki (en texte) marchent telles quelles.',
            ),
            if (widget.course == null) _CourseField(_course),
            TextField(
              controller: _text,
              minLines: 4,
              maxLines: 8,
              decoration: const InputDecoration(
                hintText:
                    'Capitale du Japon ? :: Tokyo\n'
                    r'Dérivée de $x^2$ ? :: $2x$',
              ),
            ),
            Align(
              alignment: .centerLeft,
              child: TextButton.icon(
                onPressed: _pick,
                icon: const Icon(Icons.folder_open_outlined),
                label: const Text('Choisir un fichier'),
              ),
            ),
            if (_problem case final problem?)
              Text(problem, style: TextStyle(color: colors.error))
            else if (first != null)
              Card.filled(
                margin: .zero,
                child: Padding(
                  padding: const .all(12),
                  child: Column(
                    crossAxisAlignment: .start,
                    children: [
                      Text(
                        _found.length == 1
                            ? '1 carte trouvée'
                            : '${_found.length} cartes trouvées',
                        style: styles.titleSmall,
                      ),
                      CardWords(
                        first.question,
                        styles.bodyMedium,
                        textAlign: .start,
                        maxLines: 2,
                      ),
                      CardWords(
                        first.answer,
                        styles.bodyMedium?.copyWith(color: colors.primary),
                        textAlign: .start,
                        maxLines: 2,
                      ),
                    ],
                  ),
                ),
              )
            else if (_text.text.trim().isNotEmpty)
              const Text('Mets « :: » entre la question et la réponse.'),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Annuler'),
        ),
        ListenableBuilder(
          listenable: _course,
          builder: (context, _) => FilledButton(
            onPressed: _found.isEmpty || _course.text.trim().isEmpty
                ? null
                : _save,
            child: const Text('Importer'),
          ),
        ),
      ],
    );
  }
}
