import 'dart:io';
import 'dart:math';

import 'package:drift/drift.dart' show ApplyInterceptor, driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:everybit/data/database.dart';
import 'package:everybit/data/medicine_store.dart';
import 'package:everybit/data/retry_busy.dart';
import 'package:everybit/domain/day.dart';
import 'package:everybit/domain/doses.dart';
import 'package:everybit/domain/medicine.dart';
import 'package:everybit/domain/reminder_plan.dart';
import 'package:everybit/domain/tracker_type.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart' show sqlite3;

import 'helpers.dart';

ClockTime t(String s) => ClockTime.parse(s);

MedicineDraft draft(
  List<String> times, {
  String name = 'Iron',
  Set<int> weekdays = MedicineDraft.everyDay,
  bool remind = true,
  String dose = '1 tablet',
}) => MedicineDraft(
  name: name,
  dose: dose,
  times: [for (final x in times) t(x)],
  weekdays: weekdays,
  remind: remind,
);

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  late EverybitDatabase db;
  late MedicineStore store;
  late DateTime now;
  final today = LocalDay(2026, 12, 26); // A Saturday.

  setUp(() {
    now = DateTime(2026, 12, 26, 12);
    db = EverybitDatabase(NativeDatabase.memory());
    store = MedicineStore(db, now: () => now);
  });
  tearDown(() => db.close());

  Future<List<DueDose>> on(LocalDay day) async => dosesOn(
    day,
    medicines: await store.medicines(),
    schedules: await store.schedules(),
    doses: await store.doses(day, day),
    now: Moment.fromLocal(now).wall,
  );
  Future<List<String>> due(LocalDay day) async => [
    for (final d in await on(day))
      d.answer == null ? '${d.due}' : '${d.due} ${d.state.name}',
  ];
  Future<List<String>> withDose(LocalDay day) async => [
    for (final d in await on(day)) '${d.due} ${d.dose} ${d.state.name}',
  ];
  Future<List<String>> everything() async => [
    ...fields(await store.medicines()),
    ...fields(await store.schedules())..sort(),
    ...fields(await db.select(db.doses).get())..sort(),
  ];

  /// A medicine that has been taken this way for days.
  Future<Medicine> longAgo(List<String> times) async {
    now = DateTime(2026, 12, 20, 5);
    final (m, _) = await store.create(draft(times));
    now = DateTime(2026, 12, 26, 12);
    return m;
  }

  group('a new medicine', () {
    test('starts today with the times still to come', () async {
      await store.create(draft(['09:00', '12:00', '21:00', '01:00']));
      expect(await due(today.addDays(-1)), isEmpty);
      expect(await due(today), ['21:00', '01:00']);
      expect(await due(today.addDays(1)), ['09:00', '12:00', '21:00', '01:00']);
    });

    test('added late in the evening starts tomorrow', () async {
      now = DateTime(2026, 12, 26, 23);
      await store.create(draft(['09:00']));
      expect(await due(today), isEmpty);
      expect(await due(today.addDays(1)), ['09:00']);
    });

    test('added after midnight still belongs to the evening before', () async {
      now = DateTime(2026, 12, 27, 0, 30);
      await store.create(draft(['09:00', '01:00']));
      expect(await due(today), ['01:00']);
      expect(await due(today.addDays(1)), ['09:00', '01:00']);
    });

    test('is checked before it is saved', () async {
      Future<void> refused(MedicineDraft d) =>
          expectLater(store.create(d), throwsA(isA<InvalidValue>()));
      await refused(draft(['09:00'], name: ' '));
      await refused(draft([]));
      await refused(draft(['09:00', '09:00']));
      await refused(draft(['09:00'], weekdays: {}));
      await refused(
        const MedicineDraft(name: 'Iron', dose: ' ', times: [ClockTime(9, 0)]),
      );
      expect(await store.medicines(), isEmpty);
      expect(await store.schedules(), isEmpty);
    });

    test('can be undone until a dose has been answered', () async {
      final (_, undo) = await store.create(draft(['21:00']));
      await undo.undo();
      expect(await everything(), isEmpty);

      final (m, undoLater) = await store.create(draft(['21:00']));
      await store.answer(m.id, today, t('21:00'), DoseStatus.taken);
      final before = await everything();
      await expectLater(undoLater.undo(), throwsA(anything));
      expect(await everything(), before);
    });

    test('is refused when Android would run out of reminders', () async {
      final many = [
        for (var h = 0; h < 24; h++) ...['$h:00'.padLeft(5, '0')],
      ];
      await store.create(draft(many, name: 'a'));
      final (b, _) = await store.create(draft(many, name: 'b'));
      final (c, _) = await store.create(draft(['09:00', '10:00'], name: 'c'));
      await expectLater(
        store.create(draft(['09:00'], name: 'd')),
        throwsA(isA<InvalidValue>()),
      );
      // Without a reminder there is no limit.
      final (d, _) = await store.create(
        draft(['09:00'], name: 'd', remind: false),
      );
      await expectLater(
        store.update(d, draft(['09:00'], name: 'd')),
        throwsA(isA<InvalidValue>()),
      );
      await expectLater(
        store.update(c, draft(['09:00', '10:00', '11:00'], name: 'c')),
        throwsA(isA<InvalidValue>()),
      );
      // Saving one that fits doesn't count itself twice.
      await store.update(c, draft(['09:00', '11:00'], name: 'c'));
      await store.stop(b);
      await store.update(d, draft(['09:00'], name: 'd'));
      await expectLater(store.restart(b), throwsA(isA<InvalidValue>()));
      expect(maxTimesADay * 7, lessThanOrEqualTo(maxReminders));
    });
  });

  group('changing the times', () {
    test('never touches a day that is over', () async {
      final m = await longAgo(['09:00', '21:00']);
      final (from, _) = await store.update(m, draft(['09:00', '20:00']));
      expect(from, today);
      expect(await due(today), ['09:00', '20:00']);
      expect(await due(today.addDays(-1)), ['09:00', '21:00']);
      expect(await due(today.addDays(-6)), ['09:00', '21:00']);
      expect(await due(today.addDays(1)), ['09:00', '20:00']);
    });

    test('counts from today, without new times already past', () async {
      final m = await longAgo(['09:00', '21:00']);
      await store.update(m, draft(['09:00', '10:00', '22:00']));
      // 09:00 was due today anyway, so it stays unanswered. 10:00 was not.
      expect(await due(today), ['09:00', '22:00']);
      expect(await due(today.addDays(1)), ['09:00', '10:00', '22:00']);
    });

    test('a dose already taken today is not asked for again', () async {
      final m = await longAgo(['09:00']);
      await store.answer(m.id, today, t('09:00'), DoseStatus.taken);
      final (from, _) = await store.update(m, draft(['21:00']));
      expect(from, today.addDays(1));
      expect(await due(today), ['09:00 taken']);
      expect(await due(today.addDays(1)), ['21:00']);
    });

    test('an open dose of today doesn’t vanish', () async {
      final m = await longAgo(['09:00', '21:00']);
      final before = await everything();
      for (final change in [
        draft(['08:30', '20:00']),
        draft(['11:00']),
        draft(['23:00']),
        draft(['09:00', '21:00'], weekdays: {1, 2, 3}),
      ]) {
        final (from, undo) = await store.update(m, change);
        expect(from, today.addDays(1));
        expect(await due(today), ['09:00', '21:00']);
        expect(await due(today.addDays(-1)), ['09:00', '21:00']);
        // 28 December is a Monday.
        expect(await due(today.addDays(2)), change.times.map((t) => '$t'));
        await undo.undo();
        expect(await everything(), before);
      }
      // It can still be answered, and changed back.
      await store.update(m, draft(['08:30']));
      await store.answer(m.id, today, t('09:00'), DoseStatus.taken);
      final (from, _) = await store.update(m, draft(['09:00', '21:00']));
      expect(from, today);
      expect(await due(today), ['09:00 taken', '21:00']);
      expect(await due(today.addDays(1)), ['09:00', '21:00']);
    });

    test('an open dose survives stopping, a change and a restart', () async {
      final m = await longAgo(['09:00', '21:00']);
      await store.stop(m);
      await store.update(m, draft(['08:30', '20:00'], dose: '2 tablets'));
      expect(await withDose(today), ['09:00 1 tablet due']);
      final (from, _) = await store.restart(m);
      expect(from, today.addDays(1));
      expect(await withDose(today), ['09:00 1 tablet due']);
      expect(await due(today.addDays(1)), ['08:30', '20:00']);
    });

    test('another dose can move today when the taken one stays', () async {
      final m = await longAgo(['09:00', '20:00']);
      await store.answer(m.id, today, t('09:00'), DoseStatus.taken);
      final (from, _) = await store.update(m, draft(['09:00', '21:00']));
      expect(from, today);
      expect(await due(today), ['09:00 taken', '21:00']);
    });

    test('again on the same day replaces the first change', () async {
      final m = await longAgo(['19:00']);
      await store.update(m, draft(['20:00']));
      await store.update(m, draft(['21:00']));
      await store.update(m, draft(['22:00']));
      expect(await due(today.addDays(-1)), ['19:00']);
      expect(await due(today), ['22:00']);
      expect(await due(today.addDays(1)), ['22:00']);
      expect(await store.schedules(), hasLength(2));
    });

    test('a typing mistake on the first day leaves nothing behind', () async {
      now = DateTime(2026, 12, 26, 7);
      final (m, _) = await store.create(draft(['09:00', '12:00']));
      await store.update(m, draft(['19:00']));
      expect(await due(today), ['19:00']);
      expect(await store.schedules(), hasLength(1));
    });

    test('weekdays change too', () async {
      final m = await longAgo(['21:00']);
      await store.update(
        m,
        draft(['21:00'], weekdays: {DateTime.monday, DateTime.sunday}),
      );
      expect(await due(today), isEmpty);
      expect(await due(today.addDays(1)), ['21:00']);
      expect(await due(today.addDays(2)), ['21:00']);
      expect(await due(today.addDays(3)), isEmpty);
      expect(await due(today.addDays(-3)), ['21:00']);
    });

    test('a new name or reminder leaves the times alone', () async {
      final m = await longAgo(['09:00']);
      final rules = fields(await store.schedules());
      final (from, undo) = await store.update(
        m,
        draft(['09:00'], name: ' Iron plus ', remind: false),
      );
      expect(from, null);
      expect(fields(await store.schedules()), rules);
      final saved = (await store.medicines()).single;
      expect((saved.name, saved.remind), ('Iron plus', false));
      await undo.undo();
      expect((await store.medicines()).single, m);
    });
  });

  group('changing the dose', () {
    test('counts from today, and earlier days keep the old one', () async {
      final m = await longAgo(['09:00', '21:00']);
      await store.answer(m.id, today.addDays(-1), t('09:00'), DoseStatus.taken);
      final before = await everything();
      final (from, undo) = await store.update(
        m,
        draft(['09:00', '21:00'], dose: '2 tablets'),
      );
      expect(from, today);
      expect(await withDose(today.addDays(-1)), [
        '09:00 1 tablet taken',
        '21:00 1 tablet missed',
      ]);
      expect(await withDose(today), [
        '09:00 2 tablets due',
        '21:00 2 tablets upcoming',
      ]);
      expect(await store.schedules(), hasLength(2));
      await undo.undo();
      expect(await everything(), before);
    });

    test('waits for tomorrow once today has an answer', () async {
      final m = await longAgo(['09:00', '21:00']);
      // Also when the answer came early.
      await store.answer(m.id, today, t('21:00'), DoseStatus.skipped);
      for (final dose in ['2 tablets', '3 tablets']) {
        final (from, _) = await store.update(
          m,
          draft(['09:00', '21:00', '23:00'], dose: dose),
        );
        expect(from, today.addDays(1));
        expect(await withDose(today), [
          '09:00 1 tablet due',
          '21:00 1 tablet skipped',
        ]);
        expect(await withDose(today.addDays(1)), [
          for (final t in ['09:00', '21:00', '23:00']) '$t $dose upcoming',
        ]);
      }
      expect((await store.medicines()).single.dose, '3 tablets');
      // And back to what it was starts at once.
      final (from, _) = await store.update(m, draft(['09:00', '21:00']));
      expect(from, today);
      expect(await withDose(today.addDays(1)), [
        '09:00 1 tablet upcoming',
        '21:00 1 tablet upcoming',
      ]);
    });

    test('of a stopped medicine is for when it starts again', () async {
      final m = await longAgo(['09:00', '21:00']);
      await store.answer(m.id, today, t('09:00'), DoseStatus.taken);
      await store.stop(m);
      await store.update(m, draft(['09:00', '21:00'], dose: '2 tablets'));
      expect(await withDose(today), ['09:00 1 tablet taken']);
      now = DateTime(2026, 12, 28, 6);
      final (from, _) = await store.restart(m);
      expect(from, today.addDays(2));
      expect(await withDose(today), ['09:00 1 tablet taken']);
      expect(await due(today.addDays(1)), isEmpty);
      expect(await withDose(today.addDays(2)), [
        '09:00 2 tablets upcoming',
        '21:00 2 tablets upcoming',
      ]);
    });
  });

  group('stopping', () {
    test('keeps what was due and drops the rest of the day', () async {
      final m = await longAgo(['09:00', '15:00', '18:00', '21:00']);
      await store.answer(m.id, today, t('18:00'), DoseStatus.taken);
      await store.stop(m);
      expect(await due(today), ['09:00', '18:00 taken']);
      expect(await due(today.addDays(-1)), [
        '09:00',
        '15:00',
        '18:00',
        '21:00',
      ]);
      expect(await due(today.addDays(1)), isEmpty);
    });

    test('and starting later leaves the days between empty', () async {
      final m = await longAgo(['09:00', '21:00']);
      await store.stop(m);
      now = DateTime(2026, 12, 30, 12);
      final day = LocalDay(2026, 12, 30);
      await store.restart((await store.medicines()).single);
      expect(await due(day.addDays(-1)), isEmpty);
      expect(await due(day), ['21:00']);
      expect(await due(day.addDays(1)), ['09:00', '21:00']);
      expect(await due(today), ['09:00']);
      expect((await store.medicines()).single.stopped, isFalse);
    });

    test('and starting again on the same day loses nothing', () async {
      final m = await longAgo(['09:00', '21:00']);
      await store.answer(m.id, today, t('09:00'), DoseStatus.taken);
      await store.stop(m);
      await store.restart((await store.medicines()).single);
      expect(await due(today), ['09:00 taken', '21:00']);
      expect(await due(today.addDays(1)), ['09:00', '21:00']);
    });

    test('a stopped medicine can change its times for later', () async {
      final m = await longAgo(['09:00', '21:00']);
      await store.stop(m);
      now = DateTime(2026, 12, 28, 6);
      final day = LocalDay(2026, 12, 28);
      await store.update((await store.medicines()).single, draft(['10:00']));
      expect(await due(day), isEmpty);
      expect(await due(day.addDays(1)), isEmpty);
      await store.restart((await store.medicines()).single);
      expect(await due(day), ['10:00']);
      expect(await due(day.addDays(-1)), isEmpty);
    });
  });

  test('undo puts everything back exactly', () async {
    final m = await longAgo(['09:00', '21:00']);
    await store.answer(m.id, today, t('09:00'), DoseStatus.taken);
    final before = await everything();
    final (_, undoUpdate) = await store.update(
      m,
      draft(['10:00'], name: 'x', weekdays: {1}, remind: false),
    );
    expect(await everything(), isNot(before));
    await undoUpdate.undo();
    expect(await everything(), before);

    final undoStop = await store.stop(m);
    expect(await everything(), isNot(before));
    final stopped = await everything();
    final (_, undoStart) = await store.restart(
      (await store.medicines()).single,
    );
    await undoStart.undo();
    expect(await everything(), stopped);
    await undoStop.undo();
    expect(await everything(), before);
  });

  group('an answer', () {
    late Medicine m;
    setUp(() async => m = await longAgo(['09:00', '21:00']));
    Future<Dose> only() => db.select(db.doses).getSingle();

    test('given twice is one row, with the time of the first', () async {
      await store.answer(m.id, today, t('09:00'), DoseStatus.taken);
      final first = await only();
      expect(first.at, now.toUtc());
      now = now.add(const Duration(minutes: 5));
      final undo = await store.answer(
        m.id,
        today,
        t('09:00'),
        DoseStatus.taken,
      );
      expect(await only(), first);
      await undo.undo();
      expect(await only(), first);
    });

    test('from the reminder and the app at once is still one row', () async {
      final folder = Directory.systemTemp.createTempSync('everybit');
      addTearDown(() => folder.deleteSync(recursive: true));
      EverybitDatabase open() => EverybitDatabase(
        NativeDatabase.createInBackground(
          File('${folder.path}/x.db'),
          setup: (db) => db.execute('PRAGMA busy_timeout = 5000'),
        ).interceptWith(RetryWhenBusy()),
      );
      final app = open(), reminder = open();
      final a = MedicineStore(app, now: () => now);
      final (m, _) = await a.create(draft(['21:00']));
      final b = MedicineStore(reminder, now: () => now);
      await b.medicines();
      for (var i = 0; i < 20; i++) {
        final day = today.addDays(-i);
        await Future.wait([
          a.answer(m.id, day, t('21:00'), DoseStatus.taken),
          b.answer(m.id, day, t('21:00'), DoseStatus.taken),
          a.update(m, draft(['21:00'], name: 'Iron $i')),
        ]);
      }
      expect(await app.select(app.doses).get(), hasLength(20));
      await app.close();
      await reminder.close();
    });

    test('waits for a database that is busy, but not forever', () async {
      final folder = Directory.systemTemp.createTempSync('everybit');
      addTearDown(() => folder.deleteSync(recursive: true));
      final file = File('${folder.path}/x.db');
      // Gives up at once, as SQLite does when waiting could never end.
      final app = EverybitDatabase(
        NativeDatabase.createInBackground(
          file,
          setup: (db) => db.execute('PRAGMA busy_timeout = 0'),
        ).interceptWith(RetryWhenBusy()),
      );
      final a = MedicineStore(app, now: () => now);
      final (m, _) = await a.create(draft(['21:00']));
      final other = sqlite3.open(file.path)..execute('BEGIN EXCLUSIVE');
      final saved = a.answer(m.id, today, t('21:00'), DoseStatus.taken);
      await Future<void>.delayed(const Duration(milliseconds: 100));
      other.execute('ROLLBACK');
      await saved;
      expect(await a.doses(today, today), hasLength(1));
      other.execute('BEGIN EXCLUSIVE');
      await expectLater(a.stop(m), throwsA(anything));
      other.close();
      expect((await a.medicines()).single.stopped, isFalse);
      await app.close();
    });

    test('can change, get another time, be cleared, and be undone', () async {
      await store.answer(m.id, today, t('09:00'), DoseStatus.taken);
      final first = await only();
      now = now.add(const Duration(minutes: 5));
      final undoSkip = await store.answer(
        m.id,
        today,
        t('09:00'),
        DoseStatus.skipped,
      );
      final skipped = await only();
      expect(
        (skipped.id, skipped.status, skipped.at, skipped.createdAt),
        (first.id, DoseStatus.skipped, now.toUtc(), first.createdAt),
      );
      await undoSkip.undo();
      expect(await only(), first);

      final undoTime = await store.answer(
        m.id,
        today,
        t('09:00'),
        DoseStatus.taken,
        at: Moment(now.toUtc().subtract(const Duration(hours: 3)), india),
      );
      final timed = await only();
      expect(
        (timed.at, timed.offsetMinutes),
        (now.toUtc().subtract(const Duration(hours: 3)), 330),
      );
      await undoTime.undo();
      expect(await only(), first);

      final undoClear = await store.clearAnswer(first);
      expect(await db.select(db.doses).get(), isEmpty);
      // Answered again before Undo: still one row, and Undo wins.
      await store.answer(m.id, today, t('09:00'), DoseStatus.skipped);
      await undoClear.undo();
      expect(await only(), first);
    });

    test('of nothing before is removed by undo', () async {
      final undo = await store.answer(
        m.id,
        today,
        t('09:00'),
        DoseStatus.skipped,
      );
      await undo.undo();
      expect(await db.select(db.doses).get(), isEmpty);
    });

    test('cannot be from the future', () async {
      final soon = Moment.fromLocal(now.add(const Duration(hours: 1)));
      await expectLater(
        store.answer(m.id, today, t('09:00'), DoseStatus.taken, at: soon),
        throwsA(isA<InvalidValue>()),
      );
      await expectLater(
        store.answer(m.id, today.addDays(1), t('09:00'), DoseStatus.taken),
        throwsA(isA<InvalidValue>()),
      );
      expect(await db.select(db.doses).get(), isEmpty);
    });
  });

  test('past days and answers survive any mix of changes', () async {
    final random = Random(7);
    List<T> some<T>(List<T> all) {
      final n = 1 + random.nextInt(3);
      return (List.of(all)..shuffle(random)).take(n).toList();
    }

    const clock = ['01:00', '03:30', '04:00', '09:00', '14:00', '23:59'];
    now = DateTime(2026, 11, 1, 6);
    await store.create(draft(['09:00', '21:00']));
    final over = <LocalDay, List<String>>{};
    for (var step = 0; step < 400; step++) {
      final before = LocalDay.ofWall(now);
      now = now.add(Duration(minutes: random.nextInt(600)));
      // What a day looked like the moment it ended must never change.
      for (
        var d = before;
        d.compareTo(LocalDay.ofWall(now)) < 0;
        d = d.addDays(1)
      ) {
        over[d] = await withDose(d);
      }
      final m = (await store.medicines()).single;
      final today = LocalDay.ofWall(now);
      final answered = {for (final d in await store.doses(today, today)) d.due};
      // Neither may an open dose of today vanish, nor what you took change.
      final had = {
        for (final d in await on(today))
          if (d.state == DoseState.due)
            '${d.due}'
          else if (d.answer != null)
            '${d.due} ${d.dose}',
      };
      switch (random.nextInt(5)) {
        case 0:
          await store.update(
            m,
            draft(
              some(clock),
              weekdays: some([1, 2, 3, 4, 5, 6, 7]).toSet(),
              dose: '${1 + random.nextInt(3)}',
            ),
          );
        case 1:
          await store.stop(m);
        case 2:
          await store.restart(m);
        case 3:
          final (_, undo) = await store.update(m, draft(some(clock)));
          await undo.undo();
        default:
          final open = [
            for (final d in await on(today))
              if (d.answer == null) d,
          ];
          if (open.isEmpty) continue;
          answered.add(open.first.due);
          await store.answer(m.id, today, open.first.due, DoseStatus.taken);
      }
      final has = await on(today);
      expect({
        for (final d in has)
          if (d.answer != null) d.due,
      }, answered);
      expect({
        for (final d in has) ...{'${d.due}', '${d.due} ${d.dose}'},
      }, containsAll(had));
    }
    expect(over.length, greaterThan(60));
    for (final MapEntry(key: day, value: doses) in over.entries) {
      expect(await withDose(day), doses, reason: '$day');
    }
  });
}
