import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:saber/atlas/cards/card_forms.dart';
import 'package:saber/atlas/cards/card_words.dart';
import 'package:saber/atlas/cards/cards.dart';
import 'package:saber/components/settings/settings_group.dart';
import 'package:saber/data/routes.dart';

/// The revision cards, a course at a time. The teacher makes some, the user
/// writes some, or brings those they already have.
class CardsPage extends StatefulWidget {
  const new({super.key});

  @override
  State<CardsPage> createState() => _CardsPageState();
}

class _CardsPageState extends State<CardsPage> {
  final _cards = Cards.instance;

  @override
  void initState() {
    super.initState();
    unawaited(_cards.refresh());
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _cards,
    builder: (context, _) => Scaffold(
      appBar: AppBar(
        title: const Text('Cartes'),
        actions: [
          IconButton(
            tooltip: 'Importer des cartes',
            onPressed: () => showCardImport(context),
            icon: const Icon(Icons.file_download_outlined),
          ),
          const SizedBox(width: 8),
        ],
      ),
      floatingActionButton: _cards.courses.isEmpty
          ? null
          : FloatingActionButton.extended(
              onPressed: () => showCardForm(context),
              icon: const Icon(Icons.add),
              label: const Text('Carte'),
            ),
      body: _cards.courses.isEmpty
          ? const _NoCards()
          : SettingsList(
              children: [
                SettingsGroup(
                  title: 'Tes cours',
                  children: [
                    for (final course in _cards.courses) _course(course),
                  ],
                ),
                const SettingsGroup(children: [_FromTeacher()]),
                const SizedBox(height: 28), // under the button
              ],
            ),
    ),
  );

  Widget _course(CardCourse course) {
    final count = course.cards.length, due = _cards.dueIn(course);
    return ListTile(
      leading: const Icon(Icons.filter_none),
      title: Text(course.name),
      subtitle: Text(
        [
          count == 1 ? '1 carte' : '$count cartes',
          due == 0 ? 'tout est revu' : '$due à revoir',
        ].join(' · '),
      ),
      trailing: due == 0
          ? const Icon(Icons.chevron_right)
          : FilledButton(
              onPressed: () => context.push(RoutePaths.review(course.id)),
              child: const Text('Réviser'),
            ),
      onTap: () => Navigator.push(
        context,
        MaterialPageRoute<void>(
          builder: (context) => CourseCardsPage(course.id),
        ),
      ),
    );
  }
}

class const _FromTeacher() extends StatelessWidget {
  @override
  Widget build(BuildContext context) => const ListTile(
    leading: Icon(Icons.school_outlined),
    title: Text('Ton prof peut en faire pour toi'),
    subtitle: Text('Sur une Ardoise, écris-lui « fais-moi des cartes ».'),
  );
}

class const _NoCards() extends StatelessWidget {
  @override
  Widget build(BuildContext context) => SettingsList(
    children: [
      Padding(
        padding: const .fromLTRB(8, 24, 8, 0),
        child: Column(
          spacing: 12,
          children: [
            Icon(
              Icons.filter_none,
              size: 48,
              color: ColorScheme.of(context).primary,
            ),
            Text(
              'Apprends ton cours avec des cartes',
              textAlign: .center,
              style: TextTheme.of(context).titleLarge,
            ),
            const Text(
              'Une question, tu cherches, puis tu regardes la réponse. Ce que '
              'tu rates revient vite, ce que tu sais revient plus tard.',
              textAlign: .center,
            ),
          ],
        ),
      ),
      SettingsGroup(
        children: [
          const _FromTeacher(),
          ListTile(
            leading: const Icon(Icons.edit_outlined),
            title: const Text('En écrire une'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => showCardForm(context),
          ),
          ListTile(
            leading: const Icon(Icons.file_download_outlined),
            title: const Text('Importer les tiennes'),
            subtitle: const Text('Quizlet, Anki, ou une simple liste'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => showCardImport(context),
          ),
        ],
      ),
    ],
  );
}

/// The cards of one course, to read or change them.
class CourseCardsPage extends StatelessWidget {
  const new(this.courseId, {super.key});
  final String courseId;

  /// What is taken away can be put back for a while.
  void _remove(BuildContext context, CardCourse course, Set<String> ids) {
    unawaited(Cards.instance.remove(course, ids));
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(
        SnackBar(
          content: Text(
            ids.length == 1
                ? 'Carte supprimée'
                : '${ids.length} cartes supprimées',
          ),
          persist: false,
          action: SnackBarAction(
            label: 'Annuler',
            onPressed: () => unawaited(Cards.instance.restore(course)),
          ),
        ),
      );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Cards.instance,
    builder: (context, _) {
      final course = Cards.instance.courses
          .where((course) => course.id == courseId)
          .firstOrNull;
      final own = {
        for (final card in course?.cards ?? <CourseCard>[])
          if (card.isOwn) card.id,
      };
      return Scaffold(
        appBar: AppBar(
          title: Text(course?.name ?? 'Cartes'),
          actions: [
            if (course != null)
              PopupMenuButton<void>(
                itemBuilder: (_) => [
                  PopupMenuItem(
                    onTap: () => showCardImport(context, course: course),
                    child: const Text('Importer des cartes ici'),
                  ),
                  if (own.isNotEmpty)
                    PopupMenuItem(
                      onTap: () => _remove(context, course, own),
                      child: const Text('Supprimer toutes ces cartes'),
                    ),
                ],
              ),
          ],
        ),
        floatingActionButton: course == null
            ? null
            : FloatingActionButton.extended(
                onPressed: () => showCardForm(context, course: course),
                icon: const Icon(Icons.add),
                label: const Text('Carte'),
              ),
        body: course == null
            ? const Center(child: Text('Plus de cartes ici'))
            : Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(
                    maxWidth: SettingsGroups.maxWidth,
                  ),
                  child: ListView.builder(
                    padding: const .fromLTRB(16, 8, 16, 96),
                    itemCount: course.cards.length + 1,
                    itemBuilder: (context, i) => i == 0
                        ? Padding(
                            padding: const .only(bottom: 16),
                            child: FilledButton.icon(
                              onPressed: () =>
                                  context.push(RoutePaths.review(course.id)),
                              icon: const Icon(Icons.play_arrow),
                              label: const Text('Réviser'),
                            ),
                          )
                        : _card(context, course, course.cards[i - 1]),
                  ),
                ),
              ),
      );
    },
  );

  Widget _card(BuildContext context, CardCourse course, CourseCard card) {
    final styles = TextTheme.of(context), colors = ColorScheme.of(context);
    return Padding(
      padding: const .only(bottom: 10),
      child: SettingsGroup(
        children: [
          InkWell(
            onTap: card.isOwn
                ? () => showCardForm(context, course: course, card: card)
                : null,
            child: Padding(
              padding: const .fromLTRB(16, 8, 4, 8),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: .start,
                      children: [
                        CardWords(
                          card.question,
                          styles.bodyLarge,
                          textAlign: .start,
                        ),
                        CardWords(
                          card.answer,
                          styles.bodyMedium?.copyWith(color: colors.primary),
                          textAlign: .start,
                        ),
                      ],
                    ),
                  ),
                  if (card.isOwn)
                    IconButton(
                      tooltip: 'Supprimer la carte',
                      onPressed: () => _remove(context, course, {card.id}),
                      icon: const Icon(Icons.delete_outline),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
