import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_timezone/flutter_timezone.dart';
import 'package:timezone/timezone.dart';

import 'reminder_background.dart';

/// What the phone lets one kind of reminder do.
typedef ReminderAccess = ({
  /// Whether reminders may show at all.
  bool allowed,

  /// Whether they may come at the exact minute. Without it, Android decides
  /// when, and can be more than an hour late.
  bool exact,
});

/// What all kinds of reminders share: the notification plugin, which can be
/// started only once, and the app's own Android code beside it. Only the files
/// in this folder use it.
class PhoneNotifications {
  const PhoneNotifications._();
  static const instance = PhoneNotifications._();

  /// The app's own Android code, in ReminderAlarms.kt.
  static const _alarms = MethodChannel('com.sapieonic.everybit/reminders');

  // Shared, because the plugin keeps only the last listener.
  static final _taps = StreamController<String?>.broadcast();
  static Future<AndroidFlutterLocalNotificationsPlugin>? _ready;

  Future<AndroidFlutterLocalNotificationsPlugin> get plugin async {
    try {
      return await (_ready ??= _start());
    } catch (_) {
      // So that "Try again" really does.
      _ready = null;
      rethrow;
    }
  }

  static Future<AndroidFlutterLocalNotificationsPlugin> _start() async {
    final plugin = AndroidFlutterLocalNotificationsPlugin();
    await plugin.initialize(
      settings: const AndroidInitializationSettings('ic_reminder'),
      onDidReceiveNotificationResponse: (r) => _taps.add(r.payload),
      onDidReceiveBackgroundNotificationResponse: onReminderButton,
    );
    return plugin;
  }

  /// What the phone lets the reminders of [channelId] do. Each kind can also be
  /// turned off by itself in the phone's settings.
  Future<ReminderAccess> access(String channelId) async {
    final plugin = await this.plugin;
    final on = await plugin.areNotificationsEnabled() ?? false;
    final channels = await plugin.getNotificationChannels() ?? const [];
    final off = channels.any(
      (c) => c.id == channelId && c.importance == Importance.none,
    );
    return (
      allowed: on && !off,
      exact: await plugin.canScheduleExactNotifications() ?? false,
    );
  }

  Future<String> timeZone() async =>
      (await FlutterTimezone.getLocalTimezone()).identifier;

  /// Asks the app's own Android code. Null where there is only the plugin:
  /// behind a reminder's button, and behind a tap on the widget.
  Future<T?> ask<T>(String what) async {
    try {
      return await _alarms.invokeMethod<T>(what);
    } on MissingPluginException {
      return null;
    }
  }

  /// When each reminder comes next, by its number. The plugin knows but doesn't
  /// tell.
  Future<Map<int, DateTime>> setFor() async {
    final all = await ask<Map<Object?, Object?>>('setFor');
    return {
      for (final MapEntry(key: id, value: wall) in (all ?? {}).entries)
        // Marked as UTC only because all clock times in the app are.
        id! as int: ?DateTime.tryParse('${wall}Z'),
    };
  }

  /// What Android kept with each reminder you tap, of any kind. The one that
  /// started the app comes first.
  Stream<String?> get taps async* {
    final start = await (await plugin).getNotificationAppLaunchDetails();
    if (start?.didNotificationLaunchApp ?? false) {
      yield start!.notificationResponse?.payload;
    }
    yield* _taps.stream;
  }
}

/// Carries a clock time and the name of the phone's zone to Android, which
/// turns them into a moment itself, each time anew. That is how 09:00 stays
/// 09:00 when the clocks change. Looking the zone up in the timezone package
/// would add a second list of zones, which may not know the phone's.
///
/// The offset is not used there. It is the one where a clock time comes last
/// in the world, so that the plugin never takes a coming reminder for a past
/// one.
TZDateTime carryTo(String zone, DateTime wall) => TZDateTime(
  Location(zone, const [], const [], const [
    TimeZone(Duration(hours: -12), isDst: false, abbreviation: '-12'),
  ]),
  wall.year,
  wall.month,
  wall.day,
  wall.hour,
  wall.minute,
);
