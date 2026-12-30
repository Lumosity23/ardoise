import 'dart:async';

import 'package:flutter/material.dart';
import 'package:saber/atlas/harness/provider.dart';
import 'package:saber/atlas/prof/model_advice.dart';
import 'package:saber/atlas/prof/model_facts.dart';

/// Asks which model teaches: a few of them with what is known of them, and all
/// the others behind one line.
class ModelChoice extends StatefulWidget {
  const new({
    super.key,
    required this.provider,
    required this.models,
    required this.onChosen,
    this.selected,
    this.problem,
  });

  final Provider provider;
  final List<ModelInfo> models;

  /// Null while one is being tried.
  final ValueChanged<ModelInfo>? onChosen;

  /// The id of the one that teaches now.
  final String? selected;
  final String? problem;

  @override
  State<ModelChoice> createState() => _ModelChoiceState();
}

class _ModelChoiceState extends State<ModelChoice> {
  final _search = TextEditingController();
  ModelFacts? _facts;
  var _advice = const <Advice>[];

  /// Those that aren't among the advised ones.
  bool get _hasMore => widget.models.length > _advice.length;
  var _showsAll = false;

  @override
  void initState() {
    super.initState();
    _search.addListener(() => setState(() {}));
    unawaited(_load());
  }

  Future<void> _load() async {
    final facts = await ModelFacts.load();
    if (!mounted) return;
    setState(() {
      _facts = facts;
      _advice = adviceOn(widget.provider, widget.models, facts);
      _showsAll = _advice.isEmpty;
    });
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final problem = widget.problem;
    final shown = _showsAll ? _found : const <ModelInfo>[];
    if (_facts == null) return const SizedBox();
    return CustomScrollView(
      slivers: [
        SliverPadding(
          padding: const .fromLTRB(16, 8, 16, 0),
          sliver: SliverList.list(
            children: [
              if (problem != null)
                Padding(
                  padding: const .only(bottom: 16),
                  child: Text(
                    problem,
                    style: TextStyle(
                      color: ColorScheme.of(context).error,
                      fontSize: 16,
                    ),
                  ),
                ),
              for (final advice in _advice)
                Padding(
                  padding: const .only(bottom: 10),
                  child: _AdviceCard(
                    advice,
                    isSelected: advice.model.id == widget.selected,
                    onTap: switch (widget.onChosen) {
                      null => null,
                      final choose => () => choose(advice.model),
                    },
                  ),
                ),
              if (_source case final source?)
                Padding(
                  padding: const .fromLTRB(4, 4, 4, 8),
                  child: Text(
                    source,
                    style: TextTheme.of(context).bodyMedium?.copyWith(
                      color: ColorScheme.of(context).onSurfaceVariant,
                    ),
                  ),
                ),
              if (_advice.isNotEmpty && _hasMore)
                TextButton.icon(
                  onPressed: () => setState(() => _showsAll = !_showsAll),
                  iconAlignment: .end,
                  icon: Icon(_showsAll ? Icons.expand_less : Icons.expand_more),
                  label: Text(
                    _showsAll
                        ? 'Cacher les autres'
                        : 'Voir les ${widget.models.length} modèles',
                  ),
                ),
              if (_showsAll)
                Padding(
                  padding: const .only(top: 6, bottom: 8),
                  child: TextField(
                    controller: _search,
                    autocorrect: false,
                    decoration: const InputDecoration(
                      prefixIcon: Icon(Icons.search),
                      hintText: 'Chercher un modèle',
                    ),
                  ),
                ),
              if (_showsAll && shown.isEmpty)
                const Padding(
                  padding: .all(32),
                  child: Text('Aucun modèle de ce nom', textAlign: .center),
                ),
            ],
          ),
        ),
        SliverList.builder(
          itemCount: shown.length,
          itemBuilder: (context, index) => _row(shown[index]),
        ),
        const SliverSafeArea(
          top: false,
          sliver: SliverToBoxAdapter(child: SizedBox(height: 24)),
        ),
      ],
    );
  }

  List<ModelInfo> get _found {
    final words = _search.text.toLowerCase().split(RegExp(r'\s+'));
    return [
      for (final model in widget.models)
        if (words.every(
          '${model.id} ${model.title ?? ''}'.toLowerCase().contains,
        ))
          model,
    ];
  }

  Widget _row(ModelInfo model) {
    final about = _about(model), choose = widget.onChosen;
    return ListTile(
      enabled: choose != null && model.takesTools != false,
      title: Text(model.title ?? model.id),
      subtitle: about.isEmpty ? null : Text(about),
      trailing: model.id == widget.selected ? const Icon(Icons.check) : null,
      onTap: () => choose?.call(model),
    );
  }

  /// Where what is said of them comes from.
  String? get _source {
    final facts = _facts;
    if (facts == null || widget.provider.access == .claudeCode) return null;
    if (_advice.every((advice) => advice.tag == null && advice.use.isEmpty)) {
      return null;
    }
    String two(int number) => '$number'.padLeft(2, '0');
    final day =
        '${two(facts.date.day)}/${two(facts.date.month)}/${facts.date.year}';
    return widget.provider.isPlan
        ? 'Léger ou puissant : d’après les prix publics d’OpenAI au $day.'
        : 'Plus cher veut souvent dire plus fort. Prix au $day.';
  }

  String _about(ModelInfo model) {
    final fact = _facts!.of(widget.provider, model);
    return [
      if (fact.takesTools == false)
        'Ne sait pas se servir du tableau'
      else if (fact.seesImages == false)
        blind,
      if (fact.price case final price? when !widget.provider.isPlan)
        priceOf(price),
    ].join(' · ');
  }
}

class const _AdviceCard(
  final Advice advice, {
  required final bool isSelected,
  required final VoidCallback? onTap,
}) extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final colors = ColorScheme.of(context), styles = TextTheme.of(context);
    const radius = BorderRadius.all(.circular(14));
    return Material(
      color: isSelected ? colors.primaryContainer : colors.surfaceContainer,
      shape: RoundedRectangleBorder(
        borderRadius: radius,
        side: isSelected
            ? BorderSide(color: colors.primary, width: 2)
            : BorderSide(color: colors.outlineVariant),
      ),
      clipBehavior: .antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const .symmetric(horizontal: 18, vertical: 16),
          child: Row(
            spacing: 12,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: .start,
                  spacing: 4,
                  children: [
                    Wrap(
                      spacing: 10,
                      runSpacing: 4,
                      crossAxisAlignment: .center,
                      children: [
                        Text(advice.title, style: styles.titleMedium),
                        if (advice.isBest || advice.tag != null)
                          Text(
                            [?advice.tag, if (advice.isBest) 'pour commencer']
                                .join(', ')
                                .replaceFirst(
                                  'pour',
                                  advice.tag == null ? 'Pour' : 'pour',
                                ),
                            style: styles.labelLarge?.copyWith(
                              color: colors.primary,
                            ),
                          ),
                      ],
                    ),
                    if (advice.use.isNotEmpty)
                      Text(
                        advice.use,
                        style: styles.bodyMedium?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                  ],
                ),
              ),
              Icon(
                isSelected ? Icons.check_circle : Icons.chevron_right,
                color: isSelected ? colors.primary : colors.onSurfaceVariant,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
