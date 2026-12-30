import 'package:flutter/material.dart';

class SettingsButton extends StatelessWidget {
  const new({
    super.key,
    required this.title,
    this.subtitle,
    required this.icon,
    required this.onPressed,
  });

  final String title;
  final String? subtitle;
  final IconData icon;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onPressed,
      child: ListTile(
        contentPadding: const .symmetric(vertical: 4, horizontal: 16),
        leading: AnimatedSwitcher(
          duration: const Duration(milliseconds: 100),
          child: Icon(icon, key: ValueKey(icon)),
        ),
        trailing: const Icon(Icons.chevron_right),
        title: Text(title, style: const TextStyle(fontSize: 17)),
        subtitle: switch (subtitle) {
          null => null,
          final text => Text(text, style: const TextStyle(fontSize: 14)),
        },
      ),
    );
  }
}
