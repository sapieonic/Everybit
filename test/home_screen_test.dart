import 'dart:async';
import 'dart:convert';

import 'package:drift/drift.dart' show DatabaseConnection;
import 'package:drift/native.dart';
import 'package:everybit/app.dart';
import 'package:everybit/data/database.dart';
import 'package:everybit/data/home_screen_store.dart';
import 'package:everybit/data/repository.dart';
import 'package:everybit/domain/day.dart';
import 'package:everybit/domain/health.dart';
import 'package:everybit/domain/home_screen.dart';
import 'package:everybit/domain/quick_items.dart';
import 'package:everybit/domain/tracker_type.dart';
import 'package:everybit/platform/background.dart' show OpenData;
import 'package:everybit/platform/home_screen.dart';
import 'package:everybit/ui/home_screen_link.dart';
import 'package:everybit/ui/providers.dart';
import 'package:everybit/ui/tab_bar.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'helpers.dart';

/// A home screen that remembers what it was told to show.
class FakeHomeScreen implements HomeScreen {
  final shown = <HomeScreenContent>[];
  final notes = <HomeScreenNote>[];
  final taps = StreamController<HomeScreenTarget>();
  bool inUse = true, broken = false;

  @override
  Future<void> start() async {}
  @override
  Future<void> show(
    Future<HomeScreenContent> Function() content, {
    HomeScreenNote? note,
  }) async {
    if (broken) throw StateError('broken');
    if (!inUse) return;
    shown.add(await content());
    if (note != null) notes.add(note);
  }

  @override
  Future<void> say(HomeScreenNote note) async => notes.add(note);
  @override
  Stream<HomeScreenTarget> get opens => taps.stream;
}

void main() {
  // In whatever time zone the test machine has.
  final noon = DateTime(2026, 12, 26, 12);
  final today = LocalDay(2026, 12, 26);

  List<(String, String, String?)> numbers(HomeScreenContent c) => [
    for (final n in c.numbers) (n.label, n.value, n.empty),
  ];

  group('what it shows', () {
    late Repository repo;
    late HomeScreenStore store;
    setUp(() {
      repo = memoryRepo(now: () => noon);
      store = HomeScreenStore(repo);
    });
    tearDown(() => repo.db.close());

    Future<void> fitbit(LocalDay day, DayMetric m, double v) => repo.db
        .into(repo.db.healthDays)
        .insert(HealthDay(day: day, metric: m, value: v));

    test('the usuals that Add offers first, in the same order', () async {
      await repo.addStarters();
      final trackers = await repo.trackers();
      for (final name in ['Lunch', 'Dinner', 'Snack']) {
        await repo.addUsual(trackers[2], label: name, words: 'secret food');
      }
      final c = await store.content(noon);
      final add = quickItems(await repo.trackers(), await repo.usuals());
      expect(add, hasLength(5));
      expect(
        [for (final b in c.buttons) b.title],
        [for (final q in add.take(4)) q.title],
      );
      expect(c.buttons.first.detail, '250 ml');
      expect(c.buttons.last.detail, 'Meals');
    });

    test('totals, sleep and steps of this day only', () async {
      await repo.addStarters();
      final t = await repo.trackers();
      await repo.addEntry(t[0], at: Moment.fromLocal(noon), number: 1500);
      await repo.addEntry(
        t[0],
        at: Moment.fromLocal(DateTime(2026, 12, 26, 3, 59)),
        number: 99,
      );
      await repo.addEntry(t[2], at: Moment.fromLocal(noon), words: 'Poha');
      await fitbit(today, DayMetric.asleepMinutes, 434);
      await fitbit(today, DayMetric.steps, 8214);
      await fitbit(today.addDays(-1), DayMetric.steps, 1);
      expect(numbers(await store.content(noon)), [
        ('Water', '1.5 L', '–'),
        ('Coffee', '–', '–'),
        ('Meals', '1 logged', '–'),
        ('Mood', '–', '–'),
        ('Slept', '7 h 14 min', null),
        ('Steps', '8,214', null),
      ]);
    });

    test('no sleep, steps or sync time before there are any', () async {
      await repo.createTracker(water);
      final c = await store.content(noon);
      expect(numbers(c), [('Water', '0 of 2 L', '0 of 2 L')]);
      expect(c.syncedAt, isNull);
      expect(jsonDecode(c.encode()), isNot(contains('synced')));
    });

    test('hidden trackers and ones not on Today are left out', () async {
      final t = await repo.createTracker(water);
      await repo.createTracker(
        const TrackerDraft(
          name: 'Tea',
          type: TrackerType.amount,
          usualAmount: 1,
          showOnToday: false,
        ),
      );
      await repo.setHidden(t, true);
      final c = await store.content(noon);
      expect(numbers(c), isEmpty);
      expect([for (final b in c.buttons) b.title], ['Tea']);
    });

    test('the last sync, and nothing for a damaged one', () async {
      Future<void> set(String v) => repo.db
          .into(repo.db.settings)
          .insertOnConflictUpdate(
            Setting(key: 'health_last_sync_at', value: v),
          );
      await set('2026-12-26T10:10:00.000Z');
      expect(
        (await store.content(noon)).syncedAt,
        DateTime.utc(2026, 12, 26, 10, 10),
      );
      await set('soon');
      expect((await store.content(noon)).syncedAt, isNull);
    });

    test('never hands over words, notes or tags', () async {
      final t = await repo.createTracker(
        const TrackerDraft(name: 'Meals', type: TrackerType.words),
      );
      await repo.addUsual(
        t,
        label: 'Breakfast',
        words: 'SECRET food',
        tags: ['SECRET tag'],
      );
      await repo.addEntry(
        t,
        at: Moment.fromLocal(noon),
        words: 'SECRET lunch',
        note: 'SECRET note',
        tags: ['SECRET'],
      );
      final c = await store.content(noon);
      expect(c.encode(), contains('Breakfast'));
      expect(c.encode().toLowerCase(), isNot(contains('secret')));
      final note = await store.handle(LogUsual(c.buttons.single.code, noon));
      expect(note!.text, 'Breakfast added');
      expect((await repo.entry(note.undo!))!.words, 'SECRET food');
      expect((await repo.entry(note.undo!))!.tags, ['secret tag']);
    });
  });

  group('a tap', () {
    late Repository repo;
    late FakeHomeScreen screen;
    late DateTime now;
    late bool canOpen;

    setUp(() async {
      now = noon;
      canOpen = true;
      repo = memoryRepo(now: () => now);
      screen = FakeHomeScreen();
      await repo.createTracker(water);
    });
    tearDown(() => repo.db.close());

    Future<T?> open<T>(Future<T> Function(EverybitDatabase db) work) async =>
        canOpen ? await work(repo.db) : throw StateError('no key');
    Future<void> send(String link, {OpenData? with_}) => answerHomeScreen(
      Uri.parse(link),
      screen,
      open: with_ ?? open,
      now: () => now,
    );
    Future<String> code() async =>
        tapCode(quickItems(await repo.trackers(), await repo.usuals()).first);
    Future<String> tap([DateTime? at]) async =>
        'everybit://widget/log?code=${await code()}'
        '&at=${(at ?? now).millisecondsSinceEpoch}';

    test('saves the entry and shows the new total', () async {
      await send(await tap());
      final e = (await repo.entriesOn(today)).single;
      expect((e.number, e.at), (250, noon.toUtc()));
      expect(screen.shown.single.numbers.single.value, '0.25 of 2 L');
      expect(screen.notes.single.text, 'Water, 250 ml added');
      expect(screen.notes.single.undo, e.id);
    });

    test('counts for the time you tapped, even if it runs later', () async {
      final late = DateTime(2026, 12, 26, 3, 59, 58);
      now = DateTime(2026, 12, 26, 4, 0, 5);
      await send(await tap(late));
      expect((await repo.entriesOn(today.addDays(-1))).single.number, 250);
      expect(screen.shown.single.day, today);
      expect(screen.shown.single.numbers.single.value, '0 of 2 L');
    });

    test('that Android runs twice saves once; two taps save twice', () async {
      final once = await tap();
      await send(once);
      await send(once);
      expect(await repo.entriesOn(today), hasLength(1));
      expect(screen.notes[0].undo, screen.notes[1].undo);
      await send(await tap(noon.add(const Duration(seconds: 1))));
      expect(await repo.entriesOn(today), hasLength(2));
    });

    test('saves nothing once the usual is no longer what it said', () async {
      Future<void> refused(String link, String why) async {
        await send(link);
        expect(await repo.entriesOn(today), isEmpty, reason: why);
        expect(screen.notes.last.isProblem, isTrue, reason: why);
        expect(screen.notes.last.undo, isNull);
      }

      var t = (await repo.trackers()).single;
      final before = await tap();
      await repo.updateTracker(
        t,
        const TrackerDraft(
          name: 'Water',
          type: TrackerType.amount,
          unit: 'ml',
          usualAmount: 300,
        ),
      );
      await refused(before, 'amount changed');
      t = (await repo.trackers()).single;
      final hidden = await tap();
      await repo.setHidden(t, true);
      await refused(hidden, 'tracker hidden');
      await repo.setHidden(t, false);
      final u = await repo.addUsual(t, label: 'Glass', number: 200);
      final usual = tapCode(
        quickItems(await repo.trackers(), await repo.usuals()).last,
      );
      await repo.deleteUsual(u!);
      await refused('everybit://widget/log?code=$usual&at=1', 'usual deleted');
      // The widget shows the buttons as they are now.
      expect(screen.shown.last.buttons.single.detail, '300 ml');
    });

    test('says so when the data can’t be opened, and saves nothing', () async {
      final link = await tap();
      canOpen = false;
      await send(link);
      expect(
        screen.notes.single.text,
        'Not saved. Open Everybit and try again.',
      );
      expect(await repo.entriesOn(today), isEmpty);
    });

    test('before the app has any data asks you to open it', () async {
      Future<T?> nothing<T>(Future<T> Function(EverybitDatabase) _) async =>
          null;
      await send(await tap(), with_: nothing);
      expect(screen.notes.single.text, 'Open Everybit once to get started.');
    });

    test('is not called a failure when only showing it went wrong', () async {
      screen.broken = true;
      await send(await tap());
      expect(await repo.entriesOn(today), hasLength(1));
      expect(screen.notes.single.text, 'Water, 250 ml added');
    });

    test('on Undo removes that entry, but not one edited since', () async {
      await send(await tap());
      final first = screen.notes.last.undo!;
      final link = 'everybit://widget/undo?entry=$first';
      await send(link);
      expect(await repo.entriesOn(today), isEmpty);
      expect(screen.shown.last.numbers.single.value, '0 of 2 L');
      await send(link);
      expect(screen.notes.last.text, 'Already removed');

      now = noon.add(const Duration(seconds: 5));
      await send(await tap());
      final e = (await repo.entriesOn(today)).single;
      now = noon.add(const Duration(seconds: 9));
      await repo.editEntry(
        e,
        (await repo.trackers()).single,
        at: Moment.fromLocal(noon),
        number: 500,
      );
      await send('everybit://widget/undo?entry=${e.id}');
      expect((await repo.entriesOn(today)).single.number, 500);
      expect(screen.notes.last.isProblem, isTrue);
    });

    test('with an unknown request does nothing at all', () async {
      final good = await code();
      for (final link in [
        'everybit://open/today',
        'other://widget/log?code=$good&at=1',
        'everybit://widget/log?code=$good',
        'everybit://widget/log?code=$good&at=now',
        'everybit://widget/delete',
        '',
      ]) {
        await send(link);
      }
      expect(await repo.db.select(repo.db.entries).get(), isEmpty);
      expect(screen.shown, isEmpty);
      expect(screen.notes, isEmpty);
    });
  });

  test('only the fixed links open anything', () {
    HomeScreenTarget? parse(String s) => HomeScreenTarget.parse(Uri.parse(s));
    expect(parse('everybit://open/today'), HomeScreenTarget.today);
    expect(parse('everybit://open/add'), HomeScreenTarget.add);
    for (final link in [
      '',
      'everybit://open/add?number=5',
      'everybit://open/log/abc',
      'everybit://widget/log?code=1&at=1',
      'https://open/add',
    ]) {
      expect(parse(link), isNull, reason: link);
    }
  });

  group('on Android', () {
    const channel = MethodChannel('home_widget');
    final stored = <String, Object?>{};
    var installed = 1, redrawn = <Object?>[];

    setUp(() {
      TestWidgetsFlutterBinding.ensureInitialized();
      stored.clear();
      redrawn = [];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            final args = call.arguments;
            switch (call.method) {
              case 'getInstalledWidgets':
                return List.filled(installed, <String, Object?>{});
              case 'saveWidgetData':
                final id = (args as Map)['id'] as String;
                if (args['data'] == null) {
                  stored.remove(id);
                } else {
                  stored[id] = args['data'];
                }
                return true;
              case 'getWidgetData':
                return stored[(args as Map)['id']];
              case 'updateWidget':
                redrawn.add((args as Map)['qualifiedAndroidName']);
                return true;
            }
            throw MissingPluginException(call.method);
          });
    });

    test('stores nothing without a widget, and removes what is left', () async {
      const screen = AndroidHomeScreen();
      final content = HomeScreenContent(
        day: today,
        buttons: const [],
        numbers: const [],
      );
      installed = 1;
      await screen.show(
        () async => content,
        note: const HomeScreenNote('Water added', undo: 'e1'),
      );
      expect(jsonDecode(stored['content']! as String), {
        'day': '2026-12-26',
        'buttons': <Object>[],
        'numbers': <Object>[],
      });
      expect(
        jsonDecode(stored['note']! as String),
        allOf(containsPair('undo', 'e1'), contains('until')),
      );
      expect(redrawn, ['com.sapieonic.everybit.EverybitWidget']);

      installed = 0;
      await screen.show(() => throw StateError('must not read'));
      expect(stored, isEmpty);
      await screen.say(const HomeScreenNote('Hello'));
      expect(stored, isEmpty);
    });
  });

  group('with the app open', () {
    late Repository repo;
    late FakeHomeScreen screen;
    var now = noon;

    Future<void> start(WidgetTester tester) async {
      now = noon;
      repo = Repository(
        EverybitDatabase(
          DatabaseConnection(
            NativeDatabase.memory(),
            closeStreamsSynchronously: true,
          ),
        ),
        now: () => now,
      );
      await repo.addStarters();
      screen = FakeHomeScreen();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            repositoryProvider.overrideWithValue(repo),
            homeScreenProvider.overrideWithValue(screen),
            nowProvider.overrideWithValue(() => now),
          ],
          child: const EverybitApp(),
        ),
      );
      await tester.pumpAndSettle();
    }

    Future<void> open(WidgetTester tester, HomeScreenTarget target) async {
      screen.taps.add(target);
      await tester.pumpAndSettle();
    }

    testWidgets('every change reaches the widget, many at once only once', (
      tester,
    ) async {
      await start(tester);
      expect(screen.shown, hasLength(1));
      final t = (await repo.trackers()).first;
      for (var i = 0; i < 5; i++) {
        await repo.addEntry(t, at: Moment.fromLocal(noon), number: 100);
      }
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
      expect(screen.shown, hasLength(2));
      expect(screen.shown.last.numbers.first.value, '500 ml');
      await repo.db
          .into(repo.db.settings)
          .insert(
            const Setting(
              key: 'health_last_sync_at',
              value: '2026-12-26T06:00:00Z',
            ),
          );
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
      expect(screen.shown.last.syncedAt, DateTime.utc(2026, 12, 26, 6));
    });

    testWidgets('a new day reaches the widget at 04:00', (tester) async {
      await start(tester);
      now = DateTime(2026, 12, 27, 4, 0, 1);
      await tester.pump(const Duration(hours: 16, seconds: 1));
      await tester.pumpAndSettle();
      expect(screen.shown.last.day, today.addDays(1));
    });

    testWidgets('Add opens once, for today, over what was open', (
      tester,
    ) async {
      await start(tester);
      await tester.tap(find.byTooltip('Previous day'));
      await tester.pumpAndSettle();
      await open(tester, HomeScreenTarget.add);
      expect(find.text('Add to today'), findsOneWidget);
      await open(tester, HomeScreenTarget.add);
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();
      expect(find.text('Add to today'), findsNothing);
      expect(find.text('things logged today'), findsOneWidget);
      expect(await repo.entriesOn(today), isEmpty);
    });

    testWidgets('Add means now, whatever an open Add was for', (tester) async {
      await start(tester);
      for (final calendar in [false, true]) {
        await tester.tap(find.byTooltip('Previous day'));
        await tester.pumpAndSettle();
        await tester.tap(find.byType(AddButton));
        await tester.pumpAndSettle();
        expect(find.text('Add to yesterday'), findsOneWidget);
        if (calendar) {
          await tester.tap(find.byTooltip('Change the day'));
          await tester.pumpAndSettle();
        }
        await open(tester, HomeScreenTarget.add);
        expect(find.byType(Dialog), findsNothing);
        expect(find.text('Add to today'), findsOneWidget);
        await tester.tap(find.text('250 ml'));
        await tester.pumpAndSettle();
        // The old one is gone, not waiting underneath.
        await tester.tap(find.text('Close'));
        await tester.pumpAndSettle();
        expect(find.textContaining('Add to'), findsNothing);
      }
      expect(await repo.entriesOn(today), hasLength(2));
      expect(await repo.entriesOn(today.addDays(-1)), isEmpty);
    });

    testWidgets('a tap shows today, also from a week or a month', (
      tester,
    ) async {
      await start(tester);
      for (final view in ['Week', 'Month']) {
        await tester.tap(find.text(view));
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('Previous ${view.toLowerCase()}'));
        await tester.pumpAndSettle();
        await open(tester, HomeScreenTarget.today);
        expect(find.text('things logged today'), findsOneWidget);
      }
    });

    testWidgets('Add keeps a half-typed entry for another day', (tester) async {
      await start(tester);
      await tester.tap(find.byTooltip('Previous day'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Meals'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Meals'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).first, 'Dosa');
      await tester.pumpAndSettle();
      await open(tester, HomeScreenTarget.add);
      expect(find.text('Add to today'), findsOneWidget);
      await tester.tap(find.text('250 ml'));
      await tester.pumpAndSettle();
      expect(await repo.entriesOn(today), hasLength(1));

      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();
      expect(find.text('Dosa'), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, 'Save'));
      await tester.pumpAndSettle();
      final meal = (await repo.entriesOn(today.addDays(-1))).single;
      expect(meal.words, 'Dosa');
    });

    testWidgets('Today closes other screens, but not a half-typed one', (
      tester,
    ) async {
      await start(tester);
      await tester.tap(find.text('Data'));
      await tester.pumpAndSettle();
      await open(tester, HomeScreenTarget.add);
      await open(tester, HomeScreenTarget.today);
      expect(find.text('things logged today'), findsOneWidget);

      await tester.tap(find.byType(AddButton));
      await tester.pumpAndSettle();
      await tester.tap(find.text('New tracker'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).first, 'Juice');
      await tester.pumpAndSettle();
      await open(tester, HomeScreenTarget.today);
      expect(find.text('Juice'), findsOneWidget);
    });
  });
}
