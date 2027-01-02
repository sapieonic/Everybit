import 'package:drift/drift.dart' show ApplyInterceptor;
import 'package:drift/native.dart';
import 'package:everybit/backup/backup_service.dart';
import 'package:everybit/data/database.dart';
import 'package:everybit/data/energy_store.dart';
import 'package:everybit/data/insights_store.dart';
import 'package:everybit/data/repository.dart';
import 'package:everybit/domain/day.dart';
import 'package:everybit/domain/energy.dart';
import 'package:everybit/domain/food_estimate.dart';
import 'package:everybit/domain/health.dart';
import 'package:everybit/domain/tracker_type.dart';
import 'package:everybit/ui/day_line.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers.dart';
import 'service_helpers.dart';

const lunch = [
  FoodItem(name: 'Roti', portion: '2 pieces', kcal: 240),
  FoodItem(name: 'Dal', portion: '1 bowl', kcal: 180),
];
final noon = at(2026, 12, 26, 12);

TrackerDraft inKcal(
  String name, {
  String? unit = 'kcal',
  TrackerType type = TrackerType.amount,
  DayRule? dayRule,
}) => TrackerDraft(name: name, type: type, unit: unit, dayRule: dayRule);

Matcher says(String words) =>
    throwsA(isA<InvalidValue>().having((e) => e.message, 'words', words));

void main() {
  late Repository repo;
  late EnergyStore store;
  setUp(() {
    repo = memoryRepo(now: ticking());
    store = EnergyStore(repo);
  });
  tearDown(() => repo.db.close());

  Future<Tracker?> current() => store.watchFoodTracker().first;
  Future<Entry> add([List<FoodItem> items = lunch]) async =>
      (await store.addFood(at: noon, items: items)).$1;
  Future<List<String>> names() async => [
    for (final t in await repo.trackers()) t.name,
  ];

  group('logging food', () {
    test('makes one entry, on a new tracker', () async {
      expect(await current(), isNull);
      final e = await add();
      final t = (await current())!;
      expect((t.name, t.type, t.unit), ('Food', TrackerType.amount, 'kcal'));
      expect((t.goalKind, t.showOnToday, t.hidden), (null, false, false));
      expect(e.trackerId, t.id);
      expect(
        (e.number, e.note),
        (420, 'Roti (2 pieces) 240, Dal (1 bowl) 180'),
      );
      expect((e.at, e.day), (noon.utc, LocalDay(2026, 12, 26)));
      expect(fields(await repo.entriesOf(t.id)), ['$e']);
      expect(await repo.usuals(), isEmpty);
    });

    test('uses the same tracker again, whatever it is called by now', () async {
      await add();
      final t = (await current())!;
      await repo.updateTracker(t, inKcal('What I ate', unit: 'Calories'));
      expect((await current())!.name, 'What I ate');
      expect((await add()).trackerId, t.id);
      expect(await names(), ['What I ate']);
    });

    test('leaves the note empty when it has nothing to say', () async {
      expect((await add(const [FoodItem(name: '', kcal: 90)])).note, isNull);
    });

    test('refuses a meal without calories', () async {
      const nothing = 'Add what you ate, with its calories.';
      const noNumber =
          'Enter the calories of each food as a number, such as 250.';
      for (final (items, words) in [
        (const <FoodItem>[], nothing),
        (const [FoodItem(name: 'Water', kcal: 0)], nothing),
        (const [FoodItem(name: 'Air', kcal: .001)], nothing),
        (const [...lunch, FoodItem(name: 'X', kcal: double.nan)], noNumber),
        (const [...lunch, FoodItem(name: 'X', kcal: -1)], noNumber),
        (
          const [FoodItem(name: 'X', kcal: double.maxFinite)],
          'That amount is too large.',
        ),
      ]) {
        await expectLater(add(items), says(words));
      }
      expect(await repo.trackers(), isEmpty);
      expect(await current(), isNull);
    });
  });

  group('the tracker', () {
    test('is one of yours that is clearly for food', () async {
      await repo.createTracker(inKcal('Calories'));
      final mine = await repo.createTracker(inKcal('FOOD', unit: 'Kcal'));
      expect(await current(), mine);
      expect((await add()).trackerId, mine.id);
      expect(await current(), mine);
    });

    test('gets another name when “Food” is something else', () async {
      await repo.createTracker(
        inKcal('food', unit: null, type: TrackerType.words),
      );
      await add();
      expect((await current())!.name, 'Calories eaten');
    });

    test('is never one on which meals would not add up', () async {
      await repo.createTracker(inKcal('Food', dayRule: DayRule.latest));
      await repo.createTracker(inKcal('Calories eaten', unit: 'kJ'));
      await add();
      expect((await current())!.name, 'Food (kcal)');
    });

    test('can’t be made when all its names are taken', () async {
      for (final name in ['Food', 'Calories eaten', 'Food (kcal)']) {
        await repo.createTracker(inKcal(name, unit: 'g'));
      }
      await expectLater(
        add(),
        says(
          'You already have trackers called Food, Calories eaten, Food (kcal), '
          'and none of them can count your food in kcal. Rename one of them '
          'first.',
        ),
      );
      expect(await repo.trackers(), hasLength(3));
    });

    test(
      'still counts when you delete it, and a meal brings it back',
      () async {
        await add();
        final t = (await current())!;
        expect((await repo.deleteTracker(t)).kept, isTrue);
        expect(
          ((await current())!.id, (await current())!.hidden),
          (t.id, true),
        );

        final (later, undo) = await store.addFood(at: noon, items: lunch);
        expect(later.trackerId, t.id);
        expect((await current())!.hidden, isFalse);
        expect(await names(), ['Food']);
        await undo.undo();
        expect((await current())!.hidden, isTrue);
        expect(await repo.entriesOf(t.id), hasLength(1));
      },
    );

    test('makes way for another of yours once it is deleted', () async {
      await add();
      await repo.deleteTracker((await current())!);
      final mine = await repo.createTracker(inKcal('Meals'));
      expect(await current(), mine);
    });

    test('is the one you choose', () async {
      final mine = await repo.createTracker(inKcal('Lunches'));
      await add();
      final first = (await current())!;
      final undo = await store.useForFood(mine);
      expect(await current(), mine);
      expect((await add()).trackerId, mine.id);
      await undo.undo();
      expect((await current())!.id, first.id);
      // Also when none was chosen before.
      await store.useForFood(mine);
    });

    test('is not there once it counts something else', () async {
      await add();
      final t = (await current())!;
      final undo = await repo.updateTracker(t, inKcal('Food', unit: 'kJ'));
      expect(await current(), isNull);
      await undo.undo();
      expect((await current())!.id, t.id);
      await repo.updateTracker(t, inKcal('Food', unit: 'kJ'));
      await add();
      expect((await current())!.name, 'Calories eaten');
    });

    test('tells when it changes', () async {
      final seen = <String?>[];
      final sub = store.watchFoodTracker().listen((t) => seen.add(t?.name));
      await pumpEventQueue();
      await add();
      await pumpEventQueue();
      await add();
      await pumpEventQueue();
      await sub.cancel();
      expect(seen, [null, 'Food']);
    });
  });

  group('a meal can be changed', () {
    Future<Entry> again(Entry e) async => (await repo.entry(e.id))!;
    Moment at(Entry e) => momentOf(e);

    test('with what was in it', () async {
      final e = await add();
      final items = itemsOf(e.note, e.number);
      final undo = await store.editFood(e, at: at(e), items: [items.first]);
      final now = await again(e);
      expect((now.number, now.note), (items.first.kcal, noteOf([items.first])));
      await undo.undo();
      expect((await again(e)).note, e.note);
    });

    test('and keeps your own words and tags', () async {
      await add();
      final (e, _) = await repo.addEntry(
        (await current())!,
        at: noon,
        number: 300,
        note: 'Two\nlines',
        tags: ['home'],
      );
      await store.editFood(
        e,
        at: at(e),
        items: [
          for (final i in itemsOf(e.note, e.number))
            FoodItem(name: i.name, portion: i.portion, kcal: 400),
        ],
        usualName: 'Supper',
      );
      final now = await again(e);
      expect((now.number, now.note), (400, 'Two\nlines'));
      expect(now.tags, ['home']);
      expect((await repo.usuals()).single.number, 400);
    });

    test('but not into nothing', () async {
      final e = await add();
      Future<void> to(List<FoodItem> items) =>
          store.editFood(e, at: at(e), items: items);
      await expectLater(
        to(const []),
        says('Add what you ate, with its calories.'),
      );
      await expectLater(
        to(const [FoodItem(name: 'Dal')]),
        says('Enter the calories of each food as a number, such as 250.'),
      );
      expect((await again(e)).number, e.number);
      await repo.deleteEntry(e);
      await expectLater(to(lunch), throwsA(isA<InvalidValue>()));
    });
  });

  group('a usual', () {
    test('is kept with the meal', () async {
      await store.addFood(at: noon, items: lunch, usualName: ' Usual lunch ');
      final u = (await repo.usuals()).single;
      expect((u.label, u.number), ('Usual lunch', 420));
      expect(u.trackerId, (await current())!.id);
    });

    test('that you have already is not added twice, nor undone', () async {
      await store.addFood(at: noon, items: lunch, usualName: 'Lunch');
      final (_, undo) = await store.addFood(
        at: noon,
        items: lunch,
        usualName: 'Lunch',
      );
      expect(await repo.usuals(), hasLength(1));
      await undo.undo();
      expect(await repo.usuals(), hasLength(1));
      expect(await repo.entriesOf((await current())!.id), hasLength(1));
    });

    test('without a name stops the whole meal', () async {
      await expectLater(
        store.addFood(at: noon, items: lunch, usualName: ' '),
        says('Give the usual a name.'),
      );
      expect(await repo.trackers(), isEmpty);
      expect(await repo.db.select(repo.db.preferences).get(), isEmpty);
    });
  });

  group('undo', () {
    test('takes back the meal, the usual and the new tracker', () async {
      await repo.createTracker(water);
      final before = await allRows(repo.db);
      final (_, undo) = await store.addFood(
        at: noon,
        items: lunch,
        usualName: 'Lunch',
      );
      await undo.undo();
      expect(await allRows(repo.db), before);
    });

    test('goes back to the tracker of before', () async {
      await add();
      final old = (await current())!;
      final gone = await repo.deleteTracker(old);
      final (_, undo) = await store.addFood(at: noon, items: lunch);
      await undo.undo();
      expect(await names(), ['Food']);
      await gone.undo.undo();
      expect((await current())!.id, old.id);
    });

    test('keeps a tracker that was there, or has more on it', () async {
      final (_, first) = await store.addFood(at: noon, items: lunch);
      final t = (await current())!;
      final (second, undoSecond) = await store.addFood(at: noon, items: lunch);
      await first.undo();
      expect(fields(await repo.entriesOf(t.id)), ['$second']);
      await undoSecond.undo();
      expect(await current(), t);
    });

    test('keeps a tracker that you have used or changed since', () async {
      for (final use in <Future<void> Function(Tracker)>[
        (t) => repo.addUsual(t, label: 'Tea', number: 90),
        (t) => repo.updateTracker(t, inKcal('Eaten')),
        // A deleted meal can still come back, and needs its tracker.
        (t) async => repo.deleteEntry(await add()),
      ]) {
        final (_, undo) = await store.addFood(at: noon, items: lunch);
        final t = (await current())!;
        await use(t);
        await undo.undo();
        expect((await current())!.id, t.id);
        expect(await repo.entriesOf(t.id), isEmpty);
        // Gone, for the next round.
        await repo.db.delete(repo.db.deletedEntries).go();
        await repo.deleteTracker(t);
      }
    });

    test('does no harm once the tracker is gone', () async {
      final (_, undo) = await store.addFood(at: noon, items: lunch);
      final t = (await current())!;
      await repo.deleteTracker(t);
      await repo.deleteForGood((await repo.tracker(t.id))!);
      await undo.undo();
      expect(await repo.trackers(), isEmpty);
    });
  });

  test('a meal and its undo are saved whole or not at all', () async {
    final disk = Faulty();
    final db = EverybitDatabase(NativeDatabase.memory().interceptWith(disk));
    addTearDown(db.close);
    final store = EnergyStore(Repository(db));
    await store.repo.createTracker(water);

    /// Lets each write of [change] fail once, then lets it pass.
    Future<(T, int)> tryAll<T>(Future<T> Function() change) async {
      final before = await allRows(db);
      for (var n = 1; ; n++) {
        disk
          ..failsAt = n
          ..failed = false;
        try {
          final done = await change();
          disk.failsAt = 0;
          expect(disk.failed, isFalse);
          return (done, n - 1);
        } on DiskFull {
          expect(await allRows(db), before, reason: 'write $n');
        }
      }
    }

    final empty = await allRows(db);
    final ((_, undo), writes) = await tryAll(
      () => store.addFood(at: noon, items: lunch, usualName: 'Lunch'),
    );
    // The tracker, its place in Preferences, the usual and the entry.
    expect(writes, greaterThanOrEqualTo(4));
    final (_, undone) = await tryAll(undo.undo);
    expect(undone, greaterThanOrEqualTo(4));
    expect(await allRows(db), empty);
  });

  test('a backup brings the tracker and the facts about your body', () async {
    const facts = BodyFacts(heightCm: 170, birthYear: 1996, sex: Sex.female);
    await store.addFood(at: noon, items: lunch, usualName: 'Lunch');
    await repo.updateTracker((await current())!, inKcal('My food'));
    await InsightsStore(repo.db).setPreference(BodyFacts.key, facts.encode());
    await store.setAgreedHost('api.example.com');
    final file = await BackupService(
      repo,
      cost: quick,
    ).export('correct horse', at: noon.utc);

    final other = memoryRepo();
    addTearDown(other.db.close);
    final there = EnergyStore(other);
    // This phone has food of its own, which the backup replaces.
    await there.addFood(at: noon, items: lunch);
    final service = BackupService(other);
    await service.restore(await service.open(file, 'correct horse'));

    final t = (await current())!;
    expect(await there.watchFoodTracker().first, t);
    final (e, _) = await there.addFood(at: noon, items: lunch);
    expect(e.trackerId, t.id);
    expect(
      BodyFacts.decode(
        await InsightsStore(other.db).watchPreference(BodyFacts.key).first,
      ),
      facts,
    );
    // Whether food may leave the phone is asked on each phone.
    expect(await there.agreedHost(), isNull);
  });

  test('remembers the service you agreed to', () async {
    expect(await store.agreedHost(), isNull);
    await store.setAgreedHost('api.example.com');
    expect(await store.agreedHost(), 'api.example.com');
    await store.setAgreedHost('ai.example.org');
    expect(await store.agreedHost(), 'ai.example.org');
  });

  test('reads workouts and weights from what the Fitbit measured', () async {
    final db = repo.db;
    final day = LocalDay(2026, 12, 20);
    for (final (id, kind, ahead, hour) in [
      ('two before', HealthKind.exercise, -2, 9),
      ('late', HealthKind.exercise, -1, 23),
      ('evening', HealthKind.exercise, 0, 18),
      ('morning', HealthKind.exercise, 0, 7),
      ('night', HealthKind.sleep, 0, 1),
      ('last', HealthKind.exercise, 1, 7),
      ('after', HealthKind.exercise, 2, 7),
    ]) {
      final start = day.addDays(ahead).date.add(Duration(hours: hour));
      await db
          .into(db.healthRecords)
          .insert(
            HealthRecord(
              id: id,
              kind: kind,
              startAt: start,
              endAt: start.add(const Duration(hours: 1)),
              offsetMinutes: 0,
              day: day.addDays(ahead),
            ),
          );
    }
    for (final (ahead, metric, value) in [
      (0, DayMetric.weight, 70.5),
      (-900, DayMetric.weight, 82.0),
      (0, DayMetric.steps, 9000.0),
    ]) {
      await db
          .into(db.healthDays)
          .insert(
            HealthDay(day: day.addDays(ahead), metric: metric, value: value),
          );
    }
    final workouts = await store.watchWorkouts(day, day.addDays(1)).first;
    expect(
      [for (final w in workouts) w.id],
      ['late', 'morning', 'evening', 'last'],
    );
    expect(await store.watchWeights().first, {
      day.addDays(-900): 82,
      day: 70.5,
    });
  });
}
