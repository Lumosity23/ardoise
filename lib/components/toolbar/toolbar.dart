import 'dart:io';

import 'package:collapsible/collapsible.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_quill/flutter_quill.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:keybinder/keybinder.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:saber/atlas/tabs/note_pane.dart';
import 'package:saber/atlas/ui/ardoise_theme.dart';
import 'package:saber/atlas/ui/edge_slate.dart';
import 'package:saber/components/theming/adaptive_icon.dart';
import 'package:saber/components/theming/dynamic_material_app.dart';
import 'package:saber/components/theming/uni_icon.dart';
import 'package:saber/components/toolbar/color_bar.dart';
import 'package:saber/components/toolbar/export_bar.dart';
import 'package:saber/components/toolbar/pen_modal.dart';
import 'package:saber/components/toolbar/selection_bar.dart';
import 'package:saber/components/toolbar/size_picker.dart';
import 'package:saber/components/toolbar/toolbar_button.dart';
import 'package:saber/data/editor/page.dart';
import 'package:saber/data/extensions/color_extensions.dart';
import 'package:saber/data/prefs.dart';
import 'package:saber/data/tools/_tool.dart';
import 'package:saber/data/tools/eraser.dart';
import 'package:saber/data/tools/highlighter.dart';
import 'package:saber/data/tools/laser_pointer.dart';
import 'package:saber/data/tools/pen.dart';
import 'package:saber/data/tools/pencil.dart';
import 'package:saber/data/tools/select.dart';
import 'package:saber/i18n/strings.g.dart';

class Toolbar extends StatefulWidget {
  const new({
    super.key,
    required this.readOnly,
    required this.setTool,
    required this.currentTool,
    required this.setColor,
    required this.quillFocus,
    required this.textEditing,
    required this.toggleTextEditing,
    this.canType = true,
    this.isChalk = false,
    required this.undo,
    required this.isUndoPossible,
    required this.redo,
    required this.isRedoPossible,
    required this.toggleFingerDrawing,
    required this.pickPhoto,
    required this.paste,
    required this.duplicateSelection,
    required this.deleteSelection,
    required this.exportAsSba,
    required this.exportAsPdf,
    required this.exportAsPng,
    this.onMoved,
  });

  /// Atlas: called when the tools were dragged to another place.
  final VoidCallback? onMoved;

  /// Atlas: how far the tools reach into the sheet.
  static const reach = 56.0;

  /// Atlas: the side where the tools are. When there are two notes on the
  /// window, those of a side are at the edge of the window, never between them.
  static AxisDirection sideIn(BuildContext context) =>
      switch (stows.editorToolbarAlignment.value) {
        final side && (.up || .down) => side,
        final side => NotePane.maybeOf(context)?.side?.direction ?? side,
      };

  final bool readOnly;

  final ValueChanged<Tool> setTool;
  final Tool currentTool;
  final ValueChanged<Color> setColor;

  final ValueNotifier<QuillStruct?> quillFocus;
  final bool textEditing;
  final VoidCallback toggleTextEditing;

  /// Atlas: there's no typed text on an infinite sheet.
  final bool canType;

  /// Atlas: whether the colours are those of a dark sheet even by day.
  final bool isChalk;

  final VoidCallback undo;
  final bool isUndoPossible;
  final VoidCallback redo;
  final bool isRedoPossible;

  final VoidCallback toggleFingerDrawing;

  final VoidCallback pickPhoto;

  final VoidCallback paste;

  final VoidCallback duplicateSelection;
  final VoidCallback deleteSelection;

  final Future Function(BuildContext)? exportAsSba;
  final Future Function(BuildContext)? exportAsPdf;
  final Future Function(BuildContext)? exportAsPng;

  @override
  State<Toolbar> createState() => _ToolbarState();

  static const _buttonPaddingHorizontal = EdgeInsets.symmetric(horizontal: 2);
  static const _buttonPaddingVertical = EdgeInsets.symmetric(vertical: 2);
}

class _ToolbarState extends State<Toolbar> {
  ValueNotifier<bool> showExportOptions = ValueNotifier(false);
  ValueNotifier<bool> showColorOptions = ValueNotifier(false);
  ValueNotifier<ToolOptions> toolOptionsType = ValueNotifier(ToolOptions.hide);

  /// Atlas: the tools one rarely needs.
  final showMore = ValueNotifier(false);

  /// Atlas: opens or closes a panel. There is one at a time beside the tools.
  void _toggle(ValueNotifier<bool> panel) {
    final isOpening = !panel.value;
    _closePanels();
    panel.value = isOpening;
  }

  void _toggleOptions(ToolOptions options) {
    final isOpening = toolOptionsType.value != options;
    // the pencil lives among the others, which stay
    _closePanels(butMore: options == .pencil);
    if (isOpening) toolOptionsType.value = options;
  }

  void _closePanels({bool butMore = false}) {
    toolOptionsType.value = .hide;
    showColorOptions.value = false;
    showExportOptions.value = false;
    if (!butMore) showMore.value = false;
  }

  @override
  void initState() {
    _assignKeybindings();

    DynamicMaterialApp.addFullscreenListener(_setState);

    super.initState();
  }

  void _setState() => setState(() {});

  Keybinding? _ctrlE;
  Keybinding? _ctrlC;
  Keybinding? _ctrlShiftS;
  Keybinding? _f11;
  Keybinding? _ctrlV;
  void _assignKeybindings() {
    _ctrlE = Keybinding([
      KeyCode.ctrl,
      KeyCode.from(LogicalKeyboardKey.keyE),
    ], inclusive: true);
    _ctrlC = Keybinding([
      KeyCode.ctrl,
      KeyCode.from(LogicalKeyboardKey.keyC),
    ], inclusive: true);
    _ctrlShiftS = Keybinding([
      KeyCode.ctrl,
      KeyCode.shift,
      KeyCode.from(LogicalKeyboardKey.keyS),
    ], inclusive: true);
    _f11 = Keybinding([KeyCode.from(LogicalKeyboardKey.f11)], inclusive: true);
    _ctrlV = Keybinding([
      KeyCode.ctrl,
      KeyCode.from(LogicalKeyboardKey.keyV),
    ], inclusive: true);

    Keybinder.bind(_ctrlE!, toggleEraser);
    Keybinder.bind(_ctrlC!, toggleColorOptions);
    Keybinder.bind(_ctrlShiftS!, toggleExportBar);
    Keybinder.bind(_f11!, toggleFullscreen);
    Keybinder.bind(_ctrlV!, widget.paste);
  }

  void _removeKeybindings() {
    if (_ctrlE != null) Keybinder.remove(_ctrlE!);
    if (_ctrlC != null) Keybinder.remove(_ctrlC!);
    if (_ctrlShiftS != null) Keybinder.remove(_ctrlShiftS!);
    if (_f11 != null) Keybinder.remove(_f11!);
    if (_ctrlV != null) Keybinder.remove(_ctrlV!);
  }

  void toggleEraser() {
    _closePanels();
    widget.setTool(Eraser()); // this toggles eraser
  }

  void toggleColorOptions() => _toggle(showColorOptions);

  void toggleExportBar() => _toggle(showExportOptions);

  void toggleFullscreen() async {
    DynamicMaterialApp.setFullscreen(
      !DynamicMaterialApp.isFullscreen,
      updateSystem: true,
    );
  }

  final _area = GlobalKey();

  /// Atlas: the tools follow the finger along their side, and jump to another
  /// one when it comes close to it.
  void _onGripMoved(DragUpdateDetails details) {
    final box = _area.currentContext!.findRenderObject()! as RenderBox;
    final at = box.globalToLocal(details.globalPosition);
    final size = box.size;
    final gaps = {
      AxisDirection.left: at.dx,
      AxisDirection.right: size.width - at.dx,
      AxisDirection.up: at.dy,
      AxisDirection.down: size.height - at.dy,
    };
    var side = Toolbar.sideIn(context);
    for (final MapEntry(key: other, value: gap) in gaps.entries) {
      // not at once, or it would hesitate in the corners
      if (gap < gaps[side]! - 48) side = other;
    }
    final isVertical = side == .left || side == .right;
    final along = isVertical ? at.dy : at.dx;
    final room = isVertical ? size.height : size.width;
    final free = room - 2 * _ToolbarLayout.ends - _trayLength;
    final start = along - _ToolbarLayout.ends - _gripLength / 2;
    var place = free <= 0 ? 0.0 : (2 * start / free - 1).clamp(-1.0, 1.0);
    if (place.abs() < .08) place = 0; // it likes the middle
    if (side == Toolbar.sideIn(context) &&
        place == stows.atlasToolbarPlace.value) {
      return;
    }
    stows.editorToolbarAlignment.value = side;
    stows.atlasToolbarPlace.value = place;
    setState(() {});
    widget.onMoved?.call();
  }

  static const _gripLength = 20.0;

  /// All the tools on a line: the grip, 8 tools and 2 lines between them.
  static const _lineLength = 12 + _gripLength + 8 * 44 + 2 * 13;
  final _tray = GlobalKey();
  double get _trayLength =>
      (_tray.currentContext!.findRenderObject()! as RenderBox).size.longestSide;

  /// What opens beside the tools: a slate that lies on the sheet.
  Widget _panel(Widget child) => Padding(
    padding: const .all(6),
    child: Material(
      color: ArdoiseTheme.slate,
      borderRadius: const .all(.circular(16)),
      child: Padding(padding: const .all(6), child: child),
    ),
  );

  @override
  Widget build(BuildContext context) => Theme(
    data: ArdoiseTheme.slateTheme(Theme.of(context).platform),
    child: _build(context),
  );

  Widget _build(BuildContext context) {
    const colorScheme = ArdoiseTheme.slateColors;

    // that of the sheet: [context] is above the slate
    final brightness = Theme.brightnessOf(context);
    final invert =
        widget.isChalk || stows.editorAutoInvert.value && brightness == .dark;

    final side = Toolbar.sideIn(context);
    final isToolbarVertical = side == .left || side == .right;

    final buttonPadding = isToolbarVertical
        ? Toolbar._buttonPaddingVertical
        : Toolbar._buttonPaddingHorizontal;

    final currentColor = switch (widget.currentTool) {
      final Pen pen => pen.color,
      final Select select => select.getDominantStrokeColor(),
      _ => null,
    };

    if (widget.currentTool == Select.currentSelect) {
      // Enable selection bar only when selection is done
      toolOptionsType.value = Select.currentSelect.doneSelecting
          ? .select
          : .hide;
    }

    final along = isToolbarVertical ? Axis.vertical : Axis.horizontal;
    final collapse = isToolbarVertical
        ? CollapsibleAxis.horizontal
        : CollapsibleAxis.vertical;

    Widget group(List<Widget> tools) => Wrap(
      direction: along,
      alignment: WrapAlignment.center,
      children: tools,
    );
    final divider = Padding(
      padding: const .all(6),
      child: SizedBox(
        width: isToolbarVertical ? 24 : 1,
        height: isToolbarVertical ? 1 : 24,
        child: const ColoredBox(color: Color(0xFF4A535F)),
      ),
    );

    /// A pen: touched again, it shows its options.
    Widget penButton({
      required Pen pen,
      required ToolOptions options,
      required Widget child,
    }) => ToolbarIconButton(
      tooltip: pen.name,
      selected: widget.currentTool == pen,
      enabled: !widget.readOnly,
      onPressed: () {
        if (widget.currentTool == pen) return _toggleOptions(options);
        _closePanels();
        widget.setTool(pen);
      },
      padding: buttonPadding,
      child: child,
    );

    /// The tool in use, if it is one of those that are put away.
    final Object? rareTool = switch (widget.currentTool) {
      Pencil() => Pencil.pencilIcon,
      LaserPointer() => Symbols.stylus_laser_pointer,
      _ => widget.textEditing ? Icons.text_fields : null,
    };

    final more = group([
      penButton(
        pen: Pencil.currentPencil,
        options: .pencil,
        child: const FaIcon(Pencil.pencilIcon, size: 16),
      ),
      ToolbarIconButton(
        tooltip: t.editor.toolbar.photo,
        enabled: !widget.readOnly,
        onPressed: () {
          _closePanels();
          widget.pickPhoto();
        },
        padding: buttonPadding,
        child: const AdaptiveIcon(
          icon: Icons.photo,
          cupertinoIcon: CupertinoIcons.photo,
        ),
      ),
      if (widget.canType)
        ToolbarIconButton(
          tooltip: t.editor.toolbar.text,
          selected: widget.textEditing,
          enabled: !widget.readOnly,
          onPressed: () {
            _closePanels();
            widget.toggleTextEditing();
          },
          padding: buttonPadding,
          child: const AdaptiveIcon(
            icon: Icons.text_fields,
            cupertinoIcon: CupertinoIcons.text_cursor,
          ),
        ),
      ToolbarIconButton(
        tooltip: t.editor.pens.laserPointer,
        selected: widget.currentTool == LaserPointer.currentLaserPointer,
        enabled: true, // even in read-only mode
        onPressed: () {
          _closePanels();
          widget.setTool(LaserPointer.currentLaserPointer);
        },
        padding: buttonPadding,
        child: const Icon(Symbols.stylus_laser_pointer),
      ),
      if (!stows.hideFingerDrawingToggle.value)
        ValueListenableBuilder(
          valueListenable: stows.editorFingerDrawing,
          builder: (context, value, child) {
            return ToolbarIconButton(
              tooltip: t.editor.toolbar.toggleFingerDrawing,
              selected: value,
              enabled: !widget.readOnly,
              onPressed: widget.toggleFingerDrawing,
              padding: buttonPadding,
              child: const Icon(CupertinoIcons.hand_draw),
            );
          },
        ),
      ToolbarIconButton(
        tooltip: t.editor.toolbar.fullscreen,
        selected: DynamicMaterialApp.isFullscreen,
        enabled: !widget.readOnly,
        onPressed: toggleFullscreen,
        padding: buttonPadding,
        child: AdaptiveIcon(
          icon: DynamicMaterialApp.isFullscreen
              ? Icons.fullscreen_exit
              : Icons.fullscreen,
          cupertinoIcon: DynamicMaterialApp.isFullscreen
              ? CupertinoIcons.fullscreen_exit
              : CupertinoIcons.fullscreen,
        ),
      ),
      ToolbarIconButton(
        tooltip: t.editor.toolbar.export,
        enabled: !widget.readOnly,
        onPressed: toggleExportBar,
        padding: buttonPadding,
        child: const AdaptiveIcon(
          icon: Icons.share,
          cupertinoIcon: CupertinoIcons.share,
        ),
      ),
    ]);

    // from the tools to the middle of the sheet
    final panels = <Widget>[
      ValueListenableBuilder(
        valueListenable: showMore,
        builder: (context, showMore, child) => Collapsible(
          axis: collapse,
          maintainState: false,
          collapsed: !showMore,
          child: child!,
        ),
        child: _panel(more),
      ),
      ValueListenableBuilder(
        valueListenable: toolOptionsType,
        builder: (context, toolOptionsType, _) {
          return Collapsible(
            axis: collapse,
            maintainState: true,
            collapsed: toolOptionsType == .hide,
            child: _panel(switch (toolOptionsType) {
              .hide => const SizedBox.square(dimension: SizePicker.smallLength),
              .pen => PenModal(
                getTool: () => Pen.currentPen,
                setTool: widget.setTool,
              ),
              .highlighter => PenModal(
                getTool: () => Highlighter.currentHighlighter,
                setTool: widget.setTool,
              ),
              .pencil => PenModal(
                getTool: () => Pencil.currentPencil,
                setTool: widget.setTool,
              ),
              .select => SelectionBar(
                axis: along,
                duplicateSelection: widget.duplicateSelection,
                deleteSelection: widget.deleteSelection,
              ),
            }),
          );
        },
      ),
      ValueListenableBuilder(
        valueListenable: showColorOptions,
        builder: (context, showColorOptions, child) => Collapsible(
          axis: collapse,
          maintainState: true,
          collapsed: !showColorOptions,
          child: child!,
        ),
        child: _panel(
          ColorBar(
            axis: along,
            setColor: widget.setColor,
            currentColor: currentColor,
            invert: invert,
          ),
        ),
      ),
      ValueListenableBuilder(
        valueListenable: showExportOptions,
        builder: (context, showExportOptions, child) => Collapsible(
          axis: collapse,
          maintainState: true,
          collapsed: !showExportOptions,
          child: child!,
        ),
        child: _panel(
          ExportBar(
            axis: along,
            toggleExportBar: toggleExportBar,
            exportAsSba: widget.exportAsSba,
            exportAsPdf: widget.exportAsPdf,
            exportAsPng: widget.exportAsPng,
          ),
        ),
      ),
      ValueListenableBuilder(
        valueListenable: widget.quillFocus,
        builder: (context, quill, _) {
          final baseButtonStyle =
              IconButtonTheme.of(context).style ?? const ButtonStyle();

          final iconTheme = QuillIconTheme(
            iconButtonUnselectedData: IconButtonData(
              style: baseButtonStyle.copyWith(
                backgroundColor: WidgetStateProperty.all(Colors.transparent),
                foregroundColor: WidgetStateProperty.all(colorScheme.primary),
              ),
            ),
            iconButtonSelectedData: IconButtonData(
              style: baseButtonStyle.copyWith(
                backgroundColor: WidgetStateProperty.all(colorScheme.primary),
                foregroundColor: WidgetStateProperty.all(colorScheme.onPrimary),
              ),
            ),
          );
          return Collapsible(
            axis: isToolbarVertical
                ? CollapsibleAxis.horizontal
                : CollapsibleAxis.vertical,
            maintainState: false,
            collapsed: !widget.textEditing || quill == null,
            child: quill != null
                ? _panel(
                    QuillSimpleToolbar(
                      controller: quill.controller,
                      config: QuillSimpleToolbarConfig(
                        axis: isToolbarVertical
                            ? Axis.vertical
                            : Axis.horizontal,
                        buttonOptions: QuillSimpleToolbarButtonOptions(
                          base: QuillToolbarBaseButtonOptions(
                            iconTheme: iconTheme,
                          ),
                        ),
                        // scrollable on Android and iOS
                        multiRowsDisplay:
                            !Platform.isAndroid && !Platform.isIOS,
                        showUndo: false,
                        showRedo: false,
                        showFontSize: false,
                        showFontFamily: false,
                        showClearFormat: false,
                      ),
                    ),
                  )
                : const SizedBox.shrink(),
          );
        },
      ),
    ];

    final tray = LayoutBuilder(
      builder: (context, room) {
        // on a phone, all the tools are on one line, closer to each other
        final slot = isToolbarVertical || room.maxWidth >= _lineLength
            ? null
            : ((room.maxWidth - 12 - _gripLength) / 8).floorToDouble().clamp(
                34.0,
                44.0,
              );
        return ToolbarSlot(
          width: slot,
          child: DecoratedBox(
            key: _tray,
            decoration: ShapeDecoration(
              color: ArdoiseTheme.slate,
              shape: EdgeSlateBorder(side),
            ),
            child: Padding(
              padding: const .all(6),
              child: Wrap(
                direction: along,
                alignment: WrapAlignment.center,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Tooltip(
                    message: 'Déplacer les outils',
                    child: MouseRegion(
                      cursor: SystemMouseCursors.grab,
                      child: GestureDetector(
                        behavior: .opaque,
                        onPanUpdate: _onGripMoved,
                        child: SizedBox(
                          width: isToolbarVertical ? 44 : _gripLength,
                          height: isToolbarVertical ? _gripLength : 44,
                          child: Center(
                            child: Container(
                              width: isToolbarVertical ? 18 : 3,
                              height: isToolbarVertical ? 3 : 18,
                              decoration: const BoxDecoration(
                                color: Color(0xFF7C838D),
                                borderRadius: .all(.circular(2)),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  group([
                    penButton(
                      pen: Pen.currentPen,
                      options: .pen,
                      child: UniIcon(Pen.currentPen.icon, size: 16),
                    ),
                    ValueListenableBuilder(
                      valueListenable: showColorOptions,
                      builder: (context, showColorOptions, child) {
                        return ToolbarIconButton(
                          tooltip: t.editor.toolbar.toggleColors,
                          selected: showColorOptions,
                          enabled: !widget.readOnly,
                          onPressed: toggleColorOptions,
                          padding: buttonPadding,
                          child: child!,
                        );
                      },
                      child: currentColor == null
                          ? const Icon(Icons.palette)
                          : Container(
                              width: 20,
                              height: 20,
                              decoration: BoxDecoration(
                                color: currentColor
                                    .withInversion(invert)
                                    .withValues(alpha: 1),
                                shape: .circle,
                                border: Border.all(
                                  color: ArdoiseTheme.chalk,
                                  width: 2,
                                ),
                              ),
                            ),
                    ),
                    penButton(
                      pen: Highlighter.currentHighlighter,
                      options: .highlighter,
                      child: const FaIcon(
                        Highlighter.highlighterIcon,
                        size: 16,
                      ),
                    ),
                    ToolbarIconButton(
                      tooltip: t.editor.toolbar.toggleEraser,
                      selected: widget.currentTool is Eraser,
                      enabled: !widget.readOnly,
                      onPressed: toggleEraser,
                      padding: buttonPadding,
                      child: const FaIcon(FontAwesomeIcons.eraser, size: 16),
                    ),
                    ToolbarIconButton(
                      tooltip: t.editor.toolbar.select,
                      selected: widget.currentTool is Select,
                      enabled: !widget.readOnly,
                      onPressed: () {
                        _closePanels();
                        widget.setTool(Select.currentSelect);
                      },
                      padding: buttonPadding,
                      child: const Icon(CupertinoIcons.lasso),
                    ),
                  ]),
                  if (slot == null) divider,
                  group([
                    ToolbarIconButton(
                      tooltip: t.editor.toolbar.undo,
                      enabled: !widget.readOnly && widget.isUndoPossible,
                      onPressed: widget.undo,
                      padding: buttonPadding,
                      child: const AdaptiveIcon(
                        icon: Icons.undo,
                        cupertinoIcon: CupertinoIcons.arrow_uturn_left,
                      ),
                    ),
                    ToolbarIconButton(
                      tooltip: t.editor.toolbar.redo,
                      enabled: !widget.readOnly && widget.isRedoPossible,
                      onPressed: widget.redo,
                      padding: buttonPadding,
                      child: const AdaptiveIcon(
                        icon: Icons.redo,
                        cupertinoIcon: CupertinoIcons.arrow_uturn_right,
                      ),
                    ),
                  ]),
                  if (slot == null) divider,
                  ValueListenableBuilder(
                    valueListenable: showMore,
                    builder: (context, isOpen, _) => ToolbarIconButton(
                      tooltip: 'Autres outils',
                      selected: isOpen || rareTool != null,
                      enabled: true,
                      onPressed: () => _toggle(showMore),
                      padding: buttonPadding,
                      child: rareTool == null
                          ? const Icon(Icons.more_horiz)
                          : UniIcon(
                              rareTool,
                              size: rareTool is IconData ? 20 : 16,
                            ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );

    return CustomMultiChildLayout(
      key: _area,
      delegate: _ToolbarLayout(side, stows.atlasToolbarPlace.value),
      children: [
        LayoutId(
          id: _ToolbarPart.panels,
          child: Flex(
            direction: isToolbarVertical ? Axis.horizontal : Axis.vertical,
            mainAxisSize: .min,
            textDirection: side == .right ? .rtl : .ltr,
            verticalDirection: side == .down ? .up : .down,
            children: panels,
          ),
        ),
        LayoutId(id: _ToolbarPart.tray, child: tray),
      ],
    );
  }

  @override
  void dispose() {
    DynamicMaterialApp.removeFullscreenListener(_setState);
    DynamicMaterialApp.setFullscreen(false, updateSystem: true);

    _removeKeybindings();
    super.dispose();
  }
}

enum ToolOptions { hide, pen, highlighter, pencil, select }

enum _ToolbarPart { tray, panels }

/// Atlas: the tools against their side, and what they open in front of them.
class _ToolbarLayout extends MultiChildLayoutDelegate {
  new(this.side, this.place);

  final AxisDirection side;

  /// From -1 to 1 along the side.
  final double place;

  /// Room for the hollows at both ends of the tools.
  static const ends = 20.0;

  @override
  void performLayout(Size size) {
    final isVertical = side == .left || side == .right;
    final room = isVertical ? size.height : size.width;
    final depth = isVertical ? size.width : size.height;

    Size measure(_ToolbarPart part, double along, double across) => layoutChild(
      part,
      BoxConstraints.loose(
        isVertical ? Size(across, along) : Size(along, across),
      ),
    );
    void put(_ToolbarPart part, Size child, double along, double gap) =>
        positionChild(part, switch (side) {
          .left => Offset(gap, along),
          .right => Offset(size.width - gap - child.width, along),
          .up => Offset(along, gap),
          .down => Offset(along, size.height - gap - child.height),
        });
    double length(Size child) => isVertical ? child.height : child.width;

    final tray = measure(.tray, room - 2 * ends, depth);
    final start = ends + (room - 2 * ends - length(tray)) * (place + 1) / 2;
    put(.tray, tray, start, 0);

    final reach = isVertical ? tray.width : tray.height;
    final panels = measure(.panels, room, depth - reach);
    final middle = start + length(tray) / 2 - length(panels) / 2;
    final last = room - length(panels);
    put(.panels, panels, middle.clamp(0, last < 0 ? 0 : last), reach);
  }

  @override
  bool shouldRelayout(_ToolbarLayout old) =>
      old.side != side || old.place != place;
}
