import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:everybit/data/database.dart';
import 'package:everybit/data/insights_store.dart';
import 'package:everybit/data/medicine_store.dart';
import 'package:everybit/data/repository.dart';
import 'package:everybit/domain/day.dart';
import 'package:everybit/domain/evening_reminder.dart';
import 'package:everybit/domain/home_screen.dart';
import 'package:everybit/domain/medicine.dart';
import 'package:everybit/domain/quick_items.dart';
import 'package:everybit/domain/reminder_plan.dart';
import 'package:everybit/domain/tracker_type.dart';
import 'package:everybit/main.dart';
import 'package:everybit/platform/background.dart';
import 'package:everybit/platform/home_screen.dart';
import 'package:everybit/platform/reminder_background.dart';
import 'package:everybit/platform/reminders.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_channels.dart';
import 'service_helpers.dart';

/// What Android starts by itself, with the app closed or open, on a real locked
/// file and with only the phone's side of the channels made up.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  late Directory dir;
  late FakeChannels phone;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('everybit');
    phone = FakeChannels(dir);
  });
  tearDown(() {
    phone.close();
    dir.deleteSync(recursive: true);
  });

  // These run by the real clock. So the medicine began long ago and is due
  // each day, and no test asks for a certain day.
  const noon = ClockTime(12, 0);
  final drops = Reminder(
    medicineId: 'm1',
    due: noon,
    name: 'Drops',
    dose: '2 drops',
    // Before 04:00 that is still the day before.
    weekday: LocalDay.ofWall(Moment.fromLocal(DateTime.now()).wall)
        .date
        .weekday,
  );

  NotificationResponse press(String? button) => NotificationResponse(
    notificationResponseType:
        NotificationResponseType.selectedNotificationAction,
    actionId: button,
    payload: writeReminder(drops, zone: 'Asia/Kolkata', exact: true),
  );

  /// What the app itself does first, then closed again.
  Future<void> used(Future<void> Function(Repository repo) work) async {
    final repo = await Launcher.openOnPhone();
    await work(repo);
    await repo.db.close();
  }

  Future<void> withDrops(Repository repo) async {
    await repo.db
        .into(repo.db.medicines)
        .insert(
          Medicine(
            id: 'm1',
            name: 'Drops',
            dose: '2 drops',
            remind: true,
            stopped: false,
            sortOrder: 0,
            createdAt: DateTime.utc(2026),
          ),
        );
    await repo.db
        .into(repo.db.schedules)
        .insert(
          Schedule(
            id: 's1',
            medicineId: 'm1',
            firstDay: LocalDay(2026, 1, 1),
            times: const [noon],
            weekdays: MedicineDraft.everyDay,
            dose: '2 drops',
          ),
        );
  }

  Future<Map<String, List<String>>> saved() async =>
      (await withSavedData(allRows))!;

  /// The first button on the widget, and a tap on it [secondsAgo].
  Future<String> code(Repository repo) async =>
      tapCode(quickItems(await repo.trackers(), await repo.usuals()).first);
  final start = DateTime.now().millisecondsSinceEpoch;
  Uri log(String code, int secondsAgo) => Uri.parse(
    'everybit://widget/log?code=$code&at=${start - secondsAgo * 1000}',
  );

  group('opening the app', () {
    test(
      'the first time starts with a few trackers, later with yours',
      () async {
        late List<Tracker> starters;
        await used((repo) async {
          starters = await repo.trackers();
          expect(starters, isNotEmpty);
          await repo.addEntry(
            starters.first,
            at: Moment.fromWall(DateTime.utc(2026, 12, 26, 9), Duration.zero),
            number: 250,
          );
        });
        await used((repo) async {
          expect('${await repo.trackers()}', '$starters');
          expect((await repo.counts()).entries, 1);
        });
        expect(phone.keys.keys, ['everybit_db_1']);
      },
    );

    test('empty keeps the old file and its key', () async {
      await used((_) async {});
      final old = File('${dir.path}/everybit-1.db').readAsBytesSync();
      final key = phone.keys['everybit_db_1']!.values.single;
      final repo = await Launcher.openOnPhone(fresh: true);
      await repo.db.close();
      expect(File('${dir.path}/everybit-1.db').readAsBytesSync(), old);
      expect(phone.keys['everybit_db_1']!.values.single, key);
      expect(phone.keys['everybit_db_2']!.values.single, isNot(key));
    });

    test('hands the widget code that Android can find again', () async {
      await const AndroidHomeScreen().start();
      expect(phone.registered, [isA<int>(), isA<int>()]);
    });
  });

  test(
    'before the app was ever opened, nothing makes a file or a key',
    () async {
      expect(await withSavedData((_) async => fail('no data to read')), isNull);
      await onReminderButton(press(takenButton));
      await rebuildReminders();
      await homeScreenTapped(Uri.parse('everybit://widget/refresh'));
      expect(dir.listSync(), isEmpty);
      expect(phone.keys, isEmpty);
      expect(
        jsonDecode(phone.widget['note']!),
        containsPair('text', 'Open Everybit once to get started.'),
      );
    },
  );

  group('a button on a reminder', () {
    test('saves the answer, and an open app shows it', () async {
      final app = await Launcher.openOnPhone();
      await withDrops(app);
      // What a screen shows. The database has a thread of its own, so this
      // waits for each answer rather than for some time.
      final empty = Completer<void>(), one = Completer<void>();
      final sub = app.db.select(app.db.doses).watch().listen((all) {
        final seen = all.isEmpty ? empty : one;
        if (!seen.isCompleted) seen.complete();
      });
      await empty.future;
      await onReminderButton(press(takenButton));
      await one.future;
      final dose = await app.db.select(app.db.doses).getSingle();
      expect(
        (dose.medicineId, dose.due, dose.status),
        ('m1', noon, DoseStatus.taken),
      );
      await sub.cancel();
      await app.db.close();
    });

    test('Skip saves that, and a tap on its words saves nothing', () async {
      await used(withDrops);
      await onReminderButton(press(null));
      expect((await saved())['doses'], isEmpty);
      await onReminderButton(press(skipButton));
      final all = await withSavedData((db) => db.select(db.doses).get());
      expect(all!.single.status, DoseStatus.skipped);
    });

    test('that can’t reach the data leaves the reminder there', () async {
      await used(withDrops);
      phone.calls.clear();
      phone.broken.add('read');
      await expectLater(
        onReminderButton(press(takenButton)),
        throwsA(anything),
      );
      expect(phone.cancelled, isEmpty);
      expect(phone.calls, isNot(contains('cancelAll')));
      phone.broken.clear();
      expect((await saved())['doses'], isEmpty);
    });

    test('is saved even if the reminders can’t be set after it', () async {
      await used(withDrops);
      phone.broken.add('pendingNotificationRequests');
      await onReminderButton(press(takenButton)).then((_) {}, onError: (_) {});
      phone.broken.clear();
      expect((await saved())['doses'], hasLength(1));
    });

    test('of a medicine that is gone saves nothing', () async {
      await used((_) async {});
      await onReminderButton(press(takenButton));
      expect((await saved())['doses'], isEmpty);
    });
  });

  group('after a restart', () {
    Future<void> evening(Repository repo) => InsightsStore(
      repo.db,
    ).setPreference(EveningChoice.key, const EveningChoice(on: true).encode());

    Iterable<int> medicines() =>
        phone.pending.keys.where((id) => id < eveningNumbers);
    Iterable<int> evenings() =>
        phone.pending.keys.where((id) => id >= eveningNumbers);
    int done() => phone.calls.where((c) => c == 'done').length;

    test('every reminder is set again, and then Android is told', () async {
      await used((repo) async {
        await withDrops(repo);
        await evening(repo);
      });
      await rebuildReminders();
      expect(medicines(), isNotEmpty);
      expect(evenings(), isNotEmpty);
      // Android may put the app to sleep from here on.
      expect(phone.calls.last, 'done');
      expect(done(), 1);
      // They are set again although they look right: only Android knows
      // whether an alarm is really there.
      phone.calls.clear();
      final before = phone.pending.length;
      await rebuildReminders();
      expect(phone.pending, hasLength(before));
      expect(
        phone.calls.where((c) => c == 'zonedSchedule').length,
        greaterThanOrEqualTo(before),
      );
    });

    test('Android is told also when the data can’t be read', () async {
      await used(withDrops);
      phone.calls.clear();
      phone.broken.add('read');
      await rebuildReminders().then((_) {}, onError: (_) {});
      expect(done(), 1);
      expect(phone.calls.last, 'done');
      expect(phone.pending, isEmpty);
    });

    test('Android is told also when no reminder can be set', () async {
      await used((repo) async {
        await withDrops(repo);
        await evening(repo);
      });
      phone.calls.clear();
      phone.broken.add('zonedSchedule');
      await rebuildReminders().then((_) {}, onError: (_) {});
      expect(done(), 1);
      // Both kinds were tried, though the first had failed.
      expect(
        phone.calls.where((c) => c == 'zonedSchedule').length,
        greaterThan(1),
      );
    });
  });

  group('a tap on the widget', () {
    test('several, one after the other, are each saved once', () async {
      late String button;
      await used((repo) async => button = await code(repo));
      await Future.wait([
        for (var i = 0; i < 4; i++) homeScreenTapped(log(button, i)),
        // One that Android runs again.
        homeScreenTapped(log(button, 0)),
      ]);
      expect((await saved())['entries'], hasLength(4));
      expect(jsonDecode(phone.widget['note']!), contains('undo'));
    });

    test('that fails doesn’t hold up the next one', () async {
      late String button;
      await used((repo) async => button = await code(repo));
      phone.broken.add('read');
      final first = homeScreenTapped(log(button, 1));
      await first;
      expect(
        jsonDecode(phone.widget['note']!),
        containsPair('text', 'Not saved. Open Everybit and try again.'),
      );
      phone.broken.clear();
      await homeScreenTapped(log(button, 0));
      expect((await saved())['entries'], hasLength(1));
      expect(jsonDecode(phone.widget['note']!), isNot(contains('problem')));
    });

    test('never throws, even with nothing working at all', () async {
      late String button;
      await used((repo) async => button = await code(repo));
      phone.broken.addAll([
        'read',
        'getInstalledWidgets',
        'saveWidgetData',
        'updateWidget',
        'getApplicationSupportDirectory',
      ]);
      await homeScreenTapped(log(button, 0));
      await homeScreenTapped(null);
      phone.broken.clear();
      expect((await saved())['entries'], isEmpty);
    });
  });

  test(
    'what lies outside the locked file names no note, tag or words',
    () async {
      const secrets = ['my-note', 'my-tag', 'my-words'];
      late String button;
      await used((repo) async {
        final w = (await repo.trackers()).first;
        final diary = await repo.createTracker(
          const TrackerDraft(name: 'Diary', type: TrackerType.words),
        );
        for (final (t, number, words) in [
          (w, 250.0, null),
          (diary, null, 'my-words'),
        ]) {
          await repo.addEntry(
            t,
            at: Moment.fromLocal(DateTime.now()),
            number: number,
            words: words,
            note: 'my-note',
            tags: ['my-tag'],
          );
        }
        await withDrops(repo);
        await InsightsStore(repo.db).setPreference(
          EveningChoice.key,
          EveningChoice(on: true, trackers: {diary.id}).encode(),
        );
        button = await code(repo);
      });
      await homeScreenTapped(log(button, 0));
      await rebuildReminders();
      expect(phone.widget.keys, containsAll(['content', 'note']));
      expect(phone.pending, isNotEmpty);
      final outside = '${phone.widget} ${phone.pending}';
      expect(outside, contains('Drops'), reason: 'nothing to look at');
      for (final secret in secrets) {
        expect(outside, isNot(contains(secret)));
      }
      // A picked tracker's name stays inside too: the reminder is on a locked
      // screen.
      expect('${phone.pending}', isNot(contains('Diary')));
    },
  );
}
