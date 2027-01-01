import 'package:drift/drift.dart' show ApplyInterceptor, driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:everybit/backup/backup_service.dart';
import 'package:everybit/data/database.dart';
import 'package:everybit/data/health_store.dart';
import 'package:everybit/data/home_screen_store.dart';
import 'package:everybit/data/medicine_store.dart';
import 'package:everybit/data/repository.dart';
import 'package:everybit/domain/day.dart';
import 'package:everybit/domain/health.dart';
import 'package:everybit/domain/health_connection.dart';
import 'package:everybit/domain/home_screen.dart';
import 'package:everybit/domain/links.dart';
import 'package:everybit/domain/medicine.dart';
import 'package:everybit/domain/quick_items.dart';
import 'package:everybit/domain/tracker_type.dart';
import 'package:everybit/data/insights_store.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers.dart';
import 'service_helpers.dart';

/// Every change that takes more than one step is made with a failure at its
/// first write, then at its second, and so on until none is left to fail. Each
/// time, nothing at all may have changed.
void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  late Faulty disk;
  late EverybitDatabase db;
  late Repository repo;
  late MedicineStore medicines;
  final now = DateTime(2026, 12, 26, 12);
  final today = LocalDay(2026, 12, 26);

  setUp(() {
    disk = Faulty();
    db = EverybitDatabase(NativeDatabase.memory().interceptWith(disk));
    repo = Repository(db, now: () => now);
    medicines = MedicineStore(db, now: () => now);
  });
  tearDown(() => db.close());

  /// Does [change] in the end, and returns what it gives. It must take at least
  /// [writes] steps, or there would be no half way.
  Future<T> allOrNothing<T>(
    String what,
    Future<T> Function() change, {
    int writes = 2,
  }) async {
    final before = await allRows(db);
    for (var n = 1; ; n++) {
      disk
        ..failed = false
        ..failsAt = n;
      late final T result;
      Object? error;
      try {
        result = await change();
      } catch (e) {
        error = e;
      }
      disk.failsAt = 0;
      if (!disk.failed) {
        expect(error, isNull, reason: '$what, without a failure');
        // One of them is saving it for good.
        expect(n - 1, greaterThan(writes), reason: '$what has few steps');
        expect(await allRows(db), isNot(before), reason: '$what did nothing');
        return result;
      }
      expect(error, isA<DiskFull>(), reason: '$what hides failure $n');
      expect(await allRows(db), before, reason: '$what, failure $n');
    }
  }

  /// The same for [change] and then for its Undo, which must also bring back
  /// all there was.
  Future<void> andBack(
    String what,
    Future<Undoable> Function() change, {
    int writes = 2,
  }) async {
    final before = await allRows(db);
    final undo = await allOrNothing(what, change, writes: writes);
    await allOrNothing('Undo of $what', undo.undo, writes: 1);
    expect(await allRows(db), before, reason: 'Undo of $what');
  }

  /// A tracker with entries, a deleted entry, usuals, and a question on Trends.
  Future<Tracker> usedWater() async {
    final w = await repo.createTracker(water);
    for (var i = 0; i < 3; i++) {
      await repo.addEntry(w, at: at(2026, 12, 26, 8 + i), number: 250);
    }
    final (gone, _) = await repo.addEntry(
      w,
      at: at(2026, 12, 26, 11),
      number: 100,
    );
    await repo.deleteEntry(gone);
    await repo.addUsual(w, label: '500 ml', number: 500);
    await repo.addUsual(w, label: 'Bottle', number: 750);
    await InsightsStore(db).setPreference(
      LinkChoice.key,
      LinkChoice(habit: Habit.atLeast(w.id, 1500)).encode(),
    );
    return w;
  }

  test('trackers', () async {
    await allOrNothing('the first trackers', repo.addStarters, writes: 4);
    await allOrNothing(
      'two together',
      () => repo.createTrackers(const [
        TrackerDraft(name: 'Pressure, upper', type: TrackerType.amount),
        TrackerDraft(name: 'Pressure, lower', type: TrackerType.amount),
      ]),
    );
    final ids = [for (final t in await repo.trackers()) t.id];
    await andBack(
      'another order',
      () => repo.reorderTrackers(ids.reversed.toList()),
      writes: 1,
    );
  });

  test('a tracker that gets another unit, or gives way to a new one', () async {
    final w = await usedWater();
    await andBack(
      'litres',
      () => repo.updateTracker(
        w,
        const TrackerDraft(name: 'Water', type: TrackerType.amount, unit: 'L'),
        factor: .001,
      ),
      writes: 5,
    );
    await andBack(
      'words',
      () => repo.updateTracker(
        w,
        const TrackerDraft(name: 'Water', type: TrackerType.words),
      ),
      writes: 4,
    );
    await andBack('a new one', () => repo.replaceTracker(w, water));
  });

  test('a tracker that goes', () async {
    final w = await usedWater();
    await repo.deleteTracker(w);
    await andBack('for good', () => repo.deleteForGood(w), writes: 4);
    final empty = await repo.createTracker(water);
    await repo.addUsual(empty, label: 'Glass', number: 200);
    await andBack(
      'without entries',
      () async => (await repo.deleteTracker(empty)).undo,
    );
    for (final e in await repo.entriesOf(w.id)) {
      await repo.takeBackEntry(e);
    }
    // By then the deleted entry is too old to keep.
    await allOrNothing(
      'tidying up',
      Repository(
        db,
        now: () => now.add(const Duration(days: 2)),
      ).clearOutTrackers,
      writes: 3,
    );
    expect((await repo.trackers()).map((t) => t.id), [empty.id]);
  });

  test('entries', () async {
    final w = await usedWater();
    final e = (await repo.entriesOf(w.id)).first;
    await andBack('a deleted entry', () => repo.deleteEntry(e));
    final deleted = (await db.select(db.deletedEntries).get()).single;
    await andBack('one brought back', () => repo.bringBackEntry(deleted));
    await andBack(
      'an entry with a new usual',
      () => repo.withUsual(
        () => repo.editEntry(e, w, at: at(2026, 12, 25, 9), number: 300),
        () => repo.addUsual(w, label: 'Large', number: 300),
      ),
    );
  });

  test('a tap on the widget', () async {
    await repo.createTracker(water);
    final store = HomeScreenStore(repo);
    final button = quickItems(await repo.trackers(), const []).single;
    final note = await allOrNothing(
      'log',
      () => store.handle(LogUsual(tapCode(button), now)),
      writes: 1,
    );
    await allOrNothing(
      'undo',
      () => store.handle(UndoEntry(note!.undo!)),
      writes: 1,
    );
  });

  test('medicines', () async {
    const nine = ClockTime(9, 0), late = ClockTime(21, 0);
    MedicineDraft draft(List<ClockTime> times, {String dose = '1 tablet'}) =>
        MedicineDraft(name: 'Iron', dose: dose, times: times, taken: {nine});
    await andBack(
      'a new one with a dose taken',
      () async => (await medicines.create(draft(const [nine, late]))).$2,
      writes: 3,
    );
    // One that has been taken for days, with one dose of today answered.
    final old = MedicineStore(db, now: () => DateTime(2026, 12, 20, 5));
    final (m, _) = await old.create(draft(const [nine, late]));
    await medicines.answer(m.id, today, nine, DoseStatus.taken);
    Future<Undoable> change(MedicineDraft d, {bool wrong = false}) async =>
        (await medicines.update(m, d, wrongFromStart: wrong)).$2;
    await andBack('other times', () => change(draft(const [late])));
    await andBack(
      'a dose that was wrong',
      () => change(draft(const [nine, late], dose: '5 mg'), wrong: true),
      writes: 4,
    );
    await andBack('a stop', () => medicines.stop(m));
    await medicines.stop(m);
    await andBack('a restart', () async => (await medicines.restart(m)).$2);
  });

  test('medicines taken when needed', () async {
    final (m, _) = await medicines.create(
      const MedicineDraft(
        name: 'Paracetamol',
        dose: '500 mg',
        times: [],
        whenNeeded: true,
      ),
    );
    // Before it was added, so that day gets a schedule of its own.
    Moment on(int day) => Moment.fromLocal(DateTime(2026, 12, day, 10));
    await andBack('a dose', () => medicines.logNeeded(m.id, at: on(20)));
    await medicines.logNeeded(m.id, at: on(26));
    final dose = (await db.select(db.doses).get()).single;
    await andBack('another day', () => medicines.moveNeeded(dose, on(21)));
    await medicines.removeNeeded(dose);
    await andBack('a medicine that goes', () => medicines.delete(m));
  });

  test('a restore', () async {
    final other = memoryRepo(now: () => now);
    final m = MedicineStore(other.db, now: () => now);
    await other.addStarters();
    await other.addEntry(
      (await other.trackers()).first,
      at: at(2026, 12, 26, 9),
      number: 1,
    );
    await m.create(
      const MedicineDraft(name: 'Zinc', dose: '1', times: [ClockTime(21, 0)]),
    );
    final file = await BackupService(
      other,
      cost: quick,
    ).export('password', at: now);
    await other.db.close();

    await usedWater();
    await medicines.create(
      const MedicineDraft(name: 'Iron', dose: '1', times: [ClockTime(21, 0)]),
    );
    final service = BackupService(repo, cost: quick);
    final backup = await service.open(file, 'password');
    await allOrNothing('all of it', () => service.restore(backup), writes: 10);
    expect((await medicines.medicines()).single.name, 'Zinc');
  });

  test('Fitbit data, with the bookmark that belongs to it', () async {
    final store = HealthStore(db);
    SourceRecord steps(String id, int day, double n) => SourceRecord(
      app: googleHealthApp,
      id: id,
      kind: HealthKind.steps,
      start: DateTime(2026, 12, day, 10),
      end: DateTime(2026, 12, day, 11),
      number: n,
    );
    KindSync sync(String bookmark) =>
        KindSync(bookmark: bookmark, first: LocalDay(2026, 12, 1), at: now);
    await store.saveAccess(
      supported: {HealthKind.steps},
      granted: {HealthKind.steps},
      history: HistoryAccess.off,
    );
    await allOrNothing(
      'a first read',
      () => store.saveRead(
        HealthKind.steps,
        records: [steps('a', 20, 100), steps('b', 21, 200)],
        from: DateTime(2026, 12),
        to: now,
        sync: sync('1'),
        seen: {googleHealthApp: now},
      ),
      writes: 4,
    );
    await allOrNothing(
      'changes',
      () => store.saveChanges(
        HealthKind.steps,
        records: [steps('b', 22, 300)],
        deleted: {'a'},
        sync: sync('2'),
      ),
      writes: 4,
    );
    await allOrNothing(
      'another source',
      () => store.replaceAll('other', {
        HealthKind.steps: (records: [steps('c', 20, 1)], sync: sync('3')),
      }),
      writes: 6,
    );
    expect(await store.days(LocalDay(2026, 12, 1), today), {
      LocalDay(2026, 12, 20): {DayMetric.steps: 1.0},
    });
  });
}
