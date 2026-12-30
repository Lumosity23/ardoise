import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:saber/atlas/files/file_actions.dart';
import 'package:saber/atlas/files/file_card.dart';
import 'package:saber/atlas/hall/ardoise_actions.dart';
import 'package:saber/atlas/hall/ardoise_hall.dart';
import 'package:saber/atlas/ui/ardoise_theme.dart';
import 'package:saber/atlas/ui/dialogs.dart';
import 'package:saber/data/file_manager/file_manager.dart';
import 'package:saber/data/routes.dart';
import 'package:saber/i18n/strings.g.dart';

/// Everything new that can be put in [folder], from a menu over [position].
Future<void> showNewMenu(
  BuildContext context,
  Offset position,
  String? folder,
) {
  final parent = folder == '/' ? '' : folder ?? '';
  Future<void> write(String Function(String path) location) async {
    final path = await FileManager.newFilePath('$parent/');
    if (context.mounted) await context.push(location(path));
  }

  return showActions(context, position, [
    menuAction(
      'Note',
      Icons.article_outlined,
      () => write(RoutePaths.editFilePath),
    ),
    menuAction(
      'Feuille infinie',
      Icons.all_out,
      () => write(RoutePaths.editNewCanvas),
    ),
    menuAction(
      'Tableau blanc',
      Icons.gesture,
      () => context.go(HomeRoutes.whiteboard),
    ),
    menuAction(
      ArdoiseHall.instance.hasWholeServer
          ? 'Ardoise avec Claude'
          : 'Ardoise avec le prof',
      Icons.school_outlined,
      () => createArdoise(context, folder),
    ),
    null,
    menuAction(
      'Importer des fichiers',
      Icons.file_download_outlined,
      () => FileActions.import(context, folder),
    ),
    menuAction(
      parent.isEmpty ? 'Nouveau cours' : 'Nouveau dossier',
      Icons.create_new_folder_outlined,
      () => FileActions.newFolder(context, folder),
    ),
  ]);
}

/// The slate button that makes something new.
class const NewButton({
  super.key,
  required final String? folder,

  /// Whether there's room for words.
  final bool isWide = false,
}) extends StatelessWidget {
  void _show(BuildContext context) {
    final box = context.findRenderObject()! as RenderBox;
    // the button is at the bottom: the menu goes over it
    showNewMenu(context, box.localToGlobal(const Offset(0, -336)), folder);
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.brightnessOf(context) == .dark;
    final background = isDark ? ArdoiseTheme.chalk : ArdoiseTheme.slate;
    final foreground = isDark ? ArdoiseTheme.slate : ArdoiseTheme.chalk;
    final button = Tooltip(
      message: t.home.tooltips.newNote,
      child: Material(
        color: background,
        borderRadius: const .all(.circular(14)),
        clipBehavior: .antiAlias,
        child: InkWell(
          onTap: () => _show(context),
          child: SizedBox(
            height: isWide ? 46 : 56,
            width: isWide ? null : 56,
            child: Row(
              mainAxisAlignment: .center,
              spacing: 10,
              children: [
                Icon(Icons.add, color: foreground),
                if (isWide)
                  Flexible(
                    child: Text(
                      'Nouvelle note',
                      maxLines: 1,
                      overflow: .ellipsis,
                      style: TextStyle(
                        color: foreground,
                        fontSize: 15.5,
                        fontWeight: .w600,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
    if (isWide) return button;
    // it floats over the slates too, which have its colour
    return DecoratedBox(
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surface,
        borderRadius: const .all(.circular(17)),
      ),
      child: Padding(padding: const .all(3), child: button),
    );
  }
}

/// The slate of what is chosen, and the button to make something new where it
/// isn't beside the page.
class const FilesBottomBar({
  super.key,
  required final FileSelection selection,
  required final String? folder,
  required final bool hasButton,
}) extends StatelessWidget {
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: selection,
    builder: (context, _) => selection.isEmpty && hasButton
        ? Align(
            alignment: .bottomRight,
            heightFactor: 1,
            child: Padding(
              padding: const .only(right: 13),
              child: NewButton(folder: folder),
            ),
          )
        : SelectionBar(selection),
  );
}
