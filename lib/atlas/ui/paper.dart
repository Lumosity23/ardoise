import 'package:flutter/material.dart';

/// The dotted paper of the boards, behind a page of the app.
class const DottedPaper({super.key, required final Widget child})
    extends StatelessWidget {
  @override
  Widget build(BuildContext context) => CustomPaint(
    painter: _Dots(ColorScheme.of(context).outlineVariant),
    child: child,
  );
}

class const _Dots(final Color color) extends CustomPainter {
  static const _step = 32.0;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = color;
    for (var y = _step / 2; y < size.height; y += _step) {
      for (var x = _step / 2; x < size.width; x += _step) {
        canvas.drawCircle(Offset(x, y), 1, paint);
      }
    }
  }

  @override
  bool shouldRepaint(_Dots old) => old.color != color;
}

/// A sheet on the paper: a thin line around, no shadow.
class const PaperCard({
  super.key,
  required final Widget child,
  final EdgeInsetsGeometry margin = .zero,
  final EdgeInsetsGeometry padding = const .all(16),

  /// Whether it waits for the user.
  final bool isStressed = false,
}) extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final colors = ColorScheme.of(context);
    return Card(
      margin: margin,
      elevation: 0,
      color: colors.surfaceContainer,
      shape: RoundedRectangleBorder(
        borderRadius: .circular(16),
        side: isStressed
            ? BorderSide(color: colors.primary, width: 2)
            : BorderSide(color: colors.outlineVariant),
      ),
      child: Padding(padding: padding, child: child),
    );
  }
}

/// One thing to say, in the middle of an empty page.
class const PaperMessage({
  super.key,
  required final IconData icon,
  required final String text,
}) extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final colors = ColorScheme.of(context);
    return Center(
      child: SingleChildScrollView(
        padding: const .all(32),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Column(
            mainAxisSize: .min,
            spacing: 16,
            children: [
              Icon(icon, size: 44, color: colors.onSurfaceVariant),
              Text(
                text,
                textAlign: .center,
                style: TextTheme.of(context).bodyLarge,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
