import 'package:everybit/data/repository.dart';
import 'package:everybit/domain/day.dart';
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
      expect(headline([ws, cs], entries.length), '1.25 L of water to go');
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
    test('usuals stay as long as they mean the same', () async {
      final t = await repo.createTracker(
        const TrackerDraft(name: 'Tea', type: TrackerType.amount),
      );
      await repo.addUsual(t, label: 'Big mug', number: 2);
      Future<int> after(TrackerType type, [String? unit]) async {
        await repo.updateTracker(
          (await repo.trackers()).single,
          TrackerDraft(name: 'Tea', type: type, unit: unit),
        );
        return (await repo.watchUsuals().first).length;
      }

      expect(await after(TrackerType.amount, 'cup'), 1);
      expect(await after(TrackerType.amount, ' Cup '), 1);
      expect(await after(TrackerType.amount, 'ml'), 0);
      await repo.addUsual(
        (await repo.trackers()).single,
        label: 'Big mug',
        number: 2,
      );
      expect(await after(TrackerType.rating), 0);
    });

    test(
      'type and unit lock once there are entries, the rest does not',
      () async {
        final w = await repo.createTracker(water);
        await repo.addUsual(w, label: 'Bottle', number: 750);
        const litres = TrackerDraft(
          name: 'Water',
          type: TrackerType.amount,
          unit: 'L',
        );
        await repo.updateTracker(w, litres);
        final w2 = (await repo.trackers()).single;
        expect(w2.unit, 'L');
        // 750 ml must not turn into 750 L.
        expect(await repo.watchUsuals().first, isEmpty);
        await repo.addEntry(w2, at: at(2026, 12, 26, 9), number: 1);
        await expectLater(
          repo.updateTracker(w2, water),
          throwsA(isA<InvalidValue>()),
        );
        await repo.updateTracker(
          w2,
          const TrackerDraft(
            name: 'Drinking water',
            type: TrackerType.amount,
            unit: 'L',
          ),
        );
        expect((await repo.trackers()).single.name, 'Drinking water');
      },
    );

    test('hiding keeps entries and frees the name', () async {
      final w = await repo.createTracker(water);
      await repo.addEntry(w, at: at(2026, 12, 26, 9), number: 250);
      await expectLater(
        repo.createTracker(water),
        throwsA(isA<InvalidValue>()),
      );
      final hidden = await repo.setHidden(w, true);
      expect(await repo.entriesOn(day), hasLength(1));
      await hidden.undo();
      expect((await repo.trackers()).single.hidden, isFalse);
      await repo.setHidden(w, true);
      await repo.createTracker(water);
      await expectLater(repo.setHidden(w, false), throwsA(isA<InvalidValue>()));
    });

    test('starters are added once, even if all are hidden later', () async {
      await repo.addStarters();
      final first = await repo.trackers();
      expect(first.map((t) => t.name), ['Water', 'Coffee', 'Meals', 'Mood']);
      expect(await repo.db.select(repo.db.entries).get(), isEmpty);
      await repo.addStarters();
      expect(await repo.trackers(), hasLength(4));
    });
  });

  test('numbers read and print the way people write them', () {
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
