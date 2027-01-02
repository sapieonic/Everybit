import 'package:everybit/data/database.dart';
import 'package:everybit/data/insights_store.dart';
import 'package:everybit/data/repository.dart';
import 'package:everybit/domain/day.dart';
import 'package:everybit/domain/links.dart';
import 'package:everybit/domain/summary.dart';
import 'package:everybit/domain/tracker_type.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers.dart';

void main() {
  late Repository repo;
  final day = LocalDay(2026, 12, 26);
  setUp(() => repo = memoryRepo());
  tearDown(() => repo.db.close());

  group('daily totals', () {
    test('add up amounts and measure both kinds of goal', () async {
      final w = await repo.createTracker(water);
      final coffee = await repo.createTracker(
        const TrackerDraft(
          name: 'Coffee',
          type: TrackerType.amount,
          unit: 'cup',
          goalKind: GoalKind.atMost,
          goalValue: 3,
        ),
      );
      await repo.addEntry(w, at: at(2026, 12, 26, 9), number: 250);
      await repo.addEntry(w, at: at(2026, 12, 26, 12), number: 500);
      for (var i = 0; i < 4; i++) {
        await repo.addEntry(coffee, at: at(2026, 12, 26, 10 + i), number: 1);
      }
      final entries = await repo.entriesOn(day);
      final ws = DaySummary(w, entries), cs = DaySummary(coffee, entries);
      expect(ws.total, 750);
      expect(ws.stillToGo, 1250);
      expect(ws.overBy, isNull);
      expect(cs.total, 4);
      expect(cs.overBy, 1);
    });

    test('take the latest of two weighings, as they don’t add up', () async {
      final t = await repo.createTracker(
        const TrackerDraft(
          name: 'Weight',
          type: TrackerType.amount,
          unit: 'kg',
        ),
      );
      await repo.addEntry(t, at: at(2026, 12, 26, 9), number: 71);
      await repo.addEntry(t, at: at(2026, 12, 26, 7), number: 70.5);
      final s = DaySummary(t, await repo.entriesOn(day));
      expect((s.total, s.value), (71, ('71', 'kg')));
      expect(DaySummary(t, const []).total, 0);
    });

    test('count late-night entries towards the evening before', () async {
      final w = await repo.createTracker(water);
      await repo.addEntry(w, at: at(2026, 12, 26, 3, 59), number: 1);
      await repo.addEntry(w, at: at(2026, 12, 26, 4), number: 10);
      await repo.addEntry(w, at: at(2026, 12, 26, 23, 59), number: 100);
      await repo.addEntry(w, at: at(2026, 12, 27, 0), number: 1000);
      await repo.addEntry(w, at: at(2026, 12, 27, 3, 59), number: 10000);
      await repo.addEntry(w, at: at(2026, 12, 27, 4), number: 100000);
      Future<double> total(LocalDay d) async =>
          DaySummary(w, await repo.entriesOn(d)).total;
      expect(await total(LocalDay(2026, 12, 25)), 1);
      expect(await total(day), 11110);
      expect(await total(LocalDay(2026, 12, 27)), 100000);
    });

    test('small decimals do not miss or overshoot a goal', () async {
      final t = await repo.createTracker(
        const TrackerDraft(
          name: 'Wine',
          type: TrackerType.amount,
          goalKind: GoalKind.atMost,
          goalValue: .3,
        ),
      );
      await repo.addEntry(t, at: at(2026, 12, 26, 19), number: .1);
      await repo.addEntry(t, at: at(2026, 12, 26, 20), number: .2);
      expect(DaySummary(t, await repo.entriesOn(day)).overBy, 0);
    });

    test('ratings average, and yes/no knows "not logged" from "no"', () async {
      final mood = await repo.createTracker(
        const TrackerDraft(name: 'Mood', type: TrackerType.rating),
      );
      final out = await repo.createTracker(
        const TrackerDraft(name: 'Ate out', type: TrackerType.yesNo),
      );
      var e = await repo.entriesOn(day);
      expect(DaySummary(mood, e).average, isNull);
      expect(DaySummary(out, e).anyYes, isNull);
      await repo.addEntry(mood, at: at(2026, 12, 26, 9), number: 2);
      await repo.addEntry(mood, at: at(2026, 12, 26, 21), number: 5);
      await repo.addEntry(out, at: at(2026, 12, 26, 13), number: 0);
      e = await repo.entriesOn(day);
      expect(DaySummary(mood, e).average, 3.5);
      expect(DaySummary(out, e).anyYes, isFalse);
      await repo.addEntry(out, at: at(2026, 12, 26, 20), number: 1);
      expect(DaySummary(out, await repo.entriesOn(day)).anyYes, isTrue);
    });
  });

  group('editing and undo', () {
    test('undo an add', () async {
      final w = await repo.createTracker(water);
      final (e, added) = await repo.addEntry(
        w,
        at: at(2026, 12, 26, 9),
        number: 250,
      );
      expect(await repo.entry(e.id), isNotNull);
      await added.undo();
      expect(await repo.entry(e.id), isNull);
    });

    test(
      'an edit moves the entry to its new day, and undo moves it back',
      () async {
        final w = await repo.createTracker(water);
        final (e, _) = await repo.addEntry(
          w,
          at: at(2026, 12, 26, 9),
          number: 250,
          note: 'cold',
        );
        final edited = await repo.editEntry(
          e,
          w,
          at: at(2026, 12, 26, 1),
          number: 300,
        );
        expect(await repo.entriesOn(day), isEmpty);
        final moved = (await repo.entriesOn(LocalDay(2026, 12, 25))).single;
        expect((moved.id, moved.number, moved.note), (e.id, 300.0, null));
        await edited.undo();
        expect(fields(await repo.entriesOn(day)), fields([e]));
        expect(await repo.entriesOn(LocalDay(2026, 12, 25)), isEmpty);
      },
    );

    test('undoing an edit puts back empty fields too', () async {
      final ticks = memoryRepo(now: ticking());
      addTearDown(ticks.db.close);
      final w = await ticks.createTracker(water);
      final when = at(2026, 12, 26, 9);
      final (e, _) = await ticks.addEntry(w, at: when, number: 250);
      final edited = await ticks.editEntry(
        e,
        w,
        at: when,
        number: 250,
        note: 'cold',
        tags: ['gym'],
      );
      final now = (await ticks.entriesOn(day)).single;
      expect(now.note, 'cold');
      expect(now.createdAt, e.createdAt);
      expect(now.updatedAt.isAfter(e.updatedAt), isTrue);
      await edited.undo();
      expect(fields(await ticks.entriesOn(day)), fields([e]));
    });

    test('undo a delete brings back exactly the same entry', () async {
      final meals = await repo.createTracker(
        const TrackerDraft(name: 'Meals', type: TrackerType.words),
      );
      final (e, _) = await repo.addEntry(
        meals,
        at: at(2026, 12, 26, 13),
        words: ' dosa ',
        note: 'late',
        tags: ['Outside food', 'outside food ', ''],
      );
      expect(e.words, 'dosa');
      expect(e.tags, ['outside food']);
      final deleted = await repo.deleteEntry(e);
      expect(await repo.entriesOn(day), isEmpty);
      await deleted.undo();
      expect(fields(await repo.entriesOn(day)), fields([e]));
    });

    test('saving an edit after the entry has gone is refused', () async {
      final w = await repo.createTracker(water);
      final (e, added) = await repo.addEntry(
        w,
        at: at(2026, 12, 26, 9),
        number: 250,
      );
      await added.undo();
      await expectLater(
        repo.editEntry(e, w, at: at(2026, 12, 26, 9), number: 400),
        throwsA(isA<InvalidValue>()),
      );
    });

    test('an entry and its new usual are saved and undone together', () async {
      final w = await repo.createTracker(water);
      Future<Undoable> log(double n) => repo.withUsual(
        () async =>
            (await repo.addEntry(w, at: at(2026, 12, 26, 9), number: n)).$2,
        () => repo.addUsual(w, label: 'Bottle', number: 750),
      );
      await expectLater(log(-1), throwsA(isA<InvalidValue>()));
      expect(await repo.watchUsuals().first, isEmpty);
      final undo = await log(750);
      expect(await repo.watchUsuals().first, hasLength(1));
      await undo.undo();
      expect(await repo.watchUsuals().first, isEmpty);
      expect(await repo.entriesOn(day), isEmpty);
    });

    test('a value that does not fit the tracker is refused', () async {
      final w = await repo.createTracker(water);
      final mood = await repo.createTracker(
        const TrackerDraft(name: 'Mood', type: TrackerType.rating),
      );
      final t = at(2026, 12, 26, 9);
      for (final add in [
        () => repo.addEntry(w, at: t, number: 0),
        () => repo.addEntry(w, at: t, number: double.nan),
        () => repo.addEntry(w, at: t, words: 'lots'),
        () => repo.addEntry(mood, at: t, number: 6),
        () => repo.addEntry(mood, at: t, number: 2.5),
      ]) {
        await expectLater(add(), throwsA(isA<InvalidValue>()));
      }
      expect(await repo.entriesOn(day), isEmpty);
    });
  });

  group('trackers', () {
    Future<Tracker> only([Repository? of]) async =>
        (await (of ?? repo).trackers()).single;

    test('a new unit keeps the numbers or converts them, and can be '
        'undone', () async {
      final w = await repo.createTracker(water);
      await repo.addUsual(w, label: 'Bottle', number: 750);
      await repo.addEntry(w, at: at(2026, 12, 26, 9), number: 250, note: 'x');
      const litres = TrackerDraft(
        name: 'Water',
        type: TrackerType.amount,
        unit: 'L',
        usualAmount: .25,
      );
      final before = '${await repo.entriesOn(day)}';
      var undo = await repo.updateTracker(w, litres, factor: 1 / 1000);
      expect((await repo.entriesOn(day)).single.number, .25);
      expect((await repo.entriesOn(day)).single.note, 'x');
      expect((await repo.usuals()).single.number, .75);
      await undo.undo();
      expect(await only(), w);
      expect('${await repo.entriesOn(day)}', before);
      expect((await repo.usuals()).single.number, 750);

      undo = await repo.updateTracker(w, litres);
      expect((await repo.entriesOn(day)).single.number, 250);
      expect((await only()).unit, 'L');
      await undo.undo();
      expect(await only(), w);
    });

    test('the usual amount and the goal follow, unless you typed new '
        'ones', () async {
      final w = await repo.createTracker(water);
      TrackerDraft litres({double? usual, double? goal}) => TrackerDraft(
        name: 'Water',
        type: TrackerType.amount,
        unit: 'L',
        usualAmount: usual ?? w.usualAmount,
        goalKind: GoalKind.atLeast,
        goalValue: goal ?? w.goalValue,
      );
      final undo = await repo.updateTracker(w, litres(), factor: 1 / 1000);
      var now = await only();
      expect((now.usualAmount, now.goalValue), (.25, 2));
      await undo.undo();
      await repo.updateTracker(w, litres(usual: .3, goal: 3), factor: 1 / 1000);
      now = await only();
      expect((now.usualAmount, now.goalValue), (.3, 3));
    });

    test('a usual named after its value is renamed with it', () async {
      final w = await repo.createTracker(water);
      await repo.addUsual(w, label: '250 ml', number: 250);
      await repo.addUsual(w, label: 'Bottle', number: 750);
      final undo = await repo.updateTracker(
        w,
        const TrackerDraft(
          name: 'Water',
          type: TrackerType.amount,
          unit: 'cup',
        ),
        factor: 1 / 250,
      );
      Future<Set<(String, double?)>> usuals() async => {
        for (final u in await repo.usuals()) (u.label, u.number),
      };
      expect(await usuals(), {('1 cup', 1.0), ('Bottle', 3.0)});
      await undo.undo();
      expect(await usuals(), {('250 ml', 250.0), ('Bottle', 750.0)});
    });

    test('so is one that an older version named', () async {
      final t = await repo.createTracker(
        const TrackerDraft(name: 'Chai', type: TrackerType.amount, unit: 'cup'),
      );
      await repo.addUsual(t, label: '2 cup', number: 2);
      await repo.updateTracker(
        t,
        const TrackerDraft(name: 'Chai', type: TrackerType.amount, unit: 'ml'),
        factor: 150,
      );
      expect((await repo.usuals()).single.label, '300 ml');
    });

    test(
      'words, yes or no and ratings change without losing anything',
      () async {
        final t = await repo.createTracker(
          const TrackerDraft(name: 'Chai', type: TrackerType.words),
        );
        Future<void> to(TrackerType type, [String? unit]) async =>
            repo.updateTracker(
              await only(),
              TrackerDraft(name: 'Chai', type: type, unit: unit),
            );
        for (final (i, w) in ['2 cups', 'with ginger', '3'].indexed) {
          await repo.addEntry(
            t,
            at: at(2026, 12, 26, 9 + i),
            words: w,
            note: i == 1 ? 'late' : null,
            tags: ['a'],
          );
        }
        Future<List<Object?>> all() async => [
          for (final e in await repo.entriesOn(day))
            (e.number, e.words, e.note),
        ];
        await to(TrackerType.amount, 'cup');
        expect(await all(), [
          (2.0, null, null),
          (1.0, null, 'with ginger · late'),
          (3.0, null, null),
        ]);
        await to(TrackerType.words);
        expect((await all()).first, (null, '2 cups', null));
        await to(TrackerType.yesNo);
        expect((await all()).last, (1.0, null, '3 cups'));
        expect((await repo.entriesOn(day)).first.tags, ['a']);
      },
    );

    test('a change that does not fit every entry changes none', () async {
      final t = await repo.createTracker(
        const TrackerDraft(name: 'Chai', type: TrackerType.yesNo),
      );
      await repo.addEntry(t, at: at(2026, 12, 26, 9), number: 1);
      await repo.addEntry(t, at: at(2026, 12, 26, 10), number: 0);
      final before = '${await repo.entriesOn(day)}';
      await expectLater(
        repo.updateTracker(
          t,
          const TrackerDraft(name: 'Chai', type: TrackerType.amount),
        ),
        throwsA(isA<InvalidValue>()),
      );
      expect('${await repo.entriesOn(day)}', before);
      expect(await only(), t);
    });

    test('a usual that no longer fits goes, and Undo brings it back', () async {
      final t = await repo.createTracker(
        const TrackerDraft(name: 'Chai', type: TrackerType.amount),
      );
      await repo.addUsual(t, label: 'Flask', number: 6);
      final undo = await repo.updateTracker(
        t,
        const TrackerDraft(name: 'Chai', type: TrackerType.rating),
      );
      expect(await repo.usuals(), isEmpty);
      await undo.undo();
      expect((await repo.usuals()).single.label, 'Flask');
    });

    test('Undo refuses once something new is logged', () async {
      final repo = memoryRepo(now: ticking());
      addTearDown(repo.db.close);
      final t = await repo.createTracker(water);
      await repo.addEntry(t, at: at(2026, 12, 26, 9), number: 250);
      for (final factor in [1.0, .001]) {
        final old = (await repo.trackers()).single;
        final undo = await repo.updateTracker(
          old,
          TrackerDraft(
            name: 'Water',
            type: TrackerType.amount,
            unit: factor == 1 ? 'glass' : 'L',
          ),
          factor: factor,
        );
        final now = (await repo.trackers()).single;
        await repo.addEntry(now, at: at(2026, 12, 26, 12), number: 1);
        await expectLater(undo.undo(), throwsA(isA<InvalidValue>()));
        expect((await repo.trackers()).single, now);
      }
    });

    test('Undo refuses once an entry was edited, and never brings back a '
        'deleted one', () async {
      final repo = memoryRepo(now: ticking());
      addTearDown(repo.db.close);
      final w = await repo.createTracker(water);
      final (a, _) = await repo.addEntry(
        w,
        at: at(2026, 12, 26, 9),
        number: 250,
      );
      await repo.addEntry(w, at: at(2026, 12, 26, 10), number: 500);
      const litres = TrackerDraft(
        name: 'Water',
        type: TrackerType.amount,
        unit: 'L',
      );
      final undo = await repo.updateTracker(w, litres, factor: .001);
      await repo.deleteEntry((await repo.entry(a.id))!);
      final back = await undo.undo().then((_) => repo.entriesOn(day));
      expect(back.map((e) => e.number), [500]);

      final again = await repo.updateTracker(
        await only(repo),
        litres,
        factor: .001,
      );
      final now = await only(repo);
      final e = (await repo.entriesOn(day)).single;
      await repo.editEntry(e, now, at: at(2026, 12, 26, 10), number: .75);
      await expectLater(again.undo(), throwsA(isA<InvalidValue>()));
      expect((await repo.entriesOn(day)).single.number, .75);
    });

    test('Undo never makes two trackers of one name, nor brings back '
        'a deleted one', () async {
      final w = await repo.createTracker(water);
      await repo.addEntry(w, at: at(2026, 12, 26, 9), number: 250);
      const renamed = TrackerDraft(name: 'Tea', type: TrackerType.amount);
      final undo = await repo.updateTracker(w, renamed);
      await repo.createTracker(water);
      await expectLater(undo.undo(), throwsA(isA<InvalidValue>()));
      final tea = (await repo.trackers()).firstWhere((t) => t.name == 'Tea');
      await repo.deleteTracker(tea);
      await undo.undo();
      final old = (await repo.trackers()).firstWhere((t) => t.id == w.id);
      expect((old.name, old.hidden), ('Water', true));
    });

    test('a screen that still has the old unit can’t save with it', () async {
      final w = await repo.createTracker(water);
      final (e, _) = await repo.addEntry(
        w,
        at: at(2026, 12, 26, 9),
        number: 250,
      );
      await repo.updateTracker(
        w,
        const TrackerDraft(name: 'Water', type: TrackerType.amount, unit: 'L'),
        factor: .001,
      );
      for (final save in [
        () => repo.addEntry(w, at: at(2026, 12, 26, 9), number: 250),
        () => repo.editEntry(e, w, at: at(2026, 12, 26, 9), number: 250),
        () => repo.addUsual(w, label: 'Glass', number: 250),
      ]) {
        await expectLater(save(), throwsA(isA<InvalidValue>()));
      }
      expect((await repo.entriesOn(day)).single.number, .25);
    });

    test('the amount in the question on Trends is converted too', () async {
      final w = await repo.createTracker(water);
      final insights = InsightsStore(repo.db);
      final asked = LinkChoice(habit: Habit.atLeast(w.id, 1500)).encode();
      await insights.setPreference(LinkChoice.key, asked);
      final undo = await repo.updateTracker(
        w,
        const TrackerDraft(name: 'Water', type: TrackerType.amount, unit: 'L'),
        factor: .001,
      );
      Future<String> saved() async =>
          (await repo.db.select(repo.db.preferences).getSingle()).value;
      expect(LinkChoice.decode(await saved(), [w]).habit!.number, 1.5);
      await undo.undo();
      expect(await saved(), asked);
    });

    test('deleting keeps the entries and frees the name', () async {
      final w = await repo.createTracker(water);
      await repo.addEntry(w, at: at(2026, 12, 26, 9), number: 250);
      await expectLater(
        repo.createTracker(water),
        throwsA(isA<InvalidValue>()),
      );
      final (:kept, :undo) = await repo.deleteTracker(w);
      expect(kept, isTrue);
      expect(await repo.entriesOn(day), hasLength(1));
      expect((await only()).hidden, isTrue);
      await undo.undo();
      expect(await only(), w);

      await repo.deleteTracker(w);
      final back = await repo.bringBackTracker(w);
      expect(await only(), w);
      await back.undo();
      expect((await only()).hidden, isTrue);
      await repo.createTracker(water);
      await expectLater(repo.bringBackTracker(w), throwsA(isA<InvalidValue>()));
    });

    test('one without entries goes altogether, and comes back with its '
        'usuals', () async {
      final w = await repo.createTracker(water);
      await repo.addUsual(w, label: 'Bottle', number: 750);
      final (:kept, :undo) = await repo.deleteTracker(w);
      expect(kept, isFalse);
      expect(await repo.trackers(), isEmpty);
      expect(await repo.usuals(), isEmpty);
      // A screen that is still open can't log to it.
      await expectLater(
        repo.addEntry(w, at: at(2026, 12, 26, 9), number: 250),
        throwsA(isA<InvalidValue>()),
      );
      await undo.undo();
      expect(await only(), w);
      expect((await repo.usuals()).single.label, 'Bottle');
      // Not when the name is taken by now.
      final again = await repo.deleteTracker(w);
      await repo.createTracker(water);
      await expectLater(again.undo.undo(), throwsA(isA<InvalidValue>()));
      expect(await repo.trackers(), hasLength(1));
    });

    test('a new one can take the place of one that can’t change', () async {
      // The order of the two goes by when they were made.
      final repo = memoryRepo(now: ticking());
      final chai = await repo.createTracker(
        const TrackerDraft(name: 'Chai', type: TrackerType.yesNo),
      );
      await repo.createTracker(water);
      await repo.addEntry(chai, at: at(2026, 12, 26, 9), number: 0);
      const cups = TrackerDraft(
        name: 'Chai',
        type: TrackerType.amount,
        unit: 'cup',
      );
      Future<List<(String, TrackerType, bool)>> all() async => [
        for (final t in await repo.trackers()) (t.name, t.type, t.hidden),
      ];
      final before = await all();
      var undo = await repo.replaceTracker(chai, cups);
      expect(await all(), [
        ('Chai', TrackerType.yesNo, true),
        ('Chai', TrackerType.amount, false),
        ('Water', TrackerType.amount, false),
      ]);
      expect((await repo.entriesOn(day)).single.trackerId, chai.id);
      await undo.undo();
      expect(await all(), before);

      undo = await repo.replaceTracker(chai, cups);
      final fresh = (await repo.trackers())[1];
      await repo.addEntry(fresh, at: at(2026, 12, 26, 10), number: 1);
      await expectLater(undo.undo(), throwsA(isA<InvalidValue>()));
      expect(await repo.entriesOn(day), hasLength(2));
    });

    test('a deleted one can still change, next to a new one of the same '
        'name', () async {
      final old = await repo.createTracker(water);
      await repo.addEntry(old, at: at(2026, 12, 26, 9), number: 250);
      await repo.deleteTracker(old);
      final deleted = await only();
      await repo.createTracker(water);
      const litres = TrackerDraft(
        name: 'Water',
        type: TrackerType.amount,
        unit: 'L',
      );
      final undo = await repo.updateTracker(deleted, litres, factor: .001);
      expect((await repo.entriesOn(day)).single.number, .25);
      await undo.undo();
      expect((await repo.entriesOn(day)).single.number, 250);
      // It can't become a second one in use.
      await expectLater(
        repo.replaceTracker(deleted, litres),
        throwsA(isA<InvalidValue>()),
      );
      expect(await repo.trackers(), hasLength(2));
    });

    test('a unit is more than a number', () async {
      TrackerDraft chai(String unit) =>
          TrackerDraft(name: 'Chai', type: TrackerType.amount, unit: unit);
      for (final unit in ['1', ' 2.5 ', '1/2', '½']) {
        await expectLater(
          repo.createTracker(chai(unit)),
          throwsA(isA<InvalidValue>()),
          reason: unit,
        );
      }
      final t = await repo.createTracker(chai('cup'));
      await expectLater(
        repo.updateTracker(t, chai('1')),
        throwsA(isA<InvalidValue>()),
      );
      for (final unit in ['%', '°C', '₹', 'x10', '']) {
        await repo.updateTracker(await only(), chai(unit));
      }
    });

    test('a usual named after its value follows a unit that was only '
        'wrong', () async {
      final w = await repo.createTracker(water);
      await repo.addUsual(w, label: '2 ml', number: 2);
      await repo.updateTracker(
        w,
        const TrackerDraft(
          name: 'Water',
          type: TrackerType.amount,
          unit: 'cup',
        ),
      );
      final u = (await repo.usuals()).single;
      expect((u.label, u.number), ('2 cups', 2));
    });

    test('starters are added once, even if all are deleted later', () async {
      await repo.addStarters();
      final first = await repo.trackers();
      expect(first.map((t) => t.name), ['Water', 'Coffee', 'Meals', 'Mood']);
      expect(await repo.db.select(repo.db.entries).get(), isEmpty);
      await repo.addStarters();
      expect(await repo.trackers(), hasLength(4));
    });
  });

  test('numbers read and print the way people write them', () {
    for (final (v, unit, text) in [
      (1.0, 'cup', '1 cup'),
      (1.0, 'Cups', '1 Cup'),
      (2.0, 'cup', '2 cups'),
      (.5, 'glass', '0.5 glass'),
      (1.5, 'glass', '1.5 glasses'),
      (3.0, 'min', '3 min'),
      (3.0, 'katori', '3 katori'),
    ]) {
      expect(formatAmount(v, unit), text);
    }
    expect(parseNumber('250', decimals: 0), 250);
    expect(parseNumber('2.5', decimals: 0), isNull);
    expect(parseNumber('1,5'), 1.5);
    expect(parseNumber(' 250 '), 250);
    expect(parseNumber('.5'), .5);
    expect(parseNumber('2.'), 2);
    for (final bad in ['', '-1', 'abc', '1,500', '1e9', '.', '0.125']) {
      expect(parseNumber(bad), isNull, reason: bad);
    }
    expect(formatAmount(1500, 'ml'), '1.5 L');
    expect(formatAmount(250, 'ml'), '250 ml');
    expect(formatAmount(2, null), '2');
  });
}
