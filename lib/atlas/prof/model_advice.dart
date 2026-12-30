import 'dart:math';

import 'package:saber/atlas/harness/provider.dart';
import 'package:saber/atlas/prof/model_facts.dart';

/// One of the few models shown first.
class const Advice({
  required final ModelInfo model,
  required final String title,

  /// A word or two beside its name.
  final String? tag,
  final String use = '',

  /// The one to take without thinking.
  final bool isBest = false,
});

/// Chooses the few models worth showing first: a provider may have hundreds.
///
/// Nothing is judged from a name, whoever the maker is: it's the newest of each
/// line, sorted by what its maker asks for it. When the prices aren't known, it
/// is empty, and all the models are shown as they come.
List<Advice> adviceOn(
  Provider provider,
  List<ModelInfo> models,
  ModelFacts facts,
) {
  if (provider.access == .claudeCode) return _ofClaudeCode(models);

  final known = [
    for (final model in models) (model: model, fact: facts.of(provider, model)),
  ];
  // OpenAI wants all the ones of a plan, with its names and in its order
  if (provider.access == .chatGpt) {
    final sizes = _sizes(known);
    return [
      for (final one in known)
        Advice(
          model: one.model,
          title: _short(one.fact.name),
          tag: switch (sizes[one.model.id]) {
            0 => 'Léger',
            1 => 'Moyen',
            2 => 'Puissant',
            _ => null,
          },
          use: one.fact.seesImages == false ? blind : '',
        ),
    ];
  }

  if (provider.id == 'openrouter') {
    return [
      for (final maker in _makers)
        if (_middle(
              _lines([
                for (final one in known)
                  if (one.model.id.startsWith('$maker/')) one,
              ]),
            )
            case final one?)
          Advice(
            model: one.model,
            title: _short(one.fact.name),
            use: priceOf(one.fact.price!),
          ),
    ];
  }

  final lines = _lines(known);
  if (lines.length < 2) return const [];
  final middle = lines.length > 2 ? _middle(lines) : null;
  return [
    for (final one in lines)
      Advice(
        model: one.model,
        title: _short(one.fact.name),
        tag: one == lines.first
            ? 'Petit prix'
            : one == lines.last
            ? 'Prix fort'
            : 'Prix moyen',
        use: priceOf(one.fact.price!),
        isBest: one == middle,
      ),
  ];
}

typedef _Known = ({ModelInfo model, ModelFact fact});

/// Whose models are shown first behind a key that has them all.
const _makers = [
  'anthropic', 'openai', 'google', 'mistralai', 'x-ai', 'deepseek', //
];

/// The names it has for its models never change, and it gives no list of them:
/// this one is ours.
List<Advice> _ofClaudeCode(List<ModelInfo> models) => [
  for (final (id, title, use) in const [
    ('', 'Automatique', 'Celui que ton abonnement donne d’habitude'),
    ('sonnet', 'Sonnet', 'Pour un cours normal'),
    ('opus', 'Opus', 'Pour les sujets difficiles. Consomme plus'),
    ('haiku', 'Haiku', 'Pour les petites questions. Consomme peu'),
  ])
    for (final model in models)
      if (model.id == id)
        Advice(model: model, title: title, use: use, isBest: id.isEmpty),
];

/// The newest of each line that can teach, from the cheapest to the dearest.
List<_Known> _lines(List<_Known> known) {
  final able = [
    for (final one in known)
      if (one.fact case ModelFact(
        price: (_, _),
        family: _?,
        released: _?,
        isSettled: true,
        seesImages: true,
        takesTools: true,
      ))
        one,
  ];
  // « gpt-6-luna-healthcare » is « gpt-6-luna » made for something else
  bool isVariant(_Known one) => able.any(
    (other) =>
        one.model.id.startsWith('${other.model.id}-') &&
        !RegExp(r'^\d')
            .hasMatch(one.model.id.substring(other.model.id.length + 1)),
  );
  final newest = <String, _Known>{};
  for (final one in able) {
    if (isVariant(one)) continue;
    final other = newest[one.fact.family!];
    final isNewer =
        other == null ||
        one.fact.released!.isAfter(other.fact.released!) ||
        // the name that will stay when a new one comes out
        one.fact.released == other.fact.released &&
            one.model.id.endsWith('-latest');
    if (isNewer) newest[one.fact.family!] = one;
  }
  if (newest.isEmpty) return const [];
  final last = newest.values
      .map((one) => one.fact.released!)
      .reduce((a, b) => a.isAfter(b) ? a : b);
  return [
    for (final one in newest.values)
      // a line without anything new for so long has been given up
      if (last.difference(one.fact.released!).inDays < 180) one,
  ]..sort((a, b) => a.fact.price!.$2.compareTo(b.fact.price!.$2));
}

_Known? _middle(List<_Known> lines) =>
    lines.isEmpty ? null : lines[(lines.length - 1) ~/ 2];

/// 0 for the cheapest, 2 for the dearest, 1 for those in between.
Map<String, int> _sizes(List<_Known> known) {
  final prices = {
    for (final one in known)
      if (one.fact.price case (_, final written)) one.model.id: written,
  };
  if (prices.isEmpty) return const {};
  final low = prices.values.reduce(min), high = prices.values.reduce(max);
  if (low == high) return const {};
  return prices.map(
    (id, price) => MapEntry(id, price == low ? 0 : (price == high ? 2 : 1)),
  );
}

const blind = 'Ne voit pas ton écriture : tu réponds au clavier';

String priceOf((double, double) price) => price.$1 == 0 && price.$2 == 0
    ? 'Gratuit'
    : '${_dollars(price.$1)} \$ lu, ${_dollars(price.$2)} \$ écrit, '
          'le million de tokens';

String _dollars(double price) => price == 0
    ? '0'
    : price
          .toStringAsFixed(price < .1 ? 3 : 2)
          .replaceFirst(RegExp(r'\.?0+$'), '')
          .replaceFirst('.', ',');

/// Without its maker, nor what the catalogue adds: « Google: Gemini 3 Flash »,
/// « Mistral Large (latest) ».
String _short(String name) => name
    .replaceFirst(RegExp('^[^:]+: '), '')
    .replaceFirst(RegExp(r' \(latest\)$'), '');

/// How people call it: « Mistral Large » rather than `mistral-large-latest`.
String modelName(ModelInfo model) {
  if (model.id.isEmpty) return 'Modèle automatique';
  if (model.title case final title?) return _short(title);
  final id = model.id.substring(model.id.lastIndexOf('/') + 1);
  return id
      .replaceFirst(RegExp(r'-latest$'), '')
      .replaceFirst(RegExp('^gpt-'), 'GPT-')
      .split('-')
      .map(
        (word) =>
            word.isEmpty ? word : word[0].toUpperCase() + word.substring(1),
      )
      .join(' ')
      .replaceFirst('GPT ', 'GPT-');
}
