import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:saber/atlas/cards/cards.dart';
import 'package:saber/atlas/files/file_actions.dart';
import 'package:saber/atlas/files/new_button.dart';
import 'package:saber/atlas/hall/ardoise_hall.dart';
import 'package:saber/atlas/hall/folders.dart';
import 'package:saber/atlas/hall/presence_pill.dart';
import 'package:saber/atlas/hall/search_dialog.dart';
import 'package:saber/atlas/ui/course_color.dart';
import 'package:saber/atlas/ui/folder_cover.dart';
import 'package:saber/components/home/syncing_button.dart';
import 'package:saber/data/prefs.dart';
import 'package:saber/data/routes.dart';
import 'package:saber/pages/home/home.dart';

/// Goes to another page of the home, once what is on the screen is safe.
typedef GoHome = Future<void> Function(String location);

/// Beside every page of the home on a wide screen: the day, the courses, and
/// at the bottom what isn't about the notes.
class Sidebar extends StatefulWidget {
  const new({
    super.key,
    required this.subpage,
    required this.folder,
    required this.onGo,
  });

  final String subpage;

  /// The folder on the screen, null when there's none.
  final String? folder;
  final GoHome onGo;

  static const width = 236.0;

  static Color background(BuildContext context) =>
      Theme.brightnessOf(context) == .light
      ? const Color(0xFFF3F4F0)
      : ColorScheme.of(context).surfaceContainerLow;

  @override
  State<Sidebar> createState() => _SidebarState();
}

class _SidebarState extends State<Sidebar> {
  final _open = <String>{};

  @override
  void initState() {
    super.initState();
    if (!Folders.instance.isRead) unawaited(Folders.instance.read());
    _openTo(widget.folder);
  }

  @override
  void didUpdateWidget(Sidebar old) {
    super.didUpdateWidget(old);
    if (old.folder != widget.folder) _openTo(widget.folder);
  }

  /// Unfolds what leads to [path], and [path] itself.
  void _openTo(String? path) {
    for (
      var folder = path == '/' ? '' : path ?? '';
      folder.isNotEmpty;
      folder = folder.substring(0, folder.lastIndexOf('/'))
    ) {
      _open.add(folder);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = ColorScheme.of(context), styles = TextTheme.of(context);
    final isBrowsing = widget.subpage == HomePage.browseSubpage;
    final isAtRoot = isBrowsing && (widget.folder ?? '/') == '/';
    return Material(
      color: Sidebar.background(context),
      child: SafeArea(
        right: false,
        child: SizedBox(
          width: Sidebar.width,
          child: Column(
            crossAxisAlignment: .stretch,
            children: [
              Padding(
                padding: const .fromLTRB(22, 18, 10, 10),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Ardoise',
                        style: styles.titleLarge?.copyWith(fontSize: 18),
                      ),
                    ),
                    const SyncingButton(),
                    IconButton(
                      tooltip: 'Chercher',
                      onPressed: () => showFileSearch(context),
                      icon: const Icon(Icons.search),
                    ),
                  ],
                ),
              ),
              _Row(
                icon: Icons.calendar_today_outlined,
                label: 'Aujourd’hui',
                isHere: widget.subpage == HomePage.recentSubpage,
                onTap: () => widget.onGo(HomeRoutes.routes.first.path),
              ),
              ListenableBuilder(
                listenable: Cards.instance,
                builder: (context, _) => _Row(
                  icon: Icons.filter_none,
                  label: 'Cartes',
                  count: Cards.instance.due,
                  onTap: () => context.push(RoutePaths.cards),
                ),
              ),
              const SizedBox(height: 18),
              Padding(
                padding: const .only(left: 10, right: 10),
                child: Material(
                  color: isAtRoot
                      ? colors.onSurface.withValues(alpha: .07)
                      : Colors.transparent,
                  borderRadius: const .all(.circular(10)),
                  clipBehavior: .antiAlias,
                  child: InkWell(
                    onTap: () => widget.onGo(HomeRoutes.browseFilePath(null)),
                    child: Row(
                      children: [
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(
                            'Mes cours',
                            style: styles.bodyMedium?.copyWith(
                              color: colors.onSurfaceVariant,
                            ),
                          ),
                        ),
                        IconButton(
                          tooltip: 'Nouveau cours',
                          iconSize: 20,
                          onPressed: () => FileActions.newFolder(context),
                          icon: const Icon(Icons.add),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              Expanded(
                child: ListenableBuilder(
                  listenable: Listenable.merge([
                    Folders.instance,
                    stows.atlasCourseColors,
                  ]),
                  builder: (context, _) => ListView(
                    padding: const .fromLTRB(10, 4, 10, 12),
                    children: [
                      for (final course in Folders.instance.root.folders)
                        ..._folders(course, 0),
                      const _BinRow(),
                    ],
                  ),
                ),
              ),
              const PresencePill(hidesAbsence: true),
              Padding(
                padding: const .fromLTRB(16, 4, 16, 6),
                child: NewButton(
                  folder: isBrowsing ? widget.folder : null,
                  isWide: true,
                ),
              ),
              Padding(
                padding: const .fromLTRB(8, 0, 8, 10),
                child: Row(
                  mainAxisAlignment: .spaceEvenly,
                  children: [
                    for (final button in [
                      ...toolButtons(context),
                      IconButton(
                        tooltip: 'Réglages',
                        isSelected: widget.subpage == HomePage.settingsSubpage,
                        onPressed: () =>
                            widget.onGo(HomeRoutes.routes.last.path),
                        icon: const Icon(Icons.settings_outlined),
                      ),
                    ])
                      // narrower when there are many
                      Flexible(child: button),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Iterable<Widget> _folders(FolderNode node, int depth) sync* {
    final isOpen = _open.contains(node.path);
    yield _FolderRow(
      key: ValueKey(node.path),
      node: node,
      depth: depth,
      isOpen: isOpen,
      isHere:
          widget.subpage == HomePage.browseSubpage &&
          widget.folder == node.path,
      onTap: () => widget.onGo(HomeRoutes.browseFilePath(node.path)),
      onFold: () => setState(
        () => isOpen ? _open.remove(node.path) : _open.add(node.path),
      ),
    );
    if (!isOpen) return;
    for (final folder in node.folders) yield* _folders(folder, depth + 1);
  }
}

/// The teacher and the light: what isn't about the notes.
List<Widget> toolButtons(BuildContext context) {
  final isDark = Theme.brightnessOf(context) == .dark;
  return [
    if (ArdoiseHall.instance.isPaired &&
        ArdoiseHall.instance.shares(.teacher)) ...[
      IconButton(
        tooltip: 'Le prof',
        onPressed: () => context.push(RoutePaths.claude),
        icon: const Icon(Icons.school_outlined),
      ),
    ],
    IconButton(
      tooltip: isDark ? 'Mode clair' : 'Mode sombre',
      onPressed: () => stows.appTheme.value = isDark ? .light : .dark,
      icon: Icon(isDark ? Icons.light_mode_outlined : Icons.contrast),
    ),
  ];
}

class const _Row({
  required final IconData icon,
  required final String label,
  required final VoidCallback onTap,
  final bool isHere = false,
  final int count = 0,
}) extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final colors = ColorScheme.of(context), styles = TextTheme.of(context);
    return Padding(
      padding: const .symmetric(horizontal: 10, vertical: 1),
      child: Material(
        color: isHere
            ? colors.onSurface.withValues(alpha: .07)
            : Colors.transparent,
        borderRadius: const .all(.circular(10)),
        clipBehavior: .antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Container(
            height: 42,
            padding: const .symmetric(horizontal: 12),
            child: Row(
              spacing: 14,
              children: [
                Icon(icon, size: 18),
                Expanded(
                  child: Text(
                    label,
                    style: styles.bodyLarge?.copyWith(fontWeight: .w600),
                  ),
                ),
                if (count > 0)
                  Text(
                    '$count',
                    semanticsLabel: '$count à revoir',
                    style: styles.bodyMedium?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Under the courses, and quieter than them.
class const _BinRow() extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final color = ColorScheme.of(context).onSurfaceVariant;
    return Padding(
      padding: const .only(top: 8),
      child: InkWell(
        onTap: () => context.push(RoutePaths.bin),
        borderRadius: const .all(.circular(10)),
        child: SizedBox(
          height: 40,
          child: Row(
            children: [
              const SizedBox(width: 26),
              Icon(Icons.delete_outline, size: 18, color: color),
              const SizedBox(width: 10),
              Text(
                'Corbeille',
                style: TextTheme.of(context).bodyMedium?.copyWith(color: color),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class const _FolderRow({
  super.key,
  required final FolderNode node,
  required final int depth,
  required final bool isOpen,
  required final bool isHere,
  required final VoidCallback onTap,
  required final VoidCallback onFold,
}) extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final colors = ColorScheme.of(context), styles = TextTheme.of(context);
    final color = CourseColor.of(node.path);
    void showMenu(Offset position) =>
        FileActions.showFolderMenu(context, position, node.path);
    return GestureDetector(
      onSecondaryTapUp: (tap) => showMenu(tap.globalPosition),
      onLongPressStart: (press) => showMenu(press.globalPosition),
      child: Material(
        color: isHere
            ? colors.onSurface.withValues(alpha: .07)
            : Colors.transparent,
        borderRadius: const .all(.circular(10)),
        clipBehavior: .antiAlias,
        child: InkWell(
          onTap: onTap,
          child: SizedBox(
            height: depth == 0 ? 40 : 36,
            child: Row(
              children: [
                SizedBox(width: 16.0 * depth),
                if (node.folders.isEmpty)
                  const SizedBox(width: 28)
                else
                  InkResponse(
                    radius: 18,
                    onTap: onFold,
                    child: Tooltip(
                      message: isOpen ? 'Replier' : 'Déplier',
                      child: SizedBox(
                        width: 28,
                        height: 36,
                        child: Icon(
                          isOpen ? Icons.expand_more : Icons.chevron_right,
                          size: 18,
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ),
                if (depth == 0)
                  CourseSwatch(color.cover)
                else
                  Icon(
                    Icons.folder_outlined,
                    size: 16,
                    color: color.mark(colors.brightness),
                  ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    node.name,
                    maxLines: 1,
                    overflow: .ellipsis,
                    style: depth == 0
                        ? styles.bodyLarge?.copyWith(
                            fontSize: 15,
                            fontWeight: .w600,
                          )
                        : styles.bodyMedium,
                  ),
                ),
                const SizedBox(width: 8),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The same with only pictures, where there isn't room for more.
class const SideRail({
  super.key,
  required final String subpage,
  required final String? folder,
  required final GoHome onGo,
}) extends StatelessWidget {
  static const width = 68.0;

  @override
  Widget build(BuildContext context) {
    final colors = ColorScheme.of(context);
    Widget button(
      IconData icon,
      String label,
      VoidCallback onTap, {
      bool isHere = false,
      int count = 0,
    }) => IconButton(
      tooltip: label,
      onPressed: onTap,
      style: IconButton.styleFrom(
        fixedSize: const Size.square(48),
        backgroundColor: isHere
            ? colors.onSurface.withValues(alpha: .08)
            : null,
        shape: const RoundedRectangleBorder(borderRadius: .all(.circular(12))),
      ),
      icon: Badge.count(
        count: count,
        isLabelVisible: count > 0,
        child: Icon(icon),
      ),
    );

    return Material(
      color: Sidebar.background(context),
      child: SafeArea(
        right: false,
        child: SizedBox(
          width: width,
          child: LayoutBuilder(
            builder: (context, room) => SingleChildScrollView(
              child: ConstrainedBox(
                constraints: BoxConstraints(minHeight: room.maxHeight),
                child: IntrinsicHeight(
                  child: Column(
                    spacing: 4,
                    children: [
                      const SizedBox(height: 8),
                      button(
                        Icons.search,
                        'Chercher',
                        () => showFileSearch(context),
                      ),
                      button(
                        Icons.calendar_today_outlined,
                        'Aujourd’hui',
                        () => onGo(HomeRoutes.routes.first.path),
                        isHere: subpage == HomePage.recentSubpage,
                      ),
                      ListenableBuilder(
                        listenable: Cards.instance,
                        builder: (context, _) => button(
                          Icons.filter_none,
                          'Cartes',
                          () => context.push(RoutePaths.cards),
                          count: Cards.instance.due,
                        ),
                      ),
                      button(
                        Icons.folder_outlined,
                        'Mes cours',
                        () => onGo(HomeRoutes.browseFilePath(null)),
                        isHere: subpage == HomePage.browseSubpage,
                      ),
                      const Spacer(),
                      const SyncingButton(),
                      ...toolButtons(context),
                      button(
                        Icons.settings_outlined,
                        'Réglages',
                        () => onGo(HomeRoutes.routes.last.path),
                        isHere: subpage == HomePage.settingsSubpage,
                      ),
                      const SizedBox(height: 8),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
