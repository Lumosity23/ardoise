import 'package:flutter/material.dart' show ThemeMode;
import 'package:saber/atlas/accueil/accueil.dart';
import 'package:saber/data/prefs.dart';
import 'package:stow/stow.dart';

/// A setting that is about the user, and not about the device: the same
/// everywhere, if they want.
class Taste<T> {
  const new _(this.id, this.stow, this._toJson, this._fromJson);

  static Taste<bool> _yesOrNo(String id, Stow<dynamic, bool, dynamic> stow) =>
      ._(id, stow, (value) => value, (json) => json is bool ? json : null);

  /// Those that go from one device to the other. Never a key, a password, nor
  /// what depends on the screen or on the pen.
  static final all = <Taste<dynamic>>[
    Taste<ThemeMode>._(
      'r-theme',
      stows.appTheme,
      (value) => value.name,
      (json) => ThemeMode.values.asNameMap()[json],
    ),
    _yesOrNo('r-lisible', stows.hyperlegibleFont),
    _yesOrNo('r-calculatrice', stows.atlasCalculator),
    _yesOrNo('r-signes', stows.atlasSigns),
    _yesOrNo('r-formes', stows.atlasHoldToShape),
    Taste<List<String>>._(
      'r-cours-agenda',
      stows.atlasEventCourses,
      (value) => value,
      (json) => json is List ? json.whereType<String>().toList() : null,
    ),
  ];

  final String id;
  final Stow<dynamic, T, dynamic> stow;
  final Object? Function(T value) _toJson;
  final T? Function(Object? json) _fromJson;

  Object? get value => _toJson(stow.value);
  bool get isDefault => '$value' == '${_toJson(stow.defaultValue)}';

  /// What this version doesn't know is left alone.
  void take(Object? json) {
    final value = _fromJson(json);
    if (value != null && '$json' != '${this.value}') stow.value = value;
  }
}

/// What the user chose for a [Taste], and when.
class TasteChoice extends Shared {
  const new({
    required super.id,
    required super.changed,
    super.isDeleted,
    required this.value,
  });

  factory fromJson(dynamic json) => TasteChoice(
    id: json['id'] as String,
    changed: (json['maj'] as num).round(),
    value: json['valeur'],
  );

  final Object? value;

  @override
  Map<String, Object?> toJson() => {'id': id, 'maj': changed, 'valeur': value};
}
