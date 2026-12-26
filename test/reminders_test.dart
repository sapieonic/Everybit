import 'dart:io';
import 'dart:math';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:everybit/backup/backup_service.dart';
import 'package:everybit/data/database.dart';
import 'package:everybit/data/medicine_store.dart';
import 'package:everybit/data/reminder_sync.dart';
import 'package:everybit/data/repository.dart';
import 'package:everybit/domain/day.dart';
import 'package:everybit/domain/doses.dart';
import 'package:everybit/domain/medicine.dart';
import 'package:everybit/domain/reminder_plan.dart';
import 'package:everybit/platform/reminder_background.dart';
import 'package:everybit/platform/reminders.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_phone.dart';
import 'helpers.dart';

ClockTime t(String s) => ClockTime.parse(s);
const minute = Duration(minutes: 1);

MedicineDraft draft(
  List<String> times, {
  String name = 'Iron',
  Set<int> weekdays = MedicineDraft.everyDay,
  bool remind = true,
}) => MedicineDraft(
  name: name,
  dose: '1 tablet',
  times: [for (final x in times) t(x)],
  weekdays: weekdays,
  remind: remind,
);

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  late EverybitDatabase db;
  late MedicineStore store;
  late FakePhone phone;
  late DateTime now;
  // A Saturday.
  final today = LocalDay(2026, 12, 26);
  DateTime wall() => Moment.fromLocal(now).wall;

  setUp(() {
    now = DateTime(2026, 12, 26, 6);
    db = EverybitDatabase(NativeDatabase.memory());
    store = MedicineStore(db, now: () => now);
    phone = FakePhone(wall);
  });
  tearDown(() => db.close());

  Future<void> sync({bool all = false}) =>
      syncReminders(store, phone, now: () => now, all: all);

  /// Time passes, and reminders come.
  void wait(Duration time) {
    final to = now.add(time);
    phone.passTo(Moment.fromLocal(to).wall);
    now = to;
  }

  Future<List<DueDose>> doses(LocalDay from, LocalDay to) async {
    final medicines = await store.medicines();
    final schedules = await store.schedules();
    final answers = await store.doses(from, to);
    return [
      for (var d = from; d.compareTo(to) <= 0; d = d.addDays(1))
        ...dosesOn(
          d,
          medicines: medicines,
          schedules: schedules,
          doses: answers,
          now: wall(),
        ),
    ];
  }

  List<Reminder> reminders() => [
    for (final a in phone.alarms.values) a.reminder,
  ];
  List<String> screen() => [
    for (final r in phone.screen.values) '${r.due} ${r.name}',
  ];

  test('one daily reminder per dose, and nothing changes after that', () async {
    await store.create(draft(['09:00', '21:00']));
    await store.create(draft(['09:00'], name: 'Quiet', remind: false));
    await sync();
    expect(reminders().map((r) => (r.name, '${r.due}', r.weekday, r.day)), [
      ('Iron', '09:00', null, null),
      ('Iron', '21:00', null, null),
    ]);
    final changes = phone.changes;
    await sync();
    wait(const Duration(hours: 4));
    await sync();
    expect(phone.changes, changes);
    // Unless it is told to set all of them again.
    await sync(all: true);
    expect(phone.changes, changes + 2);
  });

  test('comes for every dose of ten weeks without opening the app', () async {
    await store.create(draft(['01:00', '09:00', '21:00']));
    await store.create(
      draft(
        ['02:30', '18:00'],
        name: 'Friday',
        weekdays: {DateTime.friday, DateTime.monday},
      ),
    );
    await sync();
    wait(const Duration(days: 70));
    final last = LocalDay.ofWall(wall());
    expect(
      cameFor(phone),
      namesOf([
        for (final d in await doses(today, last))
          if (!d.wall.isAfter(wall())) d,
      ]),
    );
    expect(phone.came, hasLength(greaterThan(240)));
    // By the calendar, Friday's 02:30 comes on Saturday.
    expect(
      {
        for (final (w, r) in phone.came)
          if (r.name == 'Friday' && '${r.due}' == '02:30') w.weekday,
      },
      {DateTime.saturday, DateTime.tuesday},
    );
  });

  test('a dose taken early stays quiet, and only that one', () async {
    final (m, _) = await store.create(draft(['09:00', '21:00']));
    await sync();
    now = DateTime(2026, 12, 26, 20);
    phone.passTo(wall());
    await store.answer(m.id, today, t('09:00'), DoseStatus.taken);
    await store.answer(m.id, today, t('21:00'), DoseStatus.taken);
    await sync();
    expect(phone.screen, isEmpty);
    expect(phone.alarms.length, 1 + 6 + weeksAhead - 1);
    // Not opened again. All other days still come, Saturdays included.
    phone.came.clear();
    wait(const Duration(days: 7 * (weeksAhead - 1)));
    final last = LocalDay.ofWall(wall());
    expect(
      cameFor(phone),
      namesOf([
        for (final d in await doses(today, last))
          if (d.answer == null && !d.wall.isAfter(wall())) d,
      ]),
    );
    expect(cameFor(phone).first, '27 09:00 Iron');
    // Opening the app makes it one repeating reminder again.
    await sync();
    expect(reminders().every((r) => r.repeats && r.weekday == null), isTrue);
    expect(phone.alarms, hasLength(2));
  });

  test('undoing an early answer brings the reminder back', () async {
    final (m, _) = await store.create(draft(['21:00']));
    await sync();
    final undo = await store.answer(m.id, today, t('21:00'), DoseStatus.taken);
    await sync();
    await undo.undo();
    await sync();
    wait(const Duration(hours: 20));
    expect(cameFor(phone), ['26 21:00 Iron']);
  });

  test('new times that start tomorrow leave today as it was', () async {
    final (m, _) = await store.create(draft(['09:00', '20:00']));
    await sync();
    now = DateTime(2026, 12, 26, 12);
    phone.passTo(wall());
    await store.answer(m.id, today, t('09:00'), DoseStatus.taken);
    await store.update(m, draft(['10:00', '21:00']));
    await sync();
    phone.came.clear();
    wait(const Duration(days: 2));
    expect(cameFor(phone), [
      '26 20:00 Iron',
      '27 10:00 Iron',
      '27 21:00 Iron',
      '28 10:00 Iron',
    ]);
  });

  test('stopping, turning off and removing all go quiet', () async {
    final (a, _) = await store.create(draft(['09:00'], name: 'a'));
    final (b, _) = await store.create(draft(['09:00'], name: 'b'));
    final (_, undo) = await store.create(draft(['09:00'], name: 'c'));
    await sync();
    now = DateTime(2026, 12, 26, 10);
    phone.passTo(wall());
    expect(screen(), ['09:00 a', '09:00 b', '09:00 c']);
    await store.stop(a);
    await store.update(b, draft(['09:00'], name: 'b', remind: false));
    await undo.undo();
    await sync();
    expect(phone.alarms, isEmpty);
    // The dose of the stopped one was due and is still open.
    expect(screen(), ['09:00 a']);
  });

  test('a new name reaches the reminder without a second one', () async {
    final (m, _) = await store.create(draft(['09:00']));
    await sync();
    final id = phone.alarms.keys.single;
    await store.update(m, draft(['09:00'], name: 'Iron plus'));
    await sync();
    expect(phone.alarms.keys, [id]);
    expect(phone.alarms[id]!.name, 'Iron plus');
  });

  test('another time zone or exactness sets them all again', () async {
    await store.create(draft(['09:00', '21:00']));
    await sync();
    var changes = phone.changes;
    phone.zone = 'Europe/Lisbon';
    await sync();
    expect(phone.changes, changes += 2);
    phone.exact = false;
    await sync();
    expect(phone.changes, changes += 2);
    for (final MapEntry(key: id, value: a) in phone.alarms.entries) {
      final r = readReminder(a.payload, id: id);
      expect((r.zone, r.exact), ('Europe/Lisbon', false));
    }
  });

  test('alarms that Android dropped come back at the next start', () async {
    await store.create(draft(['09:00', '21:00']));
    await sync();
    // Force stop: the plugin still lists them, but they are gone.
    final changes = phone.changes;
    await sync();
    expect(phone.changes, changes);
    await sync(all: true);
    expect(phone.changes, changes + 2);
  });

  test('unreadable and doubled reminders are cleared', () {
    const r = Reminder(
      medicineId: 'a',
      due: ClockTime(9, 0),
      name: 'Iron',
      dose: '1',
    );
    ScheduledReminder had(int id, Reminder? r) =>
        ScheduledReminder(id: id, reminder: r, zone: 'z', exact: true);
    final c = ReminderChanges.between(
      wanted: [r],
      scheduled: [had(3, null), had(4, r), had(5, r)],
      shown: const [],
      zone: 'z',
      exact: true,
    );
    expect(c.cancel, [3, 5]);
    expect(c.schedule, isEmpty);
    for (final bad in [null, '', 'x', '[]', '{"slot":3}', '{"slot":"{}"}']) {
      expect(readReminder(bad, id: 1).reminder, null);
    }
  });

  group('a button on the reminder', () {
    late Medicine m;
    setUp(() async {
      m = (await store.create(draft(['01:00', '21:00']))).$1;
      await sync();
    });

    Future<void> press(String? button, {int which = 0}) async {
      final MapEntry(key: (id, slot), value: r) = phone.screen.entries
          .elementAt(which);
      expect(slot, r.slot);
      await saveReminderButton(
        store,
        phone,
        payload:
            phone.alarms[id]?.payload ??
            writeReminder(r, zone: phone.zone, exact: true),
        button: button,
        now: () => now,
      );
    }

    test('saves the dose, clears the screen and comes again', () async {
      wait(const Duration(hours: 15, minutes: 3));
      expect(screen(), ['21:00 Iron']);
      await press(takenButton);
      final d = (await store.doses(today, today)).single;
      expect(
        (d.day, d.due, d.status, d.at),
        (today, t('21:00'), DoseStatus.taken, now.toUtc()),
      );
      expect(screen(), isEmpty);
      phone.came.clear();
      wait(const Duration(days: 1));
      expect(cameFor(phone), ['26 01:00 Iron', '27 21:00 Iron']);
    });

    test('after midnight still means the evening before', () async {
      wait(const Duration(hours: 19, minutes: 30)); // 01:30 on the 27th.
      expect(screen(), ['21:00 Iron', '01:00 Iron']);
      await press(skipButton, which: 1);
      await press(takenButton);
      expect(
        (await store.doses(today, today)).map((d) => (d.due, d.status)).toSet(),
        {(t('01:00'), DoseStatus.skipped), (t('21:00'), DoseStatus.taken)},
      );
      expect(await store.doses(today.addDays(1), today.addDays(9)), isEmpty);
    });

    test('after a new day began still means the day it came for', () async {
      await store.update(m, draft(['03:30']));
      await sync();
      wait(const Duration(hours: 22, minutes: 10)); // 04:10 on the 27th.
      expect(screen(), ['03:30 Iron']);
      await press(takenButton);
      expect((await store.doses(today, today)).single.due, t('03:30'));
      expect(await store.doses(today.addDays(1), today.addDays(9)), isEmpty);
    });

    test('pressed twice, and in the app too, is one answer', () async {
      wait(const Duration(hours: 15, minutes: 3));
      final payload = phone.alarms.values
          .singleWhere((a) => a.reminder.due == t('21:00'))
          .payload;
      await store.answer(m.id, today, t('21:00'), DoseStatus.taken);
      final first = (await store.doses(today, today)).single;
      for (var i = 0; i < 2; i++) {
        now = now.add(minute);
        await saveReminderButton(
          store,
          phone,
          payload: payload,
          button: takenButton,
          now: () => now,
        );
      }
      expect((await store.doses(today, today)).single, first);
      expect(screen(), isEmpty);
      expect(phone.alarms, hasLength(2));
    });

    test('for a medicine that is gone clears the reminder', () async {
      wait(const Duration(hours: 15, minutes: 3));
      await db.delete(db.schedules).go();
      await db.delete(db.medicines).go();
      await press(takenButton);
      expect(await db.select(db.doses).get(), isEmpty);
      expect(screen(), isEmpty);
      expect(phone.alarms, isEmpty);
    });

    test('that is unknown changes nothing', () async {
      wait(const Duration(hours: 15, minutes: 3));
      await press(null);
      await press('other');
      expect(await db.select(db.doses).get(), isEmpty);
      expect(screen(), ['21:00 Iron']);
    });
  });

  test('yesterday’s reminders leave the screen, today’s stay', () async {
    await store.create(draft(['03:30', '09:00', '21:00']));
    await sync();
    wait(const Duration(hours: 21, minutes: 59)); // 03:59
    await sync();
    expect(screen(), ['09:00 Iron', '21:00 Iron', '03:30 Iron']);
    wait(minute);
    await sync();
    // The one that has only just come stays an hour.
    expect(screen(), ['03:30 Iron']);
    wait(const Duration(hours: 5, minutes: 30));
    await sync();
    expect(screen(), ['09:00 Iron']);
  });

  test('a phone that was off for days shows only what is due today', () async {
    await store.create(
      draft(['09:00'], name: 'Thu', weekdays: {DateTime.thursday}),
    );
    await store.create(draft(['09:00'], name: 'Daily'));
    await sync();
    // Off from Saturday to Friday, on at ten. Android then shows at once
    // everything whose moment has passed.
    now = DateTime(2027, 1, 1, 10);
    for (final MapEntry(key: id, value: a) in phone.alarms.entries) {
      phone.screen[(id, a.reminder.slot)] = a.reminder;
    }
    await sync();
    expect(screen(), ['09:00 Daily']);
    expect(phone.alarms, hasLength(2));
  });

  test('a number on the screen is not given to another reminder', () async {
    final (m, _) = await store.create(draft(['09:00'], weekdays: {6}));
    // Taken early next week, so that this week's comes once.
    await store.create(draft(['12:00'], name: 'b'));
    await sync();
    now = DateTime(2026, 12, 26, 13);
    phone.passTo(wall());
    // Both are on the screen. Their reminders for later go, and new ones are
    // set. The fake phone refuses to reuse a number that is still showing.
    await store.update(m, draft(['14:00'], weekdays: {7}));
    await store.create(draft(['15:00', '16:00'], name: 'c'));
    await sync();
    wait(const Duration(days: 9));
    await sync();
    expect(phone.alarms, hasLength(4));
  });

  test('two syncs at once still end up right', () async {
    final (m, _) = await store.create(draft(['09:00', '21:00']));
    // The other one runs, with a change, between two steps of this one.
    var ran = false;
    phone.meanwhile = () async {
      if (ran) return;
      ran = true;
      await store.create(draft(['10:00'], name: 'b'));
      await store.update(m, draft(['08:00', '21:00']));
      await sync();
    };
    await sync();
    expect(reminders().map((r) => '${r.due} ${r.name}').toSet(), {
      '08:00 Iron',
      '21:00 Iron',
      '10:00 b',
    });
    expect(phone.alarms, hasLength(3));
  });

  test('stays under Android’s limit with as many as you can add', () async {
    final ids = <String>[];
    for (var i = 0; i < 10; i++) {
      final (m, _) = await store.create(
        draft([for (var h = 14; h < 19; h++) '$h:${10 + i}'], name: 'm$i'),
      );
      ids.add(m.id);
    }
    await sync();
    expect(phone.alarms, hasLength(maxTimesADay));
    // The most that is ever needed: every dose of the day taken early.
    for (final d in await doses(today, today)) {
      await store.answer(d.medicine.id, d.day, d.due, DoseStatus.taken);
    }
    await sync();
    expect(phone.alarms.length, inInclusiveRange(maxTimesADay * 6, 400));
    wait(const Duration(days: 6, hours: 20));
    expect(phone.came, hasLength(maxTimesADay * 6));
    await sync();
    expect(phone.alarms, hasLength(maxTimesADay));
  });

  test('a list beyond the limit keeps the soonest', () {
    final plan = planReminders(
      medicines: [
        for (var i = 0; i < 100; i++)
          Medicine(
            id: '$i',
            name: '$i',
            dose: '1',
            remind: true,
            stopped: false,
            sortOrder: i,
            createdAt: now,
          ),
      ],
      schedules: [
        for (var i = 0; i < 100; i++)
          Schedule(
            id: '$i',
            medicineId: '$i',
            firstDay: today,
            times: [t('09:00')],
            weekdays: {1, 2, 3, 4, 5, 6},
          ),
      ],
      doses: const [],
      now: wall(),
    );
    expect(plan, hasLength(maxReminders));
    expect(plan.first.next(wall()), DateTime.utc(2026, 12, 26, 9));
  });

  test('a restore brings its own reminders', () async {
    final source = memoryRepo(now: () => now);
    final other = MedicineStore(source.db, now: () => now);
    await other.create(draft(['08:00'], name: 'Restored'));
    final file = await BackupService(
      source,
      cost: quick,
    ).export('password', at: now);
    await store.create(draft(['09:00', '21:00']));
    await sync();
    now = DateTime(2026, 12, 26, 10);
    phone.passTo(wall());
    final service = BackupService(Repository(db, now: () => now), cost: quick);
    await service.restore(await service.open(file, 'password'));
    await sync();
    expect(reminders().map((r) => '${r.due} ${r.name}'), ['08:00 Restored']);
    expect(screen(), isEmpty);
    await source.db.close();
  });

  test('any mix of use: a reminder for each open dose, and no other', () async {
    for (var seed = 0; seed < 6; seed++) {
      final random = Random(seed);
      await db.close();
      now = DateTime(2026, 3, 1, 6, seed);
      db = EverybitDatabase(NativeDatabase.memory());
      store = MedicineStore(db, now: () => now);
      phone = FakePhone(wall);
      const clock = ['00:30', '03:59', '04:00', '09:00', '14:15', '23:59'];
      List<T> some<T>(List<T> all) => (List.of(
        all,
      )..shuffle(random)).take(1 + random.nextInt(all.length)).toList();
      MedicineDraft any() => draft(
        some(clock).take(3).toList(),
        name: 'm${random.nextInt(99)}',
        weekdays: some([1, 2, 3, 4, 5, 6, 7]).toSet(),
        remind: random.nextInt(6) > 0,
      );
      for (var i = 0; i < 3; i++) {
        await store.create(any());
      }
      final expected = <String>[];
      for (var step = 0; step < 150; step++) {
        final medicines = await store.medicines();
        final m = medicines[random.nextInt(medicines.length)];
        switch (random.nextInt(6)) {
          case 0:
            await store.update(m, any());
          case 1:
            await store.stop(m);
          case 2 || 3:
            await store.restart(m);
          default:
            final open = [
              for (final d in await doses(
                LocalDay.ofWall(wall()),
                LocalDay.ofWall(wall()),
              ))
                if (d.answer == null) d,
            ];
            if (open.isNotEmpty) {
              final d = open[random.nextInt(open.length)];
              await store.answer(
                d.medicine.id,
                d.day,
                d.due,
                random.nextBool() ? DoseStatus.taken : DoseStatus.skipped,
              );
            }
        }
        await sync(all: random.nextInt(5) == 0);
        // Whatever is on the screen is still open, and of today.
        final open = {
          for (final d in await doses(
            LocalDay.ofWall(wall()).addDays(-1),
            LocalDay.ofWall(wall()),
          ))
            if (d.state == DoseState.due || d.state == DoseState.missed)
              '${d.due} ${d.medicine.name}',
        };
        for (final r in phone.screen.values) {
          expect(medicines.map((m) => m.id), contains(r.medicineId));
          expect(
            open.any((o) => o.startsWith('${r.due} ')),
            isTrue,
            reason: 'seed $seed, step $step: $r on the screen, open: $open',
          );
        }
        // Now and then a long time without the app.
        final from = wall();
        wait(
          Duration(
            minutes: random.nextInt(random.nextInt(8) == 0 ? 60000 : 900),
          ),
        );
        for (final d in await doses(
          LocalDay.ofWall(from),
          LocalDay.ofWall(wall()),
        )) {
          if (d.answer == null &&
              d.medicine.remind &&
              d.wall.isAfter(from) &&
              !d.wall.isAfter(wall())) {
            expected.add('${d.wall} ${d.medicine.name}');
          }
        }
      }
      expect(
        [for (final (w, r) in phone.came) '$w ${r.name}']..sort(),
        expected..sort(),
        reason: 'seed $seed',
      );
      expect(expected.length, greaterThan(100));
    }
  });

  test('Android finds the icon, receivers and entry point by name', () {
    String read(String path) => File(path).readAsStringSync();
    const res = 'android/app/src/main/res';
    expect(File('$res/drawable/ic_reminder.xml').existsSync(), isTrue);
    expect(read('$res/raw/keep_reminders.xml'), contains('ic_reminder'));
    expect(read('lib/platform/reminders.dart'), contains("'ic_reminder'"));
    final kotlin = read(
      'android/app/src/main/kotlin/com/sapieonic/everybit/ReminderReceiver.kt',
    );
    final dart = read('lib/platform/reminder_background.dart');
    expect(
      kotlin,
      contains('"package:everybit/platform/reminder_background.dart"'),
    );
    for (final name in [
      'rebuildReminders',
      'com.sapieonic.everybit/reminders',
    ]) {
      expect(kotlin, contains(name));
      expect(dart, contains(name));
    }
    expect('@pragma(\'vm:entry-point\')'.allMatches(dart), hasLength(2));
  });
}
