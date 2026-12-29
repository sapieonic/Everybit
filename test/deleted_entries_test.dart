import 'package:everybit/app.dart';
import 'package:everybit/data/database.dart';
import 'package:everybit/data/repository.dart';
import 'package:everybit/domain/day.dart';
import 'package:everybit/domain/tracker_type.dart';
import 'package:everybit/ui/providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'helpers.dart';
import 'widget_helpers.dart';

void main() {
  final today = LocalDay(2026, 12, 26);

  group('a deleted entry', () {
    late Repository repo;
    var now = DateTime.utc(2026, 12, 26, 10);
    setUp(() {
      now = DateTime.utc(2026, 12, 26, 10);
      repo = memoryRepo(now: () => now);
    });
    tearDown(() => repo.db.close());

    Future<List<DeletedEntry>> deleted() => repo.watchDeleted(today).first;
    Future<Entry> log(Tracker t, double n) async => (await repo.addEntry(
      t,
      at: at(2026, 12, 26, 9),
      number: n,
      note: 'cold',
      tags: ['late'],
    )).$1;
    Future<void> setUnit(Tracker t, String unit) => repo.updateTracker(
      t,
      TrackerDraft(name: t.name, type: t.type, unit: unit),
    );

    test('comes back exactly as it was, and that can be undone', () async {
      final e = await log(await repo.createTracker(water), 250);
      await repo.deleteEntry(e);
      expect(await repo.entriesOn(today), isEmpty);
      final d = (await deleted()).single;
      final back = await repo.bringBackEntry(d);
      expect(fields(await repo.entriesOn(today)), fields([e]));
      expect(await deleted(), isEmpty);
      await back.undo();
      expect(await repo.entriesOn(today), isEmpty);
      // It has no more time than it had.
      expect(fields(await deleted()), fields([d]));
    });

    test('goes for good after 24 hours', () async {
      final w = await repo.createTracker(water);
      await repo.deleteEntry(await log(w, 250));
      now = now.add(const Duration(hours: 23));
      await repo.deleteEntry(await log(w, 400));
      expect(
        await repo.watchNextToForget().first,
        DateTime.utc(2026, 12, 27, 10),
      );
      await repo.forgetDeleted();
      expect(await deleted(), hasLength(2));
      now = now.add(const Duration(hours: 1));
      await repo.forgetDeleted();
      expect((await deleted()).single.number, 400);
      now = now.add(const Duration(hours: 23));
      await repo.forgetDeleted();
      expect(await deleted(), isEmpty);
      expect(await repo.watchNextToForget().first, isNull);
    });

    test('never comes back in another unit or type', () async {
      final w = await repo.createTracker(water);
      final undo = await repo.deleteEntry(await log(w, 250));
      final changed = await repo.updateTracker(
        w,
        const TrackerDraft(
          name: 'Water',
          type: TrackerType.amount,
          unit: 'cup',
        ),
      );
      final d = (await deleted()).single;
      await expectLater(repo.bringBackEntry(d), throwsA(isA<InvalidValue>()));
      await expectLater(undo.undo(), throwsA(isA<InvalidValue>()));
      expect(await repo.entriesOn(today), isEmpty);
      expect(await deleted(), hasLength(1));
      await changed.undo();
      await undo.undo();
      expect((await repo.entriesOn(today)).single.number, 250);
    });

    test('does when the unit is only written another way', () async {
      final w = await repo.createTracker(water);
      await repo.deleteEntry(await log(w, 250));
      await setUnit(w, 'millilitres');
      await repo.bringBackEntry((await deleted()).single);
      expect((await repo.entriesOn(today)).single.number, 250);
    });

    test('doesn’t hold up deleting its tracker, and can still come back '
        'then', () async {
      final w = await repo.createTracker(water);
      await repo.deleteEntry(await log(w, 250));
      final (:kept, :undo) = await repo.deleteTracker(w);
      expect(kept, isFalse);
      // Out of sight, but there for its entry.
      expect((await repo.trackers()).single.hidden, isTrue);
      await repo.bringBackEntry((await deleted()).single);
      expect((await repo.entriesOn(today)).single.number, 250);
      await undo.undo();
      expect((await repo.trackers()).single.hidden, isFalse);
    });

    test('is never both here and deleted', () async {
      final w = await repo.createTracker(water);
      final e = await log(w, 250);
      final edited = await repo.editEntry(
        e,
        w,
        at: at(2026, 12, 26, 9),
        number: 400,
      );
      await repo.deleteEntry(e);
      expect((await deleted()).single.number, 400);
      await edited.undo();
      expect((await repo.entriesOn(today)).single.number, 250);
      expect(await deleted(), isEmpty);
    });

    test('is not kept when a new one is only taken back', () async {
      final w = await repo.createTracker(water);
      final (e, undo) = await repo.addEntry(
        w,
        at: at(2026, 12, 26, 9),
        number: 250,
      );
      await undo.undo();
      expect(await deleted(), isEmpty);
      await expectLater(repo.deleteEntry(e), throwsA(isA<InvalidValue>()));
    });
  });

  group('on Today', () {
    late Repository repo;
    var now = DateTime(2026, 12, 26, 15, 40);
    setUpAll(loadFont);

    Future<void> start(WidgetTester tester) async {
      tester.view.physicalSize = const Size(390 * 3, 2000 * 3);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      tester.platformDispatcher.alwaysUse24HourFormatTestValue = true;
      tester.platformDispatcher.platformBrightnessTestValue = Brightness.light;
      addTearDown(tester.platformDispatcher.clearAllTestValues);
      now = DateTime(2026, 12, 26, 15, 40);
      repo = widgetRepo(now: () => now);
      await repo.addStarters();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            repositoryProvider.overrideWithValue(repo),
            nowProvider.overrideWithValue(() => now),
          ],
          child: const EverybitApp(),
        ),
      );
      await tester.pumpAndSettle();
    }

    Future<void> tap(WidgetTester tester, Finder f) async {
      await tester.tap(f);
      await tester.pumpAndSettle();
    }

    Future<Entry> log(WidgetTester tester, String words) async {
      final (e, _) = await repo.addEntry(
        (await repo.trackers()).singleWhere((t) => t.name == 'Meals'),
        at: Moment.fromLocal(now),
        words: words,
      );
      await tester.pumpAndSettle();
      return e;
    }

    Future<void> delete(WidgetTester tester, String entry) async {
      await tap(tester, find.text(entry));
      await tap(tester, find.byTooltip('Delete entry'));
    }

    testWidgets('a meal comes back after you logged something else', (
      tester,
    ) async {
      await start(tester);
      final e = await log(tester, 'Dosa');
      expect(find.textContaining('deleted entr'), findsNothing);
      await delete(tester, 'Meals, Dosa');
      await tap(tester, find.byTooltip('Log 250 ml of Water'));
      expect(find.text('Water, 250 ml added'), findsOneWidget);
      await tap(tester, find.text('1 deleted entry'));
      expect(find.text('Meals, Dosa'), findsOneWidget);
      await tap(tester, find.text('Bring back'));
      expect(find.text('Meals, Dosa is back'), findsOneWidget);
      expect(find.text('1 deleted entry'), findsNothing);
      expect(fields([(await repo.entry(e.id))!]), fields([e]));
    });

    testWidgets('it is listed on its own day only, and goes after a day', (
      tester,
    ) async {
      await start(tester);
      await log(tester, 'Dosa');
      await log(tester, 'Idli');
      await delete(tester, 'Meals, Dosa');
      await delete(tester, 'Meals, Idli');
      expect(find.text('2 deleted entries'), findsOneWidget);
      await tap(tester, find.byTooltip('Previous day'));
      expect(find.textContaining('deleted entr'), findsNothing);
      await tap(tester, find.byTooltip('Next day'));
      now = now.add(const Duration(hours: 24, seconds: 1));
      await tester.pump(const Duration(hours: 24, seconds: 1));
      await tester.pumpAndSettle();
      expect(await repo.db.select(repo.db.deletedEntries).get(), isEmpty);
      await tap(tester, find.byTooltip('Previous day'));
      expect(find.text('Saturday 26 December'), findsOneWidget);
      expect(find.textContaining('deleted entr'), findsNothing);
    });

    testWidgets('one that would mean something else says so', (tester) async {
      await start(tester);
      final w = (await repo.trackers()).first;
      await tap(tester, find.byTooltip('Log 250 ml of Water'));
      await delete(tester, 'Water, 250 ml');
      await repo.updateTracker(
        w,
        const TrackerDraft(
          name: 'Water',
          type: TrackerType.amount,
          unit: 'cup',
        ),
      );
      await tester.pumpAndSettle();
      await tap(tester, find.text('1 deleted entry'));
      expect(find.text('Water, 250 ml'), findsOneWidget);
      expect(find.textContaining('has been changed since'), findsOneWidget);
      expect(find.text('Bring back'), findsNothing);
    });
  });
}
