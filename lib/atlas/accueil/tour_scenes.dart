import 'package:flutter/material.dart';
import 'package:saber/atlas/ui/ardoise_theme.dart';
import 'package:saber/atlas/ui/paper.dart';

/// Something written by hand, and what the app makes of it.
class const TourLine({
  /// `☐` at the start is drawn as a box.
  required final String ink,
  required final IconData? icon,
  required final String result,

  /// Whether the result is part of what is written, as after a `=`.
  final bool isInline = false,

  /// Whether it's put in a frame, once written.
  final bool isFramed = false,
});

/// A sheet on which [lines] write themselves one after the other. Those who
/// asked their system for less movement see it finished.
class TourSheet extends StatefulWidget {
  const new({super.key, required this.lines});
  final List<TourLine> lines;

  @override
  State<TourSheet> createState() => _TourSheetState();
}

class _TourSheetState extends State<TourSheet>
    with SingleTickerProviderStateMixin, _WritesItself {
  @override
  int get steps => widget.lines.length;

  @override
  Widget build(BuildContext context) => _Sheet(
    child: AnimatedBuilder(
      animation: _time,
      builder: (context, _) => Column(
        mainAxisSize: .min,
        crossAxisAlignment: .start,
        spacing: 26,
        children: [
          for (final (index, line) in widget.lines.indexed)
            _line(line, at(index)),
        ],
      ),
    ),
  );

  Widget _line(TourLine line, double done) {
    final result = Opacity(
      opacity: _answered(done),
      child: line.isInline
          ? _Ink(line.result, color: ColorScheme.of(context).primary)
          : _Chip(line.icon!, line.result),
    );
    return Wrap(
      spacing: line.isInline ? 10 : 20,
      runSpacing: 8,
      crossAxisAlignment: .center,
      children: [
        _Written(line.ink, done, isFramed: line.isFramed),
        result,
      ],
    );
  }
}

/// Time that goes by once, in [steps].
mixin _WritesItself<T extends StatefulWidget>
    on State<T>, SingleTickerProviderStateMixin<T> {
  int get steps;
  late final _time = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1500) * steps,
  );

  /// How far the step [index] is, from 0 to 1.
  double at(int index) => (_time.value * steps - index).clamp(0.0, 1.0);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _time.value = 1;
    } else if (!_time.isAnimating && _time.value == 0) {
      _time.forward();
    }
  }

  @override
  void dispose() {
    _time.dispose();
    super.dispose();
  }
}

/// The hand writes, then the app answers.
double _answered(double done) =>
    Curves.easeOut.transform(((done - .72) / .28).clamp(0.0, 1.0));

class const _Written(
  final String ink,
  final double done, {
  final bool isFramed = false,
}) extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    // the frame comes after the words
    final words = isFramed ? .4 : .62;
    final written = ClipRect(
      child: Align(
        alignment: .centerLeft,
        widthFactor: (done / words).clamp(0.0, 1.0),
        child: FittedBox(fit: .scaleDown, child: _Ink(ink)),
      ),
    );
    if (!isFramed) return written;
    return CustomPaint(
      painter: _FramePainter(
        ((done - words) / (.66 - words)).clamp(0.0, 1.0),
        ColorScheme.of(context).onSurface,
      ),
      child: Padding(
        padding: const .symmetric(horizontal: 14, vertical: 6),
        child: written,
      ),
    );
  }
}

/// A frame the hand draws around something, as far as [done].
class const _FramePainter(final double done, final Color color)
    extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    if (done == 0) return;
    final frame = Path()
      ..addRRect(
        RRect.fromRectAndRadius(Offset.zero & size, const .circular(4)),
      );
    final paint = Paint()
      ..color = color
      ..style = .stroke
      ..strokeCap = .round
      ..strokeWidth = 2.2;
    for (final line in frame.computeMetrics()) {
      canvas.drawPath(line.extractPath(0, line.length * done), paint);
    }
  }

  @override
  bool shouldRepaint(_FramePainter old) =>
      old.done != done || old.color != color;
}

/// Titles written in a note and a formula in a frame, which find their place in
/// the page of the course.
class TourTitles extends StatefulWidget {
  const new({super.key});

  /// What is written, and its level.
  static const titles = [
    ('Les acides', 1),
    ('Acides forts', 2),
    ('Acides faibles', 2),
  ];
  static const formula = 'pH + pOH = 14';

  @override
  State<TourTitles> createState() => _TourTitlesState();
}

class _TourTitlesState extends State<TourTitles>
    with SingleTickerProviderStateMixin, _WritesItself {
  @override
  int get steps => TourTitles.titles.length + 1;

  @override
  Widget build(BuildContext context) {
    final colors = ColorScheme.of(context), styles = TextTheme.of(context);
    Widget name(String text) => Text(
      text,
      style: styles.labelLarge?.copyWith(color: colors.onSurfaceVariant),
    );
    return AnimatedBuilder(
      animation: _time,
      builder: (context, _) => Column(
        crossAxisAlignment: .stretch,
        mainAxisSize: .min,
        spacing: 8,
        children: [
          name('Dans ta note'),
          _Sheet(
            child: Column(
              mainAxisSize: .min,
              crossAxisAlignment: .start,
              spacing: 12,
              children: [
                for (final (index, (text, level)) in TourTitles.titles.indexed)
                  _Written('${'#' * level} $text', at(index)),
                _Written(TourTitles.formula, at(steps - 1), isFramed: true),
              ],
            ),
          ),
          Icon(Icons.arrow_downward, color: colors.primary, size: 28),
          name('Dans la page du cours'),
          PaperCard(
            child: Column(
              crossAxisAlignment: .stretch,
              children: [
                Text('Structure', style: styles.titleMedium),
                const SizedBox(height: 6),
                for (final (index, (text, level)) in TourTitles.titles.indexed)
                  Opacity(
                    opacity: _answered(at(index)),
                    child: Padding(
                      padding: .only(left: (level - 1) * 28, top: 2),
                      child: Text(
                        text,
                        style: TextStyle(
                          fontFamily: 'Dekko',
                          fontSize: level == 1 ? 26 : 22,
                          color: level == 1 ? colors.primary : colors.onSurface,
                        ),
                      ),
                    ),
                  ),
                const SizedBox(height: 12),
                Text('Formules', style: styles.titleMedium),
                const SizedBox(height: 6),
                Opacity(
                  opacity: _answered(at(steps - 1)),
                  child: Align(
                    alignment: .centerLeft,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: colors.surfaceContainer,
                        borderRadius: const .all(.circular(12)),
                        border: Border.all(color: colors.outlineVariant),
                      ),
                      child: Padding(
                        padding: const .symmetric(horizontal: 16, vertical: 4),
                        child: Text(
                          TourTitles.formula,
                          style: TextStyle(
                            fontFamily: 'Dekko',
                            fontSize: 22,
                            color: colors.onSurface,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class const _Sheet({required final Widget child}) extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final colors = ColorScheme.of(context);
    return DecoratedBox(
      position: .foreground,
      decoration: BoxDecoration(
        borderRadius: const .all(.circular(20)),
        border: Border.all(color: colors.outlineVariant),
      ),
      child: ClipRRect(
        borderRadius: const .all(.circular(20)),
        child: ColoredBox(
          color: colors.surfaceContainer,
          child: DottedPaper(
            child: Padding(
              padding: const .symmetric(horizontal: 26, vertical: 34),
              child: Align(
                alignment: .centerLeft,
                heightFactor: 1,
                child: child,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class const _Ink(final String text, {final Color? color})
    extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final ink = color ?? ColorScheme.of(context).onSurface;
    final isTodo = text.startsWith('☐ ');
    final words = Text(
      isTodo ? text.substring(2) : text,
      softWrap: false,
      style: TextStyle(
        fontFamily: 'Dekko',
        fontSize: 32,
        height: 1.2,
        color: ink,
      ),
    );
    if (!isTodo) return words;
    return Row(
      mainAxisSize: .min,
      spacing: 12,
      children: [
        Container(
          width: 22,
          height: 22,
          decoration: BoxDecoration(
            border: Border.all(color: ink, width: 2.2),
            borderRadius: const .all(.circular(3)),
          ),
        ),
        words,
      ],
    );
  }
}

/// What the app shows beside the writing: it looks as it does in a note.
class const _Chip(final IconData icon, final String text)
    extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final colors = ColorScheme.of(context);
    return DecoratedBox(
      decoration: ShapeDecoration(
        color: colors.primaryContainer,
        shape: const StadiumBorder(),
      ),
      child: Padding(
        padding: const .symmetric(horizontal: 14, vertical: 8),
        child: Row(
          mainAxisSize: .min,
          spacing: 8,
          children: [
            Icon(icon, size: 20, color: colors.onPrimaryContainer),
            Flexible(
              child: Text(
                text,
                style: TextStyle(
                  color: colors.onPrimaryContainer,
                  fontSize: 16,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The button that makes a note and what it opens, as they are in the app.
class const TourNewNote({super.key}) extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final colors = ColorScheme.of(context);
    final isDark = colors.brightness == .dark;
    final front = isDark ? ArdoiseTheme.slate : ArdoiseTheme.chalk;
    Widget row(IconData icon, String title, String use) => Padding(
      padding: const .symmetric(vertical: 9),
      child: Row(
        spacing: 14,
        children: [
          Icon(icon, size: 22, color: colors.onSurface),
          Expanded(
            child: Column(
              crossAxisAlignment: .start,
              children: [
                Text(title, style: TextTheme.of(context).titleMedium),
                Text(
                  use,
                  style: TextTheme.of(context).bodyMedium
                      ?.copyWith(color: colors.onSurfaceVariant),
                ),
              ],
            ),
          ),
        ],
      ),
    );
    return _Sheet(
      child: Column(
        mainAxisSize: .min,
        crossAxisAlignment: .start,
        children: [
          Container(
            height: 46,
            padding: const .symmetric(horizontal: 20),
            decoration: BoxDecoration(
              color: isDark ? ArdoiseTheme.chalk : ArdoiseTheme.slate,
              borderRadius: const .all(.circular(14)),
            ),
            child: Row(
              mainAxisSize: .min,
              spacing: 10,
              children: [
                Icon(Icons.add, color: front),
                Flexible(
                  child: Text(
                    'Nouvelle note',
                    maxLines: 1,
                    overflow: .ellipsis,
                    style: TextStyle(
                      color: front,
                      fontSize: 15.5,
                      fontWeight: .w600,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          PaperCard(
            padding: const .symmetric(horizontal: 18, vertical: 9),
            child: Column(
              children: [
                row(
                  Icons.article_outlined,
                  'Note',
                  'Des pages, comme un cahier',
                ),
                row(Icons.all_out, 'Feuille infinie', 'Une page sans bord'),
                row(
                  Icons.school_outlined,
                  'Ardoise avec le prof',
                  'Un tableau où il t’explique',
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
