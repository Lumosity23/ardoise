import 'package:flutter/widgets.dart';
import 'package:saber/atlas/updates/app_updates.dart';

/// An older Ardoise that only knows how to update itself, for
/// `essai-mise-a-jour.py`.
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const ColoredBox(color: Color(0xffffcc00)));
  await WidgetsBinding.instance.endOfFrame;
  final updates = AppUpdates(readInstalled: () async => 1);
  await updates.check();
  debugPrint('Found: ${updates.update?.number}');
  await updates.start();
  debugPrint('Not updated: ${updates.problem}');
}
