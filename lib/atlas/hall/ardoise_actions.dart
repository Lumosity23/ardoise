import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:go_router/go_router.dart';
import 'package:saber/atlas/files/course_folders.dart';
import 'package:saber/atlas/hall/ardoise_hall.dart';
import 'package:saber/atlas/ui/dialogs.dart';
import 'package:saber/data/routes.dart';

/// Runs [action], and says why when it can't be done.
Future<T?> tryArdoise<T>(
  BuildContext context,
  Future<T> Function() action,
) async {
  final messenger = ScaffoldMessenger.maybeOf(context);
  try {
    return await action();
  } on ArdoiseNotPaired {
    // the page explains how to authorise this device
    if (context.mounted) context.push(RoutePaths.board());
  } on ArdoiseException catch (e) {
    messenger?.showSnackBar(SnackBar(content: Text(e.message)));
  }
  return null;
}

Future<void> createArdoise(BuildContext context, String? folder) async {
  final hall = ArdoiseHall.instance;
  if (hall.hasServer && hall.state == .notPaired) {
    context.push(RoutePaths.board());
    return;
  }
  final name = await askName(context, 'Nouvelle Ardoise', 'Créer');
  if (name == null || !context.mounted) return;
  final id = await tryArdoise(
    context,
    () => hall.create(name, CourseFolders.forBoard(folder)),
  );
  if (id != null && context.mounted) context.push(RoutePaths.board(id));
}

Future<void> renameArdoise(BuildContext context, Ardoise board) async {
  final name = await askName(
    context,
    'Renommer',
    'Renommer',
    initial: board.name,
  );
  if (name == null || name == board.name || !context.mounted) return;
  await tryArdoise(context, () => ArdoiseHall.instance.rename(board, name));
}

Future<void> moveArdoise(BuildContext context, Ardoise board) async {
  final folder = await pickFolder(
    context,
    'Déplacer « ${board.name} »',
    current: board.folder,
  );
  if (folder == null || folder == board.folder || !context.mounted) return;
  await tryArdoise(context, () => ArdoiseHall.instance.move(board, folder));
}

/// Shows the QR code that authorises another device.
Future<void> addDevice(BuildContext context) async {
  final link = await tryArdoise(context, ArdoiseHall.instance.pairingLink);
  if (link == null || !context.mounted) return;
  await showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Ajouter un appareil'),
      content: SizedBox(
        width: 280,
        child: Column(
          mainAxisSize: .min,
          children: [
            ColoredBox(
              color: Colors.white,
              child: Padding(
                padding: const .all(16),
                child: SvgPicture.string(link.svg, width: 220, height: 220),
              ),
            ),
            const SizedBox(height: 16),
            const Text(
              'Scanne ce code avec l’appareil, ou colle le lien dans son app. '
              'Il sert une seule fois, pendant 10 minutes.',
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Clipboard.setData(ClipboardData(text: link.url)),
          child: const Text('Copier le lien'),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Fermer'),
        ),
      ],
    ),
  );
}
