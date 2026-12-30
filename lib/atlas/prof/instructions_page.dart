import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:saber/atlas/hall/ardoise_hall.dart';
import 'package:saber/atlas/ui/paper.dart';
import 'package:saber/data/routes.dart';

/// Exactly what Claude is told before it works, to read only: the teacher, the
/// `?` in the notes, and the morning. The user's own part is `SOUL.md`.
class InstructionsPage extends StatefulWidget {
  const new({super.key});

  @override
  State<InstructionsPage> createState() => _InstructionsPageState();
}

class _InstructionsPageState extends State<InstructionsPage> {
  List<({String name, String when, String text})>? _instructions;
  String? _problem;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final list = await ArdoiseHall.instance.call('/claude/consignes') as List;
      _instructions = [
        for (final one in list)
          (
            name: one['nom'] as String,
            when: one['quand'] as String,
            text: one['texte'] as String,
          ),
      ];
      _problem = null;
    } on ArdoiseException catch (e) {
      _problem = e.message;
    }
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Les consignes du prof')),
    body: DottedPaper(
      child: switch ((_instructions, _problem)) {
        (final instructions?, _) => _list(instructions),
        (_, final problem?) => PaperMessage(
          icon: Icons.cloud_off_outlined,
          text: problem,
        ),
        _ => const Center(child: CircularProgressIndicator()),
      },
    ),
  );

  Widget _list(List<({String name, String when, String text})> instructions) {
    final styles = TextTheme.of(context);
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 860),
        child: ListView(
          padding: const .fromLTRB(16, 16, 16, 32),
          children: [
            PaperCard(
              child: Column(
                crossAxisAlignment: .start,
                spacing: 12,
                children: [
                  Text(
                    'C’est tout ce que le prof reçoit de l’Ardoise avant de '
                    'commencer. Ici, on peut seulement lire. Ta partie à toi '
                    'est « Comment j’aime avoir cours ».',
                    style: styles.bodyLarge,
                  ),
                  FilledButton(
                    onPressed: () => context.push(RoutePaths.soul),
                    child: const Text('Modifier ma partie'),
                  ),
                ],
              ),
            ),
            for (final one in instructions)
              Padding(
                padding: const .only(top: 12),
                child: PaperCard(
                  padding: .zero,
                  child: ExpansionTile(
                    shape: const Border(),
                    title: Text(one.name, style: styles.titleMedium),
                    subtitle: Text(one.when),
                    childrenPadding: const .fromLTRB(16, 0, 16, 16),
                    expandedCrossAxisAlignment: .start,
                    children: [
                      // as it is sent, signs included
                      SelectableText(
                        one.text,
                        style: styles.bodyMedium?.copyWith(
                          fontFamily: 'FiraMono',
                          height: 1.5,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
