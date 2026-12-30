import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' show min;
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_quill/flutter_quill.dart' as flutter_quill;
import 'package:keybinder/keybinder.dart';
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;
import 'package:saber/atlas/canvas/mini_map.dart';
import 'package:saber/atlas/canvas/phone_reads.dart';
import 'package:saber/atlas/canvas/plane.dart';
import 'package:saber/atlas/canvas/sheet_contents.dart';
import 'package:saber/atlas/canvas/sheet_days.dart';
import 'package:saber/atlas/canvas/tile.dart';
import 'package:saber/atlas/files/cover_note.dart';
import 'package:saber/atlas/files/note_files.dart';
import 'package:saber/atlas/files/note_picture.dart';
import 'package:saber/atlas/pen/pen_inputs.dart';
import 'package:saber/atlas/search/note_search.dart';
import 'package:saber/atlas/shapes/hold_to_shape.dart';
import 'package:saber/atlas/storage/note_store.dart';
import 'package:saber/atlas/stray_ink.dart';
import 'package:saber/atlas/sync/atlas_sync_service.dart';
import 'package:saber/atlas/tabs/note_pane.dart';
import 'package:saber/atlas/tabs/note_strip.dart';
import 'package:saber/atlas/tabs/notes_page.dart';
import 'package:saber/atlas/tabs/open_notes.dart';
import 'package:saber/atlas/ui/ardoise_theme.dart';
import 'package:saber/atlas/ui/dialogs.dart';
import 'package:saber/components/canvas/_stroke.dart';
import 'package:saber/components/canvas/canvas.dart';
import 'package:saber/components/canvas/canvas_gesture_detector.dart';
import 'package:saber/components/canvas/canvas_image.dart';
import 'package:saber/components/canvas/image/editor_image.dart';
import 'package:saber/components/canvas/inner_canvas.dart';
import 'package:saber/components/canvas/save_indicator.dart';
import 'package:saber/components/editor/read_only_banner.dart';
import 'package:saber/components/theming/adaptive_alert_dialog.dart';
import 'package:saber/components/theming/adaptive_icon.dart';
import 'package:saber/components/theming/dynamic_material_app.dart';
import 'package:saber/components/theming/saber_theme.dart';
import 'package:saber/components/toolbar/color_bar.dart';
import 'package:saber/components/toolbar/editor_bottom_sheet.dart';
import 'package:saber/components/toolbar/editor_page_manager.dart';
import 'package:saber/components/toolbar/toolbar.dart';
import 'package:saber/data/editor/editor_core_info.dart';
import 'package:saber/data/editor/editor_exporter.dart';
import 'package:saber/data/editor/editor_history.dart';
import 'package:saber/data/editor/page.dart';
import 'package:saber/data/extensions/change_notifier_extensions.dart';
import 'package:saber/data/extensions/matrix4_extensions.dart';
import 'package:saber/data/file_manager/file_manager.dart';
import 'package:saber/data/nextcloud/saber_syncer.dart';
import 'package:saber/data/prefs.dart';
import 'package:saber/data/routes.dart';
import 'package:saber/data/tools/_tool.dart';
import 'package:saber/data/tools/eraser.dart';
import 'package:saber/data/tools/highlighter.dart';
import 'package:saber/data/tools/laser_pointer.dart';
import 'package:saber/data/tools/pen.dart';
import 'package:saber/data/tools/pencil.dart';
import 'package:saber/data/tools/select.dart';
import 'package:saber/data/tools/shape_pen.dart';
import 'package:saber/i18n/strings.g.dart';
import 'package:saber/pages/home/whiteboard.dart';
import 'package:sbn/change.dart';
import 'package:super_clipboard/super_clipboard.dart';

class const _PhotoInfo(final Uint8List bytes, final String extension);

class Editor extends StatefulWidget {
  new({
    super.key,
    this.path,
    this.customTitle,
    this.newNoteLayout = .pages,
    this.at,
  }) : initialPath = path != null
           ? Future.value(path)
           : FileManager.newFilePath('/'),
       needsNaming = path == null;

  /// The path that was asked for, `null` for a new note.
  final String? path;
  final Future<String> initialPath;
  final bool needsNaming;

  final String? customTitle;

  /// Atlas: how the note is laid out, if it doesn't exist yet.
  final NoteLayout newNoteLayout;

  /// Atlas: the stroke to show first, to come back to a title or a formula.
  final String? at;

  /// The file extension used by the app.
  /// Files with this extension are
  /// encoded in BSON format.
  static const extension = '.sbn2';

  /// The old file extension used by the app.
  /// Files with this extension are
  /// encoded in JSON format.
  static const extensionOldJson = '.sbn';

  static const double gapBetweenPages = 16;

  /// Returns true if [path] belongs to a hidden file
  /// used by other functions of the app
  static bool isReservedPath(String path) {
    return _reservedFilePaths.any((regex) => regex.hasMatch(path));
  }

  static final _reservedFilePaths = <RegExp>[
    RegExp(RegExp.escape(Whiteboard.filePath)),
  ];

  /// Whether the platform can rasterize a pdf
  static var canRasterPdf = true;

  @override
  State<Editor> createState() => EditorState();
}

class EditorState extends State<Editor> {
  final log = Logger('EditorState');

  late var coreInfo = EditorCoreInfo.newPlaceholder();

  final _canvasGestureDetectorKey = GlobalKey<CanvasGestureDetectorState>();
  final _transformationController = TransformationController();
  double get scrollY {
    final transformation = _transformationController.value;
    final scale = transformation.approxScale;
    final translation = transformation.getTranslation();
    final gestureDetector = _canvasGestureDetectorKey.currentState;

    if (gestureDetector == null) {
      log.warning('scrollY: Could not find CanvasGestureDetectorState');
      return translation.y / scale;
    } else {
      final middle = gestureDetector.containerBounds.maxHeight / 2;
      return (translation.y - middle) / scale + middle;
    }
  }

  var history = EditorHistory();

  late bool needsNaming = widget.needsNaming && stows.editorPromptRename.value;

  late Tool _currentTool = () {
    switch (stows.lastTool.value) {
      case .fountainPen:
        if (Pen.currentPen.toolId != stows.lastTool.value) {
          Pen.currentPen = Pen.fountainPen();
        }
        return Pen.currentPen;
      case .ballpointPen:
        if (Pen.currentPen.toolId != stows.lastTool.value) {
          Pen.currentPen = Pen.ballpointPen();
        }
        return Pen.currentPen;
      case .shapePen:
        if (Pen.currentPen.toolId != stows.lastTool.value) {
          Pen.currentPen = ShapePen();
        }
        return Pen.currentPen;
      case .highlighter:
        return Highlighter.currentHighlighter;
      case .pencil:
        return Pencil.currentPencil;
      case .eraser:
        return Eraser();
      case .select:
        return Select.currentSelect;
      case .textEditing:
        return Tool.textEditing;
      case .laserPointer:
        return LaserPointer.currentLaserPointer;
    }
  }();
  Tool get currentTool => _currentTool;
  set currentTool(Tool tool) {
    _currentTool = tool;
    if (tool is! Eraser) _lastNonEraserTool = tool;
    if (tool is Pen && tool is! Highlighter) _lastPen = tool;
    stows.lastTool.value = tool.toolId;
  }

  ValueNotifier<SavingState> savingState = ValueNotifier(SavingState.saved);
  Timer? _delayedSaveTimer;
  Timer? _watchServerTimer;

  ValueNotifier<QuillStruct?> quillFocus = ValueNotifier(null);

  /// Atlas: what the user writes with.
  Tool _lastPen = Pen.currentPen;

  /// The last non-Eraser [currentTool] value.
  late Tool _lastNonEraserTool = Pen.currentPen;

  /// Atlas: the tool that comes back when the button of the pen is let go.
  Tool? _toolBeforePen;
  StreamSubscription<void>? _penSubscription;

  @override
  void initState() {
    DynamicMaterialApp.addFullscreenListener(_setState);

    _initAsync();
    _assignKeybindings();
    _penSubscription =
        (PenInputs.instance
              ..listen()
              ..addListener(_onPenHeld))
            .pressed
            .listen(onPenPressed);
    stows.atlasCourseColors.addListener(_onCourseColor); // Atlas
    // Atlas: a note that is open is left alone by the synchronisation
    AtlasSyncService.instance.editorOpened(this, () => coreInfo.filePath);

    super.initState();
  }

  void _initAsync() async {
    final filePath = await widget.initialPath;
    filenameTextEditingController.text = p.basename(filePath);

    if (needsNaming) {
      filenameTextEditingController.selection = TextSelection(
        baseOffset: 0,
        extentOffset: filenameTextEditingController.text.length,
      );
    }

    await _loadCoreInfo(filePath);
    if (!mounted) return;
    if (NotesPage.maybeOf(context) != null) {
      OpenNotes.forgetMissing(current: filePath);
      OpenNotes.add(filePath, beside: NotesPage.maybeOf(context)?.beside);
      NotesPage.maybeOf(context)?.remember();
    }
    unawaited(letPhoneRead(context));
    WidgetsBinding.instance
      ..addPostFrameCallback((_) => _showWhatIsAsked())
      // the frame with the note may already have gone by
      ..ensureVisualUpdate();
  }

  /// Atlas: how wide the sheet is on the screen.
  double get _screenWidth {
    final sheet = _canvasGestureDetectorKey.currentState?.containerBounds;
    return sheet != null && sheet.maxWidth.isFinite
        ? sheet.maxWidth
        : MediaQuery.sizeOf(context).width;
  }

  /// Atlas: Ctrl+F.
  var _isSearching = false;
  void _openSearch() => setState(() => _isSearching = true);

  /// Atlas: when each part of an infinite sheet was written.
  SheetDays _sheetDays() {
    coreInfo.atlas.reconcile(coreInfo.pages);
    return SheetDays(coreInfo.atlas.journal, coreInfo.pages);
  }

  /// Atlas: goes where the note was asked for. Otherwise it stays where it was
  /// left, unless another device went on writing since: then it goes on there,
  /// as on a large sheet that was never open here.
  void _showWhatIsAsked() {
    if (!mounted) return;
    final at = widget.at;
    if (at != null && !at.startsWith(RoutePaths.dayPrefix)) {
      return _showStroke(at);
    }
    final detector = _canvasGestureDetectorKey.currentState;
    if (detector == null) return;
    if (at != null && coreInfo.isCanvas) {
      final day = DateTime.tryParse(at.substring(RoutePaths.dayPrefix.length));
      final place = day == null ? null : _sheetDays().beginningOf(day);
      if (place != null) return _showOnPlane(place);
    }
    final left = detector.backAt?.time;
    final last = left == null
        ? null
        : coreInfo.atlas.writtenElsewhereSince(left);
    if (left != null && last == null) return;
    if (!coreInfo.isCanvas) return last == null ? null : _showEndOf(last);

    final scale = _transformationController.value.approxScale;
    final screen = detector.containerBounds.biggest;
    final ink = TileBounds.ofPlane(coreInfo.pages);
    if (ink == null || !screen.isFinite) return;
    final seen = _transformationController.toScene(.zero) & screen / scale;
    if (seen.contains(ink.bottomRight)) return;
    final place = _sheetDays().whereToGoOn(screen / scale);
    if (place != null) detector.lookAt(place, scale);
  }

  /// Atlas: shows the stroke [id] of a page with what is above it, to go on
  /// writing under it.
  void _showEndOf(String id) {
    final height =
        _canvasGestureDetectorKey.currentState?.containerBounds.maxHeight;
    _showStroke(
      id,
      from: height != null && height.isFinite ? height * .6 : 160,
    );
  }

  /// Atlas: brings the point [place] of an infinite sheet near the top.
  void _showOnPlane(Offset place) =>
      _canvasGestureDetectorKey.currentState?.lookAt(
        place - const Offset(60, 80),
        min(1.0, _screenWidth / TileCoord.side),
      );

  /// Atlas: the days and the titles of an infinite sheet.
  Future<void> _showContents(BuildContext button) async {
    final place = await showSheetContents(
      context,
      sheet: _sheetDays(),
      under: underneath(button),
    );
    if (place != null && mounted) _showOnPlane(place);
  }

  /// Atlas: what is above the note, or in its menu on a phone.
  List<({Widget icon, String name, void Function(BuildContext button) run})>
  _sheetActions() => coreInfo.isCover
      ? [
          (
            icon: const Icon(Icons.palette_outlined),
            name: 'La couleur du cours',
            run: (_) => unawaited(
              showCourseColors(context, p.dirname(coreInfo.filePath)),
            ),
          ),
        ]
      : coreInfo.isCanvas
      ? [
          (
            icon: const Icon(Icons.toc),
            name: 'Les jours et les titres',
            run: (button) => unawaited(_showContents(button)),
          ),
          (
            icon: const Icon(Icons.fit_screen_outlined),
            name: 'Voir toute la feuille',
            run: (_) {
              final view = _canvasGestureDetectorKey.currentState!;
              view.showPlane(view.containerBounds.biggest, whole: true);
            },
          ),
        ]
      : [
          (
            icon: const AdaptiveIcon(
              icon: Icons.insert_page_break,
              cupertinoIcon: CupertinoIcons.add,
            ),
            name: t.editor.menu.insertPage,
            run: (_) => setState(() {
              final currentPageIndex = this.currentPageIndex;
              insertPageAfter(currentPageIndex);
              CanvasGestureDetector.scrollToPage(
                pageIndex: currentPageIndex + 1,
                pages: coreInfo.pages,
                screenWidth: _screenWidth,
                transformationController: _transformationController,
              );
            }),
          ),
          (
            icon: const AdaptiveIcon(
              icon: Icons.grid_view,
              cupertinoIcon: CupertinoIcons.rectangle_grid_2x2,
            ),
            name: t.editor.pages,
            run: (_) => showDialog<void>(
              context: context,
              builder: (context) => AdaptiveAlertDialog(
                title: Text(t.editor.pages),
                content: pageManager(context),
                actions: const [],
              ),
            ),
          ),
        ];

  /// Atlas: brings the stroke near the top of the screen, or [from] there.
  void _showStroke(String id, {double from = 160}) {
    for (final (index, page) in coreInfo.pages.indexed) {
      final stroke = page.strokes.where((s) => s.id == id).firstOrNull;
      if (stroke == null) continue;
      return _showPlace(index, stroke.path.first, from: from);
    }
  }

  /// Atlas: brings the point [top] of a page near the top of the screen.
  void _showPlace(int index, Offset top, {double from = 160}) {
    final detector = _canvasGestureDetectorKey.currentState;
    if (!mounted || detector == null) return;
    {
      final page = coreInfo.pages[index];
      final screen = _screenWidth;
      if (page.tile case final tile?) {
        final scale = min(1.0, screen / TileCoord.side);
        detector.lookAt(tile.origin + top - const Offset(120, 160), scale);
      } else {
        final fit = min(page.size.width, screen) / page.size.width;
        final y =
            CanvasGestureDetector.getTopOfPage(
              pageIndex: index,
              pages: coreInfo.pages,
              screenWidth: screen,
            ) +
            top.dy * fit;
        _transformationController.value = Matrix4.translationValues(
          0,
          min(50, from - y),
          0,
        );
      }
    }
  }

  Future _loadCoreInfo(String filePath) async {
    final loaded = await EditorCoreInfo.loadFromFilePath(
      filePath,
      newNoteLayout: widget.newNoteLayout,
    );
    if (!mounted) return loaded.dispose(); // Atlas: closed in the meantime
    coreInfo = loaded;
    if (coreInfo.isCanvas) {
      for (final (index, page) in coreInfo.pages.indexed) {
        page.updatePageIndex(index);
      }
      // text is typed on pages only
      if (currentTool == Tool.textEditing) currentTool = Pen.currentPen;
    }
    if (coreInfo.readOnly) {
      log.info('Loaded file as read-only: ${coreInfo.readOnlyReason}');
    }

    for (int pageIndex = 0; pageIndex < coreInfo.pages.length; pageIndex++) {
      listenToQuillChanges(coreInfo.pages[pageIndex].quill, pageIndex);
    }

    if (coreInfo.isEmpty) {
      createPage(-1);
    } else {
      for (final page in coreInfo.pages) {
        page.backgroundImage?.onMoveImage = onMoveImage;
        page.backgroundImage?.onDeleteImage = onDeleteImage;
        page.backgroundImage?.onMiscChange = autosaveAfterDelay;
        for (final image in page.images) {
          image.onMoveImage = onMoveImage;
          image.onDeleteImage = onDeleteImage;
          image.onMiscChange = autosaveAfterDelay;
        }
      }
    }

    if (currentTool == Tool.textEditing) {
      int pageIndex;
      if (coreInfo.initialPageIndex != null) {
        pageIndex = coreInfo.initialPageIndex!;
      } else {
        pageIndex = 0;
      }
      assert(pageIndex < coreInfo.pages.length);

      quillFocus.value = coreInfo.pages[pageIndex].quill
        ..focusNode.requestFocus();
    }

    if (coreInfo.filePath == Whiteboard.filePath &&
        stows.autoClearWhiteboardOnExit.value &&
        Whiteboard.needsToAutoClearWhiteboard) {
      // clear whiteboard (and add to history)
      clearAllPages();

      // save cleared whiteboard
      await saveToFile();
      Whiteboard.needsToAutoClearWhiteboard = false;
    } else {
      setState(() {});
    }
  }

  void _setState() => setState(() {});

  /// Atlas: a cover has the colour of its course.
  void _onCourseColor() {
    if (mounted && coreInfo.isCover) setState(() {});
  }

  Keybinding? _ctrlZ, _ctrlY, _ctrlShiftZ, _ctrlF;
  void _assignKeybindings() {
    _ctrlZ = Keybinding([
      KeyCode.ctrl,
      KeyCode.from(LogicalKeyboardKey.keyZ),
    ], inclusive: true);
    _ctrlY = Keybinding([
      KeyCode.ctrl,
      KeyCode.from(LogicalKeyboardKey.keyY),
    ], inclusive: true);
    _ctrlShiftZ = Keybinding([
      KeyCode.ctrl,
      KeyCode.shift,
      KeyCode.from(LogicalKeyboardKey.keyZ),
    ], inclusive: true);
    _ctrlF = Keybinding([
      KeyCode.ctrl,
      KeyCode.from(LogicalKeyboardKey.keyF),
    ], inclusive: true);
    Keybinder.bind(_ctrlF!, _searchByKey); // Atlas
    Keybinder.bind(_ctrlZ!, _undoByKey);
    Keybinder.bind(_ctrlY!, _redoByKey);
    Keybinder.bind(_ctrlShiftZ!, _redoByKey);
  }

  // Atlas: the note beside this one has the same shortcuts.
  void _searchByKey() => _isInUse ? _openSearch() : null;
  void _undoByKey() => _isInUse ? undo() : null;
  void _redoByKey() => _isInUse ? redo() : null;

  void _removeKeybindings() {
    if (_ctrlF != null) Keybinder.remove(_ctrlF!, _searchByKey);
    if (_ctrlZ != null) Keybinder.remove(_ctrlZ!, _undoByKey);
    if (_ctrlY != null) Keybinder.remove(_ctrlY!, _redoByKey);
    if (_ctrlShiftZ != null) Keybinder.remove(_ctrlShiftZ!, _redoByKey);
  }

  /// Creates pages until the given page index exists,
  /// plus an extra blank page
  void createPage(int pageIndex) {
    if (coreInfo.isCanvas) return; // Atlas: tiles are made where one writes
    if (coreInfo.isCover) {
      if (coreInfo.pages.isNotEmpty) return; // Atlas: it has a single page
      final page = EditorPage(size: CoverNote.size);
      coreInfo.pages.add(page);
      return listenToQuillChanges(page.quill, 0);
    }
    while (pageIndex >= coreInfo.pages.length - 1) {
      final page = EditorPage();
      coreInfo.pages.add(page);
      listenToQuillChanges(page.quill, coreInfo.pages.length - 1);
    }
  }

  // Atlas: an infinite sheet, see [PlaneView].

  final _planeKey = GlobalKey();

  /// The point of the plane under the point [global] of the screen.
  Offset _toPlane(Offset global) {
    final plane = _planeKey.currentContext!.findRenderObject()! as RenderBox;
    return plane.globalToLocal(global);
  }

  /// The point [global] of the screen in the coordinates of [page].
  Offset _toPage(EditorPage page, Offset global) => switch (page.tile) {
    null => page.renderBox!.globalToLocal(global),
    // the tile may have just been made, and not be on the screen yet
    final tile => _toPlane(global) - tile.origin,
  };

  /// The tile at the middle of the screen, made if needed.
  int _tileAtCenter() {
    final view = _canvasGestureDetectorKey.currentState!.containerBounds;
    final middle = _transformationController.toScene(
      Offset(view.maxWidth / 2, view.maxHeight / 2),
    );
    return coreInfo.tileIndexAt(TileCoord.containing(middle));
  }

  /// Erases what is at [position] of [page], and on an infinite sheet what
  /// reaches there from other tiles.
  void _eraseAt(EditorPage page, Offset position) {
    final eraser = currentTool as Eraser;
    void erase(EditorPage page, Offset position) {
      final hits = eraser.checkForOverlappingStrokes(position, page.strokes);
      if (hits.isEmpty) return;
      hits.forEach(page.strokes.remove);
      page.redrawStrokes();
    }

    final tile = page.tile;
    if (tile == null) return erase(page, position);
    final point = position + tile.origin;
    for (final other in coreInfo.pages) {
      final here = point - other.tile!.origin;
      final ink = TileBounds.of(other)?.inflate(eraser.size);
      if (ink?.contains(here) ?? false) erase(other, here);
    }
  }

  /// Selects what is inside the path that was drawn, on every tile.
  void _selectOnPlane(Select select, EditorPage page) {
    final result = select.selectResult;
    select.onDragEnd(page.strokes, page.images);
    final path = result.path;
    for (final other in coreInfo.pages) {
      if (other == page) continue;
      final offset = page.tile!.origin - other.tile!.origin;
      final ink = TileBounds.of(other);
      if (ink == null || !ink.overlaps(path.getBounds().shift(offset))) {
        continue;
      }
      result.path = path.shift(offset);
      select.onDragEnd(other.strokes, other.images);
    }
    result.path = path;
  }

  /// The pages that hold [strokes] and [images].
  void _movedOnPlane(Iterable<Stroke> strokes, Iterable<EditorImage> images) {
    if (!coreInfo.isCanvas) return;
    final moved = {
      for (final stroke in strokes) stroke.pageIndex,
      for (final image in images) image.pageIndex,
    };
    for (final index in moved) {
      TileBounds.forget(coreInfo.pages[index]);
      coreInfo.pages[index].redrawStrokes();
    }
  }

  void removeExcessPages() {
    if (coreInfo.isCanvas) return; // Atlas: blank tiles are never saved
    bool removedAPage = false;

    // remove excess pages if all pages >= this one are empty
    for (int i = coreInfo.pages.length - 1; i >= 1; --i) {
      final thisPage = coreInfo.pages[i];
      final prevPage = coreInfo.pages[i - 1];
      if (thisPage.isEmpty && prevPage.isEmpty) {
        final page = coreInfo.pages.removeAt(i);
        page.dispose();
        removedAPage = true;
      } else {
        break;
      }
    }

    if (removedAPage) {
      // scroll to the last page (only if we're below the last page)

      final scrollY = this.scrollY;
      late final topOfLastPage = -CanvasGestureDetector.getTopOfPage(
        pageIndex: coreInfo.pages.length - 1,
        pages: coreInfo.pages,
        screenWidth: _screenWidth,
      );
      final bottomOfLastPage = -CanvasGestureDetector.getTopOfPage(
        pageIndex: coreInfo.pages.length,
        pages: coreInfo.pages,
        screenWidth: _screenWidth,
      );

      if (scrollY < bottomOfLastPage) {
        _transformationController.value = Matrix4.translationValues(
          0,
          // Slight upwards offset so that the page is not flush with the top of the screen
          topOfLastPage + 50,
          0,
        );
      }
    }
  }

  void undo([Historic? historic]) {
    if (historic == null) {
      if (!history.canUndo) return;

      // if we disabled redo, re-enable it
      if (!history.canRedo) {
        // no redo is possible, so clear the redo stack
        history.clearRedo();
        // don't disable redoing anymore
        history.canRedo = true;
      }

      historic = history.undo();
    }

    switch (historic) {
      case (final HistoricAdd historic):
        for (final stroke in historic.strokes) {
          coreInfo.pages[stroke.pageIndex].strokes.remove(stroke);
        }
        for (final image in historic.images) {
          coreInfo.pages[image.pageIndex].images.remove(image);
        }
        removeExcessPages();

      case (final HistoricDelete historic):
        for (final stroke in historic.strokes) {
          createPage(stroke.pageIndex);
          coreInfo.pages[stroke.pageIndex].insertStroke(stroke);
        }
        for (final image in historic.images) {
          createPage(image.pageIndex);
          coreInfo.pages[image.pageIndex].images.add(image);
          image.newImage = true;
        }

      case (final HistoricReplace historic):
        final page = coreInfo.pages[historic.after.pageIndex];
        page.strokes.remove(historic.after);
        page.insertStroke(historic.before);
        TileBounds.forget(page);

      case (final HistoricPageDelete historic):
        // make sure we already have a (blank/otherwise) page at this index
        createPage(historic.pageIndex - 1);

        // insert the page at the correct index
        coreInfo.pages.insert(historic.pageIndex, historic.page);

        // fix the page indices of all pages after this one
        for (int i = historic.pageIndex + 1; i < coreInfo.pages.length; ++i) {
          final page = coreInfo.pages[i];
          page.updatePageIndex(i);
        }

      case (final HistoricPageInsert historic):
        // remove the page at the given index
        coreInfo.pages.removeAt(historic.pageIndex);

        // fix the page indices of all pages after this one
        for (int i = historic.pageIndex; i < coreInfo.pages.length; ++i) {
          final page = coreInfo.pages[i];
          page.updatePageIndex(i);
        }

      case (final HistoricMove historic):
        for (final stroke in historic.strokes) {
          stroke.shift(Offset(-historic.offset.left, -historic.offset.top));
          if (historic.pageIndex != historic.prevPageIndex) {
            moveStrokeToPage(
              stroke,
              historic.pageIndex,
              historic.prevPageIndex,
            );
          }
        }
        final select = Select.currentSelect;
        if (select.doneSelecting) {
          select.selectResult.path = select.selectResult.path.shift(
            Offset(-historic.offset.left, -historic.offset.top),
          );
          if (historic.pageIndex != historic.prevPageIndex) {
            select.selectResult.pageIndexStart = historic.prevPageIndex;
            select.selectResult.pageIndex = historic.prevPageIndex;
          }
        }
        for (final image in historic.images) {
          image.dstRect = .fromLTRB(
            image.dstRect.left - historic.offset.left,
            image.dstRect.top - historic.offset.top,
            image.dstRect.right - historic.offset.right,
            image.dstRect.bottom - historic.offset.bottom,
          );
          if (historic.pageIndex != historic.prevPageIndex) {
            moveImageToPage(image, historic.pageIndex, historic.prevPageIndex);
          }
        }
        _movedOnPlane(historic.strokes, historic.images); // Atlas

      case (final HistoricQuillChange historic):
        final quill = coreInfo.pages[historic.pageIndex].quill;
        quill.controller.undo();

      case (final HistoricQuillReverseChange historic):
        final quill = coreInfo.pages[historic.pageIndex].quill;
        quill.controller.redo();

      case (final HistoricColorChange historic):
        for (final entry in historic.colorChanges.entries) {
          entry.key.color = entry.value.previous;
        }

      case (final HistoricBackgroundPatternChange historic):
        coreInfo.backgroundPattern = historic.change.previous;
    }

    if (historic is! HistoricMove) {
      Select.currentSelect.unselect();
    }

    if (mounted) setState(() {});

    autosaveAfterDelay();
  }

  void redo() {
    if (!history.canRedo) return;
    final historic = history.redo();
    undo(historic.reverse());
  }

  int? onWhichPageIsFocalPoint(Offset focalPoint) {
    if (coreInfo.isCanvas) {
      return coreInfo.tileIndexAt(TileCoord.containing(_toPlane(focalPoint)));
    }
    for (int i = 0; i < coreInfo.pages.length; ++i) {
      if (coreInfo.pages[i].renderBox == null) continue;
      final pageBounds = Offset.zero & coreInfo.pages[i].size;
      if (pageBounds.contains(
        coreInfo.pages[i].renderBox!.globalToLocal(focalPoint),
      ))
        return i;
    }
    return null;
  }

  /// The position of the previous draw gesture event.
  /// Used to move a selection.
  Offset previousPosition = .zero;

  /// The total offset of the current move gesture.
  /// Used to record a move in the history.
  Offset moveOffset = .zero;

  int? dragPageIndex;
  PointerDeviceKind? currentPointerKind;
  double? currentPressure;
  bool isDrawGesture(ScaleStartDetails details) {
    if (coreInfo.readOnly) return false;

    CanvasImage.activeListener
        .notifyListenersPlease(); // un-select active image

    if (details.pointerCount >= 2) return false; // is a zoom gesture

    dragPageIndex = onWhichPageIsFocalPoint(details.focalPoint);
    if (dragPageIndex == null) return false;

    if (currentTool == Tool.textEditing) {
      return false;
    } else if (stows.editorFingerDrawing.value ||
        currentPointerKind == PointerDeviceKind.stylus ||
        currentPointerKind == PointerDeviceKind.invertedStylus ||
        currentPressure != null) {
      return true;
    } else {
      log.fine('Non-stylus found, rejected stroke');
      return false;
    }
  }

  static const changePageThreshold = 50.0;

  /// Atlas: keeping the pen still turns the stroke into a neat shape.
  late final _holdToShape = HoldToShape(
    onChanged: () {
      if (mounted) setState(() {}); // the current stroke is another one
      final page = dragPageIndex;
      if (page != null) coreInfo.pages[page].redrawStrokes();
    },
  );

  /// Atlas: whether the pen is on the sheet, for what has to make room.
  final _isWriting = ValueNotifier(false);

  /// Whether redo was possible before the current draw gesture.
  var _couldRedo = false;

  bool get isWriting => _isWriting.value;

  void onDrawStart(ScaleStartDetails details) {
    _isWriting.value = true;
    _couldRedo = history.canRedo;
    final page = coreInfo.pages[dragPageIndex!];
    final position = _toPage(page, details.focalPoint);
    history.canRedo = false;

    if (currentTool is Pen) {
      (currentTool as Pen).onDragStart(
        position,
        page,
        dragPageIndex!,
        currentPressure,
      );
      if (stows.atlasHoldToShape.value && currentTool is! ShapePen) {
        final RenderBox box = coreInfo.isCanvas
            ? _planeKey.currentContext!.findRenderObject()! as RenderBox
            : page.renderBox!;
        final unit = box.localToGlobal(const Offset(1, 0));
        _holdToShape.start(
          position,
          scale: (unit - box.localToGlobal(.zero)).distance,
        );
      } else {
        _holdToShape.cancel();
      }
    } else if (currentTool is Eraser) {
      _eraseAt(page, position);
      removeExcessPages();
    } else if (currentTool is Select) {
      final select = currentTool as Select;
      if (select.doneSelecting &&
          coreInfo.isCanvas &&
          select.selectResult.pageIndex >= 0 &&
          select.selectResult.path.contains(
            _toPage(
              coreInfo.pages[select.selectResult.pageIndex],
              details.focalPoint,
            ),
          )) {
        // Atlas: the selection may start on another tile
        dragPageIndex = select.selectResult.pageIndex;
        previousPosition = _toPage(
          coreInfo.pages[dragPageIndex!],
          details.focalPoint,
        );
        moveOffset = .zero;
        return setState(() {});
      } else if (select.doneSelecting &&
          select.selectResult.pageIndex == dragPageIndex! &&
          select.selectResult.path.contains(position)) {
        // drag selection in onDrawUpdate
      } else {
        select.onDragStart(position, dragPageIndex!);
        history.canRedo = true; // selection doesn't affect history
      }
    } else if (currentTool is LaserPointer) {
      (currentTool as LaserPointer).onDragStart(position, page, dragPageIndex!);
    }

    previousPosition = position;
    moveOffset = .zero;

    if (currentTool is! Select) {
      Select.currentSelect.unselect();
    }

    // setState to let canvas know about currentStroke
    setState(() {});
  }

  void onDrawUpdate(ScaleUpdateDetails details) {
    if (dragPageIndex == null) {
      return;
    }
    final page = coreInfo.pages[dragPageIndex!];
    Offset position = _toPage(page, details.focalPoint);
    Offset offset = position - previousPosition;

    if (currentTool is Pen) {
      if (!_holdToShape.update(position)) {
        (currentTool as Pen).onDragUpdate(position, currentPressure);
      }
      page.redrawStrokes();
    } else if (currentTool is Eraser) {
      _eraseAt(page, position);
      page.redrawStrokes();
      removeExcessPages();
    } else if (currentTool is Select) {
      final select = currentTool as Select;
      if (select.doneSelecting) {
        // Between -1 and 1
        int pageOffset = 0;
        if (coreInfo.isCanvas) {
          // Atlas: what moves stays with its tile, and leaves it freely
        } else if (position.dy > page.size.height + changePageThreshold) {
          // Selection is dragged past the bottom of the original page
          if (coreInfo.pages.length > select.selectResult.pageIndex + 1) {
            offset = Offset(
              offset.dx,
              offset.dy - (page.size.height + changePageThreshold),
            );
            pageOffset = 1;
          }
        } else if (position.dy < -changePageThreshold) {
          // Selection is dragged past the top of the original page
          if (select.selectResult.pageIndex > 0) {
            offset = Offset(
              offset.dx,
              offset.dy + (page.size.height + changePageThreshold),
            );
            pageOffset = -1;
          }
        }
        for (final stroke in select.selectResult.strokes) {
          stroke.shift(offset);
        }
        for (final image in select.selectResult.images) {
          image.dstRect = image.dstRect.shift(offset);
        }
        select.selectResult.path = select.selectResult.path.shift(offset);
        _movedOnPlane(
          select.selectResult.strokes,
          select.selectResult.images,
        ); // Atlas

        if (pageOffset != 0) {
          offset = position - previousPosition;
          selectionOffsetPage(select, pageOffset);
          dragPageIndex = onWhichPageIsFocalPoint(details.focalPoint);

          if (dragPageIndex == null) {
            return;
          }
          final pageNew = coreInfo.pages[dragPageIndex!];
          // Recalculate position according new drag page
          position = pageNew.renderBox!.globalToLocal(details.focalPoint);
          // Recalculate the offset as if the selection were always moving to one page. Important for undo/redo
          offset = Offset(
            offset.dx,
            offset.dy - pageOffset * (page.size.height + changePageThreshold),
          );
          pageNew.redrawStrokes();
        }
      } else {
        select.onDragUpdate(position);
      }
      page.redrawStrokes();
    } else if (currentTool is LaserPointer) {
      (currentTool as LaserPointer).onDragUpdate(position);
      page.redrawStrokes();
    }
    previousPosition = position;
    moveOffset += offset;
  }

  bool moveStrokeToPage(Stroke stroke, int pageIndexOrig, int pageIndexDest) {
    if (pageIndexOrig == pageIndexDest ||
        pageIndexOrig == -1 ||
        pageIndexDest == -1) {
      return false;
    }
    if (pageIndexOrig < 0 || pageIndexOrig > coreInfo.pages.length - 1) {
      return false;
    }
    if (pageIndexDest < 0 || pageIndexDest > coreInfo.pages.length - 1) {
      return false;
    }
    final pageOrig = coreInfo.pages[pageIndexOrig];
    final pageDest = coreInfo.pages[pageIndexDest];

    pageOrig.strokes.remove(stroke);
    stroke.pageIndex = pageIndexDest;
    stroke.page = pageDest;
    pageDest.insertStroke(stroke);
    return true;
  }

  bool moveImageToPage(
    EditorImage image,
    int pageIndexOrig,
    int pageIndexDest,
  ) {
    if (pageIndexOrig == pageIndexDest ||
        pageIndexOrig == -1 ||
        pageIndexDest == -1) {
      return false;
    }
    if (pageIndexOrig < 0 || pageIndexOrig > coreInfo.pages.length - 1) {
      return false;
    }
    if (pageIndexDest < 0 || pageIndexDest > coreInfo.pages.length - 1) {
      return false;
    }
    final pageOrig = coreInfo.pages[pageIndexOrig];
    final pageDest = coreInfo.pages[pageIndexDest];

    pageOrig.images.remove(image);
    image.pageIndex = pageIndexDest;
    pageDest.images.add(image);
    return true;
  }

  void selectionOffsetPage(Select select, int pageOffset) {
    final int oldPage = select.selectResult.pageIndex;
    final int newPage = select.selectResult.pageIndex + pageOffset;
    if (oldPage < 0 || oldPage > coreInfo.pages.length - 1) {
      return;
    }
    if (newPage < 0 || newPage > coreInfo.pages.length - 1) {
      return;
    }
    final strokes = select.selectResult.strokes;
    final images = select.selectResult.images;

    setState(() {
      for (final stroke in strokes) {
        moveStrokeToPage(stroke, oldPage, newPage);
      }
      for (final image in images) {
        moveImageToPage(image, oldPage, newPage);
      }
      select.selectResult.pageIndex += pageOffset;
    });
  }

  void onDrawEnd(ScaleEndDetails details) {
    _isWriting.value = false;
    if (dragPageIndex == null) {
      return;
    }
    final page = coreInfo.pages[dragPageIndex!];
    bool shouldSave = true;
    setState(() {
      if (currentTool is Pen) {
        final newStroke = (currentTool as Pen).onDragEnd();
        final drawn = _holdToShape.drawn;
        _holdToShape.cancel();
        if (newStroke == null) return;
        if (drawn == null && Platform.isLinux) {
          // Atlas: ink that nobody meant
          if (PenContact.isStray) return;
          newStroke.removePointsInTheAir();
        }
        if (newStroke.isEmpty) return;

        if (drawn == null &&
            stows.autoStraightenLines.value &&
            currentTool is! ShapePen &&
            newStroke.isStraightLine()) {
          newStroke.convertToLine();
        }

        createPage(newStroke.pageIndex);
        page.insertStroke(newStroke);
        if (drawn == null) {
          history.recordChange(HistoricAdd(strokes: [newStroke], images: []));
        } else {
          // Atlas: undoing once brings back what was drawn
          drawn
            ..options.isComplete = true
            ..markPolygonNeedsUpdating();
          history
            ..recordChange(HistoricAdd(strokes: [drawn], images: []))
            ..recordChange(HistoricReplace(before: drawn, after: newStroke));
        }
      } else if (currentTool is Eraser) {
        final erased = (currentTool as Eraser).onDragEnd();
        if (_toolBeforePen == null && stows.disableEraserAfterUse.value) {
          // restore previous tool
          currentTool = _lastNonEraserTool;
        }
        if (erased.isEmpty) return;
        history.recordChange(HistoricDelete(strokes: erased, images: []));
      } else if (currentTool is Select) {
        if (moveOffset == .zero) return;
        final select = currentTool as Select;
        if (select.doneSelecting) {
          history.recordChange(
            HistoricMove(
              pageIndex: select.selectResult.pageIndex,
              prevPageIndex: select.selectResult.pageIndexStart!,
              strokes: select.selectResult.strokes,
              images: select.selectResult.images,
              offset: .fromLTRB(
                moveOffset.dx,
                moveOffset.dy,
                moveOffset.dx,
                moveOffset.dy,
              ),
            ),
          );
          select.selectResult.pageIndexStart = select.selectResult.pageIndex;
        } else {
          shouldSave = false;
          if (coreInfo.isCanvas) {
            _selectOnPlane(select, page);
          } else {
            select.onDragEnd(page.strokes, page.images);
          }

          if (select.selectResult.isEmpty) {
            Select.currentSelect.unselect();
          }
        }
      } else if (currentTool is LaserPointer) {
        shouldSave = false;
        final newStroke = (currentTool as LaserPointer).onDragEnd(
          page.redrawStrokes,
          (Stroke stroke) {
            page.laserStrokes.remove(stroke);
          },
        );
        if (newStroke != null) page.laserStrokes.add(newStroke);
      }
    });

    if (shouldSave) autosaveAfterDelay();
  }

  /// Atlas: the first finger of a pinch has drawn or erased. Nothing is left of
  /// it, neither on the sheet nor in the history.
  void onDrawCancel() {
    if (dragPageIndex == null) return;
    setState(() {
      if (currentTool is Pen) {
        (currentTool as Pen).onDragEnd();
        _holdToShape.cancel();
      } else if (currentTool is Eraser) {
        final erased = (currentTool as Eraser).onDragEnd();
        if (erased.isNotEmpty) {
          undo(HistoricDelete(strokes: erased, images: const []));
        }
      } else if (currentTool is Select) {
        final select = currentTool as Select;
        if (!select.doneSelecting) {
          select.unselect();
        } else if (moveOffset != .zero) {
          final Offset(:dx, :dy) = moveOffset;
          undo(
            HistoricMove(
              pageIndex: select.selectResult.pageIndex,
              prevPageIndex: select.selectResult.pageIndexStart!,
              strokes: select.selectResult.strokes,
              images: select.selectResult.images,
              offset: .fromLTRB(dx, dy, dx, dy),
            ),
          );
        }
      } else if (currentTool is LaserPointer) {
        (currentTool as LaserPointer).onDragEnd(() {}, (_) {});
      }
      history.canRedo = _couldRedo;
    });
    coreInfo.pages[dragPageIndex!].redrawStrokes();
  }

  void onInteractionEnd(ScaleEndDetails details) {
    _isWriting.value = false;
    _onPenHeld();
  }

  void updatePointerData(PointerDeviceKind kind, double? pressure) {
    currentPointerKind = kind;
    currentPressure = pressure;
  }

  /// Atlas: a gesture of the pen changes the tool until it's made again, and a
  /// button for as long as it's held, see [_onPenHeld].
  void onPenPressed(PenInput input) {
    if (!_isInUse || isWriting) return;
    final action = stows.atlasPen[input]!.value;
    if (action == .undo) return undo();
    if (action == .redo) return redo();
    if (!input.isGesture) return;
    final tool = _toolOf(action);
    if (tool == null) return;
    setState(
      () => currentTool = currentTool.toolId != tool.toolId
          ? tool
          : (currentTool is Eraser ? _lastNonEraserTool : _lastPen),
    );
  }

  static Tool? _toolOf(PenAction? action) => switch (action) {
    .eraser => Eraser(),
    .select => Select.currentSelect,
    .highlighter => Highlighter.currentHighlighter,
    _ => null,
  };

  /// Atlas: a stroke ends with the tool it began with.
  void _onPenHeld() {
    if (!mounted || isWriting) return;
    final tool = _toolOf(PenInputs.instance.held);
    if (tool != null) {
      if (!_isInUse || currentTool.toolId == tool.toolId) return;
      _toolBeforePen ??= currentTool;
      setState(() => currentTool = tool);
    } else if (_toolBeforePen case final before?) {
      _toolBeforePen = null;
      // what the lasso took is still to be moved
      if (currentTool is Select && Select.currentSelect.doneSelecting) return;
      setState(() => currentTool = before);
    }
  }

  void onMoveImage(EditorImage image, Rect offset) {
    history.recordChange(
      HistoricMove(
        pageIndex: image.pageIndex,
        prevPageIndex: image.pageIndex,
        strokes: [],
        images: [image],
        offset: offset,
      ),
    );
    // setState to update undo button
    setState(() {});
    autosaveAfterDelay();
  }

  void onDeleteImage(EditorImage image) {
    history.recordChange(HistoricDelete(strokes: [], images: [image]));
    setState(() {
      coreInfo.pages[image.pageIndex].images.remove(image);
    });
    autosaveAfterDelay();
  }

  void listenToQuillChanges(QuillStruct quill, int pageIndex) {
    quill.changeSubscription?.cancel();
    quill.changeSubscription = quill.controller.changes.listen((event) {
      final undoRedoButtonsNeedUpdating = !history.canUndo || history.canRedo;
      _addQuillChangeToHistory(
        quill: quill,
        pageIndex: pageIndex,
        event: event,
      );
      createPage(pageIndex); // create empty last page
      if (undoRedoButtonsNeedUpdating) {
        setState(() {});
      }
      autosaveAfterDelay();
    });
    quill.focusNode.addListener(_onQuillFocusChange);
  }

  void _onQuillFocusChange() {
    for (final page in coreInfo.pages) {
      if (!page.quill.focusNode.hasFocus) continue;
      quillFocus.value = page.quill;
    }
  }

  void _addQuillChangeToHistory({
    required QuillStruct quill,
    required int pageIndex,
    required flutter_quill.DocChange event,
  }) {
    final eventWasUndo = quill.controller.hasRedo;
    if (eventWasUndo) return;

    // the change subscription sometimes fires multiple times for the same change
    // so compare the "before" of each change to merge them
    if (history.canUndo && !history.canRedo) {
      final lastChange = history.peekUndo();
      if (lastChange is HistoricQuillChange &&
          lastChange.pageIndex == pageIndex &&
          lastChange.quillChange.before == event.before) {
        // Remove the last change, to be replaced.
        // This only pops it from the list; [this.undo] is not called.
        history.undo();
      }
    }

    history.recordChange(
      HistoricQuillChange(pageIndex: pageIndex, quillChange: event),
    );
  }

  void _refreshCurrentNote() async {
    if (coreInfo.readOnlyReason != .watchingServer) return;
    if (!stows.loggedIn) return;

    final relativeFilePath = coreInfo.filePath;
    assert(relativeFilePath.isNotEmpty, 'Cannot refresh unnamed file');
    final syncFile = await SaberSyncFile.relative(
      relativeFilePath + Editor.extension,
    );

    final bestFile = await SaberSyncInterface.getBestFile(
      syncFile,
      onLocalFileNotFound: .local,
      onEqualFiles: .local,
      preferCache: false,
    );
    if (bestFile != .remote) return;

    late final StreamSubscription<SaberSyncFile> subscription;
    void listener(SaberSyncFile transferred) {
      if (transferred != syncFile) return;
      subscription.cancel();
      _loadCoreInfo(relativeFilePath)
          .then((_) => coreInfo.readOnlyReason = .watchingServer);
    }

    subscription = syncer.downloader.transferStream.listen(listener);

    await syncer.downloader.enqueue(syncFile: syncFile);
    syncer.downloader.bringToFront(syncFile);
  }

  void autosaveAfterDelay() {
    // Atlas: journal what this gesture did to the strokes
    coreInfo.atlas.reconcile(coreInfo.pages);

    if (history.isCurrentStateSaved) return cancelAutosaveAndMarkSaved();

    late final void Function() callback;

    void startTimer() {
      _delayedSaveTimer?.cancel();
      if (stows.autosaveDelay.value < 0) return;
      _delayedSaveTimer = Timer(
        Duration(milliseconds: stows.autosaveDelay.value),
        callback,
      );
    }

    callback = () {
      if (Pen.currentStroke != null) {
        // don't save yet if the pen is currently drawing
        startTimer();
        return;
      }
      saveToFile();
    };

    savingState.value = .waitingToSave;
    startTimer();
  }

  void cancelAutosaveAndMarkSaved() {
    _delayedSaveTimer?.cancel();
    savingState.value = .saved;
    history.markLastChangeAsSaved();
  }

  /// Atlas: the save that is running, so that closing the note waits for it.
  Future<void>? _saving;

  Future<void> saveToFile() async {
    if (coreInfo.readOnly) return;

    switch (savingState.value) {
      case .saved:
        // avoid saving if nothing has changed
        return;
      case .saving:
        // avoid saving if already saving
        return _saving;
      case .waitingToSave:
        // continue
        _delayedSaveTimer?.cancel();
        savingState.value = .saving;
    }
    if (history.isCurrentStateSaved) return cancelAutosaveAndMarkSaved();

    // Atlas: what was written during the last save waits for its end
    final last = _saving;
    return _saving = () async {
      try {
        await last;
      } catch (_) {
        // it said so itself
      }
      await _saveNow();
    }();
  }

  Future<void> _saveNow() async {
    await _renameFileNow();

    final filePath = coreInfo.filePath + Editor.extension;
    final change = history.lastChange;
    try {
      await NoteStore.save(coreInfo, currentPageIndex: currentPageIndex);
      history.markAsSaved(change);
      // unless something was written meanwhile, which has its own save coming
      if (savingState.value == .saving) savingState.value = .saved;
      AtlasSyncService.instance.scheduleSync(coreInfo.filePath); // Atlas
    } catch (e, st) {
      log.severe('Failed to save file: $e', e, st);
      savingState.value = .waitingToSave;
      if (kDebugMode) rethrow;
      return;
    }

    if (!mounted) return;
    await FileManager.writeFile(
      // Note that this ends with .sbn2.p
      '$filePath.p',
      await notePicture(coreInfo),
      awaitWrite: true,
    );
  }

  late final _filenameFormKey = GlobalKey<FormState>();
  late final filenameTextEditingController = TextEditingController();
  Timer? _renameTimer;
  void renameFile([String? _]) {
    _renameTimer?.cancel();
    _renameTimer = Timer(const Duration(seconds: 5), _renameFileNow);
  }

  Future<void> _renameFileNow() async {
    final newName = filenameTextEditingController.text.trim();
    if (newName == coreInfo.fileName) return;

    if (_filenameFormKey.currentState?.validate() ??
        _validateFilenameTextField(newName) == null) {
      final before = coreInfo.filePath;
      coreInfo.filePath = await FileManager.moveFile(
        coreInfo.filePath + Editor.extension,
        newName.trim() + Editor.extension,
      );
      coreInfo.filePath = coreInfo.filePath.substring(
        0,
        coreInfo.filePath.lastIndexOf(Editor.extension),
      );
      needsNaming = false;
      OpenNotes.renamed(before, coreInfo.filePath); // Atlas
      if (mounted) {
        NotesPage.maybeOf(context)?.remember();
        setState(() {});
      }
    }

    final actualName = coreInfo.fileName;
    if (actualName != newName) {
      // update text field if renamed differently
      filenameTextEditingController.value = filenameTextEditingController.value
          .copyWith(
            text: actualName,
            selection: TextSelection.fromPosition(
              TextPosition(offset: actualName.length),
            ),
            composing: TextRange.empty,
          );
    }
  }

  String? _validateFilenameTextField(String? newName) {
    if (newName == null) return null;
    return FileManager.validateFilename(newName);
  }

  void updateColorBar(Color color) {
    if (stows.recentColorsDontSavePresets.value) {
      if (ColorBar.colorPresets.any(
        (colorPreset) => colorPreset.color == color,
      )) {
        return;
      }
    }

    final newColorString = color.toARGB32().toString();

    // migrate from old pref format
    if (stows.recentColorsChronological.value.length !=
        stows.recentColorsPositioned.value.length) {
      log.info(
        'MIGRATING recentColors: ${stows.recentColorsChronological.value.length} vs ${stows.recentColorsPositioned.value.length}',
      );
      stows.recentColorsChronological.value = List.of(
        stows.recentColorsPositioned.value,
      );
    }

    if (stows.pinnedColors.value.contains(newColorString)) {
      // do nothing, color is already pinned
    } else if (stows.recentColorsPositioned.value.contains(newColorString)) {
      // if it's already a recent color, move it to the top
      stows.recentColorsChronological.value.remove(newColorString);
      stows.recentColorsChronological.value.add(newColorString);
      stows.recentColorsChronological.notifyListeners();
    } else {
      if (stows.recentColorsPositioned.value.length >=
          stows.recentColorsLength.value) {
        // if full, replace the oldest color with the new one
        final removedColorString = stows.recentColorsChronological.value
            .removeAt(0);
        stows.recentColorsChronological.value.add(newColorString);
        final int removedColorPosition = stows.recentColorsPositioned.value
            .indexOf(removedColorString);
        stows.recentColorsPositioned.value[removedColorPosition] =
            newColorString;
      } else {
        // if not full, add the new color to the end
        stows.recentColorsChronological.value.add(newColorString);
        stows.recentColorsPositioned.value.insert(0, newColorString);
      }
      stows.recentColorsChronological.notifyListeners();
      stows.recentColorsPositioned.notifyListeners();
    }
  }

  /// Prompts the user to pick photos from their device.
  /// Returns the number of photos picked.
  ///
  /// If [photoInfos] is provided, it will be used instead of the file picker.
  Future<int> _pickPhotos([List<_PhotoInfo>? photoInfos]) async {
    if (coreInfo.readOnly) return 0;

    final currentPageIndex = coreInfo.isCanvas
        ? _tileAtCenter()
        : this.currentPageIndex;

    photoInfos ??= await _pickPhotosWithFilePicker();
    if (photoInfos.isEmpty) return 0;

    /// Some Android platforms allow selecting a pdf here.
    /// Tell user to use the Import PDF function instead.
    var triedToPickPdf = false;

    final images = <EditorImage>[];
    for (final _PhotoInfo photoInfo in photoInfos) {
      if (photoInfo.extension.toLowerCase() == '.pdf') {
        triedToPickPdf = true;
        continue;
      } else if (photoInfo.extension.toLowerCase() == '.svg') {
        images.add(
          SvgEditorImage(
            id: coreInfo.nextImageId++,
            svgString: utf8.decode(photoInfo.bytes),
            svgFile: null,
            pageIndex: currentPageIndex,
            pageSize: coreInfo.pages[currentPageIndex].size,
            onMoveImage: onMoveImage,
            onDeleteImage: onDeleteImage,
            onMiscChange: autosaveAfterDelay,
            onLoad: () => setState(() {}),
            assetCache: coreInfo.assetCache,
          ),
        );
      } else {
        images.add(
          PngEditorImage(
            id: coreInfo.nextImageId++,
            extension: photoInfo.extension,
            imageProvider: MemoryImage(photoInfo.bytes),
            pageIndex: currentPageIndex,
            pageSize: coreInfo.pages[currentPageIndex].size,
            onMoveImage: onMoveImage,
            onDeleteImage: onDeleteImage,
            onMiscChange: autosaveAfterDelay,
            onLoad: () => setState(() {}),
            assetCache: coreInfo.assetCache,
          ),
        );
      }
    }

    if (images.isNotEmpty) {
      // use the Select tool so that the user can move the new image
      currentTool = Select.currentSelect;

      history.recordChange(HistoricAdd(strokes: const [], images: images));
      createPage(currentPageIndex);
      coreInfo.pages[currentPageIndex].images.addAll(images);
      autosaveAfterDelay();
    }

    if (triedToPickPdf && mounted) {
      await showDialog(
        context: context,
        builder: (context) => AdaptiveAlertDialog(
          title: Text(t.editor.photoPdfError.title),
          content: Text(t.editor.photoPdfError.message),
          actions: [
            CupertinoDialogAction(
              child: Text(t.common.done),
              onPressed: () => Navigator.of(context).pop(),
            ),
          ],
        ),
      );
    }

    return images.length;
  }

  Future<List<_PhotoInfo>> _pickPhotosWithFilePicker() async {
    final List<PlatformFile> files = await FilePicker.pickFiles(
      type: FileType.custom,
      // Taken from
      // https://github.com/brendan-duncan/image/blob/main/doc/formats.md
      // (plus .svg)
      allowedExtensions: [
        'jpg',
        'jpeg',
        'png',
        'gif',
        'tiff',
        'bmp',
        'tga',
        'ico',
        'pvrtc',
        'svg',
        'webp',
        'psd',
        'exr',
      ],
    );
    if (files.isEmpty) return const [];

    return Future.wait([
      for (final file in files)
        () async {
          final extension = p.extension(file.path ?? file.name);
          if (extension.isEmpty) return null;
          final bytes = await file.readAsBytes();
          return _PhotoInfo(bytes, extension);
        }(),
    ]).then((list) => list.nonNulls.toList());
  }

  /// Prompts the user to pick a PDF to import.
  /// Returns whether a PDF was picked.
  Future<bool> importPdf() async {
    if (coreInfo.readOnly) return false;
    if (!Editor.canRasterPdf) return false;

    final file = await FilePicker.pickFile(
      type: FileType.custom,
      allowedExtensions: ['pdf'],
    );
    if (file == null) return false;

    return importPdfFromFilePath(file.path!);
  }

  Future<bool> importPdfFromFilePath(String path) async {
    final pages = await NoteFiles.pdfPages(
      coreInfo,
      path,
      at: coreInfo.pages.length - 1,
      onLoad: () {
        if (mounted) setState(() {});
      },
    );
    if (!mounted) return false;

    final emptyPage = coreInfo.pages.removeLast();
    assert(emptyPage.isEmpty);

    for (final page in pages) {
      page.backgroundImage!
        ..onMoveImage = onMoveImage
        ..onDeleteImage = onDeleteImage
        ..onMiscChange = autosaveAfterDelay;
      coreInfo.pages.add(page);
      // TODO(adil192): Group multiple pages into one atomic change
      history.recordChange(
        HistoricPageInsert(pageIndex: coreInfo.pages.length - 1, page: page),
      );
    }

    coreInfo.pages.add(emptyPage);
    if (mounted) setState(() {});

    autosaveAfterDelay();

    return true;
  }

  Future paste() async {
    /// Maps image formats to their file extension.
    const Map<SimpleFileFormat, String> formats = {
      Formats.jpeg: '.jpeg',
      Formats.png: '.png',
      Formats.gif: '.gif',
      Formats.tiff: '.tiff',
      Formats.bmp: '.bmp',
      Formats.ico: '.ico',
      Formats.svg: '.svg',
      Formats.webp: '.webp',
    };

    final reader = await SystemClipboard.instance?.read();
    if (reader == null) return;

    final List<_PhotoInfo> photoInfos = [];
    final List<ReadProgress> progresses = [];

    for (final format in formats.keys) {
      if (!reader.canProvide(format)) continue;
      final progress = reader.getFile(format, (file) async {
        final builder = BytesBuilder(copy: false);
        await for (final chunk in file.getStream()) {
          builder.add(chunk);
        }

        final bytes = builder.takeBytes();
        if (bytes.isEmpty) {
          log.warning('Pasted empty file: $file (${formats[format]})');
          return;
        }

        final String extension;
        if (file.fileName != null) {
          extension = file.fileName!.substring(file.fileName!.lastIndexOf('.'));
        } else {
          extension = formats[format]!;
        }

        photoInfos.add(_PhotoInfo(bytes, extension));
      });
      if (progress != null) progresses.add(progress);
    }

    while (progresses.isNotEmpty) {
      progresses.removeWhere((progress) => progress.fraction.value == 1);
      await Future.delayed(const Duration(milliseconds: 50));
    }

    await _pickPhotos(photoInfos);
  }

  Future exportAsPdf(BuildContext context) async {
    final pdf = await EditorExporter.generatePdf(printable(coreInfo), context);
    final bytes = await pdf.save();
    if (!context.mounted) return;
    await FileManager.exportFile(
      '${coreInfo.fileName}.pdf',
      bytes,
      context: context,
    );
  }

  /// Exports the current note as an SBA (Saber Archive) file.
  Future exportAsSba(BuildContext context) async {
    final sba = await coreInfo.saveToSba(currentPageIndex: currentPageIndex);
    if (!context.mounted) return;
    await FileManager.exportFile(
      '${coreInfo.fileName}.sba',
      Uint8List.fromList(sba),
      context: context,
    );
  }

  /// Exports the current page as a PNG image file.
  ///
  /// This captures the canvas natively via [EditorExporter.screenshotPage],
  /// which guarantees the correct background color and omits UI elements
  /// like selection bounds or the text cursor. It computes a dynamic [pixelRatio]
  /// to ensure high quality while averting Out-Of-Memory exceptions on large canvases.
  Future exportAsPng(BuildContext context) async {
    final coreInfo = printable(this.coreInfo);
    final currentPageIndex = coreInfo == this.coreInfo
        ? this.currentPageIndex
        : 0;
    final page = coreInfo.pages[currentPageIndex];

    const maxRasterizableSize = 3000.0;
    var targetPixelRatio = maxRasterizableSize / page.size.longestSide;
    if (targetPixelRatio > 1) targetPixelRatio = 1;

    try {
      final image = await EditorExporter.screenshotPage(
        coreInfo: coreInfo,
        pageIndex: currentPageIndex,
        rasterizeAllStrokes: true,
        pixelRatio: targetPixelRatio,
      );
      final pngBytes = await image.toByteData(format: .png);
      image.dispose();

      if (!context.mounted) return;
      await FileManager.exportFile(
        '${coreInfo.fileName}_page_${currentPageIndex + 1}.png',
        pngBytes!.buffer.asUint8List(),
        isImage: true,
        context: context,
      );
    } catch (e, st) {
      log.severe('Failed to export PNG', e, st);
    }
  }

  /// Atlas: whether the tools take their side from the pages, in a [room].
  bool _isTight(double room) {
    if (DynamicMaterialApp.isFullscreen &&
        !stows.editorToolbarShowInFullscreen.value) {
      return false;
    }
    final side = Toolbar.sideIn(context);
    return !coreInfo.isCanvas &&
        (side == .left || side == .right) &&
        room < EditorPage.defaultWidth + 2 * Toolbar.reach;
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = ColorScheme.of(context);
    final platform = Theme.of(context).platform;
    final pane = NotePane.maybeOf(context);
    final side = Toolbar.sideIn(context);

    final Widget canvas = CanvasGestureDetector(
      key: _canvasGestureDetectorKey,
      filePath: coreInfo.filePath,
      noteId: coreInfo.noteId,
      isDrawGesture: isDrawGesture,
      onInteractionEnd: onInteractionEnd,
      onDrawStart: onDrawStart,
      onDrawUpdate: onDrawUpdate,
      onDrawEnd: onDrawEnd,
      onDrawCancel: onDrawCancel,
      updatePointerData: updatePointerData,
      undo: undo,
      redo: redo,
      pages: coreInfo.pages,
      initialPageIndex: coreInfo.initialPageIndex,
      pageBuilder: pageBuilder,
      isTextEditing: () => currentTool == Tool.textEditing,
      takesKeys: () => _isInUse,
      planeBuilder: !coreInfo.isCanvas
          ? null
          : (context, viewport, scale) => PlaneView(
              key: _planeKey,
              coreInfo: coreInfo,
              viewport: viewport,
              scale: scale,
              tileBuilder: pageBuilder,
            ),
      placeholderPageBuilder: (BuildContext context, int pageIndex) {
        return Canvas(
          path: coreInfo.filePath,
          page: coreInfo.pages[pageIndex],
          pageIndex: 0,
          textEditing: false,
          coreInfo: EditorCoreInfo.placeholder,
          currentStroke: null,
          currentStrokeDetectedShape: null,
          currentSelection: null,
          placeholder: true,
          setAsBackground: null,
          currentTool: currentTool,
          currentScale: double.minPositive,
        );
      },
      transformationController: _transformationController,
    );

    final readonlyBanner = ReadOnlyBanner(
      coreInfo.readOnlyReason,
      action: coreInfo.readOnlyReason == .versionTooNew
          ? showVersionTooNewDialog
          : null,
    );

    final isToolbarHidden =
        DynamicMaterialApp.isFullscreen &&
        !stows.editorToolbarShowInFullscreen.value;
    final Widget toolbar = Visibility(
      visible: !isToolbarHidden && _isInUse,
      maintainState: true,
      child: SafeArea(
        top: false,
        child: Toolbar(
          readOnly: coreInfo.readOnly,
          setTool: (tool) {
            if (tool is Eraser && currentTool is Eraser) {
              // setTool(Eraser) is a special case to toggle the eraser on/off
              tool = _lastNonEraserTool;
            }

            currentTool = tool;

            if (tool is Highlighter) {
              Highlighter.currentHighlighter = tool;
            } else if (tool is Pencil) {
              Pencil.currentPencil = tool;
            } else if (tool is Pen) {
              Pen.currentPen = tool;
            }

            if (mounted) setState(() {});
          },
          currentTool: currentTool,
          duplicateSelection: () {
            final select = currentTool as Select;
            if (!select.doneSelecting) return;

            setState(() {
              final page = coreInfo.pages[select.selectResult.pageIndex];
              final strokes = select.selectResult.strokes;
              final images = select.selectResult.images;

              const duplicationFeedbackOffset = Offset(25, -25);

              final duplicatedStrokes = strokes.map((stroke) {
                return stroke.copy()..shift(duplicationFeedbackOffset);
              }).toList();

              final duplicatedImages = images.map((image) {
                return image.copy()
                  ..id = coreInfo.nextImageId++
                  ..dstRect.shift(duplicationFeedbackOffset);
              }).toList();

              if (coreInfo.isCanvas) {
                for (final stroke in duplicatedStrokes) {
                  coreInfo.pages[stroke.pageIndex].strokes.add(stroke);
                }
                for (final image in duplicatedImages) {
                  coreInfo.pages[image.pageIndex].images.add(image);
                }
              } else {
                page.strokes.addAll(duplicatedStrokes);
                page.images.addAll(duplicatedImages);
              }

              select.selectResult = select.selectResult.copyWith(
                strokes: duplicatedStrokes,
                images: duplicatedImages,
                path: select.selectResult.path.shift(duplicationFeedbackOffset),
              );

              history.recordChange(
                HistoricAdd(
                  strokes: duplicatedStrokes,
                  images: duplicatedImages,
                ),
              );
              autosaveAfterDelay();
            });
          },
          deleteSelection: () {
            final select = currentTool as Select;
            if (!select.doneSelecting) {
              return;
            }

            setState(() {
              final page = coreInfo.pages[select.selectResult.pageIndex];
              final strokes = select.selectResult.strokes;
              final images = select.selectResult.images;

              for (final stroke in strokes) {
                (coreInfo.isCanvas ? coreInfo.pages[stroke.pageIndex] : page)
                    .strokes
                    .remove(stroke);
              }
              for (final image in images) {
                (coreInfo.isCanvas ? coreInfo.pages[image.pageIndex] : page)
                    .images
                    .remove(image);
              }

              select.unselect();

              history.recordChange(
                HistoricDelete(strokes: strokes, images: images),
              );
              autosaveAfterDelay();
            });
          },
          setColor: (color) {
            setState(() {
              updateColorBar(color);

              if (currentTool is Highlighter) {
                (currentTool as Highlighter).color = color.withAlpha(
                  Highlighter.alpha,
                );
              } else if (currentTool is Pen) {
                (currentTool as Pen).color = color;
              } else if (currentTool is Select) {
                // Changes color of selected strokes
                final select = currentTool as Select;
                if (select.doneSelecting) {
                  final strokes = select.selectResult.strokes;

                  final colorChanges = <Stroke, Change<Color>>{};
                  for (final stroke in strokes) {
                    colorChanges[stroke] = Change(
                      previous: stroke.color,
                      current: color,
                    );
                    stroke.color = color;
                  }

                  history.recordChange(
                    HistoricColorChange(
                      pageIndex: strokes.first.pageIndex,
                      colorChanges: colorChanges,
                    ),
                  );
                  autosaveAfterDelay();
                }
              }
            });
          },
          quillFocus: quillFocus,
          textEditing: currentTool == Tool.textEditing,
          canType: !coreInfo.isCanvas,
          isChalk: coreInfo.isCover,
          toggleTextEditing: () => setState(() {
            if (currentTool == Tool.textEditing) {
              currentTool = Pen.currentPen;
              for (final page in coreInfo.pages) {
                // unselect text, but maintain cursor position
                page.quill.controller.moveCursorToPosition(
                  page.quill.controller.selection.extentOffset,
                );
                page.quill.focusNode.unfocus();
              }
            } else {
              currentTool = Tool.textEditing;
              quillFocus.value = coreInfo.pages[currentPageIndex].quill
                ..focusNode.requestFocus();
            }
          }),
          undo: undo,
          isUndoPossible: history.canUndo,
          redo: redo,
          isRedoPossible: history.canRedo,
          toggleFingerDrawing: () {
            stows.editorFingerDrawing.value = !stows.editorFingerDrawing.value;
          },
          pickPhoto: _pickPhotos,
          paste: paste,
          exportAsSba: exportAsSba,
          exportAsPdf: exportAsPdf,
          exportAsPng: exportAsPng,
          onMoved: _setState,
        ),
      ),
    );

    // Atlas: the tools lie on the sheet. Pages can't be pushed aside, so when
    // the window is too narrow for both, they leave them their side.
    final body = Column(
      children: [
        Expanded(
          child: LayoutBuilder(
            builder: (context, room) {
              final isTight = _isTight(room.maxWidth);
              return Stack(
                children: [
                  Positioned.fill(
                    left: isTight && side == .left ? Toolbar.reach : 0,
                    right: isTight && side == .right ? Toolbar.reach : 0,
                    child: canvas,
                  ),
                  if (coreInfo.isCanvas && _isInUse)
                    Positioned(
                      right: side == .right ? Toolbar.reach + 16 : 16,
                      bottom: side == .down ? Toolbar.reach + 16 : 16,
                      child: MiniMap(
                        pages: coreInfo.pages,
                        view: _transformationController,
                        screen: room.biggest,
                        writing: _isWriting,
                        onLookAt: (topLeft, scale) => _canvasGestureDetectorKey
                            .currentState
                            ?.lookAt(topLeft, scale),
                      ),
                    ),
                  Positioned.fill(child: toolbar),
                ],
              );
            },
          ),
        ),
        readonlyBanner,
      ],
    );

    final page = NotesPage.maybeOf(context);
    // the name of the note needs the room on a phone
    final isNarrow = MediaQuery.sizeOf(context).width < 600;
    final actions = _sheetActions();
    final strip = DynamicMaterialApp.isFullscreen
        ? null
        : NoteStrip(
            path: coreInfo.filePath.isEmpty
                ? widget.path ?? ''
                : coreInfo.filePath,
            paper: coreInfo.isCanvas
                ? PlaneView.paperOf(coreInfo, context)
                : colorScheme.surface,
            beside: pane?.beside,
            onOpen: page?.openTab,
            onClose: page?.closeTab,
            title: widget.customTitle != null
                ? Text(
                    widget.customTitle!,
                    maxLines: 1,
                    softWrap: false,
                    overflow: .fade,
                    style: TextTheme.of(context).titleMedium,
                  )
                : Form(
                    key: _filenameFormKey,
                    autovalidateMode: AutovalidateMode.onUserInteraction,
                    child: TextFormField(
                      style: TextTheme.of(context).titleMedium,
                      decoration: const InputDecoration(
                        filled: false,
                        border: InputBorder.none,
                        isDense: true,
                        contentPadding: .symmetric(vertical: 8),
                        errorMaxLines: 1,
                        errorStyle: TextStyle(fontSize: 11, height: .9),
                      ),
                      controller: filenameTextEditingController,
                      onChanged: renameFile,
                      autofocus: needsNaming,
                      validator: _validateFilenameTextField,
                    ),
                  ),
            leading: SaveIndicator(
              savingState: savingState,
              triggerSave: saveToFile,
            ),
            actions: [
              IconButton(
                icon: const Icon(Icons.search),
                tooltip: 'Chercher (Ctrl F)',
                onPressed: _openSearch,
              ),
              if (!isNarrow)
                for (final action in actions)
                  Builder(
                    builder: (context) => IconButton(
                      icon: action.icon,
                      tooltip: action.name,
                      onPressed: () => action.run(context),
                    ),
                  ),
              Builder(
                builder: (button) => IconButton(
                  icon: const AdaptiveIcon(
                    icon: Icons.more_vert,
                    cupertinoIcon: CupertinoIcons.ellipsis_vertical,
                  ),
                  onPressed: () {
                    showModalBottomSheet(
                      context: context,
                      builder: (context) => bottomSheet(
                        context,
                        first: [
                          if (isNarrow)
                            for (final action in actions)
                              ListTile(
                                contentPadding: .zero,
                                leading: action.icon,
                                title: Text(action.name),
                                onTap: () {
                                  Navigator.pop(context);
                                  action.run(button);
                                },
                              ),
                        ],
                      ),
                      isScrollControlled: true,
                      useSafeArea: true,
                      showDragHandle: true,
                      backgroundColor: colorScheme.surface,
                      constraints: const BoxConstraints(maxWidth: 500),
                    );
                  },
                ),
              ),
            ],
          );
    final sheet = Stack(
      children: [
        body,
        if (_isSearching)
          Positioned(
            top: side == .up ? Toolbar.reach + 8 : 8,
            left: 8,
            right: 8,
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 480),
                child: NoteSearchBar(
                  note: coreInfo,
                  onShow: (hit) => _showPlace(hit.pageIndex, hit.area.topLeft),
                  onClose: () => setState(() => _isSearching = false),
                ),
              ),
            ),
          ),
      ],
    );
    final button =
        (DynamicMaterialApp.isFullscreen &&
            !stows.editorToolbarShowInFullscreen.value)
        ? FloatingActionButton(
            shape: platform.isCupertino ? const CircleBorder() : null,
            onPressed: () {
              DynamicMaterialApp.setFullscreen(false, updateSystem: true);
            },
            child: const Icon(Icons.fullscreen_exit),
          )
        : null;

    return ValueListenableBuilder(
      valueListenable: savingState,
      builder: (context, savingState, child) {
        // don't allow user to go back until saving is done
        return PopScope(
          canPop: savingState == .saved,
          onPopInvokedWithResult: (didPop, _) {
            switch (savingState) {
              case .waitingToSave:
                assert(!didPop);
                leaveOnceSaved(saveToFile()); // trigger save now
              case .saving:
                assert(!didPop);
                leaveOnceSaved();
              case .saved:
                break;
            }
          },
          child: child!,
        );
      },
      child: pane == null
          ? Scaffold(appBar: strip, body: sheet, floatingActionButton: button)
          : NoteFrame(strip: strip, button: button, child: sheet),
    );
  }

  // Atlas: the tabs, see [NotesPage].

  /// Whether the tools and the keyboard are for this note.
  late var _isInUse = NotesPage.maybeOf(context)?.isInUse(this) ?? true;

  /// The path of the note, empty until it's read.
  String get path => coreInfo.filePath;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _isInUse = NotePane.maybeOf(context)?.isInUse ?? true;
  }

  /// Another note takes the tools, before this one is drawn again.
  void leave() {
    if (!mounted) return;
    Select.currentSelect.unselect();
    CanvasImage.activeListener.notifyListenersPlease();
    for (final page in coreInfo.pages) page.quill.focusNode.unfocus();
    setState(() => _isInUse = false);
  }

  /// This note takes the tools, from the [other] if it had them. What touched
  /// it may already be drawing.
  void takeOver(EditorState? other) {
    if (!mounted) return;
    if (other != null) {
      _lastNonEraserTool = other._lastNonEraserTool;
      // the pen may have its button pressed
      if (_toolBeforePen == null) {
        _currentTool = other._toolBeforePen ?? other.currentTool;
      }
      if (coreInfo.isCanvas && currentTool == Tool.textEditing) {
        currentTool = Pen.currentPen;
      }
      other.leave();
    }
    setState(() => _isInUse = true);
  }

  /// The note was at [from] in the window, and goes to [to]. What one was
  /// reading doesn't move.
  void onPlaced(NotePlace from, NotePlace to) {
    final sheet = _canvasGestureDetectorKey.currentState;
    if (sheet == null || coreInfo.filePath.isEmpty) return;
    if (!coreInfo.isCanvas) {
      double roomIn(double width) =>
          _isTight(width) ? width - Toolbar.reach : width;
      sheet.onWidthChanged(roomIn(from.width), roomIn(to.width));
    } else if (from.left != to.left) {
      _transformationController.value = _transformationController.value.clone()
        ..leftTranslateByDouble(from.left - to.left, 0, 0, 1);
    }
  }

  /// Saves what has to be. False if something went wrong.
  Future<bool> isSafeToLeave() async {
    if (_renameTimer?.isActive ?? false) {
      _renameTimer!.cancel();
      await _renameFileNow();
    }
    if (savingState.value == .waitingToSave) await saveToFile();
    final isSaved = await savingState.settled;
    if (!isSaved) snackBarNeedsToSaveBeforeExiting();
    return isSaved;
  }

  /// Atlas: leaves by itself when the note is saved, one press is enough.
  Future<void> leaveOnceSaved([Future<void>? save]) async {
    await save; // with the picture for the home page
    if (!mounted) return;
    if (!await savingState.settled) return snackBarNeedsToSaveBeforeExiting();
    // PopScope has to see the new state first
    await WidgetsBinding.instance.endOfFrame;
    // the note beside this one may have left first, with the page
    if (!mounted || !(ModalRoute.of(context)?.isCurrent ?? true)) return;
    await Navigator.of(context).maybePop();
  }

  void snackBarNeedsToSaveBeforeExiting() {
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(t.editor.needsToSaveBeforeExiting)));
  }

  Widget bottomSheet(BuildContext context, {List<Widget> first = const []}) {
    final Brightness brightness = Theme.brightnessOf(context);
    final invert =
        coreInfo.isCover || stows.editorAutoInvert.value && brightness == .dark;
    final int currentPageIndex = this.currentPageIndex;

    return EditorBottomSheet(
      first: first,
      invert: invert,
      coreInfo: coreInfo,
      currentPageIndex: currentPageIndex,
      setBackgroundPattern: (pattern) => setState(() {
        if (coreInfo.readOnly) return;
        final previous = coreInfo.backgroundPattern;
        coreInfo.backgroundPattern = pattern;
        stows.lastBackgroundPattern.value = pattern;
        history.recordChange(
          HistoricBackgroundPatternChange(
            pageIndex: currentPageIndex,
            change: Change(previous: previous, current: pattern),
          ),
        );
        autosaveAfterDelay();
      }),
      setLineHeight: (lineHeight) => setState(() {
        if (coreInfo.readOnly) return;
        coreInfo.lineHeight = lineHeight;
        stows.lastLineHeight.value = lineHeight;
        autosaveAfterDelay();
      }),
      setLineThickness: (lineThickness) => setState(() {
        if (coreInfo.readOnly) return;
        coreInfo.lineThickness = lineThickness;
        stows.lastLineThickness.value = lineThickness;
        autosaveAfterDelay();
      }),
      removeBackgroundImage: () => setState(() {
        if (coreInfo.readOnly) return;

        final page = coreInfo.pages[currentPageIndex];
        if (page.backgroundImage == null) return;
        page.images.add(page.backgroundImage!);
        page.backgroundImage = null;

        autosaveAfterDelay();
      }),
      redrawImage: () => setState(() {}),
      clearPage: () {
        clearPage(currentPageIndex);
      },
      clearAllPages: clearAllPages,
      redrawAndSave: () => setState(() {
        if (coreInfo.readOnly) return;
        autosaveAfterDelay();
      }),
      pickPhotos: _pickPhotos,
      importPdf: importPdf,
      canRasterPdf:
          Editor.canRasterPdf && !coreInfo.isCanvas && !coreInfo.isCover,
      getIsWatchingServer: () => _watchServerTimer?.isActive ?? false,
      setIsWatchingServer: (bool watch) {
        if (watch) {
          _watchServerTimer ??= Timer.periodic(
            const Duration(seconds: 5),
            (_) => _refreshCurrentNote(),
          );
          if (coreInfo.readOnlyReason != .watchingServer) {
            assert(coreInfo.readOnlyReason == null);
            coreInfo.readOnlyReason = .watchingServer;
            if (mounted) setState(() {});
          }
        } else {
          _watchServerTimer?.cancel();
          _watchServerTimer = null;
          if (coreInfo.readOnlyReason == .watchingServer) {
            coreInfo.readOnlyReason = null;
            if (mounted) setState(() {});
          }
        }
      },
    );
  }

  Widget pageBuilder(BuildContext context, int pageIndex) {
    final page = coreInfo.pages[pageIndex];
    final currentStroke = _isInUse && Pen.currentStroke?.pageIndex == pageIndex
        ? Pen.currentStroke
        : null;
    if (coreInfo.isCanvas) {
      return InnerCanvas(
        key: page.innerCanvasKey,
        pageIndex: pageIndex,
        redrawPageListenable: page,
        width: page.size.width,
        height: page.size.height,
        coreInfo: coreInfo,
        currentStroke: currentStroke,
        currentStrokeDetectedShape:
            currentTool is ShapePen && currentStroke != null
            ? ShapePen.detectedShape
            : null,
        currentSelection:
            _isInUse &&
                currentTool is Select &&
                (currentTool as Select).selectResult.pageIndex >= 0
            ? (currentTool as Select).selectResult
            : null,
        currentToolIsSelect: currentTool is Select,
        currentScale: _transformationController.value.approxScale,
      );
    }
    final sheet = Canvas(
      path: coreInfo.filePath,
      page: page,
      pageIndex: pageIndex,
      textEditing: currentTool == Tool.textEditing,
      coreInfo: coreInfo,
      currentStroke: currentStroke,
      currentStrokeDetectedShape:
          currentTool is ShapePen && currentStroke != null
          ? ShapePen.detectedShape
          : null,
      currentSelection: () {
        if (!_isInUse || currentTool is! Select) return null;
        final selectResult = (currentTool as Select).selectResult;
        if (selectResult.pageIndex != pageIndex && !coreInfo.isCanvas) {
          return null;
        }
        return selectResult;
      }(),
      setAsBackground: (EditorImage image) {
        if (page.backgroundImage != null) {
          // restore previous background image as normal image
          page.images.add(page.backgroundImage!);
        }
        page.images.remove(image);
        page.backgroundImage = image;

        CanvasImage.activeListener
            .notifyListenersPlease(); // un-select active image

        autosaveAfterDelay();
        setState(() {});
      },
      currentTool: currentTool,
      currentScale: _transformationController.value.approxScale,
    );
    if (!coreInfo.isCover) return sheet;
    // Atlas: the pictures on it keep their colours by night
    return Theme(
      data: ArdoiseTheme.of(.light, Theme.of(context).platform),
      child: sheet,
    );
  }

  Widget pageManager(BuildContext context) {
    return EditorPageManager(
      coreInfo: coreInfo,
      currentPageIndex: currentPageIndex,
      redrawAndSave: () => setState(() {
        if (coreInfo.readOnly) return;
        autosaveAfterDelay();
      }),
      insertPageAfter: insertPageAfter,
      duplicatePage: (int pageIndex) => setState(() {
        if (coreInfo.readOnly) return;
        final page = coreInfo.pages[pageIndex];
        final newPage = page.copyWith(
          strokes: page.strokes
              .map((stroke) => stroke.copy()..pageIndex += 1)
              .toList(),
          images: page.images
              .map((image) => image.copy()..pageIndex += 1)
              .toList(),
          quill: QuillStruct(
            controller: flutter_quill.QuillController(
              document: flutter_quill.Document.fromDelta(
                page.quill.controller.document.toDelta(),
              ),
              selection: const TextSelection.collapsed(offset: 0),
            ),
            focusNode: FocusNode(debugLabel: 'Quill Focus Node'),
          ),
          backgroundImage: page.backgroundImage?.copy()?..pageIndex += 1,
        );
        coreInfo.pages.insert(pageIndex + 1, newPage);
        listenToQuillChanges(newPage.quill, pageIndex + 1);
        history.recordChange(
          HistoricPageInsert(pageIndex: pageIndex + 1, page: newPage),
        );
        autosaveAfterDelay();
      }),
      clearPage: clearPage,
      deletePage: (int pageIndex) => setState(() {
        if (coreInfo.readOnly) return;
        final page = coreInfo.pages.removeAt(pageIndex);
        createPage(pageIndex - 1);
        history.recordChange(
          HistoricPageDelete(pageIndex: pageIndex, page: page),
        );
        autosaveAfterDelay();
      }),
      transformationController: _transformationController,
    );
  }

  void insertPageAfter(int pageIndex) => setState(() {
    if (coreInfo.readOnly) return;
    final page = EditorPage();
    coreInfo.pages.insert(pageIndex + 1, page);
    listenToQuillChanges(page.quill, pageIndex + 1);
    history.recordChange(
      HistoricPageInsert(pageIndex: pageIndex + 1, page: page),
    );
    autosaveAfterDelay();
  });

  void clearPage(int pageIndex) {
    if (coreInfo.readOnly) return;
    final page = coreInfo.pages[pageIndex];
    setState(() {
      final removedStrokes = page.strokes.toList();
      final removedImages = page.images.toList();
      page.strokes.clear();
      page.images.clear();
      removeExcessPages();
      history.recordChange(
        HistoricDelete(strokes: removedStrokes, images: removedImages),
      );
      autosaveAfterDelay();
    });
  }

  void clearAllPages() {
    if (coreInfo.readOnly) return;
    setState(() {
      final removedStrokes = <Stroke>[];
      final removedImages = <EditorImage>[];
      for (final page in coreInfo.pages) {
        removedStrokes.addAll(page.strokes);
        removedImages.addAll(page.images);
        page.strokes.clear();
        page.images.clear();
      }
      removeExcessPages();
      history.recordChange(
        HistoricDelete(strokes: removedStrokes, images: removedImages),
      );
    });
    autosaveAfterDelay();
  }

  Future<void> showVersionTooNewDialog() async {
    final disableReadOnly =
        await showDialog(
          context: context,
          builder: (context) => AdaptiveAlertDialog(
            title: Text(t.editor.versionTooNew.title),
            content: Text(t.editor.versionTooNew.subtitle),
            actions: [
              CupertinoDialogAction(
                child: Text(t.common.cancel),
                onPressed: () => Navigator.pop(context, false),
              ),
              CupertinoDialogAction(
                child: Text(t.editor.versionTooNew.allowEditing),
                onPressed: () => Navigator.pop(context, true),
              ),
            ],
          ),
        ) ??
        false;

    if (!mounted) return;
    if (!disableReadOnly) return;

    if (coreInfo.readOnlyReason == .versionTooNew) {
      coreInfo.readOnlyReason = null;
      if (mounted) setState(() {});
    }
  }

  late int _lastCurrentPageIndex = coreInfo.initialPageIndex ?? 0;

  /// The index of the page that is currently centered on screen.
  int get currentPageIndex {
    if (!mounted) return _lastCurrentPageIndex;
    if (coreInfo.isCanvas) return 0; // Atlas: a tile has no rank

    final screenWidth = _screenWidth;

    return _lastCurrentPageIndex = getPageIndexFromScrollPosition(
      scrollY: -scrollY,
      screenWidth: screenWidth,
      pages: coreInfo.pages,
    );
  }

  @visibleForTesting
  static int getPageIndexFromScrollPosition({
    required double scrollY,
    required double screenWidth,
    required List<EditorPage> pages,
  }) {
    for (int pageIndex = 0; pageIndex < pages.length; pageIndex++) {
      final bottomOfPage = CanvasGestureDetector.getTopOfPage(
        pageIndex: pageIndex + 1, // top of next page
        pages: pages,
        screenWidth: screenWidth,
      );

      if (scrollY < bottomOfPage) {
        return pageIndex;
      }
    }
    // below the last page
    return pages.length - 1;
  }

  @override
  void dispose() {
    unawaited(_cleanUpAsync());

    DynamicMaterialApp.removeFullscreenListener(_setState);

    _delayedSaveTimer?.cancel();
    _watchServerTimer?.cancel();
    _holdToShape.cancel();

    stows.atlasCourseColors.removeListener(_onCourseColor);
    _removeKeybindings();
    PenInputs.instance.removeListener(_onPenHeld);
    _penSubscription?.cancel();
    _isWriting.dispose();

    // manually save pen properties since the listeners don't fire if a property is changed
    stows.lastFountainPenOptions.notifyListeners();
    stows.lastBallpointPenOptions.notifyListeners();
    stows.lastHighlighterOptions.notifyListeners();
    stows.lastPencilOptions.notifyListeners();
    stows.lastShapePenOptions.notifyListeners();

    super.dispose();
  }

  Future<void> _cleanUpAsync() async {
    // Atlas: closed before it was read
    if (coreInfo.readOnlyReason == .placeholder) {
      return AtlasSyncService.instance.editorClosed(this);
    }
    try {
      if (_renameTimer?.isActive ?? false) {
        _renameTimer!.cancel();
        await _renameFileNow();
        filenameTextEditingController.dispose();
      }
      await saveToFile();
      // Atlas
      await NoteStore.tidy(coreInfo);
    } finally {
      final path = coreInfo.filePath;
      coreInfo.dispose();
      AtlasSyncService.instance.editorClosed(this, path); // Atlas
    }
  }
}
