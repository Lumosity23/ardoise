import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:saber/atlas/rappels/rappel.dart';
import 'package:timezone/timezone.dart' as tz;

/// What shows messages, even when the app is closed.
abstract class Bell {
  const new();

  /// Must be called before anything else. [onTap] gets the day of a message
  /// that is touched while the app runs.
  Future<void> prepare([void Function(DateTime day)? onTap]);

  /// The day of the message that opened the app, if one did.
  Future<DateTime?> openedBy();

  /// Asks the user, at most once or twice: then the system says no by itself.
  Future<bool> askToRing();
  Future<bool> canRing();

  /// Shows [rappel] at its time, or now if it's past. It replaces [id].
  Future<void> ring(int id, Rappel rappel);

  /// Also takes it off the screen if it was shown.
  Future<void> cancel(int id);
}

/// Android keeps the messages and shows them by itself, without a network and
/// without any other service.
class AndroidBell extends Bell {
  static final _plugin = FlutterLocalNotificationsPlugin();

  AndroidFlutterLocalNotificationsPlugin? get _android =>
      _plugin.resolvePlatformSpecificImplementation();

  static DateTime? _day(NotificationResponse? response) =>
      DateTime.tryParse(response?.payload ?? '');

  @override
  Future<void> prepare([void Function(DateTime day)? onTap]) =>
      _plugin.initialize(
        settings: const InitializationSettings(
          android: AndroidInitializationSettings('ic_rappel'),
        ),
        onDidReceiveNotificationResponse: (response) {
          if (_day(response) case final day?) onTap?.call(day);
        },
      );

  @override
  Future<DateTime?> openedBy() async {
    final details = await _plugin.getNotificationAppLaunchDetails();
    if (details == null || !details.didNotificationLaunchApp) return null;
    return _day(details.notificationResponse);
  }

  @override
  Future<bool> askToRing() async =>
      await _android?.requestNotificationsPermission() ?? false;

  @override
  Future<bool> canRing() async =>
      await _android?.areNotificationsEnabled() ?? false;

  @override
  Future<void> ring(int id, Rappel rappel) async {
    final details = NotificationDetails(
      android: AndroidNotificationDetails(
        'rappels',
        'Rappels',
        channelDescription: 'Ce qui est prévu, le soir d’avant',
        // all the lines, once unfolded
        styleInformation: BigTextStyleInformation(rappel.body),
      ),
    );
    final payload = rappel.day.toIso8601String();
    if (!rappel.at.isAfter(DateTime.now())) {
      return _plugin.show(
        id: id,
        title: rappel.title,
        body: rappel.body,
        notificationDetails: details,
        payload: payload,
      );
    }
    await _plugin.zonedSchedule(
      id: id,
      title: rappel.title,
      body: rappel.body,
      // Dart already knows which instant it is here
      scheduledDate: tz.TZDateTime.from(rappel.at, tz.UTC),
      notificationDetails: details,
      payload: payload,
      // to the minute would need one more permission
      androidScheduleMode: .inexactAllowWhileIdle,
    );
  }

  @override
  Future<void> cancel(int id) => _plugin.cancel(id: id);
}
