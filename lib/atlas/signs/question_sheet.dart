import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:saber/atlas/accueil/light_markdown.dart';
import 'package:saber/atlas/hall/ardoise_hall.dart';
import 'package:saber/atlas/places.dart';
import 'package:saber/atlas/signs/questions.dart';

/// Asks a question written in a note, then shows the answer.
Future<void> showQuestionSheet(
  BuildContext context, {
  required String id,
  required String note,
  required Future<Uint8List?> picture,
  required Future<String?> reading,
  required Offset spot,
}) => showModalBottomSheet(
  context: context,
  isScrollControlled: true,
  showDragHandle: true,
  constraints: const BoxConstraints(maxWidth: 620),
  builder: (context) => _QuestionSheet(
    id: id,
    note: note,
    picture: picture,
    reading: reading,
    spot: spot,
  ),
);

class _QuestionSheet extends StatefulWidget {
  const new({
    required this.id,
    required this.note,
    required this.picture,
    required this.reading,
    required this.spot,
  });
  final String id, note;
  final Future<Uint8List?> picture;
  final Future<String?> reading;

  /// Where the answer goes if it's put on the page.
  final Offset spot;

  @override
  State<_QuestionSheet> createState() => _QuestionSheetState();
}

class _QuestionSheetState extends State<_QuestionSheet> {
  late final _text = Drafts.field('question:${widget.id}');
  Uint8List? _picture;
  var _isBusy = false;
  String? _problem;

  @override
  void initState() {
    super.initState();
    widget.picture.then((picture) {
      if (mounted) setState(() => _picture = picture);
    });
    widget.reading.then((text) {
      if (mounted && _text.text.isEmpty && text != null) _text.text = text;
    });
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _ask(Future<void> Function() ask) async {
    setState(() {
      _isBusy = true;
      _problem = null;
    });
    try {
      await ask();
    } on ArdoiseException catch (e) {
      if (mounted) setState(() => _problem = e.message);
    }
    if (mounted) setState(() => _isBusy = false);
  }

  Future<void> _askClaude() => _ask(
    () => Questions.instance.ask(
      widget.id,
      _text.text.trim(),
      image: _picture,
      note: widget.note,
    ),
  );

  @override
  Widget build(BuildContext context) => SafeArea(
    child: Padding(
      padding: .fromLTRB(
        24,
        0,
        24,
        24 + MediaQuery.viewInsetsOf(context).bottom,
      ),
      child: ListenableBuilder(
        listenable: Questions.instance,
        builder: (context, _) {
          final question = Questions.instance[widget.id];
          return SingleChildScrollView(
            child: Column(
              crossAxisAlignment: .stretch,
              mainAxisSize: .min,
              spacing: 16,
              children: question == null || question.problem != null
                  ? _form(question?.problem ?? _problem)
                  : _answer(question),
            ),
          );
        },
      ),
    ),
  );

  List<Widget> _form(String? problem) => [
    Text('Poser cette question', style: TextTheme.of(context).titleLarge),
    if (_picture case final picture?)
      ClipRRect(
        borderRadius: const .all(.circular(12)),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 220),
          child: Image.memory(picture, fit: .contain),
        ),
      ),
    TextField(
      controller: _text,
      minLines: 1,
      maxLines: 5,
      decoration: InputDecoration(
        labelText: 'Ta question',
        helperText: ArdoiseHall.instance.hasWholeServer
            ? 'Facultatif pour Claude : il voit ton écriture.'
            : 'Facultatif si ton prof voit les images.',
      ),
    ),
    if (problem != null)
      Text(problem, style: TextStyle(color: ColorScheme.of(context).error)),
    if (_isBusy) const LinearProgressIndicator(),
    Row(
      spacing: 12,
      children: [
        Expanded(
          child: FilledButton(
            onPressed: _isBusy ? null : _askClaude,
            child: Text(
              ArdoiseHall.instance.hasWholeServer
                  ? 'Demander à Claude'
                  : 'Demander au prof',
            ),
          ),
        ),
      ],
    ),
  ];

  List<Widget> _answer(Question question) => [
    if (question.text.isNotEmpty)
      Text(question.text, style: TextTheme.of(context).titleMedium),
    if (question.answer case final answer?)
      LightMarkdown(answer)
    else ...[
      Text('${ArdoiseHall.instance.teacher} regarde ta note…'),
      const LinearProgressIndicator(),
    ],
    OverflowBar(
      alignment: .end,
      spacing: 8,
      children: [
        TextButton(
          onPressed: () => Questions.instance.forget(widget.id),
          child: const Text('Reposer la question'),
        ),
        if (question.answer != null)
          if (Questions.instance.spotOf(widget.id) == null)
            FilledButton.tonal(
              onPressed: () {
                Questions.instance.place(widget.id, widget.spot);
                Navigator.pop(context);
              },
              child: const Text('Poser sur la page'),
            )
          else
            TextButton(
              onPressed: () => Questions.instance.place(widget.id, null),
              child: const Text('Retirer de la page'),
            ),
      ],
    ),
  ];
}
