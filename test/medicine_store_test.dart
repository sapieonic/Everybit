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
  LocalDay? everyOther,
  LocalDay? lastDay,
  Set<String> taken = const {},
}) => MedicineDraft(
  name: name,
  dose: dose,
  times: [for (final x in times) t(x)],
  weekdays: weekdays,
  remind: remind,
  everyOther: everyOther,
  lastDay: lastDay,
  taken: {for (final x in taken) t(x)},
);

MedicineDraft needed({String dose = '500 mg'}) => MedicineDraft(
  name: 'Paracetamol',
  dose: dose,
  times: const [],
  whenNeeded: true,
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
    for (final d in await on(day))
      '${d.due} ${d.dose} ${d.state.name}${d.asNeeded ? ' needed' : ''}',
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

  /// A clock time of [day], in the time zone of the phone.
  Moment wallOn(LocalDay day, String time) =>
      Moment.fromPhoneWall(dueWall(day, t(time)));

  group('when needed', () {
    late Medicine m;
    setUp(() async {
      now = DateTime(2026, 12, 20, 5);
      (m, _) = await store.create(needed());
      now = DateTime(2026, 12, 26, 12, 5);
    });
    Future<List<String>> log(LocalDay day) async => [
      for (final d in await on(day))
        '${d.due} ${d.dose}${d.asNeeded ? ', needed' : ' ${d.state.name}'}',
    ];
    DoseCount count(List<DueDose> doses) => DoseCount(doses);

    test('asks for nothing, and what you log is in no count', () async {
      expect(m.remind, isFalse);
      expect(await due(today), isEmpty);
      final undo = await store.logNeeded(m.id);
      final dose = (await on(today)).single;
      expect((dose.asNeeded, dose.state), (true, DoseState.taken));
      expect(dose.answer!.at, now.toUtc());
      expect(await log(today), ['12:05 500 mg, needed']);
      expect(count(await on(today)).total, 0);
      expect(await store.next(m.id), null);
      await undo.undo();
      expect(await due(today), isEmpty);
    });

    test('two in the same minute are both kept, at their real time', () async {
      await store.logNeeded(m.id);
      now = now.add(const Duration(seconds: 20));
      final undo = await store.logNeeded(m.id);
      final both = await on(today);
      expect([for (final d in both) '${d.due}'], ['12:05', '12:06']);
      expect(both.last.answer!.at, now.toUtc());
      await undo.undo();
      expect(await log(today), ['12:05 500 mg, needed']);
      // The last minute of a day has none after it.
      final last = wallOn(today.addDays(-1), '03:59');
      await store.logNeeded(m.id, at: last);
      await store.logNeeded(m.id, at: last);
      expect(await log(today.addDays(-1)), [
        '03:58 500 mg, needed',
        '03:59 500 mg, needed',
      ]);
    });

    test('a time can be corrected, also to another day, and undone', () async {
      await store.logNeeded(m.id);
      await store.logNeeded(m.id, at: wallOn(today, '09:00'));
      final before = await everything();
      final second = (await on(today)).last.answer!;
      final undo = await store.moveNeeded(second, wallOn(today, '09:00'));
      expect(await log(today), [
        '09:00 500 mg, needed',
        '09:01 500 mg, needed',
      ]);
      await undo.undo();
      expect(await everything(), before);
      final night = wallOn(today.addDays(-1), '01:30');
      final back = await store.moveNeeded(second, night);
      expect(await log(today), ['09:00 500 mg, needed']);
      expect(await log(today.addDays(-1)), ['01:30 500 mg, needed']);
      expect((await on(today.addDays(-1))).single.answer!.id, second.id);
      // Logged in its place meanwhile, and still nothing is lost.
      await store.logNeeded(m.id);
      await back.undo();
      expect(await log(today), [
        '09:00 500 mg, needed',
        '12:05 500 mg, needed',
        '12:06 500 mg, needed',
      ]);
      final remove = await store.removeNeeded((await on(today)).first.answer!);
      expect(await on(today), hasLength(2));
      await remove.undo();
      expect(await on(today), hasLength(3));
      await expectLater(
        store.logNeeded(m.id, at: wallOn(today, '12:30')),
        throwsA(isA<InvalidValue>()),
      );
    });

    test('one taken before a flight keeps the time of that place', () async {
      // Three hours ago, where the clock was five hours ahead.
      final here = Moment.fromLocal(now);
      final there = Moment(
        here.utc.subtract(const Duration(hours: 3)),
        here.offset + const Duration(hours: 5),
      );
      await store.logNeeded(m.id, at: there);
      final undo = await store.logNeeded(m.id);
      expect(await log(today), [
        '12:05 500 mg, needed',
        '14:05 500 mg, needed',
      ]);
      // The last one is the one you really took last.
      expect((await store.watchLastTaken(m.id).first)!.at, here.utc);
      await undo.undo();
      final kept = (await on(today)).single.answer!;
      expect(kept.at, there.utc);
      expect(kept.offsetMinutes, there.offset.inMinutes);
    });

    test('a new dose leaves the days before alone', () async {
      await store.logNeeded(m.id, at: wallOn(today.addDays(-1), '09:00'));
      final (from, _) = await store.update(m, needed(dose: '1 g'));
      expect(from, today);
      await store.logNeeded(m.id);
      expect(await log(today.addDays(-1)), ['09:00 500 mg, needed']);
      expect(await log(today), ['12:05 1 g, needed']);
      // What you took today was the old dose.
      final (later, _) = await store.update(m, needed(dose: '2 g'));
      expect(later, today.addDays(1));
      expect(await log(today), ['12:05 1 g, needed']);
      now = DateTime(2026, 12, 27, 9);
      await store.logNeeded(m.id);
      expect(await log(today.addDays(1)), ['09:00 2 g, needed']);
      expect(await log(today), ['12:05 1 g, needed']);
    });

    test('counts on days from before you added it too', () async {
      final before = await everything();
      final long = LocalDay(2026, 12, 1);
      final undo = await store.logNeeded(m.id, at: wallOn(long, '09:00'));
      expect(await log(long), ['09:00 500 mg, needed']);
      expect(count(await on(long)).total, 0);
      expect(currentSchedule(await store.schedules())!.lastDay, null);
      await undo.undo();
      expect(await everything(), before);
    });

    test(
      'from set times: today keeps what was due, and it starts now',
      () async {
        final m = await longAgo(['09:00', '11:00', '21:00']);
        await store.answer(m.id, today, t('09:00'), DoseStatus.taken);
        final (from, undo) = await store.update(m, needed());
        expect(from, today);
        // 11:00 was open, and the evening is not asked for any more.
        expect(await log(today), [
          '09:00 1 tablet taken',
          '11:00 1 tablet due',
        ]);
        expect(await due(today.addDays(-1)), ['09:00', '11:00', '21:00']);
        // Not an answer to the one of 11:00.
        await store.logNeeded(m.id, at: wallOn(today, '11:00'));
        expect(await log(today), [
          '09:00 1 tablet taken',
          '11:00 1 tablet due',
          '11:01 500 mg, needed',
        ]);
        expect(count(await on(today)).total, 2);
        expect(await due(today.addDays(1)), isEmpty);
        // Undo would turn it into one that was due.
        final before = await everything();
        await expectLater(undo.undo(), throwsA(isA<InvalidValue>()));
        expect(await everything(), before);
        // On a day with set times, one you needed is still that.
        await store.logNeeded(m.id, at: wallOn(today.addDays(-1), '15:00'));
        final d = (await on(today.addDays(-1)))
            .firstWhere((d) => d.due == t('15:00'));
        expect((d.asNeeded, d.dose), (true, '1 tablet'));
        expect(count(await on(today.addDays(-1))).total, 3);
      },
    );

    test('to set times: from today, or tomorrow once you took one', () async {
      final (from, undo) = await store.update(m, draft(['09:00', '21:00']));
      expect(from, today);
      expect(await due(today), ['21:00']);
      await undo.undo();
      await store.logNeeded(m.id);
      final (later, _) = await store.update(m, draft(['09:00', '21:00']));
      expect(later, today.addDays(1));
      expect(await log(today), ['12:05 500 mg, needed']);
      // Until then you can log another.
      await store.logNeeded(m.id);
      expect(await on(today), hasLength(2));
      expect(count(await on(today)).total, 0);
      now = DateTime(2026, 12, 27, 12);
      await expectLater(store.logNeeded(m.id), throwsA(isA<InvalidValue>()));
      expect(await due(today.addDays(1)), ['09:00', '21:00']);
      // A dose from then can't move to a day with set times.
      await expectLater(
        store.moveNeeded(
          (await on(today)).first.answer!,
          wallOn(today.addDays(1), '08:00'),
        ),
        throwsA(isA<InvalidValue>()),
      );
      expect(await on(today), hasLength(2));
    });

    test('stops and starts', () async {
      await store.logNeeded(m.id);
      await store.stop(m);
      expect(await log(today), ['12:05 500 mg, needed']);
      await expectLater(store.logNeeded(m.id), throwsA(isA<InvalidValue>()));
      await store.restart((await store.medicines()).single);
      await store.logNeeded(m.id);
      expect(await on(today), hasLength(2));
      expect((await on(today)).every((d) => d.asNeeded), isTrue);
    });

    test('knows when you last took one, whatever day', () async {
      expect(await store.watchLastTaken(m.id).first, null);
      await store.logNeeded(m.id, at: wallOn(today, '08:00'));
      await store.logNeeded(m.id, at: wallOn(today.addDays(-2), '23:00'));
      expect(
        (await store.watchLastTaken(m.id).first)!.at,
        wallOn(today, '08:00').utc,
      );
    });
  });

  group('a last day', () {
    test('ends the course, and nothing asks for more', () async {
      now = DateTime(2026, 12, 26, 6);
      final last = today.addDays(6);
      final (m, _) = await store.create(
        draft(['09:00', '01:00'], lastDay: last),
      );
      expect(await due(last), ['09:00', '01:00']);
      expect(await due(last.addDays(1)), isEmpty);
      Future<bool> finished() async => isFinished(
        (await store.medicines()).single,
        await store.schedules(),
        LocalDay.ofWall(Moment.fromLocal(now).wall),
      );
      // The dose at 01:00 still belongs to the last day.
      now = DateTime(2027, 1, 2, 3, 59);
      expect(await finished(), isFalse);
      now = DateTime(2027, 1, 2, 4);
      expect(await finished(), isTrue);
      expect((await store.medicines()).single.stopped, isFalse);
      final (from, undo) = await store.restart(m);
      expect(from, last.addDays(1));
      expect(await finished(), isFalse);
      expect(await due(last.addDays(30)), ['09:00', '01:00']);
      await undo.undo();
      expect(await finished(), isTrue);
    });

    test('of a finished course stays as it was when you change it', () async {
      now = DateTime(2026, 12, 20, 6);
      final last = LocalDay(2026, 12, 22);
      final (m, _) = await store.create(draft(['09:00'], lastDay: last));
      now = DateTime(2026, 12, 26, 12);
      for (final time in ['10:00', '11:00']) {
        await store.update(m, draft([time], dose: '2 tablets', lastDay: last));
        final rules = await store.schedules();
        expect(isFinished(m, rules, today), isTrue);
        expect(currentSchedule(rules)!.lastDay, last);
        expect(rules, hasLength(2));
        expect(await withDose(last), ['09:00 1 tablet missed']);
        expect(await due(last.addDays(1)), isEmpty);
        expect(await due(today), isEmpty);
      }
      await store.restart(m);
      now = DateTime(2026, 12, 27, 12);
      expect(await due(today.addDays(1)), ['11:00']);
    });

    test('can be added, moved and taken away', () async {
      final m = await longAgo(['09:00', '21:00']);
      final last = today.addDays(2);
      for (final day in [last, last.addDays(3), null, today]) {
        final (from, _) = await store.update(
          m,
          draft(['09:00', '21:00'], lastDay: day),
        );
        expect(from, today);
        expect(await due(today), ['09:00', '21:00']);
        for (var i = 1; i < 8; i++) {
          final d = today.addDays(i);
          final covered = day == null || d.compareTo(day) <= 0;
          expect(await due(d), covered ? ['09:00', '21:00'] : isEmpty);
        }
        expect(await due(today.addDays(-1)), ['09:00', '21:00']);
      }
    });

    test('is not in the past, and has a dose before it', () async {
      Future<void> refused(MedicineDraft d) => expectLater(
        store.create(d),
        throwsA(
          isA<InvalidValue>().having(
            (e) => e.field,
            'field',
            InputField.lastDay,
          ),
        ),
      );
      await refused(draft(['21:00'], lastDay: today.addDays(-1)));
      await refused(draft(['09:00'], lastDay: today));
      await refused(draft(['21:00'], weekdays: {1}, lastDay: today.addDays(1)));
      expect(await everything(), isEmpty);
      await store.create(draft(['21:00'], lastDay: today));
    });

    test('makes room for other reminders once it is over', () async {
      now = DateTime(2026, 12, 20, 6);
      final many = [
        for (var h = 0; h < 24; h++)
          for (final m in ['00', '30']) '${'$h'.padLeft(2, '0')}:$m',
      ];
      await store.create(draft(many, lastDay: LocalDay(2026, 12, 21)));
      await expectLater(
        store.create(draft(['09:00', '10:00', '11:00'])),
        throwsA(isA<InvalidValue>()),
      );
      now = DateTime(2026, 12, 26, 12);
      await store.create(draft(['09:00', '10:00', '11:00']));
    });
  });

  group('every other day', () {
    Future<List<int>> days(int from, int to) async => [
      for (var d = from; d <= to; d++)
        if ((await due(LocalDay(2026, 12, d))).isNotEmpty) d,
    ];

    test('keeps its rhythm through any change and a restart', () async {
      now = DateTime(2026, 12, 20, 5);
      final from = LocalDay(2026, 12, 21);
      final (m, _) = await store.create(draft(['09:00'], everyOther: from));
      expect(await days(20, 31), [21, 23, 25, 27, 29, 31]);
      now = DateTime(2026, 12, 26, 12);
      await store.update(
        m,
        draft(['10:00'], everyOther: from, dose: '2 tablets'),
      );
      expect(await days(20, 31), [21, 23, 25, 27, 29, 31]);
      await store.stop(m);
      expect(await days(20, 31), [21, 23, 25]);
      await store.restart((await store.medicines()).single);
      expect(await days(20, 31), [21, 23, 25, 27, 29, 31]);
      expect(await store.next(m.id), (
        day: LocalDay(2026, 12, 27),
        due: t('10:00'),
      ));
      // Unless you say so.
      await store.update(m, draft(['21:00'], everyOther: today));
      expect(await days(20, 31), [21, 23, 25, 26, 28, 30]);
      await store.update(m, draft(['21:00'], weekdays: {1, 2, 3, 4, 5}));
      expect(await days(20, 31), [21, 23, 25, 28, 29, 30, 31]);
    });

    test('a dose taken after midnight is of the day before', () async {
      now = DateTime(2026, 12, 27, 0, 30);
      await store.create(draft(['01:00'], everyOther: today));
      expect(await days(26, 30), [26, 28, 30]);
      expect((await on(today)).single.wall, DateTime.utc(2026, 12, 27, 1));
    });
  });

  group('today’s dose, taken before you added the medicine', () {
    test('is there and marked, and only where it was due', () async {
      final (m, undo) = await store.create(
        draft(['09:00', '10:00', '21:00'], taken: {'09:00', '21:00', '11:11'}),
      );
      expect(await due(today), ['09:00 taken', '21:00']);
      expect(
        (await on(today)).first.answer!.at,
        DateTime(2026, 12, 26, 9).toUtc(),
      );
      expect(await due(today.addDays(1)), ['09:00', '10:00', '21:00']);
      expect(await store.next(m.id), (day: today, due: t('21:00')));
      await undo.undo();
      expect(await everything(), isEmpty);
      // Not once you marked more.
      final (x, late) = await store.create(draft(['09:00'], taken: {'09:00'}));
      await store.answer(x.id, today, t('09:00'), DoseStatus.skipped);
      final before = await everything();
      await expectLater(late.undo(), throwsA(anything));
      expect(await everything(), before);
    });
  });

  group('a dose that was wrong from the start', () {
    test('is put right on all days that had it, and undone', () async {
      now = DateTime(2026, 12, 10, 5);
      final (m, _) = await store.create(draft(['09:00'], dose: '1 mg'));
      now = DateTime(2026, 12, 20, 5);
      await store.update(m, draft(['09:00'], dose: '50 mg'));
      now = DateTime(2026, 12, 23, 5);
      await store.update(m, draft(['08:00'], dose: '50 mg'));
      now = DateTime(2026, 12, 26, 12);
      expect(await store.marked(m.id), (all: 0, now: 0));
      await store.answer(m.id, LocalDay(2026, 12, 12), t('09:00'), .taken);
      await store.answer(m.id, LocalDay(2026, 12, 21), t('09:00'), .taken);
      await store.answer(m.id, today, t('08:00'), .taken);
      expect(await store.marked(m.id), (all: 3, now: 2));
      final before = await everything();
      final (from, undo) = await store.update(
        m,
        draft(['08:00'], dose: '5 mg'),
        wrongFromStart: true,
      );
      expect(from, today);
      expect(await withDose(today), ['08:00 5 mg taken']);
      expect(await withDose(today.addDays(1)), ['08:00 5 mg upcoming']);
      expect(await withDose(LocalDay(2026, 12, 24)), ['08:00 5 mg missed']);
      expect(await withDose(LocalDay(2026, 12, 21)), ['09:00 5 mg taken']);
      // That one really was 1 mg.
      expect(await withDose(LocalDay(2026, 12, 12)), ['09:00 1 mg taken']);
      await undo.undo();
      expect(await everything(), before);
      await store.update(m, draft(['08:00'], dose: '5 mg'));
      expect(await withDose(today), ['08:00 50 mg taken']);
      expect(await withDose(today.addDays(1)), ['08:00 5 mg upcoming']);
    });

    test('also when you marked nothing yet, for doses marked later', () async {
      now = DateTime(2026, 12, 10, 5);
      final (m, _) = await store.create(draft(['09:00'], dose: '1 mg'));
      // Nothing before today, so nothing to ask about.
      expect(await store.hadDoseBefore(m.id), isFalse);
      now = DateTime(2026, 12, 20, 5);
      await store.update(m, draft(['09:00'], dose: '50 mg'));
      expect(await store.hadDoseBefore(m.id), isFalse);
      now = DateTime(2026, 12, 26, 12);
      expect(await store.hadDoseBefore(m.id), isTrue);
      final before = await everything();
      final yesterday = today.addDays(-1), older = LocalDay(2026, 12, 19);
      final fixed = draft(['09:00'], dose: '5 mg');

      final (_, undo) = await store.update(m, fixed, wrongFromStart: true);
      await undo.undo();
      expect(await everything(), before);

      await store.update(m, fixed, wrongFromStart: true);
      await store.answer(m.id, yesterday, t('09:00'), .taken);
      await store.answer(m.id, older, t('09:00'), .taken);
      expect(await withDose(yesterday), ['09:00 5 mg taken']);
      expect(await withDose(LocalDay(2026, 12, 20)), ['09:00 5 mg missed']);
      expect(await withDose(older), ['09:00 1 mg taken']);
    });

    test('an earlier day counts only if it went by that dose', () async {
      // Mondays only, added on a Tuesday. The 26th is a Saturday.
      now = DateTime(2026, 12, 22, 5);
      final (m, _) = await store.create(draft(['09:00'], weekdays: {1}));
      now = DateTime(2026, 12, 26, 12);
      expect(await store.hadDoseBefore(m.id), isFalse);
      now = DateTime(2026, 12, 29, 12);
      expect(await store.hadDoseBefore(m.id), isTrue);
      // Added late in the evening, it began only the next day.
      now = DateTime(2026, 12, 29, 22);
      final (late, _) = await store.create(draft(['09:00'], name: 'Zinc'));
      now = DateTime(2026, 12, 30, 12);
      expect(await store.hadDoseBefore(late.id), isFalse);
      await store.stop(late);
      now = DateTime(2026, 12, 31, 12);
      expect(await store.hadDoseBefore(late.id), isTrue);
    });

    test('also of a stopped medicine and one taken when needed', () async {
      final m = await longAgo(['09:00']);
      await store.answer(m.id, today, t('09:00'), .taken);
      await store.stop(m);
      await store.update(
        m,
        draft(['09:00'], dose: '5 mg'),
        wrongFromStart: true,
      );
      expect(await withDose(today), ['09:00 5 mg taken']);
      expect(await due(today.addDays(1)), isEmpty);

      final (p, _) = await store.create(needed(dose: '50 mg'));
      await store.logNeeded(p.id, at: wallOn(LocalDay(2026, 12, 2), '09:00'));
      expect(await store.marked(p.id), (all: 1, now: 1));
      await store.update(p, needed(dose: '5 mg'), wrongFromStart: true);
      expect(await withDose(LocalDay(2026, 12, 2)), [
        '09:00 5 mg taken needed',
      ]);
    });
  });

  test(
    'delete is only for a medicine without a mark, and can be undone',
    () async {
      final m = await longAgo(['09:00']);
      await store.update(m, draft(['10:00', '21:00']));
      final before = await everything();
      final undo = await store.delete(m);
      expect(await everything(), isEmpty);
      await undo.undo();
      expect(await everything(), before);
      await store.answer(m.id, today, t('21:00'), DoseStatus.skipped);
      final marked = await everything();
      await expectLater(store.delete(m), throwsA(isA<InvalidValue>()));
      expect(await everything(), marked);
      await store.clearAnswer((await store.doses(today, today)).single);
      await store.delete(m);
      expect(await everything(), isEmpty);
      await expectLater(store.delete(m), throwsA(isA<InvalidValue>()));
    },
  );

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
      final keepsKind = {
        for (final d in await db.select(db.doses).get())
          d.id: isAsNeeded(d.day, d.due, await store.schedules()),
      };
      switch (random.nextInt(8)) {
        case 0:
          await store.update(
            m,
            draft(
              some(clock),
              weekdays: some([1, 2, 3, 4, 5, 6, 7]).toSet(),
              dose: '${1 + random.nextInt(3)}',
              everyOther: random.nextInt(3) == 0
                  ? today.addDays(random.nextInt(2))
                  : null,
              lastDay: random.nextInt(3) == 0
                  ? today.addDays(random.nextInt(4))
                  : null,
            ),
          );
        case 5:
          await store.update(m, needed(dose: '${1 + random.nextInt(3)}'));
        case 6 || 7:
          if (!takesWhenNeeded(m, await store.schedules(), today)) continue;
          await store.logNeeded(m.id);
          answered.addAll({
            for (final d in await store.doses(today, today))
              if (!keepsKind.containsKey(d.id)) d.due,
          });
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
      final rules = await store.schedules();
      for (final d in await db.select(db.doses).get()) {
        final kind = keepsKind[d.id];
        if (kind != null) expect(isAsNeeded(d.day, d.due, rules), kind);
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
