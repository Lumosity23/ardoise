import 'package:saber/atlas/stroke_journal.dart';
import 'package:saber/data/prefs.dart';

/// The identifier of this installation, written in every journal operation so
/// that the server can tell which device an operation came from. It is created
/// on first use and kept in the preferences.
String atlasDeviceId() {
  if (stows.atlasDeviceId.value.isEmpty) {
    stows.atlasDeviceId.value = newAtlasId();
  }
  return stows.atlasDeviceId.value;
}
