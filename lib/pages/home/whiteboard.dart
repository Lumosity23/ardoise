import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:saber/components/canvas/save_indicator.dart';
import 'package:saber/data/prefs.dart';
import 'package:saber/data/routes.dart';
import 'package:saber/i18n/strings.g.dart';
import 'package:saber/pages/editor/editor.dart';

class const Whiteboard({super.key}) extends StatelessWidget {
  static const filePath = '/_whiteboard';

  static bool needsToAutoClearWhiteboard =
      stows.autoClearWhiteboardOnExit.value;

  static final _whiteboardKey = GlobalKey<EditorState>(
    debugLabel: 'whiteboard',
  );

  static SavingState? get savingState =>
      _whiteboardKey.currentState?.savingState.value;

  /// Atlas: saves if needed. False if it isn't safe to leave.
  static Future<bool> save() async {
    final editor = _whiteboardKey.currentState;
    if (editor == null) return true;
    if (editor.savingState.value == .waitingToSave) await editor.saveToFile();
    final isSaved = await editor.savingState.settled;
    if (!isSaved) editor.snackBarNeedsToSaveBeforeExiting();
    return isSaved;
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      // Atlas: the back button of the phone goes to the home, not out of the app
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop || !await save() || !context.mounted) return;
        context.go(HomeRoutes.routes.first.path);
      },
      child: Editor(
        key: _whiteboardKey,
        path: filePath,
        customTitle: t.home.titles.whiteboard,
      ),
    );
  }
}
