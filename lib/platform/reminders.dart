import 'dart:async';
import 'dart:convert';

import 'package:flutter_local_notifications/flutter_local_notifications.dart';

import '../domain/evening_reminder.dart' show eveningNumbers;
import '../domain/reminder_plan.dart';
import 'evening_reminders.dart' show readEvening;
import 'notifications.dart';

export 'notifications.dart' show ReminderAccess;

/// The phone's own reminders of medicines. The rest of the app sees only this,
/// so an iPhone version needs no change elsewhere.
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
  /// started the app comes first. Null when it can't be read. Those of the
  /// evening are in `EveningReminders.taps`.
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

class PhoneReminders implements Reminders {
  static const _channelId = 'medicines', _channelName = 'Medicine reminders';
  static const _notifications = PhoneNotifications.instance;

  Future<AndroidFlutterLocalNotificationsPlugin> get _plugin =>
      _notifications.plugin;

  @override
  Future<ReminderAccess> access() => _notifications.access(_channelId);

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
  Future<String> timeZone() => _notifications.timeZone();

  @override
  Future<bool?> hours24() => _notifications.ask('hours24');

  @override
  Future<List<ScheduledReminder>> scheduled() async {
    final pending = await (await _plugin).pendingNotificationRequests();
    final setFor = await _notifications.setFor();
    return [
      for (final p in pending)
        // Whatever it doesn't know, a sync removes. So it must not see these.
        if (p.id < eveningNumbers)
          readReminder(
            p.payload,
            id: p.id,
            name: p.title,
            setFor: setFor[p.id],
          ),
    ];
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
    scheduledDate: carryTo(zone, first),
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
    await _notifications.ask<void>('lockScreenWords');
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
  Stream<Reminder?> get taps => _notifications.taps
      .where((payload) => readEvening(payload) == null)
      .map((payload) => readReminder(payload, id: 0).reminder);
}
