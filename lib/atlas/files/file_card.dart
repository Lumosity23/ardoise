import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:animations/animations.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:path/path.dart' as p;
import 'package:saber/atlas/files/file_actions.dart';
import 'package:saber/atlas/files/note_files.dart';
import 'package:saber/atlas/files/note_kind.dart';
import 'package:saber/atlas/files/note_paper.dart';
import 'package:saber/atlas/hall/ardoise_hall.dart';
import 'package:saber/atlas/tabs/notes_page.dart';
import 'package:saber/atlas/ui/ardoise_theme.dart';
import 'package:saber/atlas/ui/course_color.dart';
import 'package:saber/atlas/ui/dialogs.dart';
import 'package:saber/atlas/ui/folder_cover.dart';
import 'package:saber/atlas/ui/paper.dart';
import 'package:saber/components/canvas/invert_widget.dart';
import 'package:saber/components/home/sync_indicator.dart';
import 'package:saber/data/file_manager/file_manager.dart';
import 'package:saber/data/prefs.dart';
import 'package:saber/data/routes.dart';
import 'package:saber/pages/editor/editor.dart';

/// The notes the user chose, to do the same thing with all of them.
class FileSelection extends ChangeNotifier {
  final _notes = <String>{};
  List<String> get notes => List.unmodifiable(_notes);
  int get length => _notes.length;
  bool get isEmpty => _notes.isEmpty;
  bool contains(String note) => _notes.contains(note);

  void toggle(String note) {
    if (!_notes.remove(note)) _notes.add(note);
    notifyListeners();
  }

  void addAll(Iterable<String> notes) {
    _notes.addAll(notes);
    notifyListeners();
  }

  /// What was moved or deleted can't stay chosen.
  void forgetMissing() {
    _notes.removeWhere(
      (note) =>
          !FileManager.doesFileExist(note + Editor.extension) &&
          !FileManager.doesFileExist(note + Editor.extensionOldJson),
    );
    notifyListeners();
  }

  void clear() {
    if (_notes.isEmpty) return;
    _notes.clear();
    notifyListeners();
  }
}

/// The shape every file has among the others: a picture on the colour of its
/// course, its name under it, and what can be done with it.
abstract final class FileCard {
  static const corners = BorderRadius.all(.circular(14));
  static const pictureRatio = 1.18;
  static const captionHeight = 62.0;

  static double heightFor(double width) => width / pictureRatio + captionHeight;

  /// What the file lies on: the colour of its course, very light.
  static Color mat(BuildContext context, String folder) {
    final colors = ColorScheme.of(context);
    final cover = CourseColor.courseOf(folder) == null
        ? colors.outline
        : CourseColor.of(folder).cover;
    return Color.alphaBlend(
      cover.withValues(alpha: colors.brightness == .light ? .16 : .38),
      colors.surface,
    );
  }
}

/// A note: its kind is seen before it's read. Sheets of paper, a sheet
/// without edges, a PDF or a picture.
class NoteCard extends StatefulWidget {
  new({required this.note, required this.selection, this.showsCourse = false})
    : super(key: ValueKey('NoteCard$note'));

  /// Its path, without extension.
  final String note;
  final FileSelection selection;

  /// Whether to say what course it's from rather than how long it is.
  final bool showsCourse;

  @override
  State<NoteCard> createState() => _NoteCardState();
}

class _NoteCardState extends State<NoteCard> {
  StreamSubscription<FileOperation>? _writes;
  Timer? _soon;
  NoteInfo? _info;

  /// How many times the picture was read, for a change to be seen.
  var _version = 0;

  @override
  void initState() {
    super.initState();
    _writes = FileManager.fileWriteStream.stream.listen((event) {
      final path = event.filePath;
      if (path == widget.note || path == '${widget.note}${Editor.extension}.p')
        _readSoon();
    });
    unawaited(_readInfo());
    unawaited(NoteFiles.refreshPicture(widget.note));
  }

  @override
  void dispose() {
    _soon?.cancel();
    _writes?.cancel();
    super.dispose();
  }

  void _readSoon([Duration delay = const Duration(milliseconds: 300)]) {
    _soon?.cancel();
    _soon = Timer(delay, () async {
      await _picture?.evict();
      if (!mounted) return;
      setState(() => _version++);
      unawaited(NoteFiles.refreshPicture(widget.note));
      await _readInfo();
    });
  }

  Future<void> _readInfo() async {
    final info = await NoteInfos.of(widget.note);
    if (mounted && info != null) setState(() => _info = info);
  }

  ImageProvider? get _picture => pictureOf(widget.note);

  String get _folder => p.dirname(widget.note);

  String get _detail {
    if (widget.showsCourse) {
      if (CourseColor.courseOf(_folder) case final course?) return course;
    }
    final file = widget.note + Editor.extension;
    return [
      ?_info?.pagesLabel,
      if (FileManager.doesFileExist(file))
        lastTouched(FileManager.lastModified(file), DateTime.now()),
    ].join(' · ');
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([
      widget.selection,
      stows.atlasCourseColors,
      stows.editorAutoInvert,
    ]),
    builder: (context, _) {
      final selection = widget.selection;
      final isSelected = selection.contains(widget.note);
      final colors = ColorScheme.of(context);
      void toggle() => selection.toggle(widget.note);

      return OpenContainer(
        tappable: false,
        clipBehavior: Clip.none,
        closedElevation: 0,
        closedColor: Colors.transparent,
        closedShape: const RoundedRectangleBorder(
          borderRadius: FileCard.corners,
        ),
        openColor: colors.surface,
        middleColor: colors.surface,
        transitionDuration: MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : const Duration(milliseconds: 300),
        routeSettings: RouteSettings(
          name: RoutePaths.editFilePath(widget.note),
        ),
        openBuilder: (context, _) => NotesPage(path: widget.note),
        onClosed: (_) => _readSoon(const Duration(milliseconds: 500)),
        closedBuilder: (context, open) {
          void showMenu(Offset position) => FileActions.showNoteMenu(
            context,
            position,
            widget.note,
            onOpen: open,
            onSelect: toggle,
          );
          return _CardLayout(
            name: p.basename(widget.note),
            detail: _detail,
            mark: widget.showsCourse && CourseColor.courseOf(_folder) != null
                ? CourseSwatch(CourseColor.of(_folder).cover, size: 13)
                : Icon(
                    (_info?.kind ?? .pages).icon,
                    size: 15,
                    color: colors.onSurfaceVariant,
                    semanticLabel: _info?.kind.label,
                  ),
            isSelected: isSelected,
            isSelecting: !selection.isEmpty,
            onTap: selection.isEmpty ? open : toggle,
            onLongPress: toggle,
            onMenu: showMenu,
            picture: Stack(
              fit: .expand,
              children: [
                _FilePicture(
                  key: ValueKey(_version),
                  kind: _info?.kind ?? .pages,
                  pages: _info?.pages ?? 1,
                  picture: _picture,
                  mat: FileCard.mat(context, _folder),
                ),
                SyncIndicator(filePath: widget.note),
              ],
            ),
          );
        },
      );
    },
  );
}

class const _CardLayout({
  required final String name,
  required final String detail,
  required final Widget mark,
  required final Widget picture,
  required final VoidCallback onTap,
  required final void Function(Offset position) onMenu,
  final VoidCallback? onLongPress,
  final bool isSelected = false,
  final bool isSelecting = false,
}) extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final colors = ColorScheme.of(context), styles = TextTheme.of(context);
    return Semantics(
      button: true,
      selected: isSelecting ? isSelected : null,
      child: Material(
        type: .transparency,
        child: GestureDetector(
          onSecondaryTapUp: (tap) => onMenu(tap.globalPosition),
          onLongPressStart: onLongPress == null
              ? (tap) => onMenu(tap.globalPosition)
              : null,
          child: InkWell(
            borderRadius: FileCard.corners,
            onTap: onTap,
            onLongPress: onLongPress,
            child: Column(
              crossAxisAlignment: .stretch,
              children: [
                Expanded(
                  child: Stack(
                    fit: .expand,
                    children: [
                      ClipRRect(borderRadius: FileCard.corners, child: picture),
                      IgnorePointer(
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            borderRadius: FileCard.corners,
                            border: isSelected
                                ? Border.all(color: colors.primary, width: 3)
                                : Border.all(
                                    color: colors.onSurface.withValues(
                                      alpha: .08,
                                    ),
                                  ),
                          ),
                        ),
                      ),
                      if (isSelecting)
                        Positioned(
                          left: 10,
                          top: 10,
                          child: _SelectionMark(isSelected),
                        ),
                    ],
                  ),
                ),
                SizedBox(
                  height: FileCard.captionHeight,
                  child: Row(
                    crossAxisAlignment: .start,
                    children: [
                      Expanded(
                        child: Padding(
                          padding: const .only(left: 3, top: 9),
                          child: Column(
                            crossAxisAlignment: .start,
                            spacing: 3,
                            children: [
                              Text(
                                name,
                                maxLines: 1,
                                overflow: .ellipsis,
                                style: styles.titleSmall?.copyWith(
                                  fontWeight: .w600,
                                ),
                              ),
                              Row(
                                spacing: 6,
                                children: [
                                  mark,
                                  Expanded(
                                    child: Text(
                                      detail,
                                      maxLines: 1,
                                      overflow: .ellipsis,
                                      style: styles.bodySmall?.copyWith(
                                        color: colors.onSurfaceVariant,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ),
                      if (!isSelecting)
                        Builder(
                          builder: (context) => IconButton(
                            tooltip: 'Actions',
                            iconSize: 20,
                            color: colors.onSurfaceVariant,
                            constraints: const BoxConstraints.tightFor(
                              width: 36,
                              height: 40,
                            ),
                            padding: .zero,
                            style: const ButtonStyle(
                              tapTargetSize: .shrinkWrap,
                            ),
                            onPressed: () => onMenu(underneath(context)),
                            icon: const Icon(Icons.more_horiz),
                          ),
                        ),
                    ],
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

class const _SelectionMark(final bool isSelected) extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final colors = ColorScheme.of(context);
    return Container(
      width: 24,
      height: 24,
      decoration: BoxDecoration(
        shape: .circle,
        color: isSelected ? colors.primary : colors.surface,
        border: Border.all(
          color: isSelected ? colors.primary : colors.outline,
          width: 1.5,
        ),
      ),
      child: isSelected
          ? Icon(Icons.check, size: 16, color: colors.onPrimary)
          : null,
    );
  }
}

/// What a file looks like, by its kind.
class const _FilePicture({
  super.key,
  required final NoteKind kind,
  required final int pages,
  required final ImageProvider? picture,
  required final Color mat,
}) extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final isDark = Theme.brightnessOf(context) == .dark;
    final inverts = isDark && stows.editorAutoInvert.value;
    final paper = inverts
        ? ArdoiseTheme.slatePaper
        : isDark
        ? const Color(0xFFFCFCFA)
        : Colors.white;
    final image = switch (picture) {
      null => null,
      final picture => Image(
        image: picture,
        fit: .cover,
        alignment: .topCenter,
        gaplessPlayback: true,
        errorBuilder: (_, _, _) => const SizedBox.expand(),
      ),
    };
    // a photo stays as it was taken
    final shown = kind == .image || image == null
        ? image
        : InvertWidget(invert: inverts, child: image);

    return switch (kind) {
      .sheet => ColoredBox(
        color: paper,
        child: shown ?? const DottedPaper(child: SizedBox.expand()),
      ),
      .image when shown != null => shown,
      _ => ColoredBox(
        color: mat,
        child: LayoutBuilder(
          builder: (context, room) {
            final width = room.maxWidth * .62;
            final top = room.maxHeight * .13;
            final left = (room.maxWidth - width) / 2;
            final under = math.min(pages - 1, 2);
            return Stack(
              children: [
                // the pages under the first one
                for (var i = under; i > 0; i--)
                  Positioned(
                    left: left + 5.0 * i,
                    top: top - 5.0 * i,
                    width: width,
                    bottom: 0,
                    child: _Sheet(
                      Color.lerp(paper, mat, .22 * i)!,
                      isDark: isDark,
                    ),
                  ),
                Positioned(
                  left: left,
                  top: top,
                  width: width,
                  bottom: 0,
                  child: _Sheet(paper, isDark: isDark, child: shown),
                ),
                if (kind == .pdf)
                  Positioned(
                    left: left - 9,
                    bottom: room.maxHeight * .12,
                    child: const _Chip('PDF'),
                  ),
              ],
            );
          },
        ),
      ),
    };
  }
}

class const _Sheet(
  final Color color, {
  required final bool isDark,
  final Widget? child,
}) extends StatelessWidget {
  static const _corners = BorderRadius.vertical(top: .circular(5));

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: color,
      borderRadius: _corners,
      boxShadow: [
        BoxShadow(
          color: Colors.black.withValues(alpha: isDark ? .45 : .13),
          blurRadius: 9,
          offset: const Offset(0, 2),
        ),
      ],
    ),
    child: ClipRRect(
      borderRadius: _corners,
      child: child ?? const SizedBox.expand(),
    ),
  );
}

class const _Chip(final String text) extends StatelessWidget {
  @override
  Widget build(BuildContext context) => Container(
    padding: const .symmetric(horizontal: 8, vertical: 4),
    decoration: const BoxDecoration(
      color: ArdoiseTheme.slate,
      borderRadius: .all(.circular(6)),
    ),
    child: Text(
      text,
      style: const TextStyle(
        color: ArdoiseTheme.chalk,
        fontSize: 11,
        height: 1.2,
        fontWeight: .w700,
        letterSpacing: .4,
      ),
    ),
  );
}

/// A board of the teacher: a slate among the papers, with their mark.
class BoardCard extends StatefulWidget {
  new({required this.board, this.showsCourse = false})
    : super(key: ValueKey('BoardCard${board.id}'));

  final Ardoise board;
  final bool showsCourse;

  @override
  State<BoardCard> createState() => _BoardCardState();
}

class _BoardCardState extends State<BoardCard> {
  late var _thumbnail = ArdoiseHall.instance.thumbnail(widget.board);

  @override
  void didUpdateWidget(BoardCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    // It's kept there: only one that failed is asked for again
    _thumbnail = ArdoiseHall.instance.thumbnail(widget.board);
  }

  @override
  Widget build(BuildContext context) {
    final board = widget.board;
    return _CardLayout(
      name: board.name,
      detail: widget.showsCourse
          ? CourseColor.courseOf(board.folder) ?? 'Ardoise'
          : [
              'Ardoise',
              if (board.lastWorked case final time?)
                lastTouched(time, DateTime.now()),
            ].join(' · '),
      mark: Icon(
        Icons.school_outlined,
        size: 15,
        color: ColorScheme.of(context).tertiary,
        semanticLabel: 'Ardoise',
      ),
      onTap: () => context.push(RoutePaths.board(board.id)),
      onMenu: (position) => FileActions.showBoardMenu(context, position, board),
      picture: ColoredBox(
        color: ArdoiseTheme.slate,
        child: Stack(
          fit: .expand,
          children: [
            Padding(
              padding: const .fromLTRB(12, 12, 12, 34),
              child: ClipRRect(
                borderRadius: const .all(.circular(6)),
                child: FutureBuilder(
                  future: _thumbnail,
                  builder: (context, snapshot) => switch (snapshot.data) {
                    final File file => Image.file(
                      file,
                      fit: .cover,
                      alignment: .topCenter,
                    ),
                    null => const ColoredBox(color: Color(0xFF39414C)),
                  },
                ),
              ),
            ),
            const Positioned(
              right: 12,
              bottom: 8,
              child: Icon(
                Icons.school_outlined,
                size: 18,
                color: Color(0xFFCBA8F0),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Files side by side, all of one size.
class const FileGrid({
  super.key,
  required final List<String> notes,

  /// The boards, each before the note at its index.
  final List<(int, Ardoise)> boards = const [],
  required final FileSelection selection,
  final bool showsCourse = false,
  final EdgeInsetsGeometry padding = const .symmetric(horizontal: 20),
}) extends StatelessWidget {
  List<Object> get _items => [
    for (var i = 0; i <= notes.length; i++) ...[
      for (final (at, board) in boards)
        if (at.clamp(0, notes.length) == i) board,
      if (i < notes.length) notes[i],
    ],
  ];

  @override
  Widget build(BuildContext context) {
    final items = _items;
    return SliverPadding(
      padding: padding,
      sliver: SliverLayoutBuilder(
        builder: (context, room) {
          const gap = 18.0;
          final width = room.crossAxisExtent;
          final count = math.max(2, ((width + gap) / (188 + gap)).round());
          final cell = (width - gap * (count - 1)) / count;
          return SliverGrid.builder(
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: count,
              crossAxisSpacing: gap,
              mainAxisSpacing: 8,
              mainAxisExtent: FileCard.heightFor(cell),
            ),
            itemCount: items.length,
            itemBuilder: (context, index) => switch (items[index]) {
              final Ardoise board => BoardCard(
                board: board,
                showsCourse: showsCourse,
              ),
              final item => NoteCard(
                note: item as String,
                selection: selection,
                showsCourse: showsCourse,
              ),
            },
          );
        },
      ),
    );
  }
}

/// What can be done with the notes that were chosen, on a slate at the bottom.
class const SelectionBar(final FileSelection selection, {super.key})
    extends StatelessWidget {
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: selection,
    builder: (context, _) {
      final notes = selection.notes;
      Future<void> then(Future<void> Function() action) async {
        await action();
        selection.forgetMissing();
      }

      return AnimatedSlide(
        offset: notes.isEmpty ? const Offset(0, 1.6) : .zero,
        duration: const Duration(milliseconds: 200),
        curve: Curves.easeOutCubic,
        child: notes.isEmpty
            ? const SizedBox(height: 56)
            : Theme(
                data: ArdoiseTheme.slateTheme(Theme.of(context).platform),
                child: Material(
                  color: ArdoiseTheme.slate,
                  borderRadius: const .all(.circular(16)),
                  child: SizedBox(
                    height: 56,
                    child: Row(
                      mainAxisSize: .min,
                      children: [
                        IconButton(
                          tooltip: 'Arrêter la sélection',
                          onPressed: selection.clear,
                          icon: const Icon(Icons.close),
                        ),
                        Padding(
                          padding: const .only(left: 2, right: 10),
                          child: Text(
                            '${notes.length}',
                            semanticsLabel: '${notes.length} notes choisies',
                            style: const TextStyle(
                              color: ArdoiseTheme.chalk,
                              fontSize: 17,
                              fontWeight: .w600,
                            ),
                          ),
                        ),
                        if (notes.length == 1)
                          IconButton(
                            tooltip: 'Renommer',
                            onPressed: () => then(
                              () =>
                                  FileActions.renameNote(context, notes.single),
                            ),
                            icon: const Icon(Icons.edit_outlined),
                          ),
                        IconButton(
                          tooltip: 'Dupliquer',
                          onPressed: () =>
                              then(() => FileActions.duplicate(context, notes)),
                          icon: const Icon(Icons.copy),
                        ),
                        IconButton(
                          tooltip: 'Déplacer',
                          onPressed: () =>
                              then(() => FileActions.moveNotes(context, notes)),
                          icon: const Icon(Icons.drive_file_move_outlined),
                        ),
                        IconButton(
                          tooltip: 'Exporter',
                          onPressed: () => then(
                            () => FileActions.exportNotes(
                              context,
                              notes,
                              name: notes.length == 1 ? null : 'Notes',
                            ),
                          ),
                          icon: const Icon(Icons.ios_share),
                        ),
                        IconButton(
                          tooltip: 'Supprimer',
                          onPressed: () => then(
                            () => FileActions.deleteNotes(context, notes),
                          ),
                          icon: const Icon(Icons.delete_outline),
                        ),
                        const SizedBox(width: 4),
                      ],
                    ),
                  ),
                ),
              ),
      );
    },
  );
}
