const _days = ['lun.', 'mar.', 'mer.', 'jeu.', 'ven.', 'sam.', 'dim.'];
const _months = [
  'janv.', 'févr.', 'mars', 'avr.', 'mai', 'juin', //
  'juil.', 'août', 'sept.', 'oct.', 'nov.', 'déc.',
];

const _dayNames = [
  'Lundi', 'Mardi', 'Mercredi', 'Jeudi', 'Vendredi', 'Samedi', 'Dimanche', //
];
const _monthNames = [
  'janvier', 'février', 'mars', 'avril', 'mai', 'juin', //
  'juillet', 'août', 'septembre', 'octobre', 'novembre', 'décembre',
];

/// `Mardi 8`
String dayName(DateTime time) => '${_dayNames[time.weekday - 1]} ${time.day}';

/// `décembre`
String monthName(DateTime time) => _monthNames[time.month - 1];

DateTime dayOf(DateTime time) => DateTime(time.year, time.month, time.day);

/// Whole days from [now] to [time], whatever the hours and clock changes.
int daysUntil(DateTime time, DateTime now) => DateTime.utc(
  time.year,
  time.month,
  time.day,
).difference(DateTime.utc(now.year, now.month, now.day)).inDays;

/// `jeu. 7 janv.`
String shortDay(DateTime time) =>
    '${_days[time.weekday - 1]} ${time.day} ${_months[time.month - 1]}';

/// `aujourd’hui`, `demain`, `dans 5 jours`
String inDays(DateTime time, DateTime now) => switch (daysUntil(time, now)) {
  0 => 'aujourd’hui',
  1 => 'demain',
  -1 => 'hier',
  final days when days < 0 => 'il y a ${-days} jours',
  final days => 'dans $days jours',
};

/// `13:30`
String clockTime(DateTime time) =>
    '${time.hour}:${'${time.minute}'.padLeft(2, '0')}';

/// `2 h 05` or `45 min`
String duration(Duration time) => time.inHours == 0
    ? '${time.inMinutes} min'
    : '${time.inHours} h ${'${time.inMinutes % 60}'.padLeft(2, '0')}';

/// How the home page says hello.
String greeting(DateTime now) => switch (now.hour) {
  < 5 => 'Bonne nuit',
  < 18 => 'Bonjour',
  _ => 'Bonsoir',
};
