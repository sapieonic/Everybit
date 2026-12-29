import 'package:everybit/data/database.dart';
import 'package:everybit/data/home_screen_store.dart';
import 'package:everybit/data/insights_store.dart';
import 'package:everybit/data/repository.dart';
import 'package:everybit/domain/day.dart';
import 'package:everybit/domain/summary.dart';
import 'package:everybit/domain/tracker_type.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers.dart';

/// What can be done with trackers and usuals as a whole.
void main() {
  late Repository repo;
  final day = LocalDay(2026, 12, 26);
  setUp(() => repo = memoryRepo(now: ticking()));
  tearDown(() => repo.db.close());

  Matcher refused(InputField? field) =>
      throwsA(isA<InvalidValue>().having((e) => e.field, 'field', field));
  Future<Entry> log(Tracker t, double n, {int hour = 9}) async =>
      (await repo.addEntry(t, at: at(2026, 12, 26, hour), number: n)).$1;
  const weight = TrackerDraft(name: 'Weight', type: TrackerType.amount);

  Future<List<Object>> everything() async => [
    ...fields(await repo.trackers()),
    ...fields(await repo.entriesOn(day)),
    ...fields(await repo.usuals()),
    ...fields(await repo.db.select(repo.db.deletedEntries).get()),
  ];

  group('how a day adds up', () {
    test('is kept by every change, and undone with it', () async {
      const sum = TrackerDraft(
        name: 'Lifted',
        type: TrackerType.amount,
        unit: 'kg',
        dayRule: DayRule.sum,
      );
      var t = await repo.createTracker(sum);
      expect((await repo.tracker(t.id))!.dayRule, DayRule.sum);
      final undo = await repo.updateTracker(
        t,
        const TrackerDraft(
          name: 'Lifted',
          type: TrackerType.amount,
          unit: 'kg',
        ),
      );
      expect((await repo.tracker(t.id))!.dayRule, isNull);
      await undo.undo();
      t = (await repo.tracker(t.id))!;
      expect(t.dayRule, DayRule.sum);
      await repo.replaceTracker(t, sum);
      expect(
        [for (final t in await repo.trackers()) (t.dayRule, t.hidden)],
        [(DayRule.sum, true), (DayRule.sum, false)],
      );
    });

    test('means nothing for another type', () async {
      final t = await repo.createTracker(
        const TrackerDraft(
          name: 'Mood',
          type: TrackerType.rating,
          dayRule: DayRule.latest,
        ),
      );
      expect(t.dayRule, isNull);
    });
  });

  test('the home screen never shows a weight of 0', () async {
    final now = DateTime(2026, 12, 26, 12);
    await repo.createTracker(
      const TrackerDraft(
        name: 'Weight',
        type: TrackerType.amount,
        unit: 'kg',
        goalKind: GoalKind.atMost,
        goalValue: 70,
      ),
    );
    await repo.createTracker(water);
    final shown = await HomeScreenStore(repo).content(now);
    expect(
      [for (final n in shown.numbers) (n.value, n.empty)],
      [('–', '–'), ('0 of 2 L', '0 of 2 L')],
    );
  });

  test('two trackers are made together, or neither', () async {
    await repo.createTracker(
      const TrackerDraft(name: 'BP, lower', type: TrackerType.amount),
    );
    const both = [
      TrackerDraft(name: 'BP, upper', type: TrackerType.amount),
      TrackerDraft(name: 'BP, lower', type: TrackerType.amount),
    ];
    await expectLater(repo.createTrackers(both), refused(InputField.name));
    expect(await repo.trackers(), hasLength(1));
  });

  test('says at which field something is wrong', () async {
    TrackerDraft amount({
      String name = 'Tea',
      String? unit,
      double? usual,
      GoalKind? goal,
    }) => TrackerDraft(
      name: name,
      type: TrackerType.amount,
      unit: unit,
      usualAmount: usual,
      goalKind: goal,
    );
    await repo.createTracker(water);
    for (final (draft, field) in [
      (amount(name: ' '), InputField.name),
      (amount(name: 'x' * 41), InputField.name),
      (amount(name: 'water'), InputField.name),
      (amount(unit: 'x' * 16), InputField.unit),
      (amount(unit: '1'), InputField.unit),
      (amount(unit: '250 ml'), InputField.unit),
      (amount(unit: '1/2 cup'), InputField.unit),
      (amount(usual: 0), InputField.usual),
      (amount(goal: GoalKind.atLeast), InputField.goal),
    ]) {
      await expectLater(repo.createTracker(draft), refused(field));
    }
  });

  test(
    'a unit saved as “250 ml” can become ml without losing anything',
    () async {
      final juice = await repo.createTracker(
        const TrackerDraft(
          name: 'Juice',
          type: TrackerType.amount,
          usualAmount: 1,
        ),
      );
      await repo.db.customStatement("UPDATE trackers SET unit = '250 ml'");
      final old = (await repo.tracker(juice.id))!;
      await log(old, 1);
      await repo.addUsual(old, label: 'Two', number: 2);
      final before = await everything();
      // Another name is not refused for it.
      final renamed = await repo.updateTracker(
        old,
        const TrackerDraft(
          name: 'Fruit juice',
          type: TrackerType.amount,
          unit: '250 ml',
          usualAmount: 1,
        ),
      );
      await renamed.undo();
      final undo = await repo.updateTracker(
        old,
        const TrackerDraft(
          name: 'Juice',
          type: TrackerType.amount,
          unit: 'ml',
          usualAmount: 1,
        ),
        factor: 250,
      );
      expect((await repo.tracker(old.id))!.usualAmount, 250);
      expect((await repo.entriesOn(day)).single.number, 250);
      expect((await repo.usuals()).single.number, 500);
      await undo.undo();
      expect(await everything(), before);
    },
  );

  test('a usual amount or goal that was meant in ml already isn’t '
      'multiplied', () async {
    final juice = await repo.createTracker(
      const TrackerDraft(name: 'Juice', type: TrackerType.amount),
    );
    await repo.db.customStatement(
      "UPDATE trackers SET unit = '250 ml', usual_amount = 250, "
      "goal_kind = 'at_least', goal_value = 2000",
    );
    final old = (await repo.tracker(juice.id))!;
    for (final (unit, factor, usual, goal) in [
      ('ml', 250.0, 250.0, 2000.0),
      ('L', .25, .25, 2.0),
      // Only the unit was wrong.
      ('cup', 1.0, 250.0, 2000.0),
    ]) {
      final undo = await repo.updateTracker(
        old,
        TrackerDraft(
          name: 'Juice',
          type: TrackerType.amount,
          unit: unit,
          usualAmount: 250,
          goalKind: GoalKind.atLeast,
          goalValue: 2000,
        ),
        factor: factor,
      );
      final now = (await repo.tracker(old.id))!;
      expect((now.usualAmount, now.goalValue), (usual, goal), reason: unit);
      await undo.undo();
    }
  });

  test('the last of two entries at the same minute is the latest, also after '
      'the other was brought back', () async {
    final t = await repo.createTracker(weight);
    final first = await log(t, 72);
    await log(t, 71.5);
    await (await repo.deleteEntry(first)).undo();
    expect((await repo.watchLastEntry(t.id).first)!.number, 71.5);
    final trends = await InsightsStore(repo.db).watchEntries(day, day).first;
    expect(DaySummary(t, trends).total, 71.5);
  });

  group('deleting for good', () {
    test('takes everything of that tracker, and Undo brings it back', () async {
      final chai = await repo.createTracker(water);
      final other = await repo.createTracker(weight);
      await log(other, 72);
      await log(chai, 250);
      await repo.deleteEntry(await log(chai, 300));
      await repo.addUsual(chai, label: 'Bottle', number: 750);
      // Only one that is deleted already.
      await expectLater(repo.deleteForGood(chai), refused(null));
      await repo.deleteTracker(chai);
      final before = await everything();

      final undo = await repo.deleteForGood(chai);
      expect((await repo.trackers()).single.name, 'Weight');
      expect((await repo.entriesOn(day)).single.number, 72);
      expect(await repo.usuals(), isEmpty);
      expect(await repo.db.select(repo.db.deletedEntries).get(), isEmpty);
      await undo.undo();
      expect(await everything(), before);
    });

    test('a deleted tracker goes by itself once nothing needs it', () async {
      final chai = await repo.createTracker(water);
      final e = await log(chai, 250);
      await repo.deleteTracker(chai);
      await repo.clearOutTrackers();
      expect(await repo.trackers(), hasLength(1), reason: 'has an entry');

      await repo.deleteEntry(e);
      await repo.clearOutTrackers();
      expect(await repo.trackers(), hasLength(1), reason: 'it can come back');

      // Two days later it can't any more.
      final later = Repository(
        repo.db,
        now: () => DateTime.utc(2026, 12, 28, 12),
      );
      await later.clearOutTrackers();
      expect(await repo.trackers(), isEmpty);
    });

    test('one that is in use never goes by itself', () async {
      await repo.createTracker(water);
      await repo.clearOutTrackers();
      expect(await repo.trackers(), hasLength(1));
    });

    test(
      'a tracker stays as long as a deleted entry could come back',
      () async {
        final chai = await repo.createTracker(water);
        await repo.addUsual(chai, label: 'Bottle', number: 750);
        await repo.deleteEntry(await log(chai, 250));
        final (:kept, :undo) = await repo.deleteTracker(chai);
        expect(kept, isFalse);
        expect((await repo.trackers()).single.hidden, isTrue);
        await undo.undo();
        expect((await repo.trackers()).single, chai);
        expect(await repo.usuals(), hasLength(1));
      },
    );

    test('undoing a replacement works with a deleted entry in the new '
        'one', () async {
      final old = await repo.createTracker(water);
      final undo = await repo.replaceTracker(old, water);
      final fresh = (await repo.trackers()).singleWhere((t) => !t.hidden);
      await repo.deleteEntry(await log(fresh, 250));
      await undo.undo();
      expect((await repo.tracker(old.id))!.hidden, isFalse);
    });
  });

  group('the order', () {
    Future<List<String>> names() async => [
      for (final t in await repo.trackers()) t.name,
    ];

    test('is yours, and a deleted one keeps its place in it', () async {
      final made = <String, Tracker>{};
      for (final name in ['A', 'B', 'C', 'D']) {
        made[name] = await repo.createTracker(
          TrackerDraft(name: name, type: TrackerType.amount),
        );
      }
      await log(made['B']!, 1);
      await repo.deleteTracker(made['B']!);
      final undo = await repo.reorderTrackers([
        for (final n in ['D', 'A', 'C']) made[n]!.id,
      ]);
      expect(await names(), ['D', 'B', 'A', 'C']);
      // A new one still comes last.
      await repo.createTracker(weight);
      expect(await names(), ['D', 'B', 'A', 'C', 'Weight']);
      await undo.undo();
      expect((await names()).take(4), ['A', 'B', 'C', 'D']);
    });

    test('keeps one that was made meanwhile', () async {
      final a = await repo.createTracker(water);
      final b = await repo.createTracker(weight);
      await repo.createTracker(
        const TrackerDraft(name: 'New', type: TrackerType.amount),
      );
      await repo.reorderTrackers([b.id, 'gone', a.id]);
      expect(await names(), ['Weight', 'Water', 'New']);
    });
  });

  group('a usual', () {
    late Tracker t;
    late Usual bottle;
    setUp(() async {
      t = await repo.createTracker(water);
      bottle = (await repo.addUsual(t, label: 'Bottle', number: 750))!;
    });

    test('gets another name, value and tags, with Undo', () async {
      final undo = await repo.editUsual(
        bottle,
        t,
        label: ' Flask ',
        number: 500,
        tags: ['Trip', ''],
      );
      final u = (await repo.usuals()).single;
      expect(
        (u.id, u.label, u.number, u.tags.join()),
        (bottle.id, 'Flask', 500, 'trip'),
      );
      await undo.undo();
      expect(fields(await repo.usuals()), fields([bottle]));
    });

    test('can’t become what can’t be logged, or the same as another', () async {
      await repo.addUsual(t, label: 'Glass', number: 200);
      await expectLater(
        repo.editUsual(bottle, t, label: 'Glass', number: 200),
        refused(InputField.usualName),
      );
      await expectLater(
        repo.editUsual(bottle, t, label: 'Bottle', number: 0),
        refused(InputField.value),
      );
      await expectLater(
        repo.editUsual(bottle, t, label: ' ', number: 1),
        refused(InputField.usualName),
      );
      await repo.deleteUsual(bottle);
      await expectLater(
        repo.editUsual(bottle, t, label: 'Flask', number: 1),
        refused(null),
      );
      expect((await repo.usuals()).single.label, 'Glass');
    });

    test('is never put back with a number for another unit', () async {
      final undo = await repo.editUsual(bottle, t, label: 'Flask', number: 500);
      await repo.updateTracker(
        t,
        const TrackerDraft(name: 'Water', type: TrackerType.amount, unit: 'L'),
        factor: .001,
      );
      await expectLater(undo.undo(), refused(null));
      expect((await repo.usuals()).single.number, .5);
    });
  });
}
