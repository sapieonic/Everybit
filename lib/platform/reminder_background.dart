import 'dart:ui';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

import '../data/medicine_store.dart';
import '../data/reminder_sync.dart';
import '../domain/day.dart';
import '../domain/medicine.dart';
import 'background.dart';
import 'reminders.dart';

// Android calls these two by name, in an isolate of their own, while the app
// may be closed. The pragma keeps them from being removed as unused.

/// Taken or Skip on a reminder.
@pragma('vm:entry-point')
Future<void> onReminderButton(NotificationResponse response) async {
  DartPluginRegistrant.ensureInitialized();
  // If anything here fails, the reminder stays on the screen, which is the
  // honest sign that nothing was saved.
  await withSavedData(
    (db) => saveReminderButton(
      MedicineStore(db),
      PhoneReminders(),
      payload: response.payload,
      button: response.actionId,
    ),
  );
}

/// Saves the answer given on a reminder, then takes it off the screen.
Future<void> saveReminderButton(
  MedicineStore store,
  Reminders phone, {
  required String? payload,
  required String? button,
  DateTime Function() now = DateTime.now,
}) async {
  final reminder = readReminder(payload, id: 0).reminder;
  final status = switch (button) {
    takenButton => DoseStatus.taken,
    skipButton => DoseStatus.skipped,
    _ => null,
  };
  if (reminder == null || status == null) return;
  final medicines = await store.medicines();
  // It may be gone after a restore. The sync below then clears the reminder.
  if (medicines.any((m) => m.id == reminder.medicineId)) {
    await store.answer(
      reminder.medicineId,
      reminder.dayShownAt(Moment.fromLocal(now()).wall),
      reminder.due,
      status,
    );
  }
  // Which others are overdue can't be told from here. ReminderReceiver.kt or
  // the app will see to those. Nor can the clock's style, so the new ones get
  // that of the one you pressed.
  await syncReminders(
    store,
    phone,
    now: now,
    careful: true,
    hours24: reminder.hours24,
  );
}

/// Started by ReminderReceiver.kt after a restart, an update, or a change of
/// the clock, the time zone or the exact time setting.
@pragma('vm:entry-point')
Future<void> rebuildReminders() async {
  WidgetsFlutterBinding.ensureInitialized();
  DartPluginRegistrant.ensureInitialized();
  try {
    await withSavedData(
      (db) => syncReminders(MedicineStore(db), PhoneReminders(), all: true),
    );
  } finally {
    // Lets Android put the app back to sleep.
    await const MethodChannel('com.sapieonic.everybit/reminders')
        .invokeMethod<void>('done');
  }
}
