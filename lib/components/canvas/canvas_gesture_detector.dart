import 'dart:async';
import 'dart:math';
import 'dart:ui';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:keybinder/keybinder.dart';
import 'package:saber/atlas/canvas/plane.dart';
import 'package:saber/atlas/canvas/tile.dart';
import 'package:saber/atlas/hand_on_screen.dart';
import 'package:saber/atlas/multi_finger_tap.dart';
import 'package:saber/atlas/pen/pen_inputs.dart';
import 'package:saber/atlas/places.dart';
import 'package:saber/atlas/stray_ink.dart';
import 'package:saber/components/canvas/hud/canvas_hud.dart';
import 'package:saber/components/canvas/interactive_canvas.dart';
import 'package:saber/components/toolbar/toolbar.dart';
import 'package:saber/data/editor/page.dart';
import 'package:saber/data/extensions/change_notifier_extensions.dart';
import 'package:saber/data/extensions/matrix4_extensions.dart';
import 'package:saber/data/prefs.dart';
import 'package:saber/pages/editor/editor.dart';
import 'package:vector_math/vector_math_64.dart';

class CanvasGestureDetector extends StatefulWidget {
  new({
    super.key,
    required this.filePath,
    required this.noteId,
    required this.isDrawGesture,
    this.onInteractionEnd,
    required this.onDrawStart,
    required this.onDrawUpdate,
    required this.onDrawEnd,
    required this.onDrawCancel,
    required this.updatePointerData,
    required this.undo,
    required this.redo,
    required this.pages,
    required this.initialPageIndex,
    required this.pageBuilder,
    required this.placeholderPageBuilder,
    required this.isTextEditing,
    this.takesKeys = _always,
    this.planeBuilder,
    TransformationController? transformationController,
  }) : _transformationController =
           transformationController ?? TransformationController();

  final String filePath;

  /// Atlas: what [Places] knows the note by.
  final String noteId;

  final bool Function(ScaleStartDetails scaleDetails) isDrawGesture;
  final ValueChanged<ScaleEndDetails>? onInteractionEnd;
  final ValueChanged<ScaleStartDetails> onDrawStart;
  final ValueChanged<ScaleUpdateDetails> onDrawUpdate;
  final ValueChanged<ScaleEndDetails> onDrawEnd;

  /// Atlas: called instead of [onDrawEnd] when what was drawn is the beginning
  /// of a pinch.
  final VoidCallback onDrawCancel;

  /// Called when the pressure of the stylus changes.
  /// The [pressure] value is normalized into a range of 0 to 1.
  final void Function(PointerDeviceKind kind, double? pressure)
  updatePointerData;

  final VoidCallback undo;
  final VoidCallback redo;

  final List<EditorPage> pages;
  final int? initialPageIndex;
  final Widget Function(BuildContext context, int pageIndex) pageBuilder;
  final Widget Function(BuildContext context, int pageIndex)
  placeholderPageBuilder;

  final bool Function() isTextEditing;

  /// Atlas: whether the shortcuts are for this note.
  final bool Function() takesKeys;

  /// Atlas: builds what is seen of an infinite sheet, instead of pages.
  final Widget Function(BuildContext context, Rect viewport, double scale)?
  planeBuilder;

  late final TransformationController _transformationController;

  @override
  State<CanvasGestureDetector> createState() => CanvasGestureDetectorState();

  static bool _always() => true;

  static const kMinScale = 0.3;

  /// Atlas: an infinite sheet is seen from further away.
  static const kMinPlaneScale = 0.05;
  static const kMaxScale = 10.0;

  static double getTopOfPage({
    required int pageIndex,
    required List<EditorPage> pages,
    required double screenWidth,
  }) {
    if (pageIndex <= 0) return 0;

    double top = 0;

    for (int i = 0; i < pageIndex && i < pages.length; i++) {
      final pageSize = pages[i].size;

      /// Since we use a FittedBox, the actual width of the page
      /// is the minimum of the page width and the screen width.
      final pageWidthFitted = min(pageSize.width, screenWidth);

      top += 16;
      top += pageSize.height * (pageWidthFitted / pageSize.width);
    }

    return top;
  }

  static void scrollToPage({
    required int pageIndex,
    required List<EditorPage> pages,
    required double screenWidth,
    required TransformationController transformationController,
  }) {
    final topOfPage = -CanvasGestureDetector.getTopOfPage(
      pageIndex: pageIndex,
      pages: pages,
      screenWidth: screenWidth,
    );
    transformationController.value = Matrix4.translationValues(
      0,
      // Slight upwards offset so that the page is not flush with the top of the screen
      topOfPage + 50,
      0,
    );
  }

  static int getPageIndex({
    required double scrollY,
    required List<EditorPage> pages,
    required double screenWidth,
  }) {
    if (scrollY <= 0) return 0;

    double top = 0;

    for (int i = 0; i < pages.length; i++) {
      final pageSize = pages[i].size;

      /// Since we use a FittedBox, the actual width of the page
      /// is the minimum of the page width and the screen width.
      final pageWidthFitted = min(pageSize.width, screenWidth);

      top += 16;
      top += pageSize.height * (pageWidthFitted / pageSize.width);

      if (top > scrollY) return i;
    }

    return pages.length - 1;
  }
}

class CanvasGestureDetectorState extends State<CanvasGestureDetector> {
  late var containerBounds = const BoxConstraints();

  /// Atlas: whether the sheet was touched since the note is open.
  var _isTouched = false;

  /// Atlas: where the note was left on this device, if it's shown there.
  Place? backAt;

  /// If zooming is locked, this is the zoom level.
  /// Otherwise, this is null.
  late double? zoomLockedValue = stows.lastZoomLock.value
      ? widget._transformationController.value.approxScale
      : null;

  /// Whether single-finger panning is locked.
  /// Two-finger panning is always enabled.
  late bool singleFingerPanLock = stows.lastSingleFingerPanLock.value;

  /// Whether panning is locked to being horizontal or vertical.
  /// Otherwise, panning can be done in any (i.e. diagonal) direction.
  late bool axisAlignedPanLock = stows.lastAxisAlignedPanLock.value;

  bool get _isPlane => widget.planeBuilder != null;
  double get _minScale => _isPlane
      ? CanvasGestureDetector.kMinPlaneScale
      : CanvasGestureDetector.kMinScale;

  void zoomIn() {
    _isTouched = true;
    widget._transformationController.value =
        setZoom(
          scaleDelta: 0.1,
          transformation: widget._transformationController.value,
          containerBounds: containerBounds,
          minScale: _minScale,
        ) ??
        widget._transformationController.value;
  }

  void zoomOut() {
    _isTouched = true;
    widget._transformationController.value =
        setZoom(
          scaleDelta: -0.1,
          transformation: widget._transformationController.value,
          containerBounds: containerBounds,
          minScale: _minScale,
        ) ??
        widget._transformationController.value;
  }

  @visibleForTesting
  static Matrix4? setZoom({
    required double scaleDelta,
    required Matrix4 transformation,
    required BoxConstraints containerBounds,
    double minScale = CanvasGestureDetector.kMinScale,
  }) {
    final oldScale = transformation.approxScale;
    final newScale = oldScale + scaleDelta;

    if (newScale < minScale) return null;
    if (newScale > CanvasGestureDetector.kMaxScale) return null;

    final center = Vector3(
      containerBounds.maxWidth / 2,
      containerBounds.maxHeight / 2,
      0,
    );
    final translation =
        (transformation.getTranslation() - center) * (newScale / oldScale) +
        center;

    return Matrix4.translation(translation)
      ..scaleByDouble(newScale, newScale, newScale, 1);
  }

  final Map<AxisDirection, Timer> _arrowKeyPanTimers = {};
  void arrowKeyPan(AxisDirection direction, bool pressed) {
    _arrowKeyPanTimers.remove(direction)?.cancel();
    if (!pressed) return;

    // arrow keys are used to navigate around text
    if (widget.isTextEditing()) return;

    _arrowKeyPanNow(direction);

    // Wait for 200ms, then pan every 100ms
    const ms100 = Duration(milliseconds: 100);
    const ms200 = Duration(milliseconds: 200);
    _arrowKeyPanTimers[direction] = Timer(ms200, () {
      _arrowKeyPanTimers[direction] = Timer.periodic(ms100, (_) {
        _arrowKeyPanNow(direction);
      });
    });
  }

  void _arrowKeyPanNow(AxisDirection direction) {
    final transformation = widget._transformationController.value;
    const panAmount = 50.0;

    transformation.leftTranslateByDouble(
      switch (direction) {
        AxisDirection.left => panAmount,
        AxisDirection.right => -panAmount,
        AxisDirection.up => 0.0,
        AxisDirection.down => 0.0,
      },
      switch (direction) {
        AxisDirection.left => 0.0,
        AxisDirection.right => 0.0,
        AxisDirection.up => panAmount,
        AxisDirection.down => -panAmount,
      },
      0,
      1,
    );
    widget._transformationController.notifyListenersPlease();
  }

  // Atlas: the note beside this one has the same shortcuts.
  void _zoomInByKey() => widget.takesKeys() ? zoomIn() : null;
  void _zoomOutByKey() => widget.takesKeys() ? zoomOut() : null;
  void _leftByKey(bool pressed) => _panByKey(.left, pressed);
  void _rightByKey(bool pressed) => _panByKey(.right, pressed);
  void _upByKey(bool pressed) => _panByKey(.up, pressed);
  void _downByKey(bool pressed) => _panByKey(.down, pressed);
  void _panByKey(AxisDirection direction, bool pressed) =>
      arrowKeyPan(direction, pressed && widget.takesKeys());

  var _setupKeybindings = false;
  late Keybinding _ctrlPlus, _ctrlEquals, _ctrlMinus;
  late Keybinding _leftKey, _rightKey, _upKey, _downKey;
  void _assignKeybindings() {
    _ctrlPlus = Keybinding([
      KeyCode.ctrl,
      KeyCode.from(LogicalKeyboardKey.add),
    ], inclusive: true);
    _ctrlEquals = Keybinding([
      KeyCode.ctrl,
      KeyCode.from(LogicalKeyboardKey.equal),
    ], inclusive: true);
    _ctrlMinus = Keybinding([
      KeyCode.ctrl,
      KeyCode.from(LogicalKeyboardKey.minus),
    ], inclusive: true);
    Keybinder.bind(_ctrlPlus, _zoomInByKey);
    Keybinder.bind(_ctrlEquals, _zoomInByKey);
    Keybinder.bind(_ctrlMinus, _zoomOutByKey);

    _leftKey = Keybinding([
      KeyCode.from(LogicalKeyboardKey.arrowLeft),
    ], inclusive: true);
    _rightKey = Keybinding([
      KeyCode.from(LogicalKeyboardKey.arrowRight),
    ], inclusive: true);
    _upKey = Keybinding([
      KeyCode.from(LogicalKeyboardKey.arrowUp),
    ], inclusive: true);
    _downKey = Keybinding([
      KeyCode.from(LogicalKeyboardKey.arrowDown),
    ], inclusive: true);
    Keybinder.bind(_leftKey, _leftByKey);
    Keybinder.bind(_rightKey, _rightByKey);
    Keybinder.bind(_upKey, _upByKey);
    Keybinder.bind(_downKey, _downByKey);

    _setupKeybindings = true;
  }

  void _removeKeybindings() {
    if (!_setupKeybindings) return;
    _setupKeybindings = false;

    Keybinder.remove(_ctrlPlus, _zoomInByKey);
    Keybinder.remove(_ctrlEquals, _zoomInByKey);
    Keybinder.remove(_ctrlMinus, _zoomOutByKey);

    Keybinder.remove(_leftKey, _leftByKey);
    Keybinder.remove(_rightKey, _rightByKey);
    Keybinder.remove(_upKey, _upByKey);
    Keybinder.remove(_downKey, _downByKey);
    _arrowKeyPanTimers.forEach((_, timer) => timer.cancel());
  }

  @override
  void initState() {
    setInitialTransform();
    widget._transformationController
      ..addListener(onTransformChanged)
      ..addListener(_keepPlace);
    _assignKeybindings();
    super.initState();
  }

  /// When the widget is created, we still have an empty coreInfo.
  /// Wait for note to be loaded before setting the initial transform.
  @override
  void didUpdateWidget(CanvasGestureDetector oldWidget) {
    // Atlas: a note that only gets another name stays where it is, or a new one
    // would move under the pen
    final isRenamed =
        oldWidget.filePath.isNotEmpty && oldWidget.noteId == widget.noteId;
    if (oldWidget.initialPageIndex != widget.initialPageIndex ||
        oldWidget.filePath != widget.filePath && !isRenamed) {
      setInitialTransform();
    }
    super.didUpdateWidget(oldWidget);
  }

  /// Atlas: how wide the sheet is, or will be if it isn't on the screen yet.
  double get _sheetWidth => containerBounds.maxWidth.isFinite
      ? containerBounds.maxWidth
      : MediaQuery.sizeOf(context).width;

  /// Sets the initial transform so that we're scrolled to the correct page.
  /// Has no effect if note hasn't yet loaded or if the user has already scrolled.
  void setInitialTransform() {
    // wait for note to be loaded
    if (widget.filePath.isEmpty) return;

    // don't override user's scroll
    if (!widget._transformationController.value.isIdentity()) return;

    // Atlas: where one was
    backAt = _placeLeft();
    if (backAt case final place?) {
      if (zoomLockedValue != null) zoomLockedValue = place.scale;
      widget._transformationController.value = _isPlane
          ? place.transform
          : _atWidth(place.transform, place.width ?? _sheetWidth, _sheetWidth);
    } else if (_isPlane) {
      showPlane(MediaQuery.sizeOf(context));
    } else if (widget.initialPageIndex != null) {
      // if we're opening a different note, scroll to the last recorded page
      CanvasGestureDetector.scrollToPage(
        pageIndex: widget.initialPageIndex!,
        pages: widget.pages,
        screenWidth: _sheetWidth,
        transformationController: widget._transformationController,
      );
    }
  }

  /// Atlas: the place where the note was left, if there still is something.
  Place? _placeLeft() {
    final place = Places.instance[widget.noteId];
    if (place == null) return null;
    if (_isPlane)
      return TileBounds.ofPlane(widget.pages) == null ? null : place;
    final end = CanvasGestureDetector.getTopOfPage(
      pageIndex: widget.pages.length,
      pages: widget.pages,
      screenWidth: place.width ?? _sheetWidth,
    );
    return -place.top / place.scale < end ? place : null;
  }

  /// Atlas: the note opens again where it is now.
  void _keepPlace() {
    if (widget.filePath.isEmpty) return; // not read yet
    Places.instance.keep(
      widget.noteId,
      .of(
        widget._transformationController.value,
        width: containerBounds.maxWidth.isFinite
            ? containerBounds.maxWidth
            : null,
      ),
    );
  }

  /// Atlas: brings the beginning of an infinite sheet on the screen, or all of
  /// it if [whole].
  void showPlane(Size screen, {bool whole = false}) {
    final ink = TileBounds.ofPlane(widget.pages);
    // As wide as a page would be, so that writing has the same size in both.
    var scale = min(1.0, screen.width / TileCoord.side);
    var topLeft = Offset.zero;
    if (ink != null) {
      const margin = 60.0;
      final area = ink.inflate(margin);
      topLeft = area.topLeft;
      if (whole) {
        scale = min(
          screen.width / area.width,
          screen.height / area.height,
        ).clamp(CanvasGestureDetector.kMinPlaneScale, 1);
        topLeft =
            area.center -
            Offset(screen.width / scale / 2, screen.height / scale / 2);
      }
    }
    lookAt(topLeft, scale);
  }

  /// Atlas: puts the point [topLeft] of the plane in the corner of the screen.
  void lookAt(Offset topLeft, double scale) {
    if (zoomLockedValue != null) zoomLockedValue = scale;
    widget._transformationController.value = Matrix4.identity()
      ..scaleByDouble(scale, scale, scale, 1)
      ..translateByDouble(-topLeft.dx, -topLeft.dy, 0, 1);
  }

  /// Atlas: the sheet has another width, and nobody said so before.
  void _onRoom(BoxConstraints room) {
    final before = containerBounds.maxWidth, now = room.maxWidth;
    if (_isPlane || before == now || !before.isFinite || !now.isFinite) {
      containerBounds = room;
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final from = containerBounds.maxWidth;
      containerBounds = room;
      onWidthChanged(from, now);
    });
  }

  /// Atlas: the sheet will be as wide as [to]. Pages shrink to fit, the one
  /// that is read stays there.
  void onWidthChanged(double from, double to) {
    containerBounds = containerBounds.copyWith(minWidth: to, maxWidth: to);
    widget._transformationController.value = _atWidth(
      widget._transformationController.value,
      from,
      to,
    );
  }

  /// The [transform] that shows the same place of the same page.
  Matrix4 _atWidth(Matrix4 transform, double from, double to) {
    if (from == to) return transform;
    double topOf(int index, double width) => CanvasGestureDetector.getTopOfPage(
      pageIndex: index,
      pages: widget.pages,
      screenWidth: width,
    );

    final scale = transform.approxScale;
    final translation = transform.getTranslation();
    var top = -translation.y / scale;
    if (top > 0 && widget.pages.isNotEmpty) {
      final index = CanvasGestureDetector.getPageIndex(
        scrollY: top,
        pages: widget.pages,
        screenWidth: from,
      );
      final start = topOf(index, from), end = topOf(index + 1, from);
      final newStart = topOf(index, to), newEnd = topOf(index + 1, to);
      top = newStart + (top - start) / (end - start) * (newEnd - newStart);
    }
    return transform.clone()..setTranslationRaw(
      // what is in the middle stays there
      translation.x - (scale - 1) * (to - from) / 2,
      -top * scale,
      0,
    );
  }

  Timer? _snapZoomTimer;

  /// Corrects the transform if it's out of bounds.
  /// If the scale is less than 1, centers the pages horizontally.
  /// Otherwise, prevents the user from scrolling past the edges.
  void onTransformChanged() {
    if (_isPlane) return; // Atlas: no edges to stay within
    final scale = widget._transformationController.value.approxScale;
    final translation = widget._transformationController.value.getTranslation();

    double adjustmentX = 0;
    double adjustmentY = 0;

    // snap to 1.0x zoom
    _snapZoomTimer?.cancel();
    final diffFrom1 = (scale - 1).abs();
    // allow 0.001 leeway for floating point error
    if (diffFrom1 < 0.05 && diffFrom1 > 0.001)
      _snapZoomTimer = Timer(const Duration(milliseconds: 200), resetZoom);

    if (scale < 1) {
      // horizontally center pages if zoomed out
      final center = containerBounds.maxWidth * (1 - scale) / 2;
      adjustmentX = center - translation.x;
    } else {
      // if zoomed in, don't allow scrolling past the edges
      late final minX = containerBounds.maxWidth * (1 - scale);
      if (translation.x > 0) {
        adjustmentX = -translation.x;
      } else if (translation.x < minX) {
        adjustmentX = minX - translation.x;
      }

      if (translation.y > 0) {
        adjustmentY = -translation.y;
      }
    }

    if (adjustmentX.abs() > 0.1 || adjustmentY.abs() > 0.1) {
      widget._transformationController.value.leftTranslateByDouble(
        adjustmentX,
        adjustmentY,
        0,
        1,
      );
    }
  }

  /// Resets the zoom level to 1.0x
  void resetZoom() {
    final transformation = widget._transformationController.value;
    final scale = transformation.approxScale;
    if (scale == 1) return;

    widget._transformationController.value =
        setZoom(
          scaleDelta: 1 - scale,
          transformation: transformation,
          containerBounds: containerBounds,
        ) ??
        transformation;
  }

  // Atlas: a two-finger tap undoes, a three-finger tap redoes.
  late final _multiFingerTap = MultiFingerTapDetector(
    onTap: (fingerCount) => switch (fingerCount) {
      2 => widget.undo(),
      3 => widget.redo(),
      _ => null,
    },
  );

  final _hand = HandOnScreen();
  var _isDrawnByFinger = false;

  bool _isDrawGesture(ScaleStartDetails details) {
    final isFinger = details.kind == .touch;
    final draws =
        !_isPanButtonHeld &&
        widget.isDrawGesture(details) &&
        !(isFinger && _hand.hasSeveralFingers);
    _isDrawnByFinger = draws && isFinger;
    return draws;
  }

  void _onDrawEnd(ScaleEndDetails details) => _isDrawnByFinger && _hand.isPinch
      ? widget.onDrawCancel()
      : widget.onDrawEnd(details);

  /// Atlas: whether the button that moves the page is held, instead of drawing:
  /// one the user chose on the pen, or the middle or right button of a mouse.
  var _isPanButtonHeld = false;

  static bool _isPanButton(PointerEvent event) => switch (event.kind) {
    .stylus || .invertedStylus => PenInputs.instance.held == .move,
    .mouse => event.buttons & (kMiddleMouseButton | kSecondaryMouseButton) != 0,
    _ => false,
  };

  void _listenerPointerEvent(PointerEvent event) {
    _hand.handleEvent(event);
    if (_hand.isPalm(event)) return _multiFingerTap.handleEvent(event);
    PenContact.handleEvent(event);
    PenInputs.instance.onPointer(event); // before anything is drawn
    if (event is PointerDownEvent && _isPanButtonHeld != _isPanButton(event)) {
      setState(() => _isPanButtonHeld = !_isPanButtonHeld);
    }
    _multiFingerTap.handleEvent(event);
    final isStylus =
        event.kind == PointerDeviceKind.stylus ||
        event.kind == PointerDeviceKind.invertedStylus;

    final double? pressure;
    if (isStylus) {
      if (event.pressureMin != event.pressureMax) {
        pressure = _inverseLerp(
          event.pressure,
          min: event.pressureMin,
          max: event.pressureMax,
        );
      } else {
        // Detected as stylus, but no pressure values
        pressure = null;
      }
    } else {
      pressure = null;
    }
    widget.updatePointerData(event.kind, pressure);

    if (isStylus &&
        stows.autoDisableFingerDrawingWhenStylusDetected.value &&
        // Don't change if the user has a fixed value for finger drawing
        !stows.hideFingerDrawingToggle.value) {
      stows.editorFingerDrawing.value = false;
    }
  }

  void _listenerPointerUpEvent(PointerEvent event) {
    _hand.handleEvent(event);
    if (_hand.isPalm(event)) return _multiFingerTap.handleEvent(event);
    PenContact.handleEvent(event);
    _multiFingerTap.handleEvent(event);
    widget.updatePointerData(event.kind, null);
  }

  @override
  Widget build(BuildContext context) {
    final Size screenSize = MediaQuery.sizeOf(context);
    final tools = Toolbar.sideIn(context);

    return Stack(
      children: [
        Listener(
          onPointerDown: (event) {
            _isTouched = true;
            _listenerPointerEvent(event);
          },
          onPointerSignal: (_) => _isTouched = true,
          onPointerPanZoomStart: (_) => _isTouched = true,
          onPointerMove: _listenerPointerEvent,
          onPointerUp: _listenerPointerUpEvent,
          onPointerCancel: (event) {
            _hand.handleEvent(event);
            _multiFingerTap.handleEvent(event);
          },
          onPointerHover: PenInputs.instance.onPointer,
          child: GestureDetector(
            child: LayoutBuilder(
              builder: (BuildContext context, BoxConstraints containerBounds) {
                _onRoom(containerBounds);

                return InteractiveCanvasViewer.builder(
                  minScale: zoomLockedValue ?? _minScale,
                  maxScale: zoomLockedValue ?? CanvasGestureDetector.kMaxScale,
                  panEnabled: _isPanButtonHeld || !singleFingerPanLock,
                  panAxis: axisAlignedPanLock ? PanAxis.aligned : PanAxis.free,

                  // Smoother scrolling fling gesture than the default
                  interactionEndFrictionCoefficient: 0.1,

                  // we need a non-zero boundary margin so we can zoom out
                  // past the size of the page (for minScale < 1)
                  boundaryMargin: _isPlane
                      ? const .all(double.infinity)
                      : .symmetric(
                          vertical: 0,
                          horizontal: screenSize.width * 2,
                        ),

                  transformationController: widget._transformationController,

                  isDrawGesture: _isDrawGesture,
                  onInteractionEnd: widget.onInteractionEnd,
                  onDrawStart: widget.onDrawStart,
                  onDrawUpdate: widget.onDrawUpdate,
                  onDrawEnd: _onDrawEnd,

                  builder: (BuildContext context, Quad viewport) {
                    if (widget.planeBuilder case final builder?) {
                      return PlaneBox(
                        size: containerBounds.biggest,
                        child: builder(
                          context,
                          _axisAlignedBoundingBox(viewport),
                          widget._transformationController.value.approxScale,
                        ),
                      );
                    }
                    return _PagesBuilder(
                      pages: widget.pages,
                      pageBuilder: widget.pageBuilder,
                      placeholderPageBuilder: widget.placeholderPageBuilder,
                      boundingBox: _axisAlignedBoundingBox(viewport),
                      containerWidth: containerBounds.maxWidth,
                    );
                  },
                );
              },
            ),
          ),
        ),
        // Atlas: beside the tools, which lie on the sheet
        if (widget.takesKeys())
          Positioned.fill(
            left: tools == .left ? Toolbar.reach : 0,
            right: tools == .right ? Toolbar.reach : 0,
            top: tools == .up ? Toolbar.reach : 0,
            child: CanvasHud(
              transformationController: widget._transformationController,
              isMoved: () => _isTouched,
              zoomLock: zoomLockedValue != null,
              setZoomLock: (bool zoomLock) => setState(() {
                zoomLockedValue = zoomLock
                    ? widget._transformationController.value.approxScale
                    : null;
                stows.lastZoomLock.value = zoomLock;
              }),
              resetZoom: zoomLockedValue != null ? null : resetZoom,
              singleFingerPanLock: singleFingerPanLock,
              setSingleFingerPanLock: (bool singleFingerPanLock) =>
                  setState(() {
                    this.singleFingerPanLock = singleFingerPanLock;
                    stows.lastSingleFingerPanLock.value = singleFingerPanLock;
                  }),
              axisAlignedPanLock: axisAlignedPanLock,
              setAxisAlignedPanLock: (bool axisAlignedPanLock) => setState(() {
                this.axisAlignedPanLock = axisAlignedPanLock;
                stows.lastAxisAlignedPanLock.value = axisAlignedPanLock;
              }),
            ),
          ),
      ],
    );
  }

  @override
  void dispose() {
    widget._transformationController.removeListener(_keepPlace);
    _keepPlace();
    unawaited(Places.instance.flush());
    widget._transformationController.removeListener(onTransformChanged);
    widget._transformationController.dispose();
    _removeKeybindings();
    super.dispose();
  }

  /// Returns the axis aligned bounding box for the given Quad,
  /// which might not be axis aligned.
  /// From https://api.flutter.dev/flutter/widgets/InteractiveViewer/builder.html
  static Rect _axisAlignedBoundingBox(Quad quad) {
    final List<Vector3> points = [
      quad.point0,
      quad.point1,
      quad.point2,
      quad.point3,
    ];

    final left = points.map((point) => point.x).reduce(min);
    final right = points.map((point) => point.x).reduce(max);
    final top = points.map((point) => point.y).reduce(min);
    final bottom = points.map((point) => point.y).reduce(max);

    return .fromLTRB(left, top, right, bottom);
  }
}

class _PagesBuilder extends StatelessWidget {
  const new({
    required this.pages,
    required this.pageBuilder,
    required this.placeholderPageBuilder,
    required this.boundingBox,
    required this.containerWidth,
  });

  final List<EditorPage> pages;
  final Widget Function(BuildContext context, int pageIndex) pageBuilder;
  final Widget Function(BuildContext context, int pageIndex)
  placeholderPageBuilder;
  final Rect boundingBox;
  final double containerWidth;

  @override
  Widget build(BuildContext context) {
    final List<Widget> children = [
      const SizedBox.square(dimension: Editor.gapBetweenPages),
      const SizedBox.square(dimension: Editor.gapBetweenPages),
    ];

    double topOfPage = Editor.gapBetweenPages * 2;
    for (int pageIndex = 0; pageIndex < pages.length; pageIndex++) {
      final page = pages[pageIndex];
      final pageWidth = min(
        page.size.width,
        containerWidth,
      ); // because of FittedBox
      final pageHeight = pageWidth / page.size.width * page.size.height;
      final bottomOfPage = topOfPage + pageHeight;

      final isFocused = page.quill.focusNode.hasFocus;
      final isInViewport =
          boundingBox.bottom >= topOfPage && boundingBox.top <= bottomOfPage;
      final shouldRender = isFocused || isInViewport;

      page.isRendered = shouldRender;
      children.add(
        shouldRender
            ? pageBuilder(context, pageIndex)
            : placeholderPageBuilder(context, pageIndex),
      );

      children.add(const SizedBox.square(dimension: Editor.gapBetweenPages));

      topOfPage = bottomOfPage + Editor.gapBetweenPages;
    }

    children.add(const SizedBox.square(dimension: Editor.gapBetweenPages));
    return Column(children: children);
  }
}

double _inverseLerp(num value, {required num min, required num max}) {
  assert(max >= min, 'Max ($max) must be >= min ($min)');
  assert(
    value >= min && value <= max,
    'Value ($value) must be between $min and $max',
  );
  return (value - min) / (max - min);
}
