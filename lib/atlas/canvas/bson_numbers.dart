import 'package:fixnum/fixnum.dart';

/// A whole number read from a note or from the server: BSON hands back `Int64`
/// for what does not fit 32 bits.
int readInt(Object? value, {int fallback = 0}) => switch (value) {
  (final Int64 value) => value.toInt(),
  (final num value) => value.toInt(),
  _ => fallback,
};
