import 'dart:async';

import 'package:flutter/material.dart';
import 'package:saber/atlas/cards/card_words.dart';
import 'package:saber/atlas/cards/cards.dart';
import 'package:saber/atlas/cards/scratch_sheet.dart';

/// Asks the cards of a course one after the other. The user answers from
/// memory, in their head or by hand, looks at the answer, and says whether they
/// knew it.
class ReviewPage extends StatefulWidget {
  const new({super.key, this.courseId});

  /// Without it, the course with the most to revise.
  final String? courseId;

  @override
  State<ReviewPage> createState() => _ReviewPageState();
}

class _ReviewPageState extends State<ReviewPage> {
  final _cards = Cards.instance;
  final _scratch = Scratch();
  late String? _courseId = widget.courseId;
  CourseCard? _card;
  var _isAnswered = false, _isHinted = false;

  /// Whether cards are asked before their time.
  var _isAhead = false;

  /// The last cards asked, oldest first.
  final _latest = <String>[];
  var _right = 0, _wrong = 0;

  CardCourse? get _course =>
      _cards.courses.where((course) => course.id == _courseId).firstOrNull;

  @override
  void initState() {
    super.initState();
    unawaited(_cards.load().then((_) => _start()));
  }

  @override
  void dispose() {
    _scratch.dispose();
    super.dispose();
  }

  void _start() {
    if (!mounted) return;
    if (_courseId == null) {
      CardCourse? most;
      for (final course in _cards.courses) {
        if (most == null || _cards.dueIn(course) > _cards.dueIn(most)) {
          most = course;
        }
      }
      _courseId = most?.id;
    }
    _next();
  }

  void _next() {
    _scratch
      ..clear()
      ..isDone = false;
    setState(() {
      _isAnswered = _isHinted = false;
      _card = switch (_course) {
        null => null,
        final course => _cards.next(course, latest: _latest, isAhead: _isAhead),
      };
      if (_card case final card?) {
        _latest
          ..remove(card.id)
          ..add(card.id);
        if (_latest.length > 3) _latest.removeAt(0);
      }
    });
  }

  void _show() {
    if (_card == null || _isAnswered) return;
    _scratch.isDone = true;
    setState(() => _isAnswered = true);
  }

  void _judge({required bool isRight}) {
    final card = _card;
    if (card == null || !_isAnswered) return;
    isRight ? _right++ : _wrong++;
    unawaited(_cards.answer(card, isRight: isRight));
    _next();
  }

  @override
  Widget build(BuildContext context) {
    final card = _card, size = MediaQuery.sizeOf(context);
    // on a phone lying down, the question is beside the sheet
    final isLow = size.height < 520;
    final sheet = ScratchSheet(
      _scratch,
      hint: _isAnswered ? null : 'Écris ta réponse ici, ou garde-la en tête',
    );
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(.space): _show,
        const SingleActivator(.enter): _show,
        const SingleActivator(.keyZ, control: true): _scratch.undo,
        const CharacterActivator('1'): () => _judge(isRight: false),
        const CharacterActivator('2'): () => _judge(isRight: true),
      },
      child: Focus(
        autofocus: true,
        child: Scaffold(
          appBar: AppBar(
            title: Text(_course?.name ?? 'Cartes'),
            actions: [
              if (_course case final course?)
                Padding(
                  padding: const .only(right: 16),
                  child: Text(switch (_cards.dueIn(course)) {
                    0 => '',
                    1 => 'encore 1',
                    final due => 'encore $due',
                  }),
                ),
            ],
          ),
          body: SafeArea(
            child: card == null
                ? _done(context)
                : Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 1000),
                      child: Padding(
                        padding: const .fromLTRB(16, 0, 16, 16),
                        child: Column(
                          spacing: 12,
                          children: [
                            Expanded(
                              child: Flex(
                                direction: isLow ? .horizontal : .vertical,
                                spacing: 12,
                                children: [
                                  // the same room before and after: showing the
                                  // answer must not move what is written
                                  Expanded(flex: 4, child: _face(card)),
                                  Expanded(flex: 5, child: sheet),
                                ],
                              ),
                            ),
                            _buttons(),
                          ],
                        ),
                      ),
                    ),
                  ),
          ),
        ),
      ),
    );
  }

  Widget _face(CourseCard card) {
    final styles = TextTheme.of(context), colors = ColorScheme.of(context);
    return Card.filled(
      margin: .zero,
      child: LayoutBuilder(
        builder: (context, box) => SingleChildScrollView(
          padding: const .all(20),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              minWidth: box.maxWidth - 40,
              minHeight: (box.maxHeight - 40).clamp(0, double.infinity),
            ),
            child: Column(
              mainAxisAlignment: .center,
              spacing: 16,
              children: [
                CardWords(card.question, styles.titleLarge),
                if (_isAnswered) ...[
                  Divider(height: 1, color: colors.outlineVariant),
                  CardWords(
                    card.answer,
                    styles.headlineSmall?.copyWith(color: colors.primary),
                  ),
                ] else if (card.hint case final hint?)
                  _isHinted
                      ? CardWords(hint, styles.bodyLarge)
                      : TextButton.icon(
                          onPressed: () => setState(() => _isHinted = true),
                          icon: const Icon(Icons.lightbulb_outline),
                          label: const Text('Un indice'),
                        ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buttons() => SizedBox(
    height: 48,
    child: _isAnswered
        ? Row(
            spacing: 12,
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () => _judge(isRight: false),
                  icon: const Icon(Icons.replay),
                  label: const Text('À revoir'),
                ),
              ),
              Expanded(
                child: FilledButton.icon(
                  onPressed: () => _judge(isRight: true),
                  icon: const Icon(Icons.check),
                  label: const Text('Je savais'),
                ),
              ),
            ],
          )
        : Row(
            spacing: 4,
            children: [
              ListenableBuilder(
                listenable: _scratch,
                builder: (context, _) => Row(
                  children: [
                    IconButton(
                      tooltip: 'Annuler le dernier trait',
                      onPressed: _scratch.isEmpty ? null : _scratch.undo,
                      icon: const Icon(Icons.undo),
                    ),
                    IconButton(
                      tooltip: 'Tout effacer',
                      onPressed: _scratch.isEmpty ? null : _scratch.clear,
                      icon: const Icon(Icons.delete_outline),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: FilledButton(
                  onPressed: _show,
                  child: const Text('Voir la réponse'),
                ),
              ),
            ],
          ),
  );

  Widget _done(BuildContext context) {
    final styles = TextTheme.of(context);
    final asked = _right + _wrong;
    return Center(
      child: Padding(
        padding: const .all(24),
        child: Column(
          mainAxisSize: .min,
          spacing: 12,
          children: [
            Text(
              _course == null
                  ? 'Pas encore de cartes ici'
                  : 'Tout est revu pour l’instant',
              textAlign: .center,
              style: styles.titleLarge,
            ),
            if (asked > 0)
              Text(
                _wrong == 0
                    ? 'Tu savais tout. Les cartes reviendront d’ici quelques '
                          'jours.'
                    : 'Tu savais $_right fois sur $asked. Celles que tu as '
                          'ratées reviendront plus vite.',
                textAlign: .center,
              ),
            Wrap(
              alignment: .center,
              spacing: 12,
              children: [
                if (_course != null)
                  TextButton(
                    onPressed: () {
                      _isAhead = true;
                      _next();
                    },
                    child: const Text('Réviser quand même'),
                  ),
                FilledButton(
                  onPressed: () => Navigator.maybePop(context),
                  child: const Text('Terminé'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
