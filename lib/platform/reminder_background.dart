import 'dart:ui';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

import '../data/database.dart';
import '../data/evening_store.dart';
import '../data/evening_sync.dart';
import '../data/medicine_store.dart';
import '../data/reminder_sync.dart';
import '../domain/day.dart';
import '../domain/medicine.dart';
import 'background.dart';
import 'evening_reminders.dart';
import 'reminders.dart';

// Android calls these two by name, in an isolate of their own, while the app
// may be closed. The pragma keeps them from being removed as unused.

/// Taken or Skip on a reminder.
@pragma('vm:entry-point')
Future<void> onReminderButton(NotificationResponse response) async {
  DartPluginRegistrant.ensureInitialized();
  // If anything here fails, the reminder stays on the screen, which is the
  // honest sign that nothing was saved.
  await withSavedData((db) async {
    await saveReminderButton(
      MedicineStore(db),
      PhoneReminders(),
      payload: response.payload,
      button: response.actionId,
    );
    // A chance to plan the evening reminder for some more weeks. The answer is
    // saved, so nothing is lost if this fails.
    await followInBackground(db, const PhoneEveningReminders());
  });
}

/// Sets the evening reminder by what has just been saved, with the app closed.
/// Never throws: the app itself does it again the next time it opens.
Future<void> followInBackground(
  EverybitDatabase db,
  EveningReminders phone, {
  DateTime Function() now = DateTime.now,
}) async {
  try {
    // Careful, as only the app and ReminderReceiver.kt can tell which ones are
    // overdue.
    await syncEvenings(EveningStore(db), phone, now: now, careful: true);
  } catch (_) {}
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
    await withSavedData((db) async {
      try {
        await syncReminders(MedicineStore(db), PhoneReminders(), all: true);
      } finally {
        await syncEvenings(
          EveningStore(db),
          const PhoneEveningReminders(),
          all: true,
        );
      }
    });
  } finally {
    // Lets Android put the app back to sleep.
    await const MethodChannel('com.sapieonic.everybit/reminders')
        .invokeMethod<void>('done');
  }
}
