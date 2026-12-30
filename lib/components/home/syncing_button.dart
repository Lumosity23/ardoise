import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:saber/atlas/accueil/accueil.dart';
import 'package:saber/atlas/hall/ardoise_hall.dart';
import 'package:saber/atlas/sync/atlas_sync_service.dart';
import 'package:saber/components/theming/adaptive_icon.dart';

/// Atlas: reloads everything that comes from the server: the notes, the boards
/// and their folders.
class const SyncingButton({super.key}) extends HookWidget {
  /// Whether to force the button to look tappable (for screenshots).
  @visibleForTesting
  static var debugForceButtonActive = false;

  static Future<void> reload() => Future.wait([
    ArdoiseHall.instance.refresh(),
    AtlasSyncService.instance.syncAll(),
    Accueil.instance.refresh(fresh: true),
  ]);

  @override
  Widget build(BuildContext context) {
    final status = useValueListenable(AtlasSyncService.instance.status);
    final reloading = useState(false);

    Future<void> onPressed() async {
      if (reloading.value) return;
      reloading.value = true;
      try {
        await reload();
      } finally {
        if (context.mounted) reloading.value = false;
      }
      if (!context.mounted) return;
      final status = AtlasSyncService.instance.status.value;
      if (!status.isError) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(status.message)));
    }

    return IconButton(
      tooltip: 'Recharger. ${status.message}',
      onPressed: () => unawaited(onPressed()),
      padding: const .all(4),
      constraints: const BoxConstraints(
        minWidth: kMinInteractiveDimension,
        minHeight: kMinInteractiveDimension,
      ),
      icon: Stack(
        alignment: .center,
        children: [
          if (reloading.value || status.isRunning)
            const SizedBox.square(
              dimension: 34,
              child: CircularProgressIndicator(
                strokeWidth: 2.5,
                semanticsLabel: 'Synchronisation en cours',
              ),
            ),
          const AdaptiveIcon(
            icon: Icons.sync,
            cupertinoIcon: CupertinoIcons.arrow_2_circlepath,
          ),
        ],
      ),
    );
  }
}
