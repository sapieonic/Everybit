import 'package:everybit/data/database.dart';
import 'package:everybit/data/insights_store.dart';
import 'package:everybit/data/repository.dart';
import 'package:everybit/domain/health.dart';
import 'package:everybit/domain/links.dart';
import 'package:everybit/domain/tracker_type.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers.dart';
import 'service_helpers.dart';

/// Undo stays on the screen for a while, and with a screen reader until you
/// close it. What you undo may not be the last thing you did.
void main() {
  late Repository repo;
  setUp(() => repo = memoryRepo());
  tearDown(() => repo.db.close());

  const inCups = TrackerDraft(
    name: 'Water',
    type: TrackerType.amount,
    unit: 'cups',
  );
  const asWords = TrackerDraft(name: 'Water', type: TrackerType.words);

  /// Undo says why it can't, and leaves everything as it is.
  Future<void> refuses(Undoable late) async {
    final before = await allRows(repo.db);
    await expectLater(late.undo(), throwsA(isA<InvalidValue>()));
    expect(await allRows(repo.db), before);
  }

  Future<Tracker> now(Tracker t) async => (await repo.tracker(t.id))!;

  test('an edit from before a new unit doesn’t bring 250 cups', () async {
    final w = await repo.createTracker(water);
    final (e, _) = await repo.addEntry(w, at: at(2026, 12, 26, 9), number: 250);
    final edit = await repo.editEntry(
      e,
      w,
      at: at(2026, 12, 26, 9),
      number: 500,
    );
    final unit = await repo.updateTracker(w, inCups, factor: 1 / 250);
    expect((await repo.entry(e.id))!.number, 2);
    await refuses(edit);

    // Once the unit is back, so is the way to undo the edit.
    await unit.undo();
    await edit.undo();
    expect((await repo.entry(e.id))!.number, 250);
  });

  test('an earlier change doesn’t bring back the old type alone', () async {
    final w = await repo.createTracker(water);
    final (e, _) = await repo.addEntry(w, at: at(2026, 12, 26, 9), number: 250);
    final rename = await repo.updateTracker(
      w,
      const TrackerDraft(name: 'Tea', type: TrackerType.amount, unit: 'ml'),
    );
    await repo.updateTracker(await now(w), asWords);
    await refuses(rename);
    expect((await now(w)).type, TrackerType.words);
    expect((await repo.entry(e.id))!.number, isNull);
  });

  test('a new unit stays when you made a usual with it', () async {
    final w = await repo.createTracker(water);
    final old = (await repo.addUsual(w, label: 'Bottle', number: 750))!;
    final unit = await repo.updateTracker(w, inCups, factor: 1 / 250);
    final added = (await repo.addUsual(await now(w), label: 'Mug', number: 2))!;
    await refuses(unit);

    // Without it, nothing stands in the way.
    await repo.deleteUsual(added);
    await unit.undo();
    expect('${await repo.usuals()}', '${[old]}');
    expect((await now(w)).unit, 'ml');
  });

  test('a usual you deleted since stays deleted', () async {
    final w = await repo.createTracker(water);
    final old = (await repo.addUsual(w, label: 'Bottle', number: 750))!;
    final unit = await repo.updateTracker(w, inCups, factor: 1 / 250);
    await repo.deleteUsual(
      (await repo.usuals()).singleWhere((u) => u.id == old.id),
    );
    await unit.undo();
    expect((await now(w)).unit, 'ml');
    expect(await repo.usuals(), isEmpty);
  });

  test('a deleted usual doesn’t come back in another unit', () async {
    final w = await repo.createTracker(water);
    final u = (await repo.addUsual(w, label: 'Bottle', number: 750))!;
    final gone = await repo.deleteUsual(u);
    await repo.updateTracker(w, inCups, factor: 1 / 250);
    await refuses(gone);
    expect(await repo.usuals(), isEmpty);
  });

  test('a new tracker in place of the old one stays when you gave it a '
      'usual', () async {
    final w = await repo.createTracker(water);
    final replaced = await repo.replaceTracker(w, inCups);
    final fresh = (await repo.trackers()).singleWhere((t) => t.id != w.id);
    final added = (await repo.addUsual(fresh, label: 'Mug', number: 2))!;
    await refuses(replaced);
    expect('${await repo.usuals()}', '${[added]}');

    await repo.deleteUsual(added);
    await replaced.undo();
    expect((await repo.trackers()).single, w);
  });

  group('the question on Trends', () {
    late Tracker w;
    late InsightsStore insights;
    Future<void> ask(double number, DayMetric outcome) =>
        insights.setPreference(
          LinkChoice.key,
          LinkChoice(
            habit: Habit.atLeast(w.id, number),
            outcome: outcome,
          ).encode(),
        );
    Future<(double?, DayMetric)> asked() async {
      final saved = await repo.db.select(repo.db.preferences).get();
      final choice = LinkChoice.decode(
        saved.singleWhere((p) => p.key == LinkChoice.key).value,
        [await now(w)],
      );
      return (choice.habit?.number, choice.outcome);
    }

    setUp(() async {
      w = await repo.createTracker(water);
      insights = InsightsStore(repo.db);
      await ask(500, DayMetric.deepMinutes);
    });

    test('follows a new unit, and its Undo', () async {
      final unit = await repo.updateTracker(w, inCups, factor: 1 / 250);
      expect(await asked(), (2, DayMetric.deepMinutes));
      await unit.undo();
      expect(await asked(), (500, DayMetric.deepMinutes));
    });

    test('that you asked since stays, in the unit of now', () async {
      final unit = await repo.updateTracker(w, inCups, factor: 1 / 250);
      // Three cups, and about something else.
      await ask(3, DayMetric.restingHeartRate);
      await unit.undo();
      expect(await asked(), (750, DayMetric.restingHeartRate));
    });
  });
}
