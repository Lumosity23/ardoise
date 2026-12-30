import 'package:flutter/material.dart';

/// Atlas: how wide each tool is where they all have to be on one line.
class const ToolbarSlot({
  super.key,
  required final double? width,
  required super.child,
}) extends InheritedWidget {
  static double? widthOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<ToolbarSlot>()?.width;

  @override
  bool updateShouldNotify(ToolbarSlot old) => old.width != width;
}

class ToolbarIconButton extends StatelessWidget {
  const new({
    super.key,
    this.tooltip,
    this.selected = false,
    this.enabled = true,
    required this.onPressed,
    required this.padding,
    required this.child,
  });

  final String? tooltip;
  final bool selected;
  final bool enabled;
  final VoidCallback? onPressed;

  final EdgeInsets padding;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final colorScheme = ColorScheme.of(context);
    final slot = ToolbarSlot.widthOf(context);
    final backgroundColor = WidgetStateProperty.resolveWith((states) {
      if (states.contains(WidgetState.disabled) ||
          !states.contains(WidgetState.selected)) {
        return Colors.transparent;
      }
      return colorScheme.secondaryContainer; // Atlas: soft, not a block
    });
    final foregroundColor = WidgetStateProperty.resolveWith((states) {
      if (states.contains(WidgetState.disabled)) {
        return colorScheme.onSurface.withValues(alpha: 0.4);
      }
      if (states.contains(WidgetState.selected)) {
        return colorScheme.onSecondaryContainer;
      }
      return colorScheme.onSurface; // Atlas: only the tool in use has colour
    });
    final buttonStyle = ButtonStyle(
      backgroundColor: backgroundColor,
      iconColor: foregroundColor,
      foregroundColor: foregroundColor,
      shape: const WidgetStatePropertyAll(
        RoundedRectangleBorder(borderRadius: .all(.circular(10))),
      ),
      minimumSize: WidgetStatePropertyAll(Size(slot ?? 40, 40)),
      iconSize: const WidgetStatePropertyAll(20),
      padding: WidgetStatePropertyAll(
        .symmetric(vertical: 8, horizontal: slot == null ? 8 : (slot - 20) / 2),
      ),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    );

    return Padding(
      padding: slot == null ? padding : .zero,
      child: IconButton.filled(
        style: buttonStyle,
        onPressed: (enabled) ? onPressed : null,
        tooltip: tooltip,
        isSelected: selected,
        icon: child,
      ),
    );
  }
}
