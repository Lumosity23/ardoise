import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:saber/atlas/atelier/host/host_door.dart';
import 'package:saber/atlas/ui/ardoise_theme.dart';
import 'package:saber/atlas/ui/paper.dart';

/// Draws itself once, from 0 to 1. Those who asked their system for less
/// movement see it finished.
class const _Once({
  required final Widget Function(BuildContext context, double time) builder,
}) extends StatelessWidget {
  @override
  Widget build(BuildContext context) => TweenAnimationBuilder(
    tween: Tween(
      begin: MediaQuery.disableAnimationsOf(context) ? 1.0 : 0.0,
      end: 1.0,
    ),
    duration: const Duration(milliseconds: 2400),
    builder: (context, time, _) => builder(context, time),
  );
}

/// How far [time] is between [from] and [to].
double _part(double time, double from, double to) =>
    Curves.easeOut.transform(((time - from) / (to - from)).clamp(0.0, 1.0));

/// A drawing of a fixed size, made smaller where there is less room. It says
/// nothing that isn't in the words beside it.
class const _Drawing({
  required final Size size,
  required final List<Widget> children,
}) extends StatelessWidget {
  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: Center(
      child: FittedBox(
        fit: .scaleDown,
        child: SizedBox.fromSize(
          size: size,
          child: MediaQuery.withNoTextScaling(child: Stack(children: children)),
        ),
      ),
    ),
  );
}

/// The screen of a device.
class const _Screen({
  required final Widget child,
  final double radius = 12,
  final bool isAsleep = false,
}) extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final colors = ColorScheme.of(context);
    return Container(
      clipBehavior: .antiAlias,
      foregroundDecoration: BoxDecoration(
        borderRadius: .circular(radius),
        border: Border.all(color: colors.onSurfaceVariant, width: 3),
      ),
      decoration: BoxDecoration(
        borderRadius: .circular(radius),
        color: isAsleep ? ArdoiseTheme.slate : colors.surfaceContainer,
      ),
      child: isAsleep ? child : DottedPaper(child: child),
    );
  }
}

/// What a computer stands on.
class const _Foot() extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final color = ColorScheme.of(context).onSurfaceVariant;
    return Column(
      children: [
        Container(width: 26, height: 14, color: color),
        Container(
          width: 92,
          height: 5,
          decoration: BoxDecoration(
            color: color,
            borderRadius: const .all(.circular(3)),
          ),
        ),
      ],
    );
  }
}

class const _Ink(final String text, {final double size = 22})
    extends StatelessWidget {
  @override
  Widget build(BuildContext context) => Text(
    text,
    softWrap: false,
    style: TextStyle(
      fontFamily: 'Dekko',
      fontSize: size,
      height: 1.2,
      color: ColorScheme.of(context).onSurface,
    ),
  );
}

class const _Round(final IconData icon) extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final colors = ColorScheme.of(context);
    return CircleAvatar(
      radius: 15,
      backgroundColor: colors.primary,
      child: Icon(icon, size: 19, color: colors.onPrimary),
    );
  }
}

/// The computer, and the devices that use it: what is written on one comes on
/// the others.
class HostTogether extends StatelessWidget {
  const new({super.key, this.linked});

  /// The name of the one that has just been linked: it's there alone, and
  /// nothing moves.
  final String? linked;

  @override
  Widget build(BuildContext context) => _Once(
    builder: (context, time) {
      final hasTablet = linked != 'Téléphone';
      final hasPhone = linked != 'Tablette';
      if (linked != null) time = 1;
      final written = _part(time, 0, .35);
      final gone = _part(time, .35, .65), come = _part(time, .65, .85);
      return _Drawing(
        size: const Size(360, 316),
        children: [
          Positioned.fill(
            child: CustomPaint(
              painter: _Links(
                ColorScheme.of(context).primary,
                gone,
                hasTablet: hasTablet,
                hasPhone: hasPhone,
              ),
            ),
          ),
          Positioned(
            left: 82,
            top: 0,
            width: 196,
            height: 124,
            child: _Screen(
              child: Center(
                child: Opacity(
                  opacity: come,
                  child: const _Ink('Les acides', size: 28),
                ),
              ),
            ),
          ),
          const Positioned(left: 82, top: 122, width: 196, child: _Foot()),
          if (hasTablet)
            Positioned(
              left: 0,
              top: 196,
              width: 172,
              height: 120,
              child: _Screen(
                radius: 14,
                child: Padding(
                  padding: const .symmetric(horizontal: 18),
                  child: Align(
                    alignment: .centerLeft,
                    child: ClipRect(
                      child: Align(
                        alignment: .centerLeft,
                        widthFactor: written,
                        child: const _Ink('Les acides', size: 28),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          if (hasPhone)
            Positioned(
              left: 268,
              top: 188,
              width: 72,
              height: 128,
              child: _Screen(
                radius: 14,
                child: Center(
                  child: Opacity(
                    opacity: come,
                    child: const _Ink('Les acides', size: 14),
                  ),
                ),
              ),
            ),
          Positioned(
            left: 263,
            top: -1,
            child: Opacity(
              opacity: come,
              child: _Round(
                linked != null ? Icons.check : Icons.school_outlined,
              ),
            ),
          ),
        ],
      );
    },
  );
}

/// From the tablet to the computer, then to the phone.
class const _Links(
  final Color color,
  final double done, {
  required final bool hasTablet,
  required final bool hasPhone,
}) extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 3
      ..strokeCap = .round
      ..style = .stroke;
    final ways = [
      if (hasTablet)
        Path()
          ..moveTo(86, 190)
          ..quadraticBezierTo(86, 152, 126, 150),
      if (hasPhone)
        Path()
          ..moveTo(234, 150)
          ..quadraticBezierTo(304, 150, 304, 182),
    ];
    for (final way in ways) {
      final line = way.computeMetrics().single;
      const dash = 6.0, gap = 7.0;
      for (var at = 0.0; at < line.length * done; at += dash + gap) {
        canvas.drawPath(
          line.extractPath(at, min(at + dash, line.length * done)),
          paint,
        );
      }
    }
  }

  @override
  bool shouldRepaint(_Links old) => old.done != done || old.color != color;
}

/// Where the icon of the app is while its window is closed.
enum TrayPlace {
  bottom,
  top;

  /// Null where many computers don't show one.
  static TrayPlace? of(TargetPlatform platform) => switch (platform) {
    .windows => bottom,
    .macOS => top,
    _ => null,
  };
}

/// The window closes, and the app is still there.
class const HostBackground({super.key, required final TrayPlace? tray})
    extends StatelessWidget {
  @override
  Widget build(BuildContext context) => _Once(
    builder: (context, time) {
      final colors = ColorScheme.of(context);
      final closed = _part(time, .35, .65), noticed = _part(time, .65, .9);
      final isTop = tray == .top;
      return _Drawing(
        size: const Size(360, 252),
        children: [
          Positioned(
            left: 8,
            top: 0,
            width: 344,
            height: 226,
            child: _Screen(
              radius: 14,
              child: Stack(
                children: [
                  Positioned(
                    left: 0,
                    right: 0,
                    top: isTop ? 0 : null,
                    bottom: isTop ? null : 0,
                    height: 34,
                    child: ColoredBox(
                      color: colors.surfaceContainerHighest,
                      child: Padding(
                        padding: const .symmetric(horizontal: 14),
                        child: Row(
                          mainAxisAlignment: .end,
                          spacing: 12,
                          children: [
                            Icon(
                              Icons.wifi,
                              size: 16,
                              color: colors.onSurfaceVariant,
                            ),
                            Text(
                              '14:05',
                              style: TextStyle(
                                fontSize: 13,
                                color: colors.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  Positioned(
                    left: 54,
                    top: isTop ? 60 : 30,
                    child: Opacity(
                      opacity: 1 - closed,
                      child: Transform.scale(
                        scale: 1 - closed * .5,
                        alignment: isTop ? .topRight : .bottomRight,
                        child: const _Window(),
                      ),
                    ),
                  ),
                  Center(
                    child: Opacity(
                      opacity: noticed,
                      child: Padding(
                        padding: .only(
                          top: isTop ? 34 : 0,
                          bottom: isTop ? 0 : 34,
                        ),
                        child: Column(
                          mainAxisSize: .min,
                          spacing: 8,
                          children: [
                            const _Mark(size: 58),
                            Text(
                              'Toujours là',
                              style: TextTheme.of(context).titleMedium,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  if (tray != null)
                    Positioned(
                      right: 92,
                      top: isTop ? 4 : null,
                      bottom: isTop ? null : 4,
                      child: Container(
                        width: 26,
                        height: 26,
                        alignment: .center,
                        decoration: BoxDecoration(
                          borderRadius: const .all(.circular(8)),
                          color: colors.primary.withValues(alpha: noticed * .9),
                        ),
                        child: const _Mark(size: 19),
                      ),
                    ),
                ],
              ),
            ),
          ),
          const Positioned(left: 8, top: 224, width: 344, child: _Foot()),
        ],
      );
    },
  );
}

/// The app, very small.
class const _Mark({required final double size}) extends StatelessWidget {
  @override
  Widget build(BuildContext context) => Container(
    width: size,
    height: size,
    decoration: BoxDecoration(
      color: ArdoiseTheme.slate,
      borderRadius: .circular(size * .24),
    ),
    child: Icon(Icons.edit, size: size * .6, color: ArdoiseTheme.chalk),
  );
}

class const _Window() extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final colors = ColorScheme.of(context);
    return Container(
      width: 230,
      height: 130,
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: const .all(.circular(10)),
        border: Border.all(color: colors.outline, width: 1.5),
      ),
      child: Column(
        children: [
          Padding(
            padding: const .fromLTRB(10, 5, 8, 5),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    'Ardoise',
                    style: TextStyle(fontSize: 13, color: colors.onSurface),
                  ),
                ),
                Icon(Icons.close, size: 16, color: colors.onSurface),
              ],
            ),
          ),
          Divider(height: 1, color: colors.outlineVariant),
          const Expanded(child: Center(child: _Ink('Les acides', size: 28))),
        ],
      ),
    );
  }
}

/// The computer sleeps: what doesn't work any more, and what still does.
class const HostAsleep({
  super.key,

  /// Whether the devices count on the teacher of this computer.
  final bool hasTeacher = true,
}) extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final colors = ColorScheme.of(context), styles = TextTheme.of(context);
    Widget line(IconData icon, Color color, String text) => Row(
      spacing: 14,
      children: [
        Icon(icon, size: 24, color: color),
        Expanded(child: Text(text, style: styles.bodyLarge)),
      ],
    );
    return Column(
      crossAxisAlignment: .stretch,
      spacing: 24,
      children: [
        const _Drawing(
          size: Size(196, 146),
          children: [
            Positioned(
              left: 0,
              top: 0,
              width: 196,
              height: 124,
              child: _Screen(
                isAsleep: true,
                child: Center(
                  child: Icon(
                    Icons.bedtime_outlined,
                    size: 44,
                    color: ArdoiseTheme.dimChalk,
                  ),
                ),
              ),
            ),
            Positioned(left: 0, top: 122, width: 196, child: _Foot()),
          ],
        ),
        PaperCard(
          child: Column(
            spacing: 14,
            children: [
              if (hasTeacher)
                line(
                  Icons.pause_circle_outline,
                  colors.onSurfaceVariant,
                  'Le prof ne répond pas',
                ),
              line(
                Icons.pause_circle_outline,
                colors.onSurfaceVariant,
                'Plus rien ne passe d’un appareil à l’autre',
              ),
              line(
                Icons.check_circle,
                colors.primary,
                'Tes notes restent sur chaque appareil',
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// What has to be done once, in order: what is done, what is next.
class const HostChecklist({
  super.key,
  required final List<String> steps,

  /// How many are done.
  required final int done,

  /// Under them: what the user may do now.
  final Widget? child,
}) extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final colors = ColorScheme.of(context), styles = TextTheme.of(context);
    return PaperCard(
      padding: const .all(20),
      child: Column(
        crossAxisAlignment: .stretch,
        spacing: 16,
        children: [
          for (final (index, step) in steps.indexed)
            Semantics(
              checked: index < done,
              child: Row(
                spacing: 14,
                children: [
                  if (index < done)
                    Icon(Icons.check_circle, size: 28, color: colors.primary)
                  else
                    Container(
                      width: 28,
                      height: 28,
                      alignment: .center,
                      decoration: BoxDecoration(
                        shape: .circle,
                        border: Border.all(
                          width: 2,
                          color: index == done
                              ? colors.primary
                              : colors.outlineVariant,
                        ),
                      ),
                      child: Text(
                        '${index + 1}',
                        style: styles.labelLarge?.copyWith(
                          color: index == done
                              ? colors.primary
                              : colors.onSurfaceVariant,
                        ),
                      ),
                    ),
                  Expanded(
                    child: Text(
                      step,
                      style: index == done
                          ? styles.titleMedium
                          : styles.bodyLarge?.copyWith(
                              color: colors.onSurfaceVariant,
                            ),
                    ),
                  ),
                ],
              ),
            ),
          ?child,
        ],
      ),
    );
  }
}

/// [data] for the camera of another device: dark on white, even at night.
class const QrView({super.key, required final String data})
    extends StatelessWidget {
  static const _side = 236.0;

  @override
  Widget build(BuildContext context) => Center(
    child: Container(
      width: _side,
      height: _side,
      // cameras need some white around it
      padding: const .all(18),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: const .all(.circular(16)),
        border: Border.all(color: ColorScheme.of(context).outlineVariant),
      ),
      child: SvgPicture.string(
        HostDoor.qrOf(data),
        semanticsLabel: 'Le code à scanner avec l’autre appareil',
      ),
    ),
  );
}
