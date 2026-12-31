import 'dart:convert';

import 'package:flutter_local_notifications/flutter_local_notifications.dart';

import '../domain/evening_reminder.dart';
import 'notifications.dart';

/// The phone's side of the evening reminder. The rest of the app sees only
/// this, so an iPhone version needs no change elsewhere.
///
/// Asking for permission and opening the phone's settings is the same for all
/// reminders, and is in `Reminders`.
abstract interface class EveningReminders {
  Future<ReminderAccess> access();

  /// The phone's time zone now, such as "Asia/Kolkata".
  Future<String> timeZone();

  /// Every evening reminder that is set for later.
  Future<List<ScheduledEvening>> scheduled();

  /// Every one on the screen now.
  Future<List<EveningReminder>> shown();

  /// Sets one that next comes at [first] on the wall clock. Replaces the one
  /// with the same number.
  Future<void> schedule(
    EveningReminder reminder, {
    required DateTime first,
    required String zone,
    required bool exact,
  });

  /// Shows one now, for as long as [stays]. When it is on the screen already,
  /// it only changes, without a sound. What is set for later stays set.
  Future<void> show(
    EveningReminder reminder, {
    required Duration stays,
    required String zone,
    required bool exact,
  });

  /// Drops one that is set for later. One on the screen stays there.
  Future<void> cancel(int id);

  /// Takes one off the screen, and also drops it for later.
  Future<void> dismiss(EveningReminder reminder);

  /// Each one you tap, to be listened to once. One that started the app comes
  /// first.
  Stream<EveningReminder> get taps;
}

/// What Android keeps with an evening reminder. "stays" is how many minutes
/// after its time its day ends. LateEvening.kt reads it.
String writeEvening(
  EveningReminder r, {
  required String zone,
  required bool exact,
}) => jsonEncode({
  'evening': r.slot,
  'stays': r.restOfDay.inMinutes,
  'zone': zone,
  'exact': exact,
});

/// Reads back [writeEvening]. Null for anything else.
({EveningReminder reminder, String zone, bool exact})? readEvening(
  String? payload,
) {
  try {
    final m = jsonDecode(payload!) as Map;
    final reminder = EveningReminder.parse(m['evening'] as String?);
    if (reminder == null) return null;
    return (
      reminder: reminder,
      zone: m['zone'] as String,
      exact: m['exact'] == true,
    );
  } catch (_) {
    return null;
  }
}

class PhoneEveningReminders implements EveningReminders {
  const PhoneEveningReminders();

  /// A channel of its own, so that you can turn this off in the phone's settings
  /// and keep the reminders of medicines. LateEvening.kt knows it too.
  static const _channelId = 'evening', _channelName = 'Evening reminder';
  static const _notifications = PhoneNotifications.instance;

  @override
  Future<ReminderAccess> access() => _notifications.access(_channelId);

  @override
  Future<String> timeZone() => _notifications.timeZone();

  @override
  Future<List<ScheduledEvening>> scheduled() async {
    final plugin = await _notifications.plugin;
    final pending = await plugin.pendingNotificationRequests();
    final setFor = await _notifications.setFor();
    return [
      for (final p in pending)
        if (p.id >= eveningNumbers)
          if (readEvening(p.payload) case final r)
            (
              id: p.id,
              reminder: r?.reminder,
              zone: r?.zone ?? '',
              exact: r?.exact ?? false,
              setFor: setFor[p.id],
            ),
    ];
  }

  @override
  Future<List<EveningReminder>> shown() async => [
    for (final a
        in await (await _notifications.plugin).getActiveNotifications())
      ?EveningReminder.parse(a.tag),
  ];

  @override
  Future<void> schedule(
    EveningReminder reminder, {
    required DateTime first,
    required String zone,
    required bool exact,
  }) async => (await _notifications.plugin).zonedSchedule(
    id: reminder.id,
    title: reminder.title,
    body: reminder.text,
    scheduledDate: carryTo(zone, first),
    matchDateTimeComponents: reminder.repeats
        ? DateTimeComponents.dayOfWeekAndTime
        : null,
    payload: writeEvening(reminder, zone: zone, exact: exact),
    scheduleMode: exact
        ? AndroidScheduleMode.exactAllowWhileIdle
        : AndroidScheduleMode.inexactAllowWhileIdle,
    notificationDetails: _look(reminder, reminder.restOfDay),
  );

  @override
  Future<void> show(
    EveningReminder reminder, {
    required Duration stays,
    required String zone,
    required bool exact,
  }) async => (await _notifications.plugin).show(
    id: reminder.id,
    title: reminder.title,
    body: reminder.text,
    payload: writeEvening(reminder, zone: zone, exact: exact),
    notificationDetails: _look(reminder, stays),
  );

  static AndroidNotificationDetails _look(
    EveningReminder reminder,
    Duration stays,
  ) => AndroidNotificationDetails(
    _channelId,
    _channelName,
    channelDescription: 'Once a day, to ask if there is anything to log',
    // The capsule of the others would hint at medicines on a locked screen.
    icon: 'ic_evening',
    // It makes a sound, but doesn't slide over what you are doing.
    importance: Importance.defaultImportance,
    priority: Priority.defaultPriority,
    category: AndroidNotificationCategory.reminder,
    // It names no tracker, so a locked screen may show all of it. Private, it
    // would get the words of a medicine there, from LockScreenWords.kt.
    visibility: NotificationVisibility.public,
    tag: reminder.slot,
    // Else Android bundles it with a medicine, and a locked screen then shows
    // the words of neither. Android 16 does so all the same, but shows this one.
    groupKey: _channelId,
    // Android may still deliver one that a sync has just shown.
    onlyAlertOnce: true,
    timeoutAfter: stays.inMilliseconds,
  );

  @override
  Future<void> cancel(int id) async =>
      (await _notifications.plugin).cancel(id: id);

  @override
  Future<void> dismiss(EveningReminder reminder) async =>
      (await _notifications.plugin).cancel(id: reminder.id, tag: reminder.slot);

  @override
  Stream<EveningReminder> get taps => _notifications.taps
      .map((payload) => readEvening(payload)?.reminder)
      .where((r) => r != null)
      .cast();
}
