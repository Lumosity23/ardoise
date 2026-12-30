import 'package:flutter/material.dart';
import 'package:saber/atlas/accueil/accueil.dart';
import 'package:saber/atlas/accueil/french_dates.dart';
import 'package:saber/atlas/hall/ardoise_hall.dart';
import 'package:saber/components/settings/settings_group.dart';
import 'package:saber/components/settings/settings_hour.dart';

/// The calendars the home page reads, and what Claude prepares each morning.
class AgendasPage extends StatefulWidget {
  const new({super.key});

  @override
  State<AgendasPage> createState() => _AgendasPageState();
}

class _AgendasPageState extends State<AgendasPage> {
  static const _kinds = {
    'cours': 'Cours',
    'perso': 'Personnel',
    'anniversaires': 'Anniversaires',
  };

  final _accueil = Accueil.instance;
  bool get _hasServer => ArdoiseHall.instance.hasWholeServer;
  final _name = TextEditingController();
  final _link = TextEditingController();
  var _kind = 'cours';
  var _isBusy = false;

  String? _message;

  @override
  void initState() {
    super.initState();
    _accueil.refresh();
  }

  @override
  void dispose() {
    _name.dispose();
    _link.dispose();
    super.dispose();
  }

  Future<void> _do(Future<void> Function() what, [String? done]) async {
    setState(() {
      _isBusy = true;
      _message = null;
    });
    String? message = done;
    try {
      await what();
    } on ArdoiseException catch (e) {
      message = e.message;
    }
    if (mounted) {
      setState(() {
        _isBusy = false;
        _message = message;
      });
    }
  }

  Future<void> _add() => _do(() async {
    await _accueil.addCalendar(_name.text, _link.text, _kind);
    _name.clear();
    _link.clear();
  }, 'Agenda ajouté.');

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Agendas')),
    body: ListenableBuilder(
      listenable: _accueil,
      builder: (context, _) => SettingsList(
        children: [
          if (_accueil.calendars.isNotEmpty)
            SettingsGroup(
              title: 'Tes agendas',
              children: [
                for (final calendar in _accueil.calendars) _calendar(calendar),
              ],
            ),
          _adding(),
          if (_hasServer) _mornings(),
        ],
      ),
    ),
  );

  Widget _calendar(CalendarSource calendar) => ListTile(
    leading: Icon(switch (calendar.kind) {
      'cours' => Icons.school_outlined,
      'anniversaires' => Icons.cake_outlined,
      _ => Icons.event_outlined,
    }),
    title: Text(calendar.name),
    subtitle: Text(
      calendar.problem ??
          '${_kinds[calendar.kind]} · ${calendar.host} · '
              '${calendar.count} évènements',
    ),
    trailing: IconButton(
      tooltip: 'Retirer',
      onPressed: _isBusy
          ? null
          : () => _do(() => _accueil.removeCalendar(calendar.id)),
      icon: const Icon(Icons.close),
    ),
  );

  Widget _adding() => SettingsGroup(
    title: 'Ajouter un agenda',
    note:
        'Le lien reste sur '
        '${_hasServer
            ? 'ton serveur'
            : ArdoiseHall.instance.shares(.calendars)
            ? 'ton PC, qui le lit pour tous tes appareils'
            : 'cet appareil'}.',
    children: [
      Padding(
        padding: const .fromLTRB(16, 12, 16, 12),
        child: Column(
          crossAxisAlignment: .stretch,
          spacing: 12,
          children: [
            const Text('Colle le lien iCal de ton horaire.'),
            TextField(
              controller: _link,
              keyboardType: .url,
              autocorrect: false,
              decoration: const InputDecoration(labelText: 'Lien iCal'),
            ),
            TextField(
              controller: _name,
              decoration: const InputDecoration(labelText: 'Nom'),
            ),
            SegmentedButton(
              // the words need the room on a phone
              showSelectedIcon: false,
              segments: [
                for (final MapEntry(:key, :value) in _kinds.entries)
                  ButtonSegment(
                    value: key,
                    label: FittedBox(
                      fit: .scaleDown,
                      child: Text(value, softWrap: false),
                    ),
                  ),
              ],
              selected: {_kind},
              onSelectionChanged: (kinds) =>
                  setState(() => _kind = kinds.single),
            ),
            FilledButton(
              onPressed: _isBusy ? null : _add,
              child: const Text('Ajouter'),
            ),
            if (_isBusy) const LinearProgressIndicator(),
            if (_message case final message?) Text(message),
          ],
        ),
      ),
      const _WhereToFind(),
    ],
  );

  Widget _mornings() => SettingsGroup(
    title: 'Chaque matin',
    note: 'Cela utilise un peu de ton abonnement Claude.',
    children: [
      SwitchListTile(
        secondary: const Icon(Icons.wb_twilight),
        title: const Text('Claude prépare ma journée'),
        subtitle: const Text(
          'Il lit tes agendas, ta liste et tes pensées avec un #sujet, puis '
          'met l’accueil et les roadbooks à jour.',
        ),
        value: _accueil.morning.isActive,
        onChanged: _isBusy
            ? null
            : (isActive) => _do(
                () => _accueil.setMorning(
                  isActive: isActive,
                  hour: _accueil.morning.hour,
                ),
              ),
      ),
      SettingsHour(
        icon: Icons.schedule,
        title: (hour) => 'À $hour h',
        hour: _accueil.morning.hour,
        min: 4,
        max: 11,
        onChanged: _isBusy
            ? null
            : (hour) => _do(
                () => _accueil.setMorning(
                  isActive: _accueil.morning.isActive,
                  hour: hour,
                ),
              ),
      ),
      ListTile(
        enabled: !_isBusy,
        leading: const Icon(Icons.play_arrow_outlined),
        title: const Text('Préparer maintenant'),
        subtitle: switch (_accueil.morning.last) {
          null => null,
          final last => Text(
            'Dernière fois : ${inDays(last, DateTime.now())} à '
            '${clockTime(last)}',
          ),
        },
        onTap: () => _do(
          _accueil.prepareNow,
          'C’est lancé. L’accueil change dans quelques minutes.',
        ),
      ),
    ],
  );
}

/// Every service hides its link somewhere else.
class const _WhereToFind() extends StatelessWidget {
  static const _places = {
    'L’horaire de ton école':
        'Sur le site de l’horaire, cherche « Exporter », « S’abonner » ou '
        '« iCal », puis copie le lien.',
    'Google Agenda':
        'Sur un ordinateur : Paramètres, choisis l’agenda, puis « Adresse '
        'secrète au format iCal ».',
    'Outlook':
        'Sur outlook.com : Paramètres, Calendrier, « Calendriers partagés », '
        'publie le calendrier, puis copie le lien ICS.',
    'iCloud':
        'Dans Calendrier, partage l’agenda, coche « Calendrier public », puis '
        'copie le lien.',
  };

  @override
  Widget build(BuildContext context) => ExpansionTile(
    leading: const Icon(Icons.help_outline),
    childrenPadding: const .only(bottom: 8),
    shape: const Border(),
    title: const Text('Où trouver ce lien ?'),
    children: [
      for (final MapEntry(:key, :value) in _places.entries)
        ListTile(title: Text(key), subtitle: Text(value)),
    ],
  );
}
