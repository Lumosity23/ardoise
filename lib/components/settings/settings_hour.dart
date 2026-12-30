import 'dart:async';

import 'package:flutter/material.dart';

/// An hour of the day, said as it is being chosen.
class SettingsHour extends StatefulWidget {
  const new({
    super.key,
    required this.icon,
    required this.title,
    this.subtitle,
    required this.hour,
    required this.min,
    required this.max,
    required this.onChanged,
  });

  final IconData icon;
  final String Function(int hour) title;
  final String Function(int hour)? subtitle;
  final int hour, min, max;

  /// Nothing can be chosen without it.
  final FutureOr<void> Function(int hour)? onChanged;

  @override
  State<SettingsHour> createState() => _SettingsHourState();
}

class _SettingsHourState extends State<SettingsHour> {
  /// While the slider moves, and until the choice is kept.
  int? _chosen;

  Future<void> _keep(double hour) async {
    await widget.onChanged?.call(hour.round());
    if (mounted) setState(() => _chosen = null);
  }

  @override
  Widget build(BuildContext context) {
    final hour = _chosen ?? widget.hour;
    return Column(
      crossAxisAlignment: .stretch,
      children: [
        ListTile(
          leading: Icon(widget.icon),
          title: Text(widget.title(hour)),
          subtitle: switch (widget.subtitle) {
            null => null,
            final text => Text(text(hour)),
          },
        ),
        Padding(
          padding: const .symmetric(horizontal: 8),
          child: Slider(
            value: hour.toDouble(),
            min: widget.min.toDouble(),
            max: widget.max.toDouble(),
            divisions: widget.max - widget.min,
            label: '$hour h',
            onChanged: widget.onChanged == null
                ? null
                : (hour) => setState(() => _chosen = hour.round()),
            onChangeEnd: _keep,
          ),
        ),
      ],
    );
  }
}
