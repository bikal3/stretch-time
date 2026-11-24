import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/timezone.dart' as tz;

import 'app_state.dart';
import 'workout.dart';

/// Daily "time to stretch" notification, phones only. The Android workout
/// countdown notification is at the end of this file.
final remindersSupported =
    !kIsWeb &&
    (defaultTargetPlatform == TargetPlatform.android ||
        defaultTargetPlatform == TargetPlatform.iOS);

final _plugin = FlutterLocalNotificationsPlugin();
Future<void>? _ready;
Future<void> _queue = Future.value();

Future<void> _init() => _ready ??= _plugin.initialize(
  settings: const InitializationSettings(
    android: AndroidInitializationSettings('ic_stat_reminder'),
    // Asked for when the reminder is switched on, not at launch.
    iOS: DarwinInitializationSettings(
      requestAlertPermission: false,
      requestBadgePermission: false,
      requestSoundPermission: false,
    ),
  ),
);

/// Shows the system permission prompt if needed. False if denied.
Future<bool> requestReminderPermission() async {
  try {
    await _init();
    final granted = defaultTargetPlatform == TargetPlatform.android
        ? await _plugin
              .resolvePlatformSpecificImplementation<
                AndroidFlutterLocalNotificationsPlugin
              >()
              ?.requestNotificationsPermission()
        : await _plugin
              .resolvePlatformSpecificImplementation<
                IOSFlutterLocalNotificationsPlugin
              >()
              ?.requestPermissions(alert: true, sound: true);
    return granted ?? false;
  } catch (e) {
    debugPrint('reminder permission: $e');
    return false;
  }
}

/// Replaces all pending reminders to match [s] and today's [log].
/// Queued, so a quick off/on can't interleave.
Future<void> syncReminder(Settings s, Map<String, int> log) =>
    _queue = _queue.then((_) => _sync(s, log));

// ponytail: 30 one-shots, re-armed on every app start, so reminders stop
// after 30 days without opening the app. A repeating notification can't skip
// today on iOS; move to background refresh if that ceiling ever matters.
Future<void> _sync(Settings s, Map<String, int> log) async {
  if (!remindersSupported) return;
  try {
    await _init();
    await _plugin.cancelAll();
    if (!s.reminder) return;
    final now = DateTime.now();
    final first = nextReminder(
      now,
      s.reminderMins,
      log.containsKey(dayKey(now)),
    );
    for (var i = 0; i < 30; i++) {
      final at = DateTime(
        first.year,
        first.month,
        first.day + i,
        first.hour,
        first.minute,
      );
      await _plugin.zonedSchedule(
        id: i,
        title: 'Time to stretch',
        body: 'Keep your streak going',
        // An absolute instant, so the device's time zone name isn't needed.
        scheduledDate: tz.TZDateTime.from(at, tz.UTC),
        notificationDetails: const NotificationDetails(
          android: AndroidNotificationDetails('reminder', 'Daily reminder'),
        ),
        androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
      );
    }
  } catch (e) {
    // A reminder that can't be scheduled must never break a workout.
    debugPrint('reminder: $e');
  }
}

final isAndroid = !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

/// Not 0 (the plugin forbids it for a service) nor a reminder id (0-29).
const _timerId = 100;
var _timerShown = false;

/// Android: an ongoing countdown notification while a workout runs. The
/// first call starts a foreground service with it, which keeps the app, and
/// so its voice and beep cues, running with the screen off. Later calls
/// update it. [endMs] null (paused) shows no countdown.
Future<void> showTimerNotification(String title, String body, int? endMs) =>
    _queue = _queue.then((_) async {
      if (!isAndroid) return;
      try {
        await _init();
        final details = AndroidNotificationDetails(
          'timer',
          'Workout timer',
          channelDescription: 'The countdown while a workout runs',
          importance: Importance.low,
          priority: Priority.low,
          ongoing: true,
          onlyAlertOnce: true,
          playSound: false,
          enableVibration: false,
          showWhen: endMs != null,
          when: endMs,
          usesChronometer: endMs != null,
          chronometerCountDown: true,
        );
        if (_timerShown) {
          await _plugin.show(
            id: _timerId,
            title: title,
            body: body,
            notificationDetails: NotificationDetails(android: details),
          );
          return;
        }
        await _plugin
            .resolvePlatformSpecificImplementation<
              AndroidFlutterLocalNotificationsPlugin
            >()
            ?.startForegroundService(
              id: _timerId,
              title: title,
              body: body,
              notificationDetails: details,
              startType: AndroidServiceStartType.startNotSticky,
              foregroundServiceTypes: {
                AndroidServiceForegroundType.foregroundServiceTypeMediaPlayback,
              },
            );
        _timerShown = true;
      } catch (e) {
        debugPrint('timer notification: $e');
      }
    });

Future<void> endTimerNotification() => _queue = _queue.then((_) async {
  if (!_timerShown) return;
  _timerShown = false;
  try {
    await _plugin
        .resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin
        >()
        ?.stopForegroundService();
  } catch (e) {
    debugPrint('timer notification: $e');
  }
});
