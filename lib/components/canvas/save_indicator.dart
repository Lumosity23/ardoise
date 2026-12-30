import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:saber/components/theming/adaptive_circular_progress_indicator.dart';
import 'package:saber/data/is_this_a_test.dart';
import 'package:saber/data/routes.dart';

/// Replaces the back button as the
/// [AppBar.leading] widget in the [AppBar]
/// to indicate the state of saving in the editor.
class SaveIndicator extends StatelessWidget {
  const new({super.key, required this.savingState, required this.triggerSave});

  final ValueNotifier<SavingState> savingState;
  final Future<void> Function() triggerSave;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder(
      valueListenable: savingState,
      builder: (context, isSaving, _) {
        return AnimatedSwitcher(
          duration: isThisATest
              ? Duration.zero
              : const Duration(milliseconds: 300),
          child: IconButton(
            key: ValueKey(savingState.value),
            onPressed: () => _onPressed(context),
            icon: switch (savingState.value) {
              .waitingToSave => const Icon(Icons.save),
              .saving => const AdaptiveCircularProgressIndicator(),
              .saved => const Icon(Icons.arrow_back),
            },
          ),
        );
      },
    );
  }

  void _onPressed(BuildContext context) {
    switch (savingState.value) {
      case .waitingToSave:
        _backOnceSaved(context, triggerSave());
      case .saving:
        _backOnceSaved(context);
      case .saved:
        _back(context);
    }
  }

  /// Atlas: one press is enough. Whoever goes on writing stays.
  Future<void> _backOnceSaved(
    BuildContext context, [
    Future<void>? save,
  ]) async {
    await save; // with the picture for the home page
    if (await savingState.settled && context.mounted) _back(context);
  }

  void _back(BuildContext context) {
    final navigator = Navigator.of(context);
    final isWhiteboard = !navigator.canPop();
    if (isWhiteboard) {
      // if on whiteboard, go to "recents" tab of home screen
      context.go(HomeRoutes.routes[0].path);
    } else {
      navigator.pop();
    }
  }
}

enum SavingState { waitingToSave, saving, saved }

extension SavingStateSettled on ValueNotifier<SavingState> {
  /// Whether the save that is running now succeeds.
  Future<bool> get settled {
    if (value != .saving) return .value(value == .saved);
    final done = Completer<bool>();
    late final Timer limit;
    void finish() {
      if (value == .saving || done.isCompleted) return;
      limit.cancel();
      removeListener(finish);
      done.complete(value == .saved);
    }

    limit = Timer(const Duration(seconds: 10), () {
      if (done.isCompleted) return;
      removeListener(finish);
      done.complete(false);
    });
    addListener(finish);
    return done.future;
  }
}
