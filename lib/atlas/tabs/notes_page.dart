import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:path/path.dart' as p;
import 'package:saber/atlas/canvas/tile.dart';
import 'package:saber/atlas/files/cover_note.dart';
import 'package:saber/atlas/tabs/note_again.dart';
import 'package:saber/atlas/tabs/note_pane.dart';
import 'package:saber/atlas/tabs/note_strip.dart';
import 'package:saber/atlas/tabs/open_notes.dart';
import 'package:saber/components/theming/dynamic_material_app.dart';
import 'package:saber/data/routes.dart';
import 'package:saber/pages/editor/editor.dart';

/// The page of the note at [path]. A cover is not one of those with a tab.
Widget notePageOf(
  String? path, {
  NoteLayout newNoteLayout = .pages,
  String? at,
}) => path != null && CoverNote.isCover(path)
    ? Editor(
        key: ValueKey(path),
        path: path,
        customTitle: 'Couverture de ${p.basename(p.dirname(path))}',
      )
    : NotesPage(path: path, newNoteLayout: newNoteLayout, at: at);

/// Shows a note, the others that are open when their tab is touched, and two of
/// them side by side if one wants. The one in use is over the other: its edge
/// is pulled to cover more or less of it.
class NotesPage extends StatefulWidget {
  const new({super.key, this.path, this.newNoteLayout = .pages, this.at});

  /// See [Editor].
  final String? path, at;
  final NoteLayout newNoteLayout;

  /// Two notes don't fit in a window that is less wide.
  static const minWidthForTwo = 700.0;

  static NotesPageState? maybeOf(BuildContext context) =>
      context.findAncestorStateOfType<NotesPageState>();

  @override
  State<NotesPage> createState() => NotesPageState();
}

/// A note, and the part of the window it takes when there are two.
class _Pane {
  new(this.editor);

  Editor editor;
  var share = .56;

  EditorState? get state =>
      (editor.key! as GlobalKey<EditorState>).currentState;

  /// Empty for a new note that isn't read yet.
  String get path => switch (state?.path) {
    null || '' => editor.path ?? '',
    final path => path,
  };
}

class NotesPageState extends State<NotesPage>
    with
        SingleTickerProviderStateMixin,
        WidgetsBindingObserver,
        RestorationMixin {
  /// How little and how much of the window the note in use can take.
  static const _least = .26, _most = .8;

  /// Pulled further, one of the two notes leaves.
  static const _closesBelow = .13, _closesAbove = .92;

  /// How far the other note goes under the one in use.
  static const _tuck = 24.0;

  late var _left = _Pane(_asked());
  _Pane? _right;
  var _used = NoteSide.left;
  var _width = 0.0;

  Editor _asked() => Editor(
    key: GlobalKey<EditorState>(),
    path: widget.path,
    newNoteLayout: widget.newNoteLayout,
    at: widget.at,
  );
  Editor _editorOf(String path) =>
      Editor(key: GlobalKey<EditorState>(), path: path);

  _Pane _at(NoteSide side) => side == .left ? _left : _right!;
  _Pane get _inUse => _at(_used);
  _Pane? get _beside => isSplit ? _at(_used.other) : null;

  bool get isSplit => _right != null;
  bool get canSplit => _width >= NotesPage.minWidthForTwo;

  /// Both are kept when the window becomes too narrow, but one is seen.
  bool get _showsTwo => isSplit && canSplit;

  /// The path of the note beside the one in use.
  String? get beside => _beside?.path;

  /// Whether the tools and the keyboard are for [editor].
  bool isInUse(EditorState editor) => _inUse.editor == editor.widget;

  @override
  void didUpdateWidget(NotesPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.path != widget.path || oldWidget.at != widget.at) {
      _left = _Pane(_asked());
      _right = null;
      _used = .left;
    }
  }

  @override
  void initState() {
    super.initState();
    DynamicMaterialApp.addFullscreenListener(_redraw);
    WidgetsBinding.instance.addObserver(this);
  }

  // --------------------------------------------------------------- found again

  /// The note in use, for when the system closes the app to make room and the
  /// user comes back: the address of the page only knows the first one.
  final _shown = RestorableStringN(null);
  var _isReady = false;

  /// Whether the system can bring this page back by itself.
  bool get _hasAddress => bucket != null;

  @override
  String get restorationId => 'notes';

  @override
  void restoreState(RestorationBucket? oldBucket, bool initialRestore) {
    registerForRestoration(_shown, 'shown');
    final path = _shown.value;
    if (path == null || !initialRestore) return;
    // not what the page was opened for: that was done
    _left = _Pane(_editorOf(path));
    if (OpenNotes.exists(path)) return;
    // it was renamed or deleted by another device in the meantime
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) context.go(HomeRoutes.routes[0].path);
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_isReady) return;
    _isReady = true;
    _width = MediaQuery.sizeOf(context).width;
    _bringPairBack();
  }

  /// The note that was beside this one comes back with it.
  void _bringPairBack() {
    final pair = OpenNotes.pair, path = _left.editor.path;
    if (pair == null || !canSplit) return;
    final side = switch (path) {
      _ when path == pair.left => NoteSide.left,
      _ when path == pair.right => NoteSide.right,
      _ => null,
    };
    if (side == null) return;
    final other = side == .left ? pair.right : pair.left;
    if (other == path || !OpenNotes.exists(other)) return;
    final asked = _left, beside = _Pane(_editorOf(other));
    _left = side == .left ? asked : beside;
    _right = side == .left ? beside : asked;
    _left.share = pair.leftShare;
    _right!.share = pair.rightShare;
    _used = side;
  }

  /// Called when what is on the window changes, or its name.
  void remember() {
    if (!mounted) return;
    if (_inUse.path case final path when path.isNotEmpty) {
      _shown.value = path;
      if (!_hasAddress) NoteAgain.path = path;
    }
    final right = _right;
    if (right == null || _left.path.isEmpty || right.path.isEmpty) return;
    OpenNotes.pair = (
      left: _left.path,
      right: right.path,
      used: _used,
      leftShare: _left.share,
      rightShare: right.share,
    );
  }

  /// The tablet was turned, or the window has another size. It has to be known
  /// before the next frame, for what one reads to stay where it is.
  @override
  void didChangeMetrics() {
    final view = View.of(context);
    final width = view.physicalSize.width / view.devicePixelRatio;
    if (_width > 0 && width > 0 && width != _width) {
      _change(() => _width = width);
    }
  }

  void _redraw() => setState(() {});

  @override
  void dispose() {
    DynamicMaterialApp.removeFullscreenListener(_redraw);
    WidgetsBinding.instance.removeObserver(this);
    if (!_hasAddress) NoteAgain.path = null;
    _shown.dispose();
    _reveal.dispose();
    super.dispose();
  }

  // ------------------------------------------------------------------- places

  /// Where the edge is pulled to, as the part of the note in use. It can go
  /// beyond what the note may take.
  double? _pull;

  /// How much of the note in use was under the other one, when it was chosen.
  var _covered = 0.0;
  late final _reveal = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 240),
    value: 1,
  );

  NotePlace _placeOf(NoteSide side) {
    if (!_showsTwo) return (left: 0, width: _width);
    final share = side == _used
        ? _inUse.share
        : math.max(_at(side).share, 1 - _inUse.share + _tuck / _width);
    final width = math.min(_width, share * _width).roundToDouble();
    return (left: side == .left ? 0 : _width - width, width: width);
  }

  /// Changes what is on the window. What one was reading doesn't move.
  void _change(VoidCallback change) {
    Map<_Pane, NotePlace> places() => {
      _left: _placeOf(.left),
      ?_right: _placeOf(.right),
    };
    final before = places();
    setState(change);
    for (final MapEntry(key: pane, value: to) in places().entries) {
      final from = before[pane];
      if (from != null && from != to) pane.state?.onPlaced(from, to);
    }
    if (_pull == null) remember();
  }

  /// The note on that [side] comes over the other, and takes the tools.
  void use(NoteSide side) {
    if (!isSplit || side == _used || (_inUse.state?.isWriting ?? false)) return;
    final free = _width - _placeOf(_used).width;
    _at(side).state?.takeOver(_inUse.state);
    _change(() {
      _at(side).share = math.max(_at(side).share, 1 - _inUse.share);
      _used = side;
    });
    _covered = math.max(0, _placeOf(side).width - free);
    if (!MediaQuery.disableAnimationsOf(context)) _reveal.forward(from: 0);
  }

  void _onPull(double x) {
    final share = (_used == .left ? x : _width - x) / _width;
    _change(() {
      _pull = share;
      _resize(share);
    });
  }

  void _resize(double share) {
    final kept = clampDouble(share, _least, _most);
    _inUse.share = kept;
    _beside!.share = math.max(_beside!.share, 1 - kept);
  }

  void _onRelease() {
    final leaves = _leaving;
    setState(() => _pull = null);
    remember();
    if (leaves != null) unawaited(_closePane(leaves));
  }

  /// The note that would leave if the edge was let go now.
  NoteSide? get _leaving => switch (_pull) {
    null => null,
    < _closesBelow => _used,
    > _closesAbove => _used.other,
    _ => null,
  };

  // -------------------------------------------------------------------- notes

  /// Leaves the note in use for another one. It has to be saved already.
  void show(String path) {
    if (isSplit && path == beside) return use(_used.other);
    _inUse.state?.leave();
    _change(() => _inUse.editor = _editorOf(path));
  }

  Future<void> openTab(String path) async {
    if (isSplit && path == beside) return use(_used.other);
    final pane = _inUse;
    if (path == pane.path || !await _isSafeToLeave(pane)) return;
    if (mounted) show(path);
  }

  static Future<bool> _isSafeToLeave(_Pane pane) async =>
      await pane.state?.isSafeToLeave() ?? true;

  /// Puts a note on a [side] of the window, beside the one that is there.
  Future<void> openBeside(String path, [NoteSide side = .right]) async {
    if (!canSplit) return openTab(path);
    if (isSplit) return _putAt(side, path);

    final current = _left;
    final isCurrent = path == current.path;
    // the note itself is put there: the next one comes on the other side
    final other = isCurrent ? OpenNotes.nextTo(path) : path;
    if (other == null) return;
    final added = _Pane(_editorOf(other));
    final atSide = isCurrent ? current : added;
    final atOther = isCurrent ? added : current;
    if (!isCurrent) current.state?.leave();
    _change(() {
      _left = side == .left ? atSide : atOther;
      _right = side == .left ? atOther : atSide;
      _used = side;
      _left.share = .6;
      _right!.share = .56;
    });
  }

  Future<void> _putAt(NoteSide side, String path) async {
    if (_at(side).path == path) return use(side);
    if (_at(side.other).path == path) {
      // they change places
      return _change(() {
        final left = _left;
        _left = _right!;
        _right = left;
        _used = _used.other;
      });
    }
    final pane = _at(side);
    if (!await _isSafeToLeave(pane) || !mounted || !isSplit) return;
    use(side);
    if (_used == side) show(path);
  }

  Future<bool> _closePane(NoteSide side) async {
    if (!await _isSafeToLeave(_at(side)) || !mounted || !isSplit) return false;
    final closed = _at(side), stays = _at(side.other);
    if (side == _used) stays.state?.takeOver(closed.state);
    OpenNotes.pair = null;
    _change(() {
      _left = stays;
      _right = null;
      _used = .left;
    });
    return true;
  }

  /// Gives the whole window to the note at [path].
  Future<void> showAlone(String path) async {
    if (!isSplit) return;
    await _closePane(path == _left.path ? .right : .left);
  }

  Future<void> closeTab(String path) async {
    if (isSplit && (path == beside || path == _inUse.path)) {
      final side = path == beside ? _used.other : _used;
      final pane = _at(side);
      // its name may change when it's saved
      if (await _closePane(side)) OpenNotes.remove(pane.path);
      return OpenNotes.remove(path);
    }
    final pane = _inUse;
    if (path != pane.path) return OpenNotes.remove(path);
    if (!await _isSafeToLeave(pane) || !mounted) return;
    final next = OpenNotes.nextTo(pane.path);
    OpenNotes.remove(pane.path);
    if (next != null) return show(next);
    if (Navigator.of(context).canPop()) return pane.state?.leaveOnceSaved();
    context.go(HomeRoutes.routes[0].path);
  }

  Future<void> closeOtherTabs(String path) async {
    if (isSplit) await showAlone(path);
    if (!mounted) return;
    if (path != _inUse.path) await openTab(path);
    for (final other in OpenNotes.paths) {
      if (other != path && other != _inUse.path) OpenNotes.remove(other);
    }
  }

  // -------------------------------------------------------------- dragged tab

  String? _dragged;

  /// A tab is being dragged, or was let go if it's `null`.
  void onTabDragged(String? path) {
    if (mounted) setState(() => _dragged = path);
  }

  // -------------------------------------------------------------------- build

  @override
  Widget build(BuildContext context) {
    _width = MediaQuery.sizeOf(context).width;
    return Scaffold(
      body: AnimatedBuilder(
        animation: _reveal,
        builder: (context, _) => Stack(
          fit: .expand,
          children: [
            if (isSplit) _pane(_used.other),
            _pane(_used),
            if (_showsTwo) _edge(),
            if (_dragged case final path?
                when canSplit && (isSplit || OpenNotes.nextTo(path) != null))
              Positioned.fill(top: _top, child: _sides()),
          ],
        ),
      ),
    );
  }

  double get _top => DynamicMaterialApp.isFullscreen
      ? 0
      : NoteStrip.height + MediaQuery.paddingOf(context).top;

  Widget _pane(NoteSide side) {
    final pane = _at(side);
    final width = _placeOf(side).width;
    final isInUse = side == _used;
    final rolledUp = isInUse && _showsTwo
        ? _covered * (1 - Curves.easeOutCubic.transform(_reveal.value))
        : 0;
    return NotePane(
      key: ObjectKey(pane),
      side: _showsTwo ? side : null,
      isInUse: isInUse,
      beside: isInUse ? beside : _inUse.path,
      onChosen: () => use(side),
      child: NoteRoom(
        width: width,
        shown: math.max(0, width - rolledUp),
        veil: _pull == null
            ? 0
            : side == _leaving
            ? .55
            : isInUse
            ? 0
            : .12,
        child: pane.editor,
      ),
    );
  }

  Widget _edge() {
    final place = _placeOf(_used);
    final isLeft = _used == .left;
    final x = isLeft ? place.width : place.left;
    return Positioned(
      top: _top,
      bottom: 0,
      left: x - (isLeft ? PaneEdge.inside : PaneEdge.outside),
      width: PaneEdge.inside + PaneEdge.outside,
      child: PaneEdge(
        side: _used,
        isPulled: _pull != null,
        onPull: _onPull,
        onRelease: _onRelease,
        onStep: (step) => _change(() => _resize(_inUse.share + step)),
      ),
    );
  }

  Widget _sides() {
    final place = _placeOf(_used);
    return DropSides(
      middle: !_showsTwo
          ? _width / 2
          : _used == .left
          ? place.width
          : place.left,
      onDrop: openBeside,
    );
  }
}
