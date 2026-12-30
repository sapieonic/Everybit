import 'dart:convert';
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
  String dose = '1 tablet',
  LocalDay? everyOther,
  LocalDay? lastDay,
}) => MedicineDraft(
  name: name,
  dose: dose,
  times: [for (final x in times) t(x)],
  weekdays: weekdays,
  remind: remind,
  everyOther: everyOther,
  lastDay: lastDay,
);

const needed = MedicineDraft(
  name: 'Paracetamol',
  dose: '500 mg',
  times: [],
  whenNeeded: true,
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

  test('one for each weekday, and nothing changes after that', () async {
    await store.create(draft(['09:00', '21:00']));
    await store.create(draft(['09:00'], name: 'Quiet', remind: false));
    await sync();
    expect(
      {for (final r in reminders()) (r.name, '${r.due}', r.weekday, r.day)},
      {
        for (var d = 1; d <= 7; d++) ...{
          ('Iron', '09:00', d, null),
          ('Iron', '21:00', d, null),
        },
      },
    );
    final changes = phone.changes;
    await sync();
    wait(const Duration(hours: 4));
    await sync();
    expect(phone.changes, changes);
    // Unless it is told to set all of them again.
    await sync(all: true);
    expect(phone.changes, changes + 14);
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

  group('a course', () {
    test('that ends soon is over without opening the app', () async {
      await store.create(draft(['01:00', '09:00'], lastDay: today.addDays(6)));
      await sync();
      expect(reminders().every((r) => !r.repeats), isTrue);
      wait(const Duration(days: 60));
      expect(cameFor(phone), namesOf(await doses(today, today.addDays(6))));
      expect(phone.came, hasLength(14));
      expect(phone.alarms, isEmpty);
    });

    test('that ends much later doesn’t fall silent before it does', () async {
      final last = today.addDays(100);
      await store.create(draft(['09:00'], lastDay: last));
      await sync();
      expect(phone.alarms, hasLength(7));
      // Without the app. Some come after the last day too: too many is better
      // than too few.
      wait(const Duration(days: 101));
      expect(cameFor(phone).take(101), namesOf(await doses(today, last)));
      // With it, they stop where they should.
      now = DateTime(2026, 12, 26, 6);
      phone = FakePhone(wall);
      await sync();
      while (now.isBefore(DateTime(2027, 5))) {
        wait(const Duration(days: 9));
        await sync();
      }
      expect(cameFor(phone), namesOf(await doses(today, last)));
      expect(phone.alarms, isEmpty);
    });

    test(
      'leaves the screen when the course is over, and starts again',
      () async {
        final (m, _) = await store.create(draft(['21:00'], lastDay: today));
        await sync();
        wait(const Duration(hours: 20));
        expect(screen(), ['21:00 Iron']);
        wait(const Duration(hours: 4));
        await sync();
        expect(screen(), isEmpty);
        expect(phone.alarms, isEmpty);
        await store.restart(m);
        await sync();
        expect(phone.alarms, hasLength(7));
      },
    );
  });

  test('every other day comes on just those days, also when changed', () async {
    final (m, _) = await store.create(
      draft(['09:00', '21:00'], everyOther: today),
    );
    await sync();
    wait(const Duration(days: 20));
    await store.update(m, draft(['08:00'], everyOther: today, dose: '2'));
    await sync();
    wait(const Duration(days: 50));
    final last = LocalDay.ofWall(wall());
    expect(
      cameFor(phone),
      namesOf([
        for (final d in await doses(today, last))
          if (!d.wall.isAfter(wall())) d,
      ]),
    );
    expect(phone.came, hasLength(20 + 25));
  });

  test('when needed never reminds, also when it took over today', () async {
    final (m, _) = await store.create(draft(['07:00', '21:00']));
    await sync();
    wait(const Duration(hours: 2));
    expect(screen(), ['07:00 Iron']);
    await store.update(m, needed);
    await sync();
    expect(phone.alarms, isEmpty);
    await store.logNeeded(m.id);
    await sync();
    wait(const Duration(days: 9));
    expect(phone.came, hasLength(1));
    await store.update(m, draft(['09:00']));
    await sync();
    expect(phone.alarms, hasLength(7));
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
    expect(phone.alarms.length, 7 + 6 + weeksAhead - 1);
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
    // Opening the app makes that weekday repeat again.
    await sync();
    expect(reminders().every((r) => r.repeats), isTrue);
    expect(phone.alarms, hasLength(14));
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

  group('a new dose', () {
    /// The dose in the words of each reminder that came.
    List<String> cameWith() => [
      for (final (wall, r) in phone.came)
        '${r.dayShownAt(wall).toString().substring(8)} ${r.due} ${r.dose}',
    ];

    test('is in every reminder from now on', () async {
      final (m, _) = await store.create(draft(['09:00', '20:00']));
      await sync();
      final ids = [...phone.alarms.keys];
      wait(const Duration(hours: 4));
      await store.update(m, draft(['09:00', '20:00'], dose: '2 tablets'));
      await sync();
      expect(phone.alarms.keys, ids);
      // Also on the one that is on the screen, without another sound.
      expect(phone.screen.values.single.dose, '2 tablets');
      wait(const Duration(days: 1));
      expect(cameWith(), [
        '26 09:00 1 tablet',
        '26 20:00 2 tablets',
        '27 09:00 2 tablets',
      ]);
    });

    test('that starts tomorrow leaves today’s reminders as they were, and '
        'then needs no help', () async {
      final (m, _) = await store.create(draft(['09:00', '20:00']));
      await sync();
      wait(const Duration(hours: 4));
      await store.answer(m.id, today, t('09:00'), DoseStatus.taken);
      await store.update(m, draft(['09:00', '20:00'], dose: '2 tablets'));
      await sync();
      phone.came.clear();
      wait(const Duration(days: 8));
      expect(cameWith().take(3), [
        '26 20:00 1 tablet',
        '27 09:00 2 tablets',
        '27 20:00 2 tablets',
      ]);
      expect(cameWith().skip(1), everyElement(endsWith('2 tablets')));
      expect(phone.came, hasLength(16));
    });

    test('is in one that the phone was off for', () async {
      final (m, _) = await store.create(draft(['09:00', '20:00']));
      await sync();
      wait(const Duration(hours: 4));
      await store.answer(m.id, today, t('09:00'), DoseStatus.taken);
      await store.update(m, draft(['09:00', '20:00'], dose: '2 tablets'));
      await sync();
      phone.came.clear();
      now = DateTime(2026, 12, 26, 22);
      await sync(all: true);
      expect(cameWith(), ['26 20:00 1 tablet']);
      now = DateTime(2026, 12, 27, 12);
      await sync(all: true);
      expect(cameWith().last, '27 09:00 2 tablets');
    });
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
    final ids = [...phone.alarms.keys];
    await store.update(m, draft(['09:00'], name: 'Iron plus'));
    await sync();
    expect(phone.alarms.keys, ids);
    expect({for (final a in phone.alarms.values) a.name}, {'Iron plus'});
  });

  test('another time zone or exactness sets them all again', () async {
    await store.create(draft(['09:00', '21:00']));
    await sync();
    var changes = phone.changes;
    phone.zone = 'Europe/Lisbon';
    await sync();
    expect(phone.changes, changes += 14);
    phone.exact = false;
    await sync();
    expect(phone.changes, changes += 14);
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
    expect(phone.changes, changes + 14);
  });

  test('unreadable and doubled reminders are cleared', () {
    const r = Reminder(
      medicineId: 'a',
      due: ClockTime(9, 0),
      name: 'Iron',
      dose: '1',
      weekday: 6,
    );
    ScheduledReminder had(int id, Reminder? r) =>
        ScheduledReminder(id: id, reminder: r, zone: 'z', exact: true);
    final c = ReminderChanges.between(
      wanted: [r],
      scheduled: [had(3, null), had(4, r), had(5, r)],
      shown: const [],
      zone: 'z',
      exact: true,
      now: wall(),
    );
    expect(c.cancel, [3, 5]);
    expect(c.schedule, isEmpty);
    // From before every reminder had its weekday.
    final daily = jsonEncode({
      'slot': jsonEncode({'medicine': 'a', 'due': '09:00'}),
    });
    for (final bad in [
      null,
      '',
      'x',
      '[]',
      '{"slot":3}',
      '{"slot":"{}"}',
      daily,
    ]) {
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
      phone.knowsDates = false;
      addTearDown(() => phone.knowsDates = true);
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

    test('answers the open dose after its time was changed', () async {
      wait(const Duration(hours: 15, minutes: 3));
      final (from, undo) = await store.update(
        m,
        draft(['01:00', '20:00'], dose: '2 tablets'),
      );
      expect(from, today.addDays(1));
      await sync();
      expect(screen(), ['21:00 Iron']);
      expect(phone.screen.values.single.dose, '1 tablet');
      await press(takenButton);
      Future<List<String>> shown() async => [
        for (final d in await doses(today, today.addDays(1)))
          '${d.day.toString().substring(8)} ${d.due} ${d.dose} ${d.state.name}',
      ];
      expect(await shown(), [
        '26 21:00 1 tablet taken',
        '26 01:00 1 tablet upcoming',
        '27 20:00 2 tablets upcoming',
        '27 01:00 2 tablets upcoming',
      ]);
      // Undoing the change keeps the answer.
      await undo.undo();
      await sync();
      expect(await shown(), [
        '26 21:00 1 tablet taken',
        '26 01:00 1 tablet upcoming',
        '27 21:00 1 tablet upcoming',
        '27 01:00 1 tablet upcoming',
      ]);
      expect(screen(), isEmpty);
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
          .firstWhere(
            (a) => a.reminder.due == t('21:00') && a.reminder.weekday == 6,
          )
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
      expect(phone.alarms, hasLength(14));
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
    phone.passTo(wall());
    expect(phone.screen, hasLength(8));
    await sync();
    expect(screen(), ['09:00 Daily']);
    expect(phone.alarms, hasLength(8));
  });

  group('one that did not come in time', () {
    /// Runs [scene], then a sync, and has Android deliver what is overdue at
    /// each possible point: before the sync, before any step of it, or after.
    Future<void> inEveryOrder(
      Future<void> Function() scene,
      Future<void> Function(bool afterRestart) check,
    ) async {
      for (final all in [true, false]) {
        var steps = 1;
        for (var k = -1; k <= steps; k++) {
          await db.close();
          now = DateTime(2026, 12, 25, 6); // Friday.
          db = EverybitDatabase(NativeDatabase.memory());
          store = MedicineStore(db, now: () => now);
          phone = FakePhone(wall);
          await scene();
          if (k == -1) phone.passTo(wall());
          var step = 0;
          phone.meanwhile = () async {
            if (step++ == k) phone.passTo(wall());
          };
          await sync(all: all);
          steps = max(steps, step);
          phone
            ..meanwhile = null
            ..passTo(wall().add(const Duration(seconds: 10)));
          now = now.add(const Duration(seconds: 10));
          await check(all);
          // Opening the app changes nothing more.
          final rang = phone.came.length, shown = screen();
          await sync(all: true);
          expect(phone.came, hasLength(rang));
          expect(screen(), shown);
        }
        expect(steps, greaterThan(5));
      }
    }

    test('as the phone was off for the first evening', () async {
      await inEveryOrder(
        () async {
          now = DateTime(2026, 12, 25, 10);
          await store.create(draft(['09:00', '21:00']));
          await sync();
          now = DateTime(2026, 12, 25, 21, 10);
        },
        (_) async {
          expect(cameFor(phone), ['25 21:00 Iron']);
          expect(screen(), ['21:00 Iron']);
          wait(const Duration(hours: 12));
          expect(cameFor(phone), ['25 21:00 Iron', '26 09:00 Iron']);
        },
      );
    });

    test('leaves the screen when its day ends, not later', () async {
      await inEveryOrder(
        () async {
          await store.create(draft(['21:00']));
          await sync();
          now = DateTime(2026, 12, 25, 23, 30);
        },
        (afterRestart) async {
          expect(screen(), ['21:00 Iron']);
          if (!afterRestart) return;
          final gone = phone.goesAt.values.single;
          final end = DateTime.utc(2026, 12, 26, 4);
          expect(gone.difference(end).inMinutes.abs(), 0);
        },
      );
    });

    test('and is of yesterday is gone, and today’s still comes', () async {
      await inEveryOrder(
        () async {
          await store.create(draft(['09:00']));
          await sync();
          now = DateTime(2026, 12, 26, 8, 30);
        },
        (_) async {
          await sync();
          expect(screen(), isEmpty);
          // If Android was first, it said which day it was for.
          for (final (_, r) in phone.came) {
            expect(r.text, 'Due Friday at 09:00. 1 tablet');
          }
          phone.came.clear();
          wait(const Duration(hours: 1));
          expect(cameFor(phone), ['26 09:00 Iron']);
          expect(phone.came.single.$2.text, 'Due Saturday at 09:00. 1 tablet');
        },
      );
    });

    test('and whose day has just ended is let go', () async {
      await store.create(draft(['03:30']));
      await sync();
      now = DateTime(2026, 12, 27, 4, 10);
      await sync(all: true);
      expect(phone.came, isEmpty);
      phone.passTo(wall());
      expect(phone.came, isEmpty);
    });

    test('as you flew east over it', () async {
      await inEveryOrder(
        () async {
          now = DateTime(2026, 12, 25, 10);
          await store.create(draft(['09:00', '20:00']));
          await sync();
          wait(const Duration(hours: 16)); // 02:00 in London, on the 26th.
          phone.came.clear();
          phone.screen.clear();
          // Sleeps from then to a 09:00 dose of the new day, in Tokyo.
          now = DateTime(2026, 12, 26, 11);
          phone
            ..travel(const Duration(hours: 9))
            ..zone = 'Asia/Tokyo';
        },
        (_) async {
          expect(cameFor(phone), ['26 09:00 Iron']);
          expect(phone.came.single.$1.hour, 11);
          wait(const Duration(hours: 24));
          expect(cameFor(phone), [
            '26 09:00 Iron',
            '26 20:00 Iron',
            '27 09:00 Iron',
          ]);
        },
      );
    });

    test('is not shown when answered, or never asked for', () async {
      await inEveryOrder(
        () async {
          final (m, _) = await store.create(draft(['09:00', '12:00']));
          await store.create(draft(['09:00'], name: 'Quiet', remind: false));
          await sync();
          now = DateTime(2026, 12, 25, 8);
          await store.answer(
            m.id,
            LocalDay.ofWall(wall()),
            t('09:00'),
            DoseStatus.taken,
          );
          await sync();
          now = DateTime(2026, 12, 25, 11);
          // Its 09:00 and 10:00 had passed before it began.
          await store.create(draft(['09:00', '10:00'], name: 'New'));
        },
        (_) async {
          expect(phone.came, isEmpty);
          expect(screen(), isEmpty);
        },
      );
    });

    test('and has been swiped away stays away', () async {
      await store.create(draft(['09:00']));
      await sync();
      wait(const Duration(hours: 4));
      expect(cameFor(phone), ['26 09:00 Iron']);
      phone.screen.clear();
      // A restart, an hour of summer time or a flight to Paris, and the app.
      await sync(all: true);
      now = now.add(const Duration(hours: 1));
      phone
        ..travel(const Duration(hours: 1))
        ..zone = 'Europe/Paris';
      await sync(all: true);
      await sync();
      expect(cameFor(phone), ['26 09:00 Iron']);
      expect(screen(), isEmpty);
    });

    test('also when its time passes while the app is busy', () async {
      for (final late in [false, true]) {
        for (var k = 0; k < 12; k++) {
          await db.close();
          now = DateTime(2026, 12, 25, 8, 59);
          db = EverybitDatabase(NativeDatabase.memory());
          store = MedicineStore(db, now: () => now);
          phone = FakePhone(wall);
          await store.create(draft(['09:00']));
          await sync();
          var step = 0;
          phone.meanwhile = () async {
            if (step++ != k) return;
            now = DateTime(2026, 12, 25, 9, 0, 2);
            if (!late) phone.passTo(wall());
          };
          await sync(all: true);
          phone.meanwhile = null;
          now = DateTime(2026, 12, 25, 9, 1);
          phone.passTo(wall());
          expect(cameFor(phone), ['25 09:00 Iron'], reason: 'step $k, $late');
          expect(screen(), ['09:00 Iron']);
        }
      }
    });

    test('is not lost to a button pressed first', () async {
      final (m, _) = await store.create(draft(['09:00', '21:00']));
      await sync();
      wait(const Duration(hours: 4));
      final id = phone.screen.keys.single.$1;
      final payload = phone.alarms[id]!.payload;
      // The clock jumps over 21:00, and the zone changes. The button's own
      // sync can't tell what is overdue, and comes before the one that can.
      now = DateTime(2026, 12, 26, 22);
      phone
        ..travel(const Duration(hours: 12))
        ..zone = 'Asia/Tokyo'
        ..knowsDates = false;
      await saveReminderButton(
        store,
        phone,
        payload: payload,
        button: takenButton,
        now: () => now,
      );
      phone.knowsDates = true;
      await sync(all: true);
      expect(cameFor(phone), ['26 09:00 Iron', '26 21:00 Iron']);
      expect(screen(), ['21:00 Iron']);
      expect((await store.doses(today, today)).single.medicineId, m.id);
    });
  });

  test('after a flight west, the same dose is still meant', () async {
    await store.create(draft(['09:00']));
    await sync();
    wait(const Duration(hours: 4)); // 10:00 in Tokyo.
    expect(screen(), ['09:00 Iron']);
    final (id, _) = phone.screen.keys.single;
    final payload = phone.alarms[id]!.payload;
    now = DateTime(2026, 12, 26, 5);
    phone
      ..travel(const Duration(hours: -5))
      ..zone = 'Asia/Kolkata';
    // Its time is still to come here, so it waits for that.
    await sync(all: true);
    expect(screen(), isEmpty);
    // Pressed just before it went.
    await saveReminderButton(
      store,
      phone,
      payload: payload,
      button: takenButton,
      now: () => now,
    );
    expect((await store.doses(today.addDays(-9), today)).single.day, today);
    phone.came.clear();
    wait(const Duration(days: 1, hours: 5));
    expect(cameFor(phone), ['27 09:00 Iron']);
  });

  test('the words name the day on the calendar', () {
    Reminder r(String due, {int? weekday, LocalDay? day}) => Reminder(
      medicineId: 'a',
      due: t(due),
      name: 'Iron',
      dose: '2 drops',
      weekday: weekday,
      day: day,
    );
    expect(r('21:00', weekday: 5).text, 'Due Friday at 21:00. 2 drops');
    expect(r('01:00', weekday: 5).text, 'Due Saturday at 01:00. 2 drops');
    expect(r('01:00', weekday: 7).text, 'Due Monday at 01:00. 2 drops');
    expect(r('04:00', day: today).text, 'Due Saturday at 04:00. 2 drops');
  });

  group('the clock’s style', () {
    Set<String> times() => {
      for (final r in [...reminders(), ...phone.screen.values])
        r.text.split('. ').first.split(' at ').last,
    };

    test('changes the words of all reminders, and none sounds twice', () async {
      await store.create(draft(['09:00', '21:00']));
      phone.clock24 = false;
      await sync();
      expect(times(), {'9:00 AM', '9:00 PM'});
      wait(const Duration(hours: 4));
      expect(phone.screen.values.single.text, startsWith('Due Saturday at 9:'));
      // Android reports the change, and the app plans again in the background.
      phone.clock24 = true;
      await sync(all: true);
      expect(times(), {'09:00', '21:00'});
      expect(screen(), ['09:00 Iron']);
      expect(cameFor(phone), ['26 09:00 Iron']);
      final changes = phone.changes;
      await sync();
      expect(phone.changes, changes);
      wait(const Duration(days: 1));
      expect(cameFor(phone), [
        '26 09:00 Iron',
        '26 21:00 Iron',
        '27 09:00 Iron',
      ]);
    });

    test(
      'stays the same behind a reminder’s button, which can’t ask',
      () async {
        final (m, _) = await store.create(draft(['09:00']));
        phone.clock24 = false;
        // Next Saturday's is taken early, so that this weekday comes one by one
        // and a new one is needed after the button.
        await sync();
        wait(const Duration(hours: 4));
        final MapEntry(key: (id, _), value: r) = phone.screen.entries.single;
        phone.knowsDates = false;
        await saveReminderButton(
          store,
          phone,
          payload: phone.alarms[id]!.payload,
          button: takenButton,
          now: () => now,
        );
        expect((await store.doses(today, today)).single.medicineId, m.id);
        expect(r.hours24, isFalse);
        expect(phone.alarms, hasLength(7));
        expect(times(), {'9:00 AM'});
      },
    );

    test('of reminders from before 0.4.0 is 24 hours', () async {
      await store.create(draft(['09:00']));
      await sync();
      // They said nothing about it.
      for (final MapEntry(key: id, value: a) in {...phone.alarms}.entries) {
        final m = jsonDecode(a.payload) as Map..remove('hours24');
        phone.alarms[id] = (
          payload: jsonEncode(m),
          name: a.name,
          dose: a.dose,
          reminder: a.reminder,
          next: a.next,
          ahead: a.ahead,
        );
      }
      final changes = phone.changes;
      await sync();
      expect(phone.changes, changes);
      phone.clock24 = false;
      await sync();
      expect(phone.changes, changes + 7);
      expect(times(), {'9:00 AM'});
    });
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
    expect(phone.alarms, hasLength(1 + 3 * 7));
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
    expect(phone.alarms, hasLength(21));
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
    expect(phone.alarms, hasLength(maxTimesADay * 7));
    // The most that is ever needed: every dose of the day taken early.
    for (final d in await doses(today, today)) {
      await store.answer(d.medicine.id, d.day, d.due, DoseStatus.taken);
    }
    await sync();
    expect(phone.alarms.length, inInclusiveRange(maxTimesADay * 6, 400));
    wait(const Duration(days: 6, hours: 20));
    expect(phone.came, hasLength(maxTimesADay * 6));
    await sync();
    expect(phone.alarms, hasLength(maxTimesADay * 7));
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
            dose: '1',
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
    expect(reminders().map((r) => '${r.due} ${r.name}').toSet(), {
      '08:00 Restored',
    });
    expect(screen(), isEmpty);
    await source.db.close();
  });

  test('any mix of use: a reminder for each open dose, and no other', () async {
    var neededInAll = 0;
    for (var seed = 0; seed < 12; seed++) {
      final random = Random(seed);
      await db.close();
      // Never at the very moment that a dose is due. No real clock stops there,
      // and a dose that just began would then be both due and still to come.
      now = DateTime(2026, 3, 1, 6, seed, 30);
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
        dose: '${1 + random.nextInt(3)}',
        everyOther: random.nextInt(4) == 0
            ? LocalDay.ofWall(wall()).addDays(random.nextInt(2))
            : null,
        lastDay: random.nextInt(4) == 0
            ? LocalDay.ofWall(wall()).addDays(random.nextInt(90))
            : null,
      );
      for (var i = 0; i < 3; i++) {
        await store.create(draft(some(clock).take(3).toList(), name: 'n$i'));
      }
      final expected = <String>[];
      var logged = 0;
      for (var step = 0; step < 150; step++) {
        final medicines = await store.medicines();
        final m = medicines[random.nextInt(medicines.length)];
        switch (random.nextInt(9)) {
          case 0 || 6:
            await store.update(m, any());
          case 7 when random.nextInt(3) == 0:
            await store.update(m, needed);
          case 7 || 8:
            for (final m in medicines) {
              if (takesWhenNeeded(
                m,
                (await store.schedules()).where((s) => s.medicineId == m.id),
                LocalDay.ofWall(wall()),
              )) {
                await store.logNeeded(m.id);
                logged++;
              }
            }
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
              '${d.due} ${d.medicine.id} ${d.medicine.name}, ${d.dose}',
        };
        for (final r in phone.screen.values) {
          expect(
            open.contains('${r.due} ${r.medicineId} ${r.name}, ${r.dose}'),
            isTrue,
            reason: 'seed $seed, step $step: $r on the screen, open: $open',
          );
        }
        // Now and then a long time without the app, or with the phone off, or
        // a flight east.
        final from = wall();
        final minutes = random.nextInt(random.nextInt(8) == 0 ? 60000 : 900);
        final off = random.nextInt(4) == 0;
        final fly = !off && random.nextInt(8) == 0;
        if (off || fly) {
          final jump = Duration(minutes: fly ? minutes % 840 : minutes);
          if (fly) {
            phone
              ..travel(jump)
              ..zone = 'Zone/$step';
          }
          // Nothing stays on the screen of a phone that is turned off.
          if (off) phone.screen.clear();
          now = now.add(jump);
          // Android delivers what is overdue at any point of the sync, or
          // after it.
          var left = random.nextInt(12);
          phone.meanwhile = () async {
            if (left-- == 0) phone.passTo(wall());
          };
          await sync(all: random.nextBool());
          phone
            ..meanwhile = null
            ..passTo(wall());
          await sync();
        } else {
          wait(Duration(minutes: minutes));
        }
        for (final d in await doses(
          LocalDay.ofWall(from),
          LocalDay.ofWall(wall()),
        )) {
          final kept = !(off || fly) || d.day == LocalDay.ofWall(wall());
          if (d.answer == null &&
              kept &&
              d.medicine.remind &&
              d.wall.isAfter(from) &&
              !d.wall.isAfter(wall())) {
            expected.add('${d.wall} ${d.medicine.name}, ${d.dose}');
          }
        }
      }
      expect(
        [
          for (final (at, r) in phone.came)
            // One of a day gone by may come if Android is first. It says so,
            // and goes with the sync. After a week it names the same weekday
            // as one that is still to come.
            if (r.dayShownAt(at) == LocalDay.ofWall(at) &&
                !dueWall(r.dayShownAt(at), r.due).isAfter(at))
              '${dueWall(r.dayShownAt(at), r.due)} ${r.name}, ${r.dose}',
        ]..sort(),
        expected..sort(),
        reason: 'seed $seed',
      );
      expect(expected.length, greaterThan(100));
      // What you took when needed is all there, and in no count.
      final end = LocalDay.ofWall(wall());
      final all = [
        for (final d in await doses(LocalDay(2026, 3, 1), end))
          if (d.state != DoseState.upcoming) d,
      ];
      final extra = all.where((d) => d.asNeeded).toList();
      expect(extra, hasLength(logged), reason: 'seed $seed');
      neededInAll += logged;
      expect(
        DoseCount(all).total,
        all.length - extra.length,
        reason: 'seed $seed',
      );
    }
    expect(neededInAll, greaterThan(40));
  });

  test('Android finds the icon, receivers and entry point by name', () {
    String read(String path) => File(path).readAsStringSync();
    const res = 'android/app/src/main/res';
    for (final icon in ['ic_reminder', 'ic_evening']) {
      expect(File('$res/drawable/$icon.xml').existsSync(), isTrue);
      expect(read('$res/raw/keep_reminders.xml'), contains('@drawable/$icon'));
    }
    final evening = read('lib/platform/evening_reminders.dart');
    expect(evening, contains("icon: 'ic_evening'"));
    expect(evening, contains('groupKey: _channelId'));
    final shared = read('lib/platform/notifications.dart');
    expect(shared, contains("'ic_reminder'"));
    final kotlin = read(
      'android/app/src/main/kotlin/com/sapieonic/everybit/ReminderReceiver.kt',
    );
    final dart = read('lib/platform/reminder_background.dart');
    expect(
      kotlin,
      contains('"package:everybit/platform/reminder_background.dart"'),
    );
    expect(kotlin, contains('"rebuildReminders"'));
    expect(dart, contains('rebuildReminders()'));
    final alarms = read(
      'android/app/src/main/kotlin/com/sapieonic/everybit/ReminderAlarms.kt',
    );
    final phone = read('lib/platform/reminders.dart');
    for (final name in [
      'com.sapieonic.everybit/reminders',
      'done',
      'setFor',
      'hours24',
      'lockScreenWords',
    ]) {
      expect(alarms, contains('"$name"'));
      expect(dart + phone + shared, contains("'$name'"));
    }
    expect('@pragma(\'vm:entry-point\')'.allMatches(dart), hasLength(2));
    // What a locked screen shows depends on these three.
    expect(
      read('android/app/src/main/AndroidManifest.xml'),
      // In full: Android would look for ".AppParts" under the name of the
      // installed app, which is another one in a development build.
      contains('android:appComponentFactory="com.sapieonic.everybit.AppParts"'),
    );
    final words = read(
      'android/app/src/main/kotlin/com/sapieonic/everybit/LockScreenWords.kt',
    );
    expect(words, contains('class AppParts :'));
    expect(phone, contains('NotificationVisibility.private'));
    expect(phone, contains('AndroidNotificationCategory.reminder'));
  });
}
