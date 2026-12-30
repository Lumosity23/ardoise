import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:saber/data/prefs.dart';

/// A phone is for reading: the first time a note is opened on one, the finger
/// moves the sheet instead of writing on it. This is only done once, so the
/// hand button of the toolbar has the last word afterwards.
Future<void> letPhoneRead(BuildContext context) async {
  if (defaultTargetPlatform != .android && defaultTargetPlatform != .iOS) {
    return;
  }
  // The display and not the window: a tablet may show two apps side by side.
  final display = View.of(context).display;
  if (display.size.isEmpty) return;
  final isPhone = display.size.shortestSide / display.devicePixelRatio < 600;

  await Future.wait([
    stows.phoneReads.waitUntilRead(),
    stows.editorFingerDrawing.waitUntilRead(),
  ]);
  if (stows.phoneReads.value) return;
  stows.phoneReads.value = true;
  if (isPhone) stows.editorFingerDrawing.value = false;
}
