import 'package:flutter/material.dart';
import 'package:saber/atlas/accueil/accueil.dart';

/// Lets the user order, pin, hide and write the blocks of the home page.
Future<void> showArrangeSheet(BuildContext context) => showModalBottomSheet(
  context: context,
  isScrollControlled: true,
  showDragHandle: true,
  constraints: const BoxConstraints(maxWidth: 560),
  builder: (context) => const _ArrangeSheet(),
);

class const _ArrangeSheet() extends StatelessWidget {
  Future<void> _write(BuildContext context, [HomeBlock? block]) async {
    final written = await showDialog<(String, String)>(
      context: context,
      builder: (context) => _BlockDialog(block),
    );
    if (written case (final title, final text)?) {
      if (block == null) {
        if (text.trim().isEmpty) return;
        Accueil.instance.addTextBlock(title, text);
      } else {
        Accueil.instance.editBlock(
          block,
          title: title.trim(),
          text: text.trim(),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final accueil = Accueil.instance;
    return SafeArea(
      child: ListenableBuilder(
        listenable: accueil,
        builder: (context, _) {
          final blocks = accueil.arrangeable;
          return Column(
            mainAxisSize: .min,
            crossAxisAlignment: .stretch,
            children: [
              Padding(
                padding: const .fromLTRB(24, 0, 24, 8),
                child: Column(
                  crossAxisAlignment: .start,
                  children: [
                    Text(
                      'Arranger l’accueil',
                      style: TextTheme.of(context).titleLarge,
                    ),
                    const Text(
                      'Touche l’œil pour cacher un bloc, glisse pour le '
                      'déplacer. Tu retrouves cette page dans les Paramètres.',
                    ),
                  ],
                ),
              ),
              Flexible(
                child: ReorderableListView.builder(
                  shrinkWrap: true,
                  buildDefaultDragHandles: false,
                  itemCount: blocks.length,
                  onReorderItem: accueil.moveBlock,
                  itemBuilder: (context, index) {
                    final block = blocks[index];
                    final isText = block.type == .text;
                    // these two are lines of the slate « À faire »
                    final isGone =
                        (block.type == .exams || block.type == .prepare) &&
                        !accueil.shows(.todo);
                    return ListTile(
                      key: ValueKey(block.id),
                      leading: ReorderableDragStartListener(
                        index: index,
                        child: const Padding(
                          padding: .all(8),
                          child: Icon(Icons.drag_handle),
                        ),
                      ),
                      title: Text(
                        block.name,
                        style: block.isHidden || isGone
                            ? TextStyle(color: ColorScheme.of(context).outline)
                            : null,
                      ),
                      subtitle: isGone
                          ? const Text('Caché avec « À faire »')
                          : block.isFromClaude
                          ? const Text('Écrit par Claude')
                          : null,
                      onTap: isText ? () => _write(context, block) : null,
                      trailing: Row(
                        mainAxisSize: .min,
                        children: [
                          if (isText)
                            IconButton(
                              tooltip: 'Supprimer',
                              onPressed: () =>
                                  accueil.editBlock(block, isDeleted: true),
                              icon: const Icon(Icons.delete_outline),
                            ),
                          IconButton(
                            tooltip: block.isPinned ? 'Détacher' : 'Épingler',
                            isSelected: block.isPinned,
                            onPressed: () => accueil.editBlock(
                              block,
                              isPinned: !block.isPinned,
                            ),
                            icon: const Icon(Icons.push_pin_outlined),
                            selectedIcon: const Icon(Icons.push_pin),
                          ),
                          IconButton(
                            tooltip: block.isHidden ? 'Montrer' : 'Cacher',
                            onPressed: () => accueil.editBlock(
                              block,
                              isHidden: !block.isHidden,
                            ),
                            icon: Icon(
                              block.isHidden
                                  ? Icons.visibility_off_outlined
                                  : Icons.visibility_outlined,
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ),
              Padding(
                padding: const .all(16),
                child: OutlinedButton.icon(
                  onPressed: () => _write(context),
                  icon: const Icon(Icons.add),
                  label: const Text('Écrire un bloc'),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _BlockDialog extends StatefulWidget {
  const new(this.block);
  final HomeBlock? block;

  @override
  State<_BlockDialog> createState() => _BlockDialogState();
}

class _BlockDialogState extends State<_BlockDialog> {
  late final _title = TextEditingController(text: widget.block?.title);
  late final _text = TextEditingController(text: widget.block?.text);

  @override
  void dispose() {
    _title.dispose();
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.block == null ? 'Nouveau bloc' : 'Modifier le bloc'),
    content: SizedBox(
      width: 420,
      child: Column(
        mainAxisSize: .min,
        spacing: 12,
        children: [
          TextField(
            controller: _title,
            autofocus: widget.block == null,
            decoration: const InputDecoration(labelText: 'Titre'),
          ),
          TextField(
            controller: _text,
            minLines: 3,
            maxLines: 10,
            decoration: const InputDecoration(
              labelText: 'Texte',
              helperText: '- pour une liste, **gras**, \$formule\$',
            ),
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Annuler'),
      ),
      FilledButton(
        onPressed: () => Navigator.pop(context, (_title.text, _text.text)),
        child: const Text('Enregistrer'),
      ),
    ],
  );
}
