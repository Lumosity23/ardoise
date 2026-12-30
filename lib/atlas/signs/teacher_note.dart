import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:saber/atlas/accueil/light_markdown.dart';
import 'package:saber/atlas/hall/ardoise_hall.dart';

/// What the teacher wrote on the page. It lies above the ink and never becomes
/// part of it: it can be moved and taken away, and one can write over it.
class const TeacherNote({
  super.key,
  required final String text,

  /// The movement in the note's own units, and whether the hand let go.
  required final void Function(Offset delta, bool isFinal) onMove,
  required final VoidCallback onClose,
}) extends StatelessWidget {
  static const width = 420.0;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return FittedBox(
      fit: .fitWidth,
      child: SizedBox(
        width: width,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: colors.surface.withValues(alpha: .92),
            borderRadius: const .all(.circular(12)),
            border: .all(color: colors.primary.withValues(alpha: .35)),
          ),
          child: Column(
            crossAxisAlignment: .stretch,
            mainAxisSize: .min,
            children: [
              Row(
                children: [
                  Expanded(
                    child: RawGestureDetector(
                      behavior: .opaque,
                      gestures: {
                        _GripRecognizer:
                            GestureRecognizerFactoryWithHandlers<
                              _GripRecognizer
                            >(_GripRecognizer.new, (grip) {
                              grip
                                ..onUpdate = ((details) =>
                                    onMove(details.delta, false))
                                ..onEnd = ((_) => onMove(.zero, true));
                            }),
                      },
                      child: MouseRegion(
                        cursor: SystemMouseCursors.move,
                        child: Padding(
                          padding: const .fromLTRB(12, 10, 12, 10),
                          child: Row(
                            spacing: 8,
                            children: [
                              Icon(
                                Icons.school_outlined,
                                size: 18,
                                color: colors.primary,
                              ),
                              Text(
                                ArdoiseHall.instance.teacher,
                                style: theme.textTheme.labelLarge!.copyWith(
                                  color: colors.primary,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                  IconButton(
                    onPressed: onClose,
                    tooltip: 'Retirer de la page',
                    icon: const Icon(Icons.close_rounded, size: 18),
                  ),
                ],
              ),
              IgnorePointer(
                child: Padding(
                  padding: const .fromLTRB(14, 0, 14, 14),
                  child: LightMarkdown(text),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Takes the pointer at once, before the page scrolls or the pen draws.
class _GripRecognizer extends PanGestureRecognizer {
  @override
  void addAllowedPointer(PointerDownEvent event) {
    super.addAllowedPointer(event);
    resolve(.accepted);
  }
}
