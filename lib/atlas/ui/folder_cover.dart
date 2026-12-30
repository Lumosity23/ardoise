import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:saber/atlas/accueil/french_dates.dart';
import 'package:saber/atlas/files/cover_note.dart';
import 'package:saber/atlas/files/note_paper.dart';
import 'package:saber/atlas/hall/folders.dart';
import 'package:saber/atlas/ui/course_color.dart';
import 'package:saber/atlas/ui/folder_shape.dart';
import 'package:saber/data/file_manager/file_manager.dart';
import 'package:saber/data/prefs.dart';

const _corners = BorderRadius.all(.circular(12));

/// A course: a folder of its colour, with what the user drew on its front, and
/// its name under it.
class const CourseCover({
  super.key,
  required final String path,
  required final VoidCallback onTap,

  /// Shows what can be done with it, at a place of the screen.
  final void Function(Offset position)? onMenu,
}) extends StatefulWidget {
  static const _nameHeight = 42.0;

  /// The height of the folder: the drawing is whole on its front.
  static double folderHeight(double width) =>
      width / CoverNote.size.aspectRatio + FolderShape.backOf(width);

  /// The height of a cover of this [width], with its name.
  static double heightFor(double width) => folderHeight(width) + _nameHeight;

  @override
  State<CourseCover> createState() => _CourseCoverState();
}

class _CourseCoverState extends State<CourseCover> {
  StreamSubscription<FileOperation>? _writes;
  Timer? _soon;
  ImageProvider? _picture;

  /// Changes with the picture, whose file keeps its name.
  var _version = 0;

  @override
  void initState() {
    super.initState();
    _writes = FileManager.fileWriteStream.stream.listen((event) {
      if (!event.filePath.startsWith(CoverNote.noteOf(widget.path))) return;
      _soon?.cancel();
      _soon = Timer(const Duration(milliseconds: 300), _read);
    });
    _picture = _pictureNow();
    unawaited(CoverNote.refresh(widget.path));
  }

  @override
  void dispose() {
    _soon?.cancel();
    _writes?.cancel();
    super.dispose();
  }

  ImageProvider? _pictureNow() => CoverNote.pictureOf(widget.path) == null
      ? null
      : pictureOf(CoverNote.noteOf(widget.path));

  Future<void> _read() async {
    final picture = _pictureNow();
    await picture?.evict();
    if (!mounted) return;
    setState(() {
      _picture = picture;
      _version++;
    });
    // it says so when it's drawn
    await CoverNote.refresh(widget.path);
  }

  void _draw() => unawaited(CoverNote.open(context, widget.path));

  @override
  Widget build(BuildContext context) {
    final CourseCover(:path, :onTap, :onMenu) = widget;
    final name = path.substring(path.lastIndexOf('/') + 1);
    return Column(
      crossAxisAlignment: .stretch,
      children: [
        Expanded(
          child: ListenableBuilder(
            listenable: stows.atlasCourseColors,
            builder: (context, _) => Semantics(
              button: true,
              label: name,
              child: GestureDetector(
                onLongPressStart: (tap) => onMenu?.call(tap.globalPosition),
                onSecondaryTapUp: (tap) => onMenu?.call(tap.globalPosition),
                child: FolderBody(
                  color: CourseColor.of(path).cover,
                  onTap: onTap,
                  picture: switch (_picture) {
                    null => null,
                    final picture => Image(
                      key: ValueKey(_version),
                      image: picture,
                      fit: .cover,
                      gaplessPlayback: true,
                      errorBuilder: (_, _, _) => const SizedBox.expand(),
                    ),
                  },
                  child: _picture != null
                      ? null
                      : Center(
                          child: InkWell(
                            borderRadius: _corners,
                            onTap: _draw,
                            child: const Padding(
                              padding: .all(14),
                              child: DrawHere(),
                            ),
                          ),
                        ),
                ),
              ),
            ),
          ),
        ),
        SizedBox(
          height: CourseCover._nameHeight,
          child: Padding(
            padding: const .only(left: 2),
            child: Align(
              alignment: AlignmentDirectional.centerStart,
              child: GestureDetector(
                onTap: onTap,
                child: Text(
                  name,
                  maxLines: 1,
                  overflow: .ellipsis,
                  style: TextTheme.of(context).titleMedium,
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// Says that a cover is waiting for a drawing.
class const DrawHere({super.key}) extends StatelessWidget {
  @override
  Widget build(BuildContext context) => const FittedBox(
    fit: .scaleDown,
    child: Column(
      mainAxisSize: .min,
      spacing: 8,
      children: [
        Icon(Icons.edit_outlined, size: 22, color: CourseColor.dimOnCover),
        Text(
          'Dessine ici',
          style: TextStyle(color: CourseColor.dimOnCover, fontSize: 14),
        ),
      ],
    ),
  );
}

/// Where a new course goes: the outline of a folder, drawn with dashes.
class const NewCourseTile({super.key, required final VoidCallback onTap})
    extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final colors = ColorScheme.of(context);
    return Padding(
      padding: const .only(bottom: CourseCover._nameHeight),
      child: CustomPaint(
        painter: _Dashes(colors.outline),
        child: Material(
          type: .transparency,
          shape: const FolderShape(),
          clipBehavior: .antiAlias,
          child: InkWell(
            onTap: onTap,
            child: Row(
              mainAxisAlignment: .center,
              spacing: 10,
              children: [
                Icon(Icons.add, size: 22, color: colors.onSurfaceVariant),
                Flexible(
                  child: Text(
                    'Nouveau cours',
                    maxLines: 1,
                    overflow: .ellipsis,
                    style: TextTheme.of(context).titleMedium?.copyWith(
                      color: colors.onSurfaceVariant,
                      fontWeight: .w500,
                    ),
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

class const _Dashes(final Color color) extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final shape = const FolderShape().getOuterPath(
      (Offset.zero & size).deflate(.75),
    );
    final line = Paint()
      ..color = color.withValues(alpha: .7)
      ..style = .stroke
      ..strokeWidth = 1.5;
    for (final metric in shape.computeMetrics()) {
      for (var at = .0; at < metric.length; at += 10) {
        canvas.drawPath(metric.extractPath(at, at + 6), line);
      }
    }
  }

  @override
  bool shouldRepaint(_Dashes old) => old.color != color;
}

/// A folder inside a course: the same as the courses, smaller, with its name
/// and how many notes it has.
class const FolderTile({
  super.key,
  required final String path,
  required final VoidCallback onTap,
  final void Function(Offset position)? onMenu,
}) extends StatelessWidget {
  static const gap = 14.0;

  /// Three beside each other on a phone, and no wider than needed elsewhere.
  static double widthIn(double room) => math.min(136, (room - 2 * gap) / 3);

  @override
  Widget build(BuildContext context) {
    final colors = ColorScheme.of(context), styles = TextTheme.of(context);
    final name = path.substring(path.lastIndexOf('/') + 1);
    return ListenableBuilder(
      listenable: Listenable.merge([Folders.instance, stows.atlasCourseColors]),
      builder: (context, _) => GestureDetector(
        // its name opens it too
        behavior: .opaque,
        onTap: onTap,
        onLongPressStart: (tap) => onMenu?.call(tap.globalPosition),
        onSecondaryTapUp: (tap) => onMenu?.call(tap.globalPosition),
        child: Column(
          crossAxisAlignment: .stretch,
          mainAxisSize: .min,
          spacing: 8,
          children: [
            AspectRatio(
              aspectRatio: 1.36,
              child: Semantics(
                button: true,
                label: name,
                child: FolderBody(
                  color: CourseColor.of(path).cover,
                  onTap: onTap,
                ),
              ),
            ),
            Padding(
              padding: const .symmetric(horizontal: 2),
              child: Row(
                spacing: 8,
                children: [
                  Flexible(
                    child: Text(
                      name,
                      maxLines: 1,
                      overflow: .ellipsis,
                      style: styles.titleSmall,
                    ),
                  ),
                  if (Folders.instance.at(path) case FolderNode(:final count)
                      when count > 0)
                    Text(
                      '$count',
                      style: styles.bodyMedium?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A small folder of the colour of a course, before its name in a list.
class const CourseSwatch(final Color color, {super.key, final double size = 16})
    extends StatelessWidget {
  @override
  Widget build(BuildContext context) =>
      CustomPaint(size: Size(size, size * .84), painter: FolderMark(color));
}

/// When something was last written in, short: « hier », « 14 déc. ».
String lastTouched(DateTime time, DateTime now) =>
    switch (daysUntil(time, now)) {
      >= 0 => 'aujourd’hui',
      -1 => 'hier',
      > -7 => 'il y a ${-daysUntil(time, now)} j',
      _ => shortDay(time).replaceFirst(RegExp(r'^\S+ '), ''),
    };
