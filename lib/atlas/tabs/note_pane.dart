import 'package:flutter/material.dart';
import 'package:saber/atlas/tabs/note_strip.dart';
import 'package:saber/atlas/ui/ardoise_theme.dart';
import 'package:saber/atlas/ui/edge_slate.dart';

/// The side of the window where a note is, when there is another one beside it.
enum NoteSide {
  left,
  right;

  NoteSide get other => this == left ? right : left;
  AxisDirection get direction => this == left ? .left : .right;
}

/// Where a note is on the window, in its width.
typedef NotePlace = ({double left, double width});

/// What an editor has to know of its place among the notes on the window.
class NotePane extends InheritedWidget {
  const new({
    super.key,
    required this.side,
    required this.isInUse,
    required this.beside,
    required this.onChosen,
    required super.child,
  });

  /// `null` if the note has the whole window.
  final NoteSide? side;

  /// Whether the tools and the keyboard are for this note.
  final bool isInUse;

  /// The path of the other note.
  final String? beside;

  /// Called when the note is touched, and isn't the one in use.
  final VoidCallback onChosen;

  static NotePane? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<NotePane>();

  @override
  bool updateShouldNotify(NotePane old) =>
      old.side != side || old.isInUse != isInUse || old.beside != beside;
}

/// The room of a note. Apart from [NotePane]: it changes at every step when an
/// edge is pulled, and only [NoteFrame] is concerned.
class const NoteRoom({
  super.key,
  required final double width,

  /// How much of [width] isn't rolled up, while the note comes over the other.
  required final double shown,

  /// How dark the note is, from 0 to 1.
  required final double veil,
  required super.child,
}) extends InheritedWidget {
  @override
  bool updateShouldNotify(NoteRoom old) =>
      old.width != width || old.shown != shown || old.veil != veil;
}

/// A note in its place: the strip of the tabs all along the window, for the
/// note in use, and the sheet under it. Where it isn't, touches go through.
class NoteFrame extends StatelessWidget {
  const new({
    super.key,
    required this.strip,
    required this.button,
    required this.child,
  });

  /// `null` on the full screen.
  final Widget? strip;

  /// What floats in the corner.
  final Widget? button;
  final Widget child;

  static const radius = 18.0;

  @override
  Widget build(BuildContext context) {
    final pane = NotePane.maybeOf(context)!;
    final room = context.dependOnInheritedWidgetOfExactType<NoteRoom>()!;
    final media = MediaQuery.of(context);
    final side = pane.side;
    final top = strip == null ? 0.0 : NoteStrip.height + media.padding.top;
    final isAtRight = side == .right;
    final isOver = side != null && pane.isInUse;
    final corners = switch (side) {
      .left => const BorderRadius.horizontal(right: .circular(radius)),
      .right => const BorderRadius.horizontal(left: .circular(radius)),
      null => BorderRadius.zero,
    };
    return Stack(
      children: [
        if (pane.isInUse || side == null)
          if (strip case final strip?)
            Positioned(
              key: const ValueKey('strip'),
              top: 0,
              left: 0,
              right: 0,
              height: top,
              child: strip,
            ),
        Positioned(
          key: const ValueKey('sheet'),
          top: top,
          bottom: 0,
          left: isAtRight ? null : 0,
          right: isAtRight ? 0 : null,
          width: room.shown,
          child: _ChooseByTouch(
            onChosen: pane.isInUse ? null : pane.onChosen,
            child: DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: corners,
                boxShadow: [
                  if (isOver) ...const [
                    BoxShadow(color: Color(0x29262B33), spreadRadius: 1),
                    BoxShadow(
                      color: Color(0x4D181B21),
                      offset: Offset(0, 8),
                      blurRadius: 36,
                    ),
                  ],
                ],
              ),
              child: ClipRRect(
                borderRadius: corners,
                child: OverflowBox(
                  alignment: isAtRight ? .centerRight : .centerLeft,
                  minWidth: room.width,
                  maxWidth: room.width,
                  child: MediaQuery(
                    data: media
                        .copyWith(size: Size(room.width, media.size.height))
                        .removePadding(
                          removeTop: strip != null,
                          removeLeft: isAtRight,
                          removeRight: side == .left,
                        ),
                    child: Material(
                      color: ColorScheme.of(context).surface,
                      child: Stack(
                        fit: .expand,
                        children: [
                          child,
                          IgnorePointer(
                            child: AnimatedOpacity(
                              opacity: room.veil,
                              duration: const Duration(milliseconds: 160),
                              child: const ColoredBox(
                                color: ArdoiseTheme.slate,
                              ),
                            ),
                          ),
                          if (button case final button?)
                            Positioned(right: 16, bottom: 16, child: button),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// Says when someone wants to use the note under a pointer. A pen and a mouse
/// do as soon as they touch it. A hand may only be resting there while the pen
/// writes on the note beside: it has to tap, or to pull the sheet.
class const _ChooseByTouch({
  required final VoidCallback? onChosen,
  required final Widget child,
}) extends StatefulWidget {
  @override
  State<_ChooseByTouch> createState() => _ChooseByTouchState();
}

class _ChooseByTouchState extends State<_ChooseByTouch> {
  static const _tap = Duration(milliseconds: 350);
  static const _pull = 24.0;

  final _fingers = <int, PointerDownEvent>{};

  void _onDown(PointerDownEvent event) {
    if (event.kind != .touch) return widget.onChosen?.call();
    _fingers[event.pointer] = event;
  }

  void _onMove(PointerMoveEvent event) {
    final down = _fingers[event.pointer];
    if (down == null || (event.position - down.position).distance < _pull) {
      return;
    }
    _fingers.remove(event.pointer);
    widget.onChosen?.call();
  }

  void _onUp(PointerUpEvent event) {
    final down = _fingers.remove(event.pointer);
    if (down == null || event.timeStamp - down.timeStamp > _tap) return;
    widget.onChosen?.call();
  }

  @override
  Widget build(BuildContext context) => Listener(
    onPointerDown: _onDown,
    onPointerMove: _onMove,
    onPointerUp: _onUp,
    onPointerCancel: (event) => _fingers.remove(event.pointer),
    child: widget.child,
  );
}

/// The edge of the note in use, over the other one: a small mark of slate, that
/// grows into a handle when it's pulled.
class const PaneEdge({
  super.key,

  /// The side of the note it belongs to.
  required final NoteSide side,
  required final bool isPulled,

  /// Called with the place of the edge, from the left of the window.
  required final void Function(double x) onPull,
  required final VoidCallback onRelease,

  /// To resize without pulling, by a part of the window.
  required final void Function(double step) onStep,
}) extends StatefulWidget {
  /// How far it can be caught, in the note and out of it.
  static const inside = 10.0, outside = 26.0;
  static const height = 180.0;

  /// The rest of the edge is caught there, outside of the note.
  static const line = 10.0;

  @override
  State<PaneEdge> createState() => _PaneEdgeState();
}

class _PaneEdgeState extends State<PaneEdge> {
  /// Between the pointer and the edge when it was caught.
  var _grip = 0.0;

  void _onStart(DragStartDetails details) {
    final box = context.findRenderObject()! as RenderBox;
    final x = box.globalToLocal(details.globalPosition).dx;
    // the box is around the edge
    _grip = x - (widget.side == .left ? PaneEdge.inside : PaneEdge.outside);
    _onUpdate(details.globalPosition);
  }

  void _onUpdate(Offset at) => widget.onPull(at.dx - _grip);

  @override
  Widget build(BuildContext context) {
    final isLeft = widget.side == .left;
    Widget catcher(Widget? child) => MouseRegion(
      cursor: SystemMouseCursors.resizeColumn,
      child: GestureDetector(
        behavior: .opaque,
        dragStartBehavior: .down,
        onHorizontalDragStart: _onStart,
        onHorizontalDragUpdate: (details) => _onUpdate(details.globalPosition),
        onHorizontalDragEnd: (_) => widget.onRelease(),
        onHorizontalDragCancel: widget.onRelease,
        child: child,
      ),
    );
    return Stack(
      alignment: .center,
      children: [
        Positioned(
          top: 0,
          bottom: 0,
          width: PaneEdge.line,
          left: isLeft ? PaneEdge.inside : null,
          right: isLeft ? null : PaneEdge.inside,
          child: catcher(null),
        ),
        SizedBox(
          height: PaneEdge.height,
          child: Semantics(
            label: 'Agrandir ou rétrécir cette note',
            slider: true,
            onIncrease: () => widget.onStep(.05),
            onDecrease: () => widget.onStep(-.05),
            child: catcher(
              Padding(
                padding: .only(
                  left: isLeft ? PaneEdge.inside : 0,
                  right: isLeft ? 0 : PaneEdge.inside,
                ),
                child: Align(
                  alignment: isLeft ? .centerLeft : .centerRight,
                  child: TweenAnimationBuilder(
                    tween: Tween(end: widget.isPulled ? 1.0 : 0.0),
                    duration: const Duration(milliseconds: 160),
                    curve: Curves.easeOutCubic,
                    builder: (context, open, _) => _Bump(widget.side, open),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class const _Bump(
  final NoteSide side,

  /// From 0, at rest, to 1.
  final double open,
) extends StatelessWidget {
  double _between(double rest, double pulled) => rest + (pulled - rest) * open;

  @override
  Widget build(BuildContext context) => Opacity(
    opacity: _between(.6, 1),
    child: Container(
      width: _between(5, 20),
      height: _between(42, 100),
      decoration: ShapeDecoration(
        color: ArdoiseTheme.slate,
        shape: EdgeSlateBorder(side.direction, radius: _between(3, 12)),
      ),
      child: open < .5 ? null : const CustomPaint(painter: _Dots()),
    ),
  );
}

class const _Dots() extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = ArdoiseTheme.dimChalk;
    for (final x in const [-3.5, 3.5]) {
      for (final y in const [-12.0, -4.0, 4.0, 12.0]) {
        canvas.drawCircle(size.center(Offset(x, y)), 1.7, paint);
      }
    }
  }

  @override
  bool shouldRepaint(_Dots oldDelegate) => false;
}

/// Where a tab can be let go on the sheets, to put its note on that side.
class const DropSides({
  super.key,

  /// Where the window is cut.
  required final double middle,
  required final void Function(String path, NoteSide side) onDrop,
}) extends StatelessWidget {
  @override
  Widget build(BuildContext context) => Row(
    crossAxisAlignment: .stretch,
    children: [
      SizedBox(width: middle, child: _side(.left)),
      Expanded(child: _side(.right)),
    ],
  );

  Widget _side(NoteSide side) => DragTarget<String>(
    key: ValueKey(side),
    hitTestBehavior: .opaque,
    onAcceptWithDetails: (details) => onDrop(details.data, side),
    builder: (context, coming, _) => AnimatedOpacity(
      opacity: coming.isEmpty ? 0 : 1,
      duration: const Duration(milliseconds: 120),
      child: Container(
        margin: const .all(10),
        decoration: BoxDecoration(
          color: ArdoiseTheme.slate.withValues(alpha: .16),
          borderRadius: const .all(.circular(NoteFrame.radius)),
        ),
      ),
    ),
  );
}
