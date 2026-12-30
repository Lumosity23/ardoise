import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:saber/atlas/hall/ardoise_hall.dart';
import 'package:saber/data/routes.dart';

/// Says whether the teacher is ready to work, and leads to where they are; or
/// to the page that calls them.
class PresencePill extends StatefulWidget {
  const new({super.key, this.hidesAbsence = false});

  /// Whether to say nothing when they aren't there.
  final bool hidesAbsence;

  static const interval = Duration(seconds: 8);

  @override
  State<PresencePill> createState() => _PresencePillState();
}

class _PresencePillState extends State<PresencePill> {
  ArdoisePresence? _presence;
  Timer? _timer;
  late final _lifecycle = AppLifecycleListener(
    onHide: () => _timer?.cancel(),
    onShow: _start,
  );
  var _asking = false;

  @override
  void initState() {
    super.initState();
    _lifecycle; // starts listening
    _start();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _lifecycle.dispose();
    super.dispose();
  }

  void _start() {
    _timer?.cancel();
    _timer = Timer.periodic(PresencePill.interval, (_) {
      // Another page may be on top of this one.
      if (ModalRoute.of(context)?.isCurrent != false) _ask();
    });
    unawaited(_ask());
  }

  Future<void> _ask() async {
    if (_asking) return;
    _asking = true;
    final presence = await ArdoiseHall.instance.presence();
    _asking = false;
    if (mounted) setState(() => _presence = presence);
  }

  void _go(ArdoisePresence presence) => context.push(
    presence.state == .away
        ? RoutePaths.claude
        : RoutePaths.board(presence.boardId),
  );

  @override
  Widget build(BuildContext context) {
    final presence = _presence;
    if (presence == null || widget.hidesAbsence && presence.state == .away) {
      return const SizedBox.shrink();
    }
    final colors = ColorScheme.of(context);
    final text = TextTheme.of(context);
    final dark = colors.brightness == .dark;
    return Align(
      alignment: AlignmentDirectional.centerStart,
      child: Padding(
        padding: const .fromLTRB(12, 0, 12, 12),
        child: Material(
          color: colors.surfaceContainer,
          shape: StadiumBorder(side: BorderSide(color: colors.outlineVariant)),
          clipBehavior: .antiAlias,
          child: InkWell(
            onTap: () => _go(presence),
            child: Padding(
              padding: const .symmetric(horizontal: 16, vertical: 12),
              child: Row(
                mainAxisSize: .min,
                spacing: 10,
                children: [
                  DecoratedBox(
                    decoration: BoxDecoration(
                      shape: .circle,
                      color: switch (presence.state) {
                        .ready =>
                          dark
                              ? const Color(0xFF6BCB85)
                              : const Color(0xFF2B8A45),
                        .working => colors.primary,
                        .away => colors.outline,
                      },
                    ),
                    child: const SizedBox.square(dimension: 10),
                  ),
                  Flexible(
                    child: Text.rich(
                      TextSpan(
                        text: presence.label,
                        style: text.titleSmall,
                        children: [
                          TextSpan(
                            text: '  ${presence.detail}',
                            style: text.bodyMedium?.copyWith(
                              color: colors.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                      maxLines: 1,
                      overflow: .ellipsis,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
