import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_timezone/flutter_timezone.dart';
import 'package:timezone/timezone.dart';

import '../domain/reminder_plan.dart';
import 'reminder_background.dart';

/// What the phone lets reminders do.
typedef ReminderAccess = ({
  /// Whether reminders may show at all.
  bool allowed,

  /// Whether they may come at the exact minute. Without it, Android decides
  /// when, and can be more than an hour late.
  bool exact,
});

/// The phone's own reminders. The rest of the app sees only this, so an iPhone
/// version needs no change elsewhere.
abstract interface class Reminders {
  Future<ReminderAccess> access();

  /// Asks to show reminders. Android shows its question at most twice, and
  /// after that refuses without asking.
  Future<void> askToShow();

  /// Opens the phone's notification settings for this app.
  Future<void> openSettings();

  /// Opens the setting that lets reminders come at the exact minute.
  Future<void> askForExact();

  /// The phone's time zone now, such as "Asia/Kolkata".
  Future<String> timeZone();

  /// Whether the phone's clock shows 24 hours, or null where it can't tell.
  Future<bool?> hours24();

  /// Every reminder that is set for later.
  Future<List<ScheduledReminder>> scheduled();

  /// Every reminder on the screen now.
  Future<List<ShownReminder>> shown();

  /// Sets a reminder that next comes at [first] on the wall clock. Replaces
  /// the one with the same [id].
  Future<void> schedule(
    int id,
    Reminder reminder, {
    required DateTime first,
    required String zone,
    required bool exact,
  });

  /// Shows a reminder now, for as long as [stays]. When it is on the screen
  /// already, it only changes, without a sound. What is set for later under
  /// the same [id] stays set.
  Future<void> show(
    int id,
    Reminder reminder, {
    required Duration stays,
    required String zone,
    required bool exact,
  });

  /// Drops a reminder that is set for later. One on the screen stays there.
  Future<void> cancel(int id);

  /// Takes a reminder off the screen, and also drops it for later.
  Future<void> dismiss(ShownReminder shown);

  /// Each reminder whose words you tap, to be listened to once. The one that
  /// started the app comes first. Null when it can't be read.
  Stream<Reminder?> get taps;
}

/// The buttons on a reminder.
const takenButton = 'taken', skipButton = 'skip';

/// What Android keeps with a reminder, and hands back when it is asked for or
/// a button is pressed.
String writeReminder(Reminder r, {required String zone, required bool exact}) =>
    jsonEncode({
      'slot': r.slot,
      'dose': r.dose,
      'hours24': r.hours24,
      'zone': zone,
      'exact': exact,
    });

/// Reads back [writeReminder].
ScheduledReminder readReminder(
  String? payload, {
  required int id,
  String? name,
  DateTime? setFor,
}) {
  Map<Object?, Object?> m;
  try {
    m = jsonDecode(payload!) as Map;
  } catch (_) {
    m = const {};
  }
  final slot = m['slot'];
  return ScheduledReminder(
    id: id,
    reminder: Reminder.parse(
      slot is String ? slot : null,
      name: name ?? '',
      dose: '${m['dose']}',
      // Up to 0.3.2 there was nothing else.
    )?.worded(hours24: m['hours24'] != false),
    zone: '${m['zone']}',
    exact: m['exact'] == true,
    setFor: setFor,
  );
}

/// Reads back a reminder on the screen. Android gives only what it shows, and
/// the dose is the end of that. See [Reminder.text].
Reminder? readShown(String? tag, {String? name, String? text}) {
  final parsed = Reminder.parse(tag);
  if (parsed == null || text == null) return parsed;
  for (final hours24 in [true, false]) {
    final bare = parsed.worded(hours24: hours24);
    if (text.startsWith(bare.text)) {
      return bare.worded(
        name: name ?? '',
        dose: text.substring(bare.text.length),
      );
    }
  }
  return parsed;
}

/// Carries a clock time and the name of the phone's zone to Android, which
/// turns them into a moment itself, each time anew. That is how 09:00 stays
/// 09:00 when the clocks change. Looking the zone up in the timezone package
/// would add a second list of zones, which may not know the phone's.
///
/// The offset is not used there. It is the one where a clock time comes last
/// in the world, so that the plugin never takes a coming reminder for a past
/// one.
Location _carrier(String zone) => Location(zone, const [], const [], const [
  TimeZone(Duration(hours: -12), isDst: false, abbreviation: '-12'),
]);

class PhoneReminders implements Reminders {
  static const _channelId = 'medicines', _channelName = 'Medicine reminders';

  /// The app's own Android code, in ReminderAlarms.kt.
  static const _alarms = MethodChannel('com.sapieonic.everybit/reminders');

  // Shared, because the plugin keeps only the last listener.
  static final _taps = StreamController<Reminder?>.broadcast();
  static Future<AndroidFlutterLocalNotificationsPlugin>? _ready;

  Future<AndroidFlutterLocalNotificationsPlugin> get _plugin async {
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
      onDidReceiveNotificationResponse: (r) => _taps.add(_tapped(r)),
      onDidReceiveBackgroundNotificationResponse: onReminderButton,
    );
    return plugin;
  }

  static Reminder? _tapped(NotificationResponse? r) =>
      readReminder(r?.payload, id: 0).reminder;

  @override
  Future<ReminderAccess> access() async {
    final plugin = await _plugin;
    final on = await plugin.areNotificationsEnabled() ?? false;
    // This kind can also be turned off by itself in the phone's settings.
    final channels = await plugin.getNotificationChannels() ?? const [];
    final off = channels.any(
      (c) => c.id == _channelId && c.importance == Importance.none,
    );
    return (
      allowed: on && !off,
      exact: await plugin.canScheduleExactNotifications() ?? false,
    );
  }

  @override
  Future<void> askToShow() async =>
      (await _plugin).requestNotificationsPermission();

  @override
  Future<void> openSettings() async =>
      (await _plugin).openAppNotificationSettings();

  @override
  Future<void> askForExact() async =>
      (await _plugin).requestExactAlarmsPermission();

  @override
  Future<String> timeZone() async =>
      (await FlutterTimezone.getLocalTimezone()).identifier;

  @override
  Future<bool?> hours24() => _ask('hours24');

  /// Asks the app's own Android code. Null behind a reminder's button, where
  /// there is only the plugin.
  static Future<T?> _ask<T>(String what) async {
    try {
      return await _alarms.invokeMethod<T>(what);
    } on MissingPluginException {
      return null;
    }
  }

  @override
  Future<List<ScheduledReminder>> scheduled() async {
    final pending = await (await _plugin).pendingNotificationRequests();
    final setFor = await _setFor();
    return [
      for (final p in pending)
        readReminder(p.payload, id: p.id, name: p.title, setFor: setFor[p.id]),
    ];
  }

  /// When each reminder comes next. The plugin knows but doesn't tell.
  Future<Map<int, DateTime>> _setFor() async {
    final all = await _ask<Map<Object?, Object?>>('setFor');
    return {
      for (final MapEntry(key: id, value: wall) in (all ?? {}).entries)
        // Marked as UTC only because all clock times in the app are.
        id! as int: ?DateTime.tryParse('${wall}Z'),
    };
  }

  @override
  Future<List<ShownReminder>> shown() async => [
    for (final a in await (await _plugin).getActiveNotifications())
      if ((a.id, readShown(a.tag, name: a.title, text: a.body)) case (
        final id?,
        final reminder?,
      ))
        (id: id, reminder: reminder),
  ];

  @override
  Future<void> schedule(
    int id,
    Reminder reminder, {
    required DateTime first,
    required String zone,
    required bool exact,
  }) async => (await _plugin).zonedSchedule(
    id: id,
    title: reminder.name,
    body: reminder.text,
    scheduledDate: TZDateTime(
      _carrier(zone),
      first.year,
      first.month,
      first.day,
      first.hour,
      first.minute,
    ),
    matchDateTimeComponents: !reminder.repeats
        ? null
        : DateTimeComponents.dayOfWeekAndTime,
    payload: writeReminder(reminder, zone: zone, exact: exact),
    scheduleMode: exact
        ? AndroidScheduleMode.exactAllowWhileIdle
        : AndroidScheduleMode.inexactAllowWhileIdle,
    notificationDetails: _look(reminder, reminder.staysFor),
  );

  @override
  Future<void> show(
    int id,
    Reminder reminder, {
    required Duration stays,
    required String zone,
    required bool exact,
  }) async {
    await (await _plugin).show(
      id: id,
      title: reminder.name,
      body: reminder.text,
      payload: writeReminder(reminder, zone: zone, exact: exact),
      notificationDetails: _look(reminder, stays),
    );
    // Those that come by themselves get this from LockScreenWords.kt.
    await _ask<void>('lockScreenWords');
  }

  static AndroidNotificationDetails _look(
    Reminder reminder,
    Duration stays,
  ) => AndroidNotificationDetails(
    _channelId,
    _channelName,
    channelDescription: 'When it is time for a medicine',
    importance: Importance.high,
    priority: Priority.high,
    category: AndroidNotificationCategory.reminder,
    // What you take is nobody else's business. This tells Android to keep
    // the name and dose off a locked screen. What it says there instead comes
    // from LockScreenWords.kt, as the plugin has no way to set it. Hiding the
    // whole reminder there would also hide that a dose is due. Android leaves
    // the last word to the phone's own lock screen setting, and the app says
    // so.
    visibility: NotificationVisibility.private,
    tag: reminder.slot,
    // Android may still deliver one that a sync has just shown.
    onlyAlertOnce: true,
    timeoutAfter: stays.inMilliseconds,
    actions: const [
      // Kept on the screen until the answer is saved. If saving fails, the
      // reminder is still there.
      AndroidNotificationAction(
        takenButton,
        'Taken',
        cancelNotification: false,
      ),
      AndroidNotificationAction(skipButton, 'Skip', cancelNotification: false),
    ],
  );

  @override
  Future<void> cancel(int id) async => (await _plugin).cancel(id: id);

  @override
  Future<void> dismiss(ShownReminder shown) async =>
      (await _plugin).cancel(id: shown.id, tag: shown.reminder.slot);

  @override
  Stream<Reminder?> get taps async* {
    final start = await (await _plugin).getNotificationAppLaunchDetails();
    if (start?.didNotificationLaunchApp ?? false) {
      yield _tapped(start!.notificationResponse);
    }
    yield* _taps.stream;
  }
}
