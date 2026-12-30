import 'package:flutter/material.dart';
import 'package:saber/atlas/accueil/accueil.dart';
import 'package:saber/atlas/accueil/french_dates.dart';
import 'package:saber/atlas/rappels/rappel.dart';
import 'package:saber/atlas/rappels/rappels.dart';
import 'package:saber/atlas/ui/paper.dart';
import 'package:saber/components/settings/settings_group.dart';
import 'package:saber/components/settings/settings_hour.dart';

/// What the phone reminds the user of, and when.
class RappelsPage extends StatefulWidget {
  const new({super.key});

  @override
  State<RappelsPage> createState() => _RappelsPageState();
}

class _RappelsPageState extends State<RappelsPage> {
  final _rappels = Rappels.instance;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Rappels')),
    body: ListenableBuilder(
      listenable: Listenable.merge([_rappels, Accueil.instance]),
      builder: (context, _) => _rappels.canRemind
          ? SettingsList(children: _settings(context))
          : const PaperMessage(
              icon: Icons.notifications_outlined,
              text:
                  'Les rappels sonnent sur ton téléphone.\n\n'
                  'Ils se règlent là-bas : Paramètres, puis Rappels.',
            ),
    ),
  );

  List<Widget> _settings(BuildContext context) {
    final isActive = _rappels.isActive;
    return [
      SettingsGroup(
        children: [
          SwitchListTile(
            secondary: const Icon(Icons.notifications_outlined),
            title: const Text('Me rappeler sur cet appareil'),
            subtitle: const Text(
              'Un seul message le soir, si quelque chose est prévu et que tu '
              'n’as pas ouvert l’app.',
            ),
            value: isActive,
            onChanged: (isActive) => _rappels.isActive = isActive,
          ),
          if (isActive && _rappels.isAllowed == false)
            Padding(
              padding: const .fromLTRB(16, 4, 16, 12),
              child: Text(
                'Android bloque les notifications d’Ardoise. Autorise-les dans '
                'les réglages du téléphone.',
                style: TextStyle(color: ColorScheme.of(context).error),
              ),
            ),
          if (isActive)
            SettingsHour(
              icon: Icons.schedule,
              title: (hour) => 'Vers $hour h',
              subtitle: (hour) =>
                  'Ouvrir l’app après ${hour - 2} h annule le message du soir.',
              hour: _rappels.hour,
              min: 17,
              max: 22,
              onChanged: (hour) => _rappels.hour = hour,
            ),
        ],
      ),
      if (isActive) ...[
        SettingsGroup(
          title: 'Ce qu’il te rappelle',
          children: [
            for (final kind in RappelKind.values)
              SwitchListTile(
                title: Text(kind.label),
                value: _rappels.kinds.contains(kind),
                onChanged: (isOn) => _rappels.turn(kind, isOn: isOn),
              ),
          ],
        ),
        SettingsGroup(
          title: 'Prochain message',
          children: [
            if (_rappels.next case final next?)
              ListTile(
                leading: const Icon(Icons.sms_outlined),
                title: Text(next.title),
                subtitle: Text(
                  '${next.body}\n\n${shortDay(next.at)}, vers '
                  '${next.at.hour} h',
                ),
              )
            else
              const ListTile(
                leading: Icon(Icons.bedtime_outlined),
                title: Text('Rien de prévu'),
                subtitle: Text('Pour les 30 prochains jours'),
              ),
            ListTile(
              leading: const Icon(Icons.play_arrow_outlined),
              title: const Text('Essayer maintenant'),
              onTap: _rappels.tryOut,
            ),
          ],
        ),
      ],
    ];
  }
}
