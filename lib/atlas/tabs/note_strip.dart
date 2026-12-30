import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:saber/atlas/tabs/notes_page.dart';
import 'package:saber/atlas/tabs/open_notes.dart';
import 'package:saber/atlas/ui/ardoise_theme.dart';
import 'package:saber/atlas/ui/course_color.dart';
import 'package:saber/atlas/ui/dialogs.dart';
import 'package:saber/atlas/ui/edge_slate.dart';
import 'package:saber/data/prefs.dart';

/// The slate above a note: a tab for each note that is open. The one on the
/// screen is made of the same paper as its sheet.
class NoteStrip extends StatefulWidget implements PreferredSizeWidget {
  const new({
    super.key,
    required this.path,
    required this.paper,
    required this.leading,
    required this.title,
    required this.actions,
    this.beside,
    this.onOpen,
    this.onClose,
  });

  /// The note on the screen, and the one beside it.
  final String path;
  final String? beside;

  /// The colour of its sheet.
  final Color paper;
  final Widget leading, title;
  final List<Widget> actions;

  /// Shows the note at a path, or `null` if there is only one tab.
  final ValueChanged<String>? onOpen, onClose;

  static const height = 48.0;
  static const _tabHeight = 40.0;

  @override
  Size get preferredSize => const Size.fromHeight(height);

  @override
  State<NoteStrip> createState() => _NoteStripState();
}

class _NoteStripState extends State<NoteStrip> {
  final _current = GlobalKey();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _showCurrent());
  }

  @override
  void didUpdateWidget(NoteStrip oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.path == widget.path) return;
    WidgetsBinding.instance.addPostFrameCallback((_) => _showCurrent());
  }

  void _showCurrent() {
    if (!mounted) return;
    final tab = _current.currentContext;
    if (tab != null) Scrollable.ensureVisible(tab, alignment: .5);
  }

  /// The name was read, or the window has another width: all of the tab stays
  /// on the screen.
  bool _onSize(SizeChangedLayoutNotification _) {
    WidgetsBinding.instance.addPostFrameCallback((_) => _showCurrent());
    return true;
  }

  @override
  Widget build(BuildContext context) {
    final onPaper = Theme.of(context);
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: .light,
      child: Theme(
        data: ArdoiseTheme.slateTheme(onPaper.platform),
        child: IconTheme.merge(
          data: const IconThemeData(color: ArdoiseTheme.dimChalk, size: 22),
          child: Material(
            color: ArdoiseTheme.slate,
            child: SafeArea(
              bottom: false,
              child: SizedBox(
                height: NoteStrip.height,
                child: Row(
                  children: [
                    widget.leading,
                    Expanded(
                      child: DragTarget<String>(
                        onMove: (details) =>
                            _onDraggedOver(details.data, details.offset.dx),
                        builder: (context, _, _) => NotificationListener(
                          onNotification: _onSize,
                          child: SizeChangedLayoutNotifier(
                            child: LayoutBuilder(
                              builder: (context, room) => Align(
                                alignment: .bottomLeft,
                                child: SingleChildScrollView(
                                  scrollDirection: .horizontal,
                                  padding: const .symmetric(horizontal: 14),
                                  child: _tabs(onPaper, room.maxWidth - 28),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    ...widget.actions,
                    const SizedBox(width: 4),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _tabs(ThemeData onPaper, double room) => ValueListenableBuilder(
    valueListenable: stows.atlasOpenNotes,
    builder: (context, open, _) {
      final paths = [
        if (widget.onOpen != null) ...open,
        if (widget.onOpen == null || !open.contains(widget.path)) widget.path,
      ];
      _places.removeWhere((path, _) => !paths.contains(path));
      return Row(
        mainAxisSize: .min,
        crossAxisAlignment: .end,
        children: [
          for (final path in paths)
            KeyedSubtree(
              key: _places[path] ??= GlobalKey(),
              child: _movable(
                path,
                path == widget.path ? _tab(onPaper, room) : _other(path),
              ),
            ),
        ],
      );
    },
  );

  /// Where a tab was touched.
  Offset _down = .zero;

  /// Where each tab is.
  final _places = <String, GlobalKey>{};

  /// The tab at [path] takes the place of the one it's over, once it's past the
  /// middle of it.
  void _onDraggedOver(String path, double x) {
    final paths = OpenNotes.paths;
    final from = paths.indexOf(path);
    if (from < 0) return;
    double? middleOf(String other) {
      final box = _places[other]?.currentContext?.findRenderObject();
      if (box is! RenderBox) return null;
      return box.localToGlobal(box.size.center(.zero)).dx;
    }

    String? target;
    for (final (index, other) in paths.indexed) {
      final middle = middleOf(other);
      if (middle == null || index == from) continue;
      if (index < from && x < middle) {
        target = other;
        break;
      }
      if (index > from && x > middle) target = other;
    }
    if (target != null) OpenNotes.moveTo(path, target);
  }

  /// A tab is dragged at once by a mouse, and by a finger or a pen that stays
  /// on it. If they don't move, they get what can be done with it.
  Widget _movable(String path, Widget tab) {
    if (widget.onOpen == null) return tab;
    final page = NotesPage.maybeOf(context);
    Widget drag(Widget child, {required bool isMouse}) => _TabDrag(
      data: path,
      isMouse: isMouse,
      feedback: _DraggedTab(path),
      onDragStarted: () => page?.onTabDragged(path),
      onDragEnd: (details) {
        page?.onTabDragged(null);
        if (isMouse || (details.offset - _down).distance > 12) return;
        _showMenu(path, _down);
      },
      child: child,
    );
    return Listener(
      onPointerDown: (event) => _down = event.position,
      child: GestureDetector(
        onSecondaryTapUp: (details) => _showMenu(path, details.globalPosition),
        onTertiaryTapUp: (_) => widget.onClose?.call(path),
        child: drag(drag(tab, isMouse: true), isMouse: false),
      ),
    );
  }

  void _showMenu(String path, Offset at) {
    final page = NotesPage.maybeOf(context);
    if (page == null) return;
    final isShown = path == widget.path || path == widget.beside;
    unawaited(
      showActions(context, at, [
        if (widget.beside != null && isShown)
          menuAction(
            'Voir seulement cette note',
            Icons.crop_square,
            () => page.showAlone(path),
          )
        else if (page.canSplit && !isShown)
          menuAction(
            'Ouvrir à côté',
            Icons.vertical_split_outlined,
            () => page.openBeside(path),
          ),
        menuAction(
          'Fermer l’onglet',
          Icons.close,
          () => widget.onClose?.call(path),
        ),
        if (OpenNotes.paths.length > 1)
          menuAction(
            'Fermer les autres',
            Icons.tab_unselected,
            () => page.closeOtherTabs(path),
          ),
      ]),
    );
  }

  Widget _tab(ThemeData onPaper, double room) => Theme(
    key: _current,
    data: onPaper,
    child: SizeChangedLayoutNotifier(
      child: DecoratedBox(
        decoration: ShapeDecoration(
          color: widget.paper,
          shape: const TabBorder(),
        ),
        child: Container(
          height: NoteStrip._tabHeight,
          constraints: BoxConstraints(maxWidth: room.clamp(96, 340)),
          padding: EdgeInsets.only(
            left: 14,
            right: widget.onClose == null ? 14 : 4,
          ),
          child: Row(
            mainAxisSize: .min,
            children: [
              CourseMark(widget.path, brightness: onPaper.brightness),
              Flexible(child: IntrinsicWidth(child: widget.title)),
              if (widget.onClose case final close?)
                IconButton(
                  icon: const Icon(Icons.close),
                  iconSize: 18,
                  color: onPaper.colorScheme.onSurfaceVariant,
                  constraints: const BoxConstraints.tightFor(
                    width: 34,
                    height: 36,
                  ),
                  padding: .zero,
                  style: const ButtonStyle(tapTargetSize: .shrinkWrap),
                  tooltip: 'Fermer l’onglet',
                  onPressed: () => close(widget.path),
                ),
            ],
          ),
        ),
      ),
    ),
  );

  Widget _other(String path) {
    // a slate of its own: its note is on the window too
    final isBeside = path == widget.beside;
    return Padding(
      padding: isBeside ? const .fromLTRB(14, 0, 6, 4) : .zero,
      child: Material(
        color: isBeside
            ? ArdoiseTheme.slateColors.surfaceContainerHigh
            : Colors.transparent,
        borderRadius: isBeside
            ? const .all(.circular(12))
            : const .vertical(top: .circular(12)),
        clipBehavior: .antiAlias,
        child: InkWell(
          onTap: () => widget.onOpen!(path),
          child: Container(
            height: isBeside ? 36 : NoteStrip._tabHeight,
            constraints: const BoxConstraints(maxWidth: 200, minWidth: 48),
            padding: const .symmetric(horizontal: 14),
            child: Center(
              widthFactor: 1,
              child: _TabName(
                path,
                isBeside ? ArdoiseTheme.chalk : ArdoiseTheme.dimChalk,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class const _TabName(final String path, final Color color)
    extends StatelessWidget {
  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: .min,
    children: [
      CourseMark(path, brightness: .dark),
      Flexible(
        child: Text(
          p.basename(path),
          maxLines: 1,
          overflow: .ellipsis,
          style: TextStyle(color: color, fontSize: 15),
        ),
      ),
    ],
  );
}

/// The tab that follows the pointer.
class const _DraggedTab(final String path) extends StatelessWidget {
  @override
  Widget build(BuildContext context) => FractionalTranslation(
    translation: const Offset(-.5, -.5),
    child: Theme(
      data: ArdoiseTheme.slateTheme(Theme.of(context).platform),
      child: Material(
        color: ArdoiseTheme.slateColors.surfaceContainerHigh,
        elevation: 6,
        borderRadius: const .all(.circular(12)),
        child: Container(
          height: 40,
          constraints: const BoxConstraints(maxWidth: 220),
          padding: const .symmetric(horizontal: 16),
          child: _TabName(path, ArdoiseTheme.chalk),
        ),
      ),
    ),
  );
}

class _TabDrag extends Draggable<String> {
  const new({
    required super.data,
    required this.isMouse,
    required super.feedback,
    required super.onDragStarted,
    required super.onDragEnd,
    required super.child,
  }) : super(
         maxSimultaneousDrags: 1,
         dragAnchorStrategy: pointerDragAnchorStrategy,
         rootOverlay: true,
       );

  final bool isMouse;

  @override
  MultiDragGestureRecognizer createRecognizer(
    GestureMultiDragStartCallback onStart,
  ) {
    if (isMouse) {
      return ImmediateMultiDragGestureRecognizer(
        supportedDevices: const {.mouse, .trackpad},
        allowedButtonsFilter: (buttons) => buttons == kPrimaryButton,
      )..onStart = onStart;
    }
    return DelayedMultiDragGestureRecognizer(
        delay: const Duration(milliseconds: 280),
        supportedDevices: const {.touch, .stylus, .invertedStylus, .unknown},
      )
      ..onStart = (position) {
        final drag = onStart(position);
        if (drag != null) unawaited(HapticFeedback.selectionClick());
        return drag;
      };
  }
}

/// A small card of the colour of the course the note at [path] belongs to.
class const CourseMark(
  final String path, {
  super.key,
  required final Brightness brightness,
}) extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final folder = p.dirname(path);
    final course = CourseColor.courseOf(folder);
    if (course == null || course == '.') return const SizedBox.shrink();
    return Padding(
      padding: const .only(right: 9),
      child: Tooltip(
        message: course,
        child: Container(
          width: 15,
          height: 11,
          decoration: BoxDecoration(
            color: CourseColor.of(folder).mark(brightness),
            borderRadius: const .all(.circular(3)),
          ),
        ),
      ),
    );
  }
}
