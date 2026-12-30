import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:saber/atlas/harness/provider.dart';

/// What is publicly known of a model.
class const ModelFact({
  required final String name,
  final DateTime? released,

  /// The line it belongs to: a new one of the same line replaces it.
  final String? family,

  /// Dollars for a million tokens it reads, and that it writes.
  final (double, double)? price,
  final bool? seesImages,
  final bool? takesTools,

  /// Neither being tried out nor about to go.
  final bool isSettled = true,
});

/// The names, dates and prices of the models, whoever makes them. They come
/// from the catalogue of models.dev, copied in the app by
/// `scripts/ardoise/modeles.py`: nothing is asked over the network. What the
/// provider says itself goes first.
class const ModelFacts(final DateTime date, final Map<String, dynamic> _all) {
  /// When there is nothing but what the providers say.
  static final none = ModelFacts(DateTime(2026), const {});
  static ModelFacts? _known;

  static Future<ModelFacts> load() async {
    if (_known case final known?) return known;
    try {
      final data = await rootBundle.load('assets/modeles.json');
      return _known = ModelFacts.parse(
        utf8.decode(Uint8List.sublistView(data)),
      );
    } catch (error) {
      // the models can be chosen without it
      debugPrint('No catalogue of the models: $error');
      return none;
    }
  }

  factory parse(String text) {
    final json = jsonDecode(text) as Map<String, dynamic>;
    return ModelFacts(
      DateTime.parse(json['date'] as String),
      json['providers'] as Map<String, dynamic>,
    );
  }

  @visibleForTesting
  Iterable<String> idsOf(String provider) =>
      (_all[provider] as Map<String, dynamic>).keys;

  ModelFact of(Provider provider, ModelInfo model) {
    // a plan of OpenAI has the same models as its keys
    final known = _all[provider.access == .chatGpt ? 'openai' : provider.id];
    final fact = (known as Map?)?[model.id] as Map?;
    final price = fact?['price'] as List?;
    return ModelFact(
      name: model.title ?? fact?['name'] as String? ?? model.id,
      released: switch (fact?['released']) {
        final String day => DateTime.tryParse(day),
        _ when model.created > 0 => DateTime.fromMillisecondsSinceEpoch(
          model.created * 1000,
          isUtc: true,
        ),
        _ => null,
      },
      family: fact?['family'] as String?,
      price:
          model.price ??
          switch (price) {
            [final num read, final num written] => (
              read.toDouble(),
              written.toDouble(),
            ),
            _ => null,
          },
      seesImages: model.seesImages ?? fact?['sees'] as bool?,
      takesTools: model.takesTools ?? fact?['tools'] as bool?,
      isSettled: fact?['status'] == null,
    );
  }
}
