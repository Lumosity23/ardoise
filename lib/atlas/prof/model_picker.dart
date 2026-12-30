import 'package:flutter/material.dart';
import 'package:saber/atlas/hall/ardoise_hall.dart';
import 'package:saber/data/prefs.dart';

/// Asks which model to use; the older versions are folded away.
Future<ClaudeModel?> pickClaudeModel(
  BuildContext context, {
  required String title,
  required String subtitle,
  String? selected,
}) {
  final models = ArdoiseHall.instance.claudeModels();
  return showModalBottomSheet<ClaudeModel>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (context) => SafeArea(
      child: FutureBuilder(
        future: models,
        builder: (context, snapshot) {
          final all = snapshot.data;
          final older = [...?all?.where((model) => model.isOlder)];
          Widget tile(ClaudeModel model) => ListTile(
            leading: Icon(switch (model.name.toLowerCase().split(' ').first) {
              'haiku' => Icons.bolt_outlined,
              'sonnet' => Icons.balance_outlined,
              'opus' => Icons.psychology_outlined,
              _ => Icons.auto_awesome_outlined,
            }),
            title: Text(model.name),
            subtitle: Text(model.use),
            trailing: model.id == selected ? const Icon(Icons.check) : null,
            onTap: () => Navigator.pop(context, model),
          );
          return ListView(
            shrinkWrap: true,
            children: [
              ListTile(
                title: Text(title, style: TextTheme.of(context).titleLarge),
                subtitle: Text(subtitle),
              ),
              if (all == null)
                const LinearProgressIndicator()
              else
                for (final model in all)
                  if (!model.isOlder) tile(model),
              if (older.isNotEmpty)
                ExpansionTile(
                  leading: const Icon(Icons.history),
                  title: const Text('Versions d’avant'),
                  initiallyExpanded: older.any((m) => m.id == selected),
                  children: [for (final model in older) tile(model)],
                ),
              const SizedBox(height: 8),
            ],
          );
        },
      ),
    ),
  );
}

/// Chooses who answers a `?` written in a note.
class QuestionModelSetting extends StatefulWidget {
  const new({super.key});

  @override
  State<QuestionModelSetting> createState() => _QuestionModelSettingState();
}

class _QuestionModelSettingState extends State<QuestionModelSetting> {
  var _models = ClaudeModel.basics;

  @override
  void initState() {
    super.initState();
    if (ArdoiseHall.instance.isPaired) _load();
  }

  Future<void> _load() async {
    final models = await ArdoiseHall.instance.claudeModels();
    if (mounted) setState(() => _models = models);
  }

  Future<void> _choose() async {
    final model = await pickClaudeModel(
      context,
      title: 'Qui répond à tes « ? »',
      subtitle: 'Les questions écrites dans tes notes.',
      selected: stows.atlasQuestionModel.value,
    );
    if (model != null) stows.atlasQuestionModel.value = model.id;
    await _load();
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: stows.atlasQuestionModel,
    builder: (context, id, _) => ListTile(
      contentPadding: const .symmetric(vertical: 4, horizontal: 16),
      leading: const Icon(Icons.help_outline),
      title: const Text('Qui répond à tes « ? »'),
      subtitle: const Text('Les questions écrites dans tes notes'),
      trailing: Text(
        [
              for (final model in _models)
                if (model.id == id) model.name,
            ].firstOrNull ??
            id,
        style: TextTheme.of(context).bodyLarge,
      ),
      onTap: _choose,
    ),
  );
}
