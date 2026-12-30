import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:go_router/go_router.dart';
import 'package:path/path.dart' as p;
import 'package:saber/atlas/files/file_actions.dart';
import 'package:saber/atlas/files/file_card.dart';
import 'package:saber/atlas/files/new_button.dart';
import 'package:saber/atlas/hall/ardoise_hall.dart';
import 'package:saber/atlas/hall/folders.dart';
import 'package:saber/atlas/places.dart';
import 'package:saber/atlas/ui/course_color.dart';
import 'package:saber/atlas/ui/dialogs.dart';
import 'package:saber/atlas/ui/folder_cover.dart';
import 'package:saber/atlas/ui/whole_words.dart';
import 'package:saber/components/home/sort_button.dart';
import 'package:saber/components/home/syncing_button.dart';
import 'package:saber/components/navbar/responsive_navbar.dart';
import 'package:saber/data/file_manager/file_manager.dart';
import 'package:saber/data/prefs.dart';
import 'package:saber/data/routes.dart';

/// A folder: the ones inside it, its notes and its boards. At the top, the
/// courses.
class BrowsePage extends StatefulHookWidget {
  const new({super.key, String? path}) : initialPath = path;

  final String? initialPath;

  @visibleForTesting
  static DirectoryChildren? overrideChildren;

  @override
  State<BrowsePage> createState() => _BrowsePageState();
}

class _BrowsePageState extends State<BrowsePage> {
  final _selection = FileSelection();
  DirectoryChildren? children;
  StreamSubscription<FileOperation>? _writes;

  /// What was in each folder the last time: it's there at once when one comes
  /// back, at the same place, and read again meanwhile.
  static final _known = <String, DirectoryChildren>{};

  /// The folder, empty at the top.
  String get _path => switch (widget.initialPath) {
    null || '/' => '',
    final path => path,
  };

  @override
  void initState() {
    super.initState();
    _writes = FileManager.fileWriteStream.stream.listen((event) {
      if (event.filePath.startsWith('$_path/')) unawaited(_read());
    });
    ArdoiseHall.instance
      ..addListener(_read)
      ..refresh();
    Folders.instance.addListener(_read);
    children = _known[_path];
    unawaited(_read());
  }

  @override
  void didUpdateWidget(BrowsePage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.initialPath == widget.initialPath) return;
    children = _known[_path];
    _selection.clear();
    unawaited(_read());
  }

  @override
  void dispose() {
    ArdoiseHall.instance.removeListener(_read);
    Folders.instance.removeListener(_read);
    _writes?.cancel();
    _selection.dispose();
    super.dispose();
  }

  Future<void> _read() async {
    final path = _path;
    final read =
        BrowsePage.overrideChildren ??
        await FileManager.getChildrenOfDirectory(
          path.isEmpty ? '/' : path,
          sortMetric: stows.browseSortMetric.value,
        );
    if (read == null) {
      _known.remove(path);
    } else {
      _known[path] = read;
    }
    if (mounted && path == _path) setState(() => children = read);
  }

  void _go(String path) => context.go(HomeRoutes.browseFilePath(path));

  /// The back button of the phone: what is chosen first, then the folder
  /// above, then the home.
  void _back() {
    if (!_selection.isEmpty) return _selection.clear();
    final path = _path;
    if (path.isEmpty) return context.go(HomeRoutes.routes.first.path);
    _go(path.substring(0, path.lastIndexOf('/')));
  }

  @override
  Widget build(BuildContext context) {
    useOnListenableChange(stows.browseSortMetric, _read);
    final isWide = ResponsiveNavbar.isLargeScreen;
    final folders = children?.directories ?? const <String>[];
    final notes = [
      for (final name in children?.files ?? const <String>[]) '$_path/$name',
    ];
    final boards = ArdoiseHall.instance.boardsIn(_path);
    final margin = isWide ? 26.0 : 16.0;
    final isEmpty = children != null && notes.isEmpty && boards.isEmpty;

    final page = Scaffold(
      body: SamePlace(
        name: 'dossier:$_path',
        builder: (context, controller) => CustomScrollView(
          controller: controller,
          slivers: [
            SliverSafeArea(
              bottom: false,
              sliver: SliverToBoxAdapter(
                child: _Header(path: _path, onGo: _go, margin: margin),
              ),
            ),
            if (_path.isEmpty)
              CourseGrid(
                courses: [for (final name in folders) '/$name'],
                padding: .symmetric(horizontal: margin),
              )
            else if (folders.isNotEmpty)
              SliverToBoxAdapter(
                child: Padding(
                  padding: .fromLTRB(margin, 0, margin, 24),
                  child: LayoutBuilder(
                    builder: (context, room) => Wrap(
                      spacing: FolderTile.gap,
                      runSpacing: 18,
                      children: [
                        for (final name in folders)
                          SizedBox(
                            width: FolderTile.widthIn(room.maxWidth),
                            child: FolderTile(
                              path: '$_path/$name',
                              onTap: () => _go('$_path/$name'),
                              onMenu: (position) => FileActions.showFolderMenu(
                                context,
                                position,
                                '$_path/$name',
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            if (_path.isEmpty && !isEmpty)
              SliverToBoxAdapter(
                child: Padding(
                  padding: .fromLTRB(margin, 20, margin, 14),
                  child: Text(
                    'Hors des cours',
                    style: TextTheme.of(context).titleMedium,
                  ),
                ),
              ),
            if (isEmpty && _path.isNotEmpty)
              SliverToBoxAdapter(child: _Empty(folder: _path)),
            FileGrid(
              notes: notes,
              boards: [for (final board in boards) (0, board)],
              selection: _selection,
              padding: .symmetric(horizontal: margin),
            ),
            SliverSafeArea(
              top: false,
              sliver: SliverToBoxAdapter(
                // room for the slate and the button at the bottom
                child: SizedBox(height: math.max(88, margin)),
              ),
            ),
          ],
        ),
      ),
      floatingActionButtonLocation: .centerFloat,
      floatingActionButton: FilesBottomBar(
        selection: _selection,
        folder: _path,
        hasButton: MediaQuery.sizeOf(context).width < 1000 - 236,
      ),
    );
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _back();
      },
      child: page,
    );
  }
}

/// Where one is, the way back, and what can be done with this folder.
class const _Header({
  required final String path,
  required final void Function(String path) onGo,
  required final double margin,
}) extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final colors = ColorScheme.of(context), styles = TextTheme.of(context);
    final parent = path.isEmpty ? '' : path.substring(0, path.lastIndexOf('/'));
    final isPhone =
        !ResponsiveNavbar.isLargeScreen ||
        MediaQuery.sizeOf(context).width < 520;
    return Padding(
      padding: .fromLTRB(margin - 8, 20, margin - 8, 20),
      child: Row(
        children: [
          if (path.isNotEmpty)
            IconButton(
              tooltip: parent.isEmpty ? 'Mes cours' : p.basename(parent),
              onPressed: () => onGo(parent),
              icon: const Icon(Icons.arrow_back),
            )
          else
            const SizedBox(width: 8),
          if (path.isNotEmpty) ...[
            const SizedBox(width: 4),
            ListenableBuilder(
              listenable: stows.atlasCourseColors,
              builder: (context, _) =>
                  CourseSwatch(CourseColor.of(path).cover, size: 26),
            ),
            const SizedBox(width: 12),
          ],
          Expanded(
            child: Column(
              crossAxisAlignment: .start,
              children: [
                if (parent.isNotEmpty)
                  Text(
                    parent.substring(1).replaceAll('/', ' › '),
                    maxLines: 1,
                    overflow: .ellipsis,
                    style: styles.bodyMedium?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                WholeWords(
                  path.isEmpty ? 'Mes cours' : p.basename(path),
                  smallest: 18,
                  style: styles.headlineMedium!.copyWith(
                    fontSize: isPhone ? 24 : 26,
                    height: 1.2,
                  ),
                ),
              ],
            ),
          ),
          if (path.isNotEmpty && !isPhone)
            TextButton.icon(
              // « Théorie » belongs to the course above it
              onPressed: () => context.push(
                RoutePaths.course('/${CourseColor.courseOf(path)}'),
              ),
              icon: const Icon(Icons.map_outlined, size: 18),
              label: const Text('Fiche du cours'),
            ),
          const BrowseSortButton(),
          // the sidebar has it too, when there's one
          if (path.isEmpty &&
              (!ResponsiveNavbar.isLargeScreen ||
                  MediaQuery.sizeOf(context).width < 1000 - 236))
            IconButton(
              tooltip: 'Corbeille',
              onPressed: () => context.push(RoutePaths.bin),
              icon: const Icon(Icons.delete_outline),
            ),
          // in a course, its name needs the room
          if (isPhone && path.isEmpty) const SyncingButton(),
          if (path.isNotEmpty)
            Builder(
              builder: (context) => IconButton(
                tooltip: 'Actions sur ce dossier',
                onPressed: () => FileActions.showFolderMenu(
                  context,
                  underneath(context),
                  path,
                ),
                icon: const Icon(Icons.more_horiz),
              ),
            ),
        ],
      ),
    );
  }
}

class const _Empty({required final String folder}) extends StatelessWidget {
  @override
  Widget build(BuildContext context) => Padding(
    padding: const .symmetric(horizontal: 24, vertical: 48),
    child: Column(
      spacing: 20,
      children: [
        Text(
          'Pas encore de note ici',
          textAlign: .center,
          style: TextTheme.of(context).titleLarge,
        ),
        OutlinedButton.icon(
          onPressed: () => FileActions.import(context, folder),
          icon: const Icon(Icons.file_download_outlined),
          label: const Text('Importer des fichiers'),
        ),
      ],
    ),
  );
}

/// The covers of the courses, and the place of the next one.
class const CourseGrid({
  super.key,
  required final List<String> courses,
  final EdgeInsetsGeometry padding = .zero,
}) extends StatelessWidget {
  @override
  Widget build(BuildContext context) => SliverPadding(
    padding: padding,
    sliver: SliverLayoutBuilder(
      builder: (context, room) {
        const gap = 18.0;
        final width = room.crossAxisExtent;
        final count = math.max(2, ((width + gap) / (232 + gap)).round());
        final cell = (width - gap * (count - 1)) / count;
        return SliverGrid.builder(
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: count,
            crossAxisSpacing: gap,
            mainAxisSpacing: 6,
            mainAxisExtent: CourseCover.heightFor(cell),
          ),
          itemCount: courses.length + 1,
          itemBuilder: (context, index) => index == courses.length
              ? NewCourseTile(onTap: () => FileActions.newFolder(context))
              : CourseCover(
                  key: ValueKey(courses[index]),
                  path: courses[index],
                  onTap: () =>
                      context.go(HomeRoutes.browseFilePath(courses[index])),
                  onMenu: (position) => FileActions.showFolderMenu(
                    context,
                    position,
                    courses[index],
                  ),
                ),
        );
      },
    ),
  );
}
