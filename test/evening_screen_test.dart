import 'package:everybit/app.dart';
import 'package:everybit/data/database.dart';
import 'package:everybit/data/evening_store.dart';
import 'package:everybit/data/insights_store.dart';
import 'package:everybit/data/repository.dart';
import 'package:everybit/domain/day.dart';
import 'package:everybit/domain/evening_reminder.dart';
import 'package:everybit/domain/medicine.dart';
import 'package:everybit/ui/evening_providers.dart';
import 'package:everybit/ui/evening_screen.dart';
import 'package:everybit/ui/medicine_providers.dart';
import 'package:everybit/ui/providers.dart';
import 'package:everybit/ui/tab_bar.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'fake_evening_phone.dart';
import 'fake_phone.dart';
import 'widget_helpers.dart';

void main() {
  late Repository repo;
  late FakeEveningPhone phone;
  late FakePhone settings;
  late DateTime now;
  // A Saturday.
  final today = LocalDay(2026, 12, 26);
  const saturday = EveningReminder(
    due: ClockTime(21, 0),
    weekday: DateTime.saturday,
  );

  setUpAll(loadFont);

  Future<Tracker> named(String name) async =>
      (await repo.trackers()).firstWhere((t) => t.name == name);

  Future<void> choose(EveningChoice c) =>
      InsightsStore(repo.db).setPreference(EveningChoice.key, c.encode());

  Future<void> start(
    WidgetTester tester, {
    Future<void> Function()? before,
    Size size = const Size(360, 780),
    double textScale = 1,
    Brightness brightness = Brightness.light,
  }) async {
    tester.view.physicalSize = size * 3;
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    tester.platformDispatcher.alwaysUse24HourFormatTestValue = true;
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
    tester.platformDispatcher.platformBrightnessTestValue = brightness;
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    now = DateTime(2026, 12, 26, 15, 40);
    repo = widgetRepo(now: () => now);
    await repo.addStarters();
    phone = FakeEveningPhone(() => Moment.fromLocal(now).wall);
    settings = FakePhone(() => Moment.fromLocal(now).wall);
    await before?.call();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          repositoryProvider.overrideWithValue(repo),
          nowProvider.overrideWithValue(() => now),
          remindersProvider.overrideWithValue(settings),
          eveningRemindersProvider.overrideWithValue(phone),
        ],
        child: const EverybitApp(),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, Finder f) async {
    await tester.ensureVisible(f);
    await tester.pumpAndSettle();
    await tester.tap(f);
    await tester.pumpAndSettle();
  }

  Future<void> openScreen(WidgetTester tester) async {
    await tap(tester, find.text('Trackers'));
    await tap(tester, find.text('Evening reminder'));
  }

  Finder row(String name) => find.widgetWithText(CheckboxListTile, name);
  String path(WidgetTester tester) =>
      GoRouter.of(tester.element(find.byType(Scaffold).last)).state.uri.path;

  void leave(WidgetTester tester) => [
    AppLifecycleState.inactive,
    AppLifecycleState.hidden,
    AppLifecycleState.paused,
  ].forEach(tester.binding.handleAppLifecycleStateChanged);

  void comeBack(WidgetTester tester) => [
    AppLifecycleState.hidden,
    AppLifecycleState.inactive,
    AppLifecycleState.resumed,
  ].forEach(tester.binding.handleAppLifecycleStateChanged);

  testWidgets('from off to one about mood at another time', (tester) async {
    await start(tester);
    settings.allowed = false;
    await tap(tester, find.text('Trackers'));
    expect(find.text('Off. It can remind you to log.'), findsOneWidget);
    await tap(tester, find.text('Evening reminder'));
    expect(find.text('Time'), findsNothing);
    expect(settings.asked, 0);

    await tap(tester, find.byType(Switch));
    // Now it is clear what the permission is for.
    expect(settings.asked, 1);
    expect(find.text('Next: today at 21:00'), findsOneWidget);
    expect(find.textContaining('anything at all'), findsOneWidget);
    expect(phone.alarms, hasLength(7));

    await tap(tester, row('Mood'));
    await tap(tester, row('Meals'));
    await tap(tester, row('Meals'));
    expect(find.textContaining('everything you pick'), findsOneWidget);
    await tap(tester, find.text('Time'));
    await tap(tester, find.byIcon(Icons.keyboard_outlined));
    await tester.enterText(find.byType(TextField).first, '1');
    await tester.enterText(find.byType(TextField).last, '30');
    await tap(tester, find.text('OK'));
    expect(find.text('Next: tomorrow at 01:30'), findsOneWidget);
    final c = await EveningStore(repo.db).choice();
    expect((c.on, '${c.at}'), (true, '01:30'));
    expect(c.trackers, {(await named('Mood')).id});

    await tap(tester, find.byTooltip('Back'));
    expect(
      find.text('At 01:30, unless you have logged what you picked'),
      findsOneWidget,
    );
    await tap(tester, find.text('Evening reminder'));
    await tap(tester, find.byType(Switch));
    expect(phone.alarms, isEmpty);
  });

  testWidgets('says that you have logged, and when it next comes', (
    tester,
  ) async {
    await start(tester, before: () => choose(const EveningChoice(on: true)));
    await openScreen(tester);
    final mood = await named('Mood');
    final (_, undo) = await repo.addEntry(
      mood,
      at: Moment.fromLocal(now),
      number: 4,
    );
    await tester.pumpAndSettle();
    expect(
      find.text('You have logged today. Next: tomorrow at 21:00'),
      findsOneWidget,
    );
    expect(phone.alarms.length, greaterThan(7));
    await undo.undo();
    await tester.pumpAndSettle();
    expect(find.text('Next: today at 21:00'), findsOneWidget);
    expect(phone.alarms, hasLength(7));
  });

  testWidgets('after midnight, does not call yesterday “today”', (
    tester,
  ) async {
    await start(tester, before: () => choose(const EveningChoice(on: true)));
    await repo.addEntry(
      await named('Mood'),
      at: Moment.fromLocal(now),
      number: 4,
    );
    leave(tester);
    now = DateTime(2026, 12, 27, 1);
    comeBack(tester);
    await tester.pumpAndSettle();
    await openScreen(tester);
    expect(
      find.text('You have logged for Saturday. Next: today at 21:00'),
      findsOneWidget,
    );
  });

  testWidgets('says so when the phone blocks it, and only then', (
    tester,
  ) async {
    await start(tester, before: () => choose(const EveningChoice(on: true)));
    phone.allowed = false;
    await openScreen(tester);
    expect(find.text('Your phone blocks reminders'), findsOneWidget);
    expect(find.textContaining('Evening reminder included'), findsOneWidget);
    await tap(tester, find.text('Open settings'));
    expect(settings.settings, 1);
    phone.allowed = true;
    leave(tester);
    comeBack(tester);
    await tester.pumpAndSettle();
    expect(find.text('Your phone blocks reminders'), findsNothing);

    phone.allowed = false;
    leave(tester);
    comeBack(tester);
    await tester.pumpAndSettle();
    await tap(tester, find.byTooltip('Back'));
    expect(find.text('Your phone blocks reminders'), findsOneWidget);
  });

  testWidgets('stays off when the choice can’t be saved', (tester) async {
    await start(tester);
    await openScreen(tester);
    await repo.db.customStatement(
      'CREATE TRIGGER full BEFORE INSERT ON preferences '
      "BEGIN SELECT RAISE(ABORT, 'full'); END",
    );
    await tap(tester, find.byType(Switch));
    expect(find.textContaining('could not be saved'), findsOneWidget);
    expect(tester.widget<Switch>(find.byType(Switch)).value, isFalse);
    expect(settings.asked, 0);
  });

  testWidgets('setting it can fail, and be tried again', (tester) async {
    await start(
      tester,
      before: () async {
        await choose(const EveningChoice(on: true));
        phone.broken = true;
      },
    );
    await openScreen(tester);
    expect(find.text('Reminders could not be set'), findsOneWidget);
    phone.broken = false;
    await tap(tester, find.byTooltip('Back'));
    expect(find.text('It could not be set'), findsOneWidget);
    await tap(tester, find.text('Evening reminder'));
    await tap(tester, find.text('Try again'));
    expect(find.text('Reminders could not be set'), findsNothing);
    expect(phone.alarms, hasLength(7));
  });

  group('a tap', () {
    testWidgets('opens Add for today', (tester) async {
      await start(tester, before: () => choose(const EveningChoice(on: true)));
      now = DateTime(2026, 12, 26, 21, 5);
      phone.tapped.add(saturday);
      await tester.pumpAndSettle();
      expect(find.text('Add to today'), findsOneWidget);
      // Another one doesn't open a second Add over it.
      phone.tapped.add(saturday);
      await tester.pumpAndSettle();
      await tap(tester, find.text('Close'));
      expect(path(tester), '/today');
    });

    testWidgets('opens the one tracker you picked and didn’t log', (
      tester,
    ) async {
      await start(tester);
      final mood = await named('Mood'), meals = await named('Meals');
      await choose(EveningChoice(on: true, trackers: {mood.id, meals.id}));
      now = DateTime(2026, 12, 26, 21, 5);
      phone.tapped.add(saturday);
      await tester.pumpAndSettle();
      expect(find.text('Add to today'), findsOneWidget);
      await tap(tester, find.text('Close'));
      await repo.addEntry(meals, at: Moment.fromLocal(now), words: 'Poha');
      phone.tapped.add(saturday);
      await tester.pumpAndSettle();
      expect(path(tester), '/log/${mood.id}');
    });

    testWidgets('that starts the app does the same', (tester) async {
      await start(
        tester,
        before: () async {
          phone.startedBy = saturday;
          now = DateTime(2026, 12, 26, 21, 5);
          await choose(const EveningChoice(on: true));
        },
      );
      expect(find.text('Add to today'), findsOneWidget);
      await tap(tester, find.text('Close'));
      expect(path(tester), '/today');
    });

    testWidgets('that Android gives again on a later day opens nothing', (
      tester,
    ) async {
      await start(
        tester,
        before: () async {
          phone.startedBy = saturday;
          now = DateTime(2026, 12, 27, 12);
          await choose(const EveningChoice(on: true));
        },
      );
      expect(path(tester), '/today');
      expect(find.text('Add to yesterday'), findsNothing);
      expect(find.text('Add to today'), findsNothing);
    });

    testWidgets('has one form for a tracker, and keeps what is typed in it', (
      tester,
    ) async {
      await start(tester);
      final meals = await named('Meals');
      await choose(EveningChoice(on: true, trackers: {meals.id}));
      Future<void> tapIt() async {
        phone.tapped.add(saturday);
        await tester.pumpAndSettle();
        expect(path(tester), '/log/${meals.id}');
      }

      now = DateTime(2026, 12, 26, 21, 5);
      await tapIt();
      await tapIt();
      await tap(tester, find.byTooltip('Back'));
      expect(path(tester), '/today');
      await tapIt();
      await tester.enterText(find.byType(TextField).first, 'Poha');
      await tester.pumpAndSettle();
      await tapIt();
      expect(find.text('Poha'), findsOneWidget);
      await tap(tester, button('Save'));
      expect(path(tester), '/today');
      expect(await repo.entriesOn(today), hasLength(1));
    });

    /// Android can draw a few frames before it says that you are back.
    Future<void> tapSaturday(WidgetTester tester, bool beforeResumed) async {
      if (beforeResumed) {
        [
          AppLifecycleState.hidden,
          AppLifecycleState.inactive,
        ].forEach(tester.binding.handleAppLifecycleStateChanged);
      }
      phone.tapped.add(saturday);
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      if (beforeResumed) {
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
      }
    }

    for (final comesFirst in ['the tap', 'the app']) {
      testWidgets('after 04:00 logs to the evening it is about, when '
          '$comesFirst comes first', (tester) async {
        await start(
          tester,
          before: () => choose(const EveningChoice(on: true)),
        );
        leave(tester);
        now = DateTime(2026, 12, 27, 4, 10);
        if (comesFirst == 'the app') comeBack(tester);
        await tapSaturday(tester, comesFirst == 'the tap');
        await tester.pumpAndSettle();
        expect(find.text('Add to yesterday'), findsOneWidget);
        await tap(tester, find.text('Mood').last);
        await tap(tester, find.text('4'));
        await tap(tester, button('Save'));
        expect(await repo.entriesOn(today), hasLength(1));
        expect(await repo.entriesOn(today.addDays(1)), isEmpty);
      });

      testWidgets('after 04:00 turns an open Add to that evening, when '
          '$comesFirst comes first', (tester) async {
        await start(
          tester,
          before: () => choose(const EveningChoice(on: true)),
        );
        await tap(tester, find.byType(AddButton));
        expect(find.text('Add to today'), findsOneWidget);
        leave(tester);
        now = DateTime(2026, 12, 27, 4, 2);
        if (comesFirst == 'the app') comeBack(tester);
        phone.tapped.add(saturday);
        await tester.idle();
        if (comesFirst == 'the tap') comeBack(tester);
        await tester.pumpAndSettle();
        expect(find.text('Add to yesterday'), findsOneWidget);
      });

      testWidgets('after 04:00 opens the one tracker for that evening too, '
          'when $comesFirst comes first', (tester) async {
        await start(
          tester,
          before: () async => choose(
            EveningChoice(on: true, trackers: {(await named('Mood')).id}),
          ),
        );
        leave(tester);
        now = DateTime(2026, 12, 27, 4, 2);
        if (comesFirst == 'the app') comeBack(tester);
        await tapSaturday(tester, comesFirst == 'the tap');
        await tester.pumpAndSettle();
        expect(path(tester), '/log/${(await named('Mood')).id}');
        await tap(tester, find.text('4'));
        await tap(tester, button('Save'));
        expect(await repo.entriesOn(today), hasLength(1));
        expect(await repo.entriesOn(today.addDays(1)), isEmpty);
      });

      testWidgets('on a new day logs to that one, when $comesFirst comes '
          'first', (tester) async {
        await start(
          tester,
          before: () => choose(const EveningChoice(on: true)),
        );
        leave(tester);
        now = DateTime(2026, 12, 27, 21, 5);
        const sunday = EveningReminder(
          due: ClockTime(21, 0),
          weekday: DateTime.sunday,
        );
        if (comesFirst == 'the app') comeBack(tester);
        phone.tapped.add(sunday);
        await tester.pump();
        if (comesFirst == 'the tap') comeBack(tester);
        await tester.pumpAndSettle();
        expect(find.text('Add to today'), findsOneWidget);
      });
    }

    testWidgets('loses nothing half typed', (tester) async {
      await start(tester, before: () => choose(const EveningChoice(on: true)));
      await tap(tester, find.text('Trackers'));
      await tap(tester, find.text('New tracker'));
      await tester.enterText(field('Name'), 'Stomach');
      await tester.pumpAndSettle();
      phone.tapped.add(saturday);
      await tester.pumpAndSettle();
      await tap(tester, find.text('Close'));
      expect(find.text('Stomach'), findsOneWidget);
    });
  });

  testWidgets('is set again when you come back, if it is gone', (tester) async {
    await start(tester, before: () => choose(const EveningChoice(on: true)));
    expect(phone.alarms, hasLength(7));
    leave(tester);
    phone.alarms.clear();
    comeBack(tester);
    await tester.pumpAndSettle();
    expect(phone.alarms, hasLength(7));
  });

  testWidgets('goes back to every week when the next day begins', (
    tester,
  ) async {
    await start(tester, before: () => choose(const EveningChoice(on: true)));
    await repo.addEntry(
      await named('Mood'),
      at: Moment.fromLocal(now),
      number: 4,
    );
    await tester.pumpAndSettle();
    expect(phone.alarms.values.every((a) => a.reminder.repeats), isFalse);
    now = DateTime(2026, 12, 27, 4, 0, 1);
    await tester.pump(const Duration(hours: 13));
    await tester.pumpAndSettle();
    expect(phone.alarms, hasLength(7));
    expect(phone.alarms.values.every((a) => a.reminder.repeats), isTrue);
  });

  testWidgets('one on the screen goes when you log in the app', (tester) async {
    await start(tester, before: () => choose(const EveningChoice(on: true)));
    phone.passTo(DateTime.utc(2026, 12, 26, 21));
    now = DateTime(2026, 12, 26, 21);
    expect(phone.screen, hasLength(1));
    await repo.addEntry(
      await named('Mood'),
      at: Moment.fromLocal(now),
      number: 3,
    );
    await tester.pumpAndSettle();
    expect(phone.screen, isEmpty);
  });

  for (final brightness in Brightness.values) {
    testWidgets('nothing overflows with large text, ${brightness.name}', (
      tester,
    ) async {
      await start(
        tester,
        size: const Size(320, 568),
        textScale: 2,
        brightness: brightness,
        before: () async {
          await choose(const EveningChoice(on: true));
          phone.allowed = false;
        },
      );
      final context = tester.element(find.byType(Scaffold).first);
      GoRouter.of(context).go('/trackers');
      await tester.pumpAndSettle();
      GoRouter.of(context).push('/evening');
      await tester.pumpAndSettle();
      expect(find.byType(EveningScreen), findsOneWidget);
      await tester.drag(find.byType(ListView).last, const Offset(0, -900));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  }
}
