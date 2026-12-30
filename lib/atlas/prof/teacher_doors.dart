import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:saber/atlas/harness/provider.dart';

/// Which way the user goes to get a teacher.
enum TeacherDoor { chatGpt, claude, key }

/// The ways to a teacher: a subscription they already have, or a key. Nothing
/// else to read before one is chosen.
class const TeacherDoors({
  super.key,
  required final ValueChanged<TeacherDoor>? onOpen,
}) extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final colors = ColorScheme.of(context), styles = TextTheme.of(context);
    final quiet = styles.bodyMedium?.copyWith(color: colors.onSurfaceVariant);
    final open = onOpen;
    VoidCallback? to(TeacherDoor door) =>
        open == null ? null : () => open(door);
    return Column(
      crossAxisAlignment: .stretch,
      children: [
        Text('Avec un abonnement que tu as déjà', style: quiet),
        const SizedBox(height: 12),
        if (Provider.here.any((provider) => provider.access == .chatGpt)) ...[
          ChatGptButton(onPressed: to(.chatGpt)),
          const SizedBox(height: 12),
        ],
        ClaudeButton(onPressed: to(.claude)),
        Padding(
          padding: const .symmetric(vertical: 20),
          child: Row(
            spacing: 14,
            children: [
              const Expanded(child: Divider()),
              Text('ou', style: quiet),
              const Expanded(child: Divider()),
            ],
          ),
        ),
        TextButton.icon(
          onPressed: to(.key),
          style: TextButton.styleFrom(
            minimumSize: const Size.fromHeight(48),
            foregroundColor: colors.onSurface,
          ),
          icon: const Icon(Icons.key_outlined, size: 20),
          label: const Text('J’ai une clé d’API'),
        ),
        const SizedBox(height: 20),
        Text(
          'Ce que tu envoies au tableau, et les pages du cours que le prof '
          'lit, partent chez l’IA que tu choisis. Ardoise ne voit jamais ton '
          'mot de passe.\n\n'
          'Le prof peut se tromper : vérifie ce qui compte.',
          textAlign: .center,
          style: quiet,
        ),
      ],
    );
  }
}

const _height = Size.fromHeight(56);
const _shape = RoundedRectangleBorder(borderRadius: .all(.circular(14)));
const _label = TextStyle(fontSize: 17, fontWeight: .w600);

/// The button OpenAI asks for, with its own logo: black, or white in the dark
/// (https://developers.openai.com/siwc/website). The logo is their file, and
/// isn't redrawn nor recoloured.
class const ChatGptButton({
  super.key,
  required final VoidCallback? onPressed,
  final String label = 'Continuer avec ChatGPT',
}) extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final isDark = Theme.brightnessOf(context) == .dark;
    final back = isDark ? Colors.white : Colors.black;
    final front = isDark ? Colors.black : Colors.white;
    return FilledButton(
      onPressed: onPressed,
      style: FilledButton.styleFrom(
        backgroundColor: back,
        foregroundColor: front,
        disabledBackgroundColor: back.withValues(alpha: .5),
        disabledForegroundColor: front,
        minimumSize: _height,
        shape: _shape,
      ),
      child: _Inside(ChatGptLogo(isWhite: !isDark), label),
    );
  }
}

class const ChatGptLogo({
  super.key,
  final bool? isWhite,
  final double size = 24,
}) extends StatelessWidget {
  @override
  Widget build(BuildContext context) => SvgPicture.asset(
    (isWhite ?? Theme.brightnessOf(context) == .dark)
        ? 'assets/images/chatgpt-logo-white.svg'
        : 'assets/images/chatgpt-logo-black.svg',
    width: size,
    height: size,
    excludeFromSemantics: true,
  );
}

/// As large as the other one. A button says « Claude Agent », as Anthropic asks
/// (https://code.claude.com/docs/en/agent-sdk/overview#branding-guidelines);
/// that the app runs Claude Code can be said in plain text
/// (https://code.claude.com/docs/en/legal-and-compliance). No logo of theirs,
/// nor anything that looks like it.
class const ClaudeButton({super.key, required final VoidCallback? onPressed})
    extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final colors = ColorScheme.of(context);
    return OutlinedButton(
      onPressed: onPressed,
      style: OutlinedButton.styleFrom(
        backgroundColor: colors.surfaceContainer,
        foregroundColor: colors.onSurface,
        minimumSize: _height,
        shape: _shape,
        side: BorderSide(color: colors.outline, width: 1.5),
      ),
      child: const _Inside(
        Icon(Icons.terminal, size: 24),
        'Continuer avec Claude Agent',
      ),
    );
  }
}

/// The marks are one under the other, whatever the length of the words.
class const _Inside(final Widget mark, final String label)
    extends StatelessWidget {
  @override
  Widget build(BuildContext context) => Row(
    mainAxisAlignment: .center,
    spacing: 12,
    children: [
      mark,
      Flexible(
        child: ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 224),
          child: Text(label, maxLines: 1, overflow: .ellipsis, style: _label),
        ),
      ),
    ],
  );
}
