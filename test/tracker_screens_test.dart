import 'package:everybit/app.dart';
import 'package:everybit/data/database.dart';
import 'package:everybit/data/repository.dart';
import 'package:everybit/domain/day.dart';
import 'package:everybit/domain/tracker_type.dart';
import 'package:everybit/ui/providers.dart';
import 'package:everybit/ui/tab_bar.dart';
import 'package:everybit/ui/tracker_tile.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'helpers.dart';
import 'widget_helpers.dart';

/// The Trackers tab, the form for a tracker, and their tiles on Today.
void main() {
  late Repository repo;
  final now = DateTime(2026, 12, 26, 15, 40);
  final today = LocalDay(2026, 12, 26);

  setUpAll(loadFont);

  /// Tall unless [size] says otherwise, so that whole lists are built.
  Future<void> start(
    WidgetTester tester, {
    Size size = const Size(390, 2400),
    double textScale = 1,
    Future<void> Function()? before,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final platform = tester.platformDispatcher;
    platform.alwaysUse24HourFormatTestValue = true;
    platform.textScaleFactorTestValue = textScale;
    platform.platformBrightnessTestValue = Brightness.light;
    addTearDown(platform.clearAllTestValues);
    repo = widgetRepo(now: () => now);
    await repo.addStarters();
    await before?.call();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          repositoryProvider.overrideWithValue(repo),
          backupFilesProvider.overrideWithValue(MemoryFiles()),
          nowProvider.overrideWithValue(() => now),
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

  /// Rows that a small screen has no room for are not there until then.
  Future<void> scrollTo(WidgetTester tester, Finder f) =>
      tester.scrollUntilVisible(
        f,
        100,
        scrollable: find.byType(Scrollable).hitTestable().first,
      );

  Finder tab(String name) => find.descendant(
    of: find.byType(TabBarWithGap),
    matching: find.text(name),
  );
  Finder chip(String label) => find.widgetWithText(ChoiceChip, label);
  bool isChosen(WidgetTester tester, String label) =>
      tester.widget<ChoiceChip>(chip(label)).selected;

  Future<Tracker> tracker(String name) async =>
      (await repo.trackers()).singleWhere((t) => t.name == name);
  Future<void> log(Tracker t, LocalDay day, double n, [int hour = 9]) => repo
      .addEntry(t, at: Moment.fromPhoneWall(day.wallAt(hour, 0)), number: n);
  Future<void> openTracker(WidgetTester tester, String name) async {
    await tap(tester, tab('Trackers'));
    final row = find.text(name).hitTestable();
    await scrollTo(tester, row);
    await tap(tester, row);
  }

  Future<void> openNew(WidgetTester tester, String name) async {
    await tap(tester, tab('Trackers'));
    await scrollTo(tester, find.text('New tracker'));
    await tap(tester, find.text('New tracker'));
    await tester.enterText(field('Name'), name);
    await tester.pumpAndSettle();
  }

  String tile(WidgetTester tester, String name) => tester
      .widgetList<RichText>(
        find.descendant(
          of: find.ancestor(
            of: find.text(name),
            matching: find.byType(TrackerTile),
          ),
          matching: find.byWidgetPredicate(
            (w) => w is RichText && w.text.toPlainText().length > 1,
          ),
        ),
      )
      .last
      .text
      .toPlainText()
      .replaceAll('\u00a0', ' ')
      .trim();

  group('a reading', () {
    testWidgets('without a unit isn’t added up', (tester) async {
      await start(tester);
      await openNew(tester, 'Weight');
      expect(chip('kg'), findsOneWidget);
      expect(chip('cup'), findsNothing);
      expect(isChosen(tester, 'Latest counts'), isTrue);
      await tap(tester, button('Save tracker'));
      final t = await tracker('Weight');
      await log(t, today, 72, 9);
      await log(t, today, 71.5, 13);
      await tap(tester, tab('Today'));
      expect(tile(tester, 'Weight'), '71.5');
    });

    testWidgets('of 0 is never claimed', (tester) async {
      await start(
        tester,
        before: () async {
          for (final (name, unit, goal) in [
            ('Weight', 'kg', 70.0),
            ('Pulse', 'bpm', null),
            ('Sugar', 'mg/dL', null),
          ]) {
            await repo.createTracker(
              TrackerDraft(
                name: name,
                type: TrackerType.amount,
                unit: unit,
                goalKind: goal == null ? null : GoalKind.atMost,
                goalValue: goal,
              ),
            );
          }
          await log(await tracker('Weight'), today.addDays(-9), 71);
          await log(await tracker('Weight'), today.addDays(-3), 72.4);
          await log(await tracker('Pulse'), today.addDays(-1), 64);
        },
      );
      expect(tile(tester, 'Weight'), '72.4 kg on Wed 23 Dec');
      expect(tile(tester, 'Pulse'), '64 bpm yesterday');
      expect(tile(tester, 'Sugar'), 'Tap to log');
      // Water starts at 0 every day.
      expect(tile(tester, 'Water'), '0 ml');
      await tap(tester, find.byTooltip('Previous day'));
      expect(tile(tester, 'Weight'), 'Not logged');
    });

    testWidgets('can add up all the same, and water is asked nothing', (
      tester,
    ) async {
      await start(tester);
      await openNew(tester, 'Tea');
      expect(chip('Add up'), findsNothing);
      await tester.enterText(field('Name'), 'Weight lifted');
      await tester.enterText(field('Unit'), 'kg');
      await tester.pumpAndSettle();
      expect(isChosen(tester, 'Latest counts'), isTrue);
      await tap(tester, chip('Add up'));
      await tap(tester, button('Save tracker'));
      expect((await tracker('Weight lifted')).dayRule, DayRule.sum);
      await openTracker(tester, 'Weight lifted');
      expect(isChosen(tester, 'Add up'), isTrue);
    });

    testWidgets('stays one under another name', (tester) async {
      await start(
        tester,
        before: () => repo.createTracker(
          const TrackerDraft(name: 'Weight', type: TrackerType.amount),
        ),
      );
      await openTracker(tester, 'Weight');
      await tester.enterText(field('Name'), 'On the scales');
      await tester.pumpAndSettle();
      expect(isChosen(tester, 'Latest counts'), isTrue);
      await tap(tester, button('Save tracker'));
      expect((await tracker('On the scales')).dayRule, DayRule.latest);
    });
  });

  testWidgets('a blood pressure can get its two trackers in one go', (
    tester,
  ) async {
    await start(tester);
    await openNew(tester, 'Blood pressure, upper');
    expect(button('Make two trackers'), findsNothing);
    await tester.enterText(field('Name'), 'Blood pressure');
    await tester.pumpAndSettle();
    await tap(tester, button('Make two trackers'));
    expect(
      find.text('Blood pressure, upper and lower, are ready to use'),
      findsOneWidget,
    );
    for (final half in ['upper', 'lower']) {
      expect((await tracker('Blood pressure, $half')).unit, 'mmHg');
    }
  });

  group('a unit with a number in it', () {
    testWidgets('is taken apart', (tester) async {
      await start(tester);
      await openNew(tester, 'Juice');
      await tester.enterText(field('Unit'), '250 ml');
      await tester.enterText(field('Usual amount'), '1');
      await tap(tester, button('Save tracker'));
      // It says so at the field, and stays there.
      await tester.pump(const Duration(minutes: 1));
      expect(
        find.descendant(
          of: field('Unit'),
          matching: find.textContaining('A unit is only a word'),
        ),
        findsOneWidget,
      );
      expect(find.text('Did you mean 250 ml each time?'), findsOneWidget);
      await tap(tester, button('Change to ml, usually 250'));
      await tap(tester, button('Save tracker'));
      final juice = await tracker('Juice');
      expect((juice.unit, juice.usualAmount), ('ml', 250));
    });

    testWidgets('that is saved already is put right with all its entries', (
      tester,
    ) async {
      await start(
        tester,
        before: () async {
          await repo.createTracker(
            const TrackerDraft(
              name: 'Juice',
              type: TrackerType.amount,
              usualAmount: 1,
              goalKind: GoalKind.atLeast,
              goalValue: 3,
            ),
          );
          // As the app let you save it up to 0.3.2.
          await repo.db.customStatement(
            "UPDATE trackers SET unit = '250 ml' WHERE name = 'Juice'",
          );
          await log(await tracker('Juice'), today, 2);
        },
      );
      expect(tile(tester, 'Juice'), '2 of 3 × 250 ml');
      await openTracker(tester, 'Juice');
      await tap(tester, button('Change to ml, usually 250'));
      await tap(tester, button('Save tracker'));
      expect(find.text('2 × 250 ml becomes 500 ml'), findsOneWidget);
      await tap(tester, button('Save'));
      final juice = await tracker('Juice');
      expect(
        (juice.unit, juice.usualAmount, juice.goalValue),
        ('ml', 250, 750),
      );
      expect((await repo.entriesOn(today)).single.number, 500);
      await tap(tester, find.text('Undo'));
      expect((await tracker('Juice')).unit, '250 ml');
      expect((await repo.entriesOn(today)).single.number, 2);
    });

    testWidgets('that is saved already never runs into the 0', (tester) async {
      await start(
        tester,
        before: () async {
          await repo.createTracker(
            const TrackerDraft(name: 'Juice', type: TrackerType.amount),
          );
          await repo.db.customStatement(
            "UPDATE trackers SET unit = '250 ml' WHERE name = 'Juice'",
          );
        },
      );
      expect(tile(tester, 'Juice'), '0 × 250 ml');
    });

    testWidgets('keeps a usual amount that is in ml already', (tester) async {
      await start(
        tester,
        before: () async {
          await repo.createTracker(
            const TrackerDraft(
              name: 'Juice',
              type: TrackerType.amount,
              usualAmount: 250,
              goalKind: GoalKind.atLeast,
              goalValue: 2000,
            ),
          );
          await log(await tracker('Juice'), today, 1);
          await repo.db.customStatement(
            "UPDATE trackers SET unit = '250 ml' WHERE name = 'Juice'",
          );
        },
      );
      await openTracker(tester, 'Juice');
      await tap(tester, button('Change to ml, usually 250'));
      await tap(tester, button('Save tracker'));
      await tap(tester, button('Save'));
      final juice = await tracker('Juice');
      expect((juice.usualAmount, juice.goalValue), (250, 2000));
      expect((await repo.entriesOn(today)).single.number, 250);
    });
  });

  testWidgets('the question about another type names what goes', (
    tester,
  ) async {
    await start(
      tester,
      before: () async {
        final coffee = await tracker('Coffee');
        await repo.updateTracker(
          coffee,
          const TrackerDraft(
            name: 'Coffee',
            type: TrackerType.amount,
            unit: 'cup',
            usualAmount: 1,
            goalKind: GoalKind.atMost,
            goalValue: 3,
          ),
        );
        await log(coffee, today, 2);
        final chai = await repo.createTracker(
          const TrackerDraft(name: 'Chai', type: TrackerType.amount),
        );
        await log(chai, today, 2);
      },
    );
    await openTracker(tester, 'Coffee');
    await tap(tester, find.text('Words'));
    await tap(tester, button('Save tracker'));
    expect(
      find.text('Its goal (at most 3 cups) and its usual amount (1 cup) go.'),
      findsOneWidget,
    );
    await tap(tester, find.text('Cancel').last);
    await tap(tester, find.text('Cancel'));
    await tap(tester, find.text('Leave'));
    // Chai has neither.
    await openTracker(tester, 'Chai');
    await tap(tester, find.text('Words'));
    await tap(tester, button('Save tracker'));
    expect(find.text('Change this to words?'), findsOneWidget);
    expect(find.textContaining(RegExp(r'goes?\.$')), findsNothing);
  });

  testWidgets('choosing a goal leads to the field for its number', (
    tester,
  ) async {
    await start(tester, size: const Size(360, 780));
    await openNew(tester, 'Tea');
    await tap(tester, chip('At least'));
    final goal = field('At least, each day');
    expect(goal.hitTestable(), findsOneWidget);
    expect(tester.widget<TextField>(goal).focusNode!.hasFocus, isTrue);
    // Out of sight again, an empty one is shown with what is wrong.
    await tester.drag(
      find.byType(SingleChildScrollView).hitTestable().first,
      const Offset(0, 2000),
    );
    await tester.pumpAndSettle();
    expect(goal.hitTestable(), findsNothing);
    await tap(tester, button('Save tracker'));
    expect(goal.hitTestable(), findsOneWidget);
    expect(find.text('Enter a number for the daily goal.'), findsOneWidget);
    expect(find.byType(SnackBar), findsNothing);
  });

  testWidgets('what is wrong stays at its field until it changes', (
    tester,
  ) async {
    await start(tester, size: const Size(320, 640), textScale: 1.3);
    await openNew(tester, 'Water');
    await tap(tester, button('Save tracker'));
    await tester.pump(const Duration(minutes: 1));
    expect(find.textContaining('You already have a tracker'), findsOneWidget);
    await tester.enterText(field('Name'), 'Tea');
    await tester.pump();
    expect(find.textContaining('You already have a tracker'), findsNothing);
    await tester.enterText(field('Usual amount'), '1,500');
    await tap(tester, button('Save tracker'));
    expect(find.textContaining('up to two decimals'), findsOneWidget);
    // Nothing is held back, or 120/80 would be saved as 12080.
    await tester.enterText(field('Usual amount'), '120/80');
    await tap(tester, button('Save tracker'));
    expect(find.textContaining('Only one number fits here'), findsOneWidget);
  });

  testWidgets('only the chosen type has a tick', (tester) async {
    await start(tester);
    await tap(tester, tab('Trackers'));
    await tap(tester, find.text('New tracker'));
    expect(find.byIcon(Icons.check_circle_rounded), findsOneWidget);
    await tap(tester, find.text('Yes or no'));
    expect(find.byIcon(Icons.check_circle_rounded), findsOneWidget);
  });

  group('deleting', () {
    testWidgets('for good asks, says how much goes, and has Undo', (
      tester,
    ) async {
      await start(
        tester,
        before: () async {
          final chaii = await repo.createTracker(
            const TrackerDraft(name: 'Chaii', type: TrackerType.amount),
          );
          await log(chaii, today, 1, 9);
          await log(chaii, today, 1, 10);
          await repo.deleteTracker(chaii);
        },
      );
      await tap(tester, tab('Trackers'));
      Future<void> ask() async {
        await tap(tester, find.byTooltip('Edit or bring back Chaii'));
        await tap(tester, find.text('Delete for good'));
        expect(find.text('Delete Chaii for good?'), findsOneWidget);
      }

      await ask();
      expect(find.textContaining('deletes its 2 entries'), findsOneWidget);
      expect(find.textContaining('you haven’t made one yet'), findsOneWidget);
      await tap(tester, find.text('Cancel'));
      expect(await repo.entriesOn(today), hasLength(2));

      await repo.setLastBackup(now.add(const Duration(minutes: 1)));
      await ask();
      expect(
        find.textContaining('your last one is from Sat 26 Dec'),
        findsOneWidget,
      );
      expect(find.text('Back up first'), findsNothing);
      await tap(tester, button('Delete for good'));
      expect(find.text('Chaii'), findsNothing);
      expect(find.text('Deleted'), findsNothing);
      expect(await repo.entriesOn(today), isEmpty);
      await tap(tester, find.text('Undo'));
      expect(find.text('Chaii'), findsOneWidget);
      expect(await repo.entriesOn(today), hasLength(2));
    });

    testWidgets('leads to a backup first', (tester) async {
      await start(
        tester,
        before: () async {
          await log(await tracker('Water'), today, 250);
          await repo.deleteTracker(await tracker('Water'));
        },
      );
      await tap(tester, tab('Trackers'));
      await tap(tester, find.byTooltip('Edit or bring back Water'));
      await tap(tester, find.text('Delete for good'));
      await tap(tester, find.text('Back up first'));
      expect(find.text('Your last backup'), findsOneWidget);
      expect(await repo.entriesOn(today), hasLength(1));
    });

    testWidgets('one leaves the list with its last entry, and is back with '
        'it', (tester) async {
      late Entry entry;
      await start(
        tester,
        before: () async {
          final water = await tracker('Water');
          await log(water, today, 250);
          entry = (await repo.entriesOn(today)).single;
          await repo.deleteTracker(water);
        },
      );
      await tap(tester, tab('Trackers'));
      expect(find.text('Deleted'), findsOneWidget);
      final undo = await repo.deleteEntry(entry);
      await tester.pumpAndSettle();
      expect(find.text('Deleted'), findsNothing);
      await undo.undo();
      await tester.pumpAndSettle();
      expect(find.text('Deleted'), findsOneWidget);
    });

    testWidgets('is possible in the form, also from where you log', (
      tester,
    ) async {
      await start(tester);
      await openTracker(tester, 'Coffee');
      await tap(tester, find.text('Delete tracker'));
      expect(find.text('Coffee deleted'), findsOneWidget);
      expect(find.text('Edit tracker'), findsNothing);
      await tap(tester, find.text('Undo'));
      expect(find.text('Coffee'), findsOneWidget);

      await tap(tester, tab('Today'));
      await tap(tester, find.text('Coffee'));
      await tap(tester, find.byTooltip('Edit tracker'));
      await tap(tester, find.text('Delete tracker'));
      // Not back in a form that logs to a tracker that has gone.
      expect(field('Amount'), findsNothing);
      expect(find.text('Coffee'), findsNothing);
      expect(find.text('Medicines'), findsOneWidget);
    });
  });

  group('a usual', () {
    testWidgets('opens with a tap, and can be changed and undone', (
      tester,
    ) async {
      await start(
        tester,
        before: () async => repo.addUsual(
          await tracker('Meals'),
          label: 'Breakfast',
          words: 'poha, tea',
          tags: ['home'],
        ),
      );
      await openTracker(tester, 'Meals');
      await tap(tester, find.text('Breakfast'));
      await tester.enterText(field('What was it?'), '');
      await tap(tester, button('Save'));
      expect(find.text('Write a few words first.'), findsOneWidget);
      await tester.enterText(field('What was it?'), 'idli');
      await tester.enterText(field('Tags'), 'home, quick');
      await tap(tester, button('Save'));
      expect(find.text('Breakfast saved'), findsOneWidget);
      expect(find.text('idli · home, quick'), findsOneWidget);
      await tap(tester, find.text('Undo'));
      expect(find.text('poha, tea · home'), findsOneWidget);
    });

    testWidgets('is made here too, and named after its value', (tester) async {
      await start(tester);
      await openTracker(tester, 'Coffee');
      Future<void> make(String amount) async {
        await tap(tester, find.text('New usual'));
        await tester.enterText(field('Amount'), amount);
        await tap(tester, button('Save'));
      }

      await make('2');
      expect((await repo.usuals()).single.label, '2 cups');
      await make('2');
      // In the question itself, not in the dark behind it.
      expect(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.text('You already have a usual like this.'),
        ),
        findsOneWidget,
      );
      await tap(tester, find.text('Cancel').last);
      // The name follows the amount.
      await tap(tester, find.text('2 cups').first);
      await tester.enterText(field('Amount'), '3');
      await tap(tester, button('Save'));
      expect((await repo.usuals()).single.label, '3 cups');
    });

    testWidgets('large text leaves its fields their names', (tester) async {
      await start(tester, size: const Size(320, 900), textScale: 2);
      await openTracker(tester, 'Meals');
      await tester.scrollUntilVisible(
        find.text('New usual'),
        200,
        scrollable: find.byType(Scrollable).hitTestable().first,
      );
      await tap(tester, find.text('New usual'));
      expect(isCut(tester, 'What was it?'), isFalse);
      await tap(tester, field('Tags'));
      expect(isCut(tester, 'late, travel'), isFalse);
    });

    testWidgets('of every type can be made', (tester) async {
      await start(tester);
      await openTracker(tester, 'Mood');
      await tap(tester, find.text('New usual'));
      await tap(tester, button('Save'));
      expect(find.text('Choose a rating from 1 to 5.'), findsOneWidget);
      await tap(tester, chip('4'));
      await tap(tester, button('Save'));
      expect((await repo.usuals()).single.number, 4);
      await tap(tester, find.text('Undo'));
      expect(await repo.usuals(), isEmpty);
    });
  });

  group('the order', () {
    Future<List<String>> names() async => [
      for (final t in await repo.trackers()) t.name,
    ];

    testWidgets('changes by dragging, on Today too', (tester) async {
      await start(tester);
      await tap(tester, tab('Trackers'));
      final drag = await tester.startGesture(
        tester.getCenter(find.text('Mood')),
      );
      await tester.pump(const Duration(seconds: 1));
      for (var i = 0; i < 10; i++) {
        await drag.moveBy(const Offset(0, -25));
        await tester.pump(const Duration(milliseconds: 50));
      }
      await drag.up();
      await tester.pumpAndSettle();
      expect(await names(), ['Mood', 'Water', 'Coffee', 'Meals']);
      expect(find.text('Mood moved up'), findsOneWidget);
      await tap(tester, tab('Today'));
      expect(
        [
          for (final t in tester.widgetList<TrackerTile>(
            find.byType(TrackerTile),
          ))
            t.summary.tracker.name,
        ],
        ['Mood', 'Water', 'Coffee', 'Meals'],
      );
      await tap(tester, find.text('Undo'));
      expect(await names(), ['Water', 'Coffee', 'Meals', 'Mood']);
    });

    testWidgets('changes from the menu, for a screen reader', (tester) async {
      await start(tester);
      await tap(tester, tab('Trackers'));
      await tap(tester, find.byTooltip('Edit or delete Water'));
      expect(find.text('Move up'), findsNothing);
      await tap(tester, find.text('Move down'));
      expect(await names(), ['Coffee', 'Water', 'Meals', 'Mood']);
      await tap(tester, find.byTooltip('Edit or delete Mood'));
      expect(find.text('Move down'), findsNothing);
      await tap(tester, find.text('Move up'));
      expect(await names(), ['Coffee', 'Water', 'Mood', 'Meals']);
    });
  });

  testWidgets('everything fits a small screen with large text', (tester) async {
    await start(
      tester,
      size: const Size(320, 640),
      textScale: 2,
      before: () async {
        final meals = await tracker('Meals');
        await repo.addUsual(meals, label: 'Breakfast', words: 'poha');
        final t = await repo.createTracker(
          const TrackerDraft(
            name: 'Temperature',
            type: TrackerType.amount,
            unit: 'Fahrenheit',
          ),
        );
        await log(t, today.addDays(-3), 98.6);
      },
    );
    Future<void> through(String name) async {
      await tester.scrollUntilVisible(
        find.text(name).hitTestable(),
        100,
        scrollable: find
            .descendant(
              of: find.byType(CustomScrollView),
              matching: find.byType(Scrollable),
            )
            .hitTestable()
            .first,
      );
      await tap(tester, find.text(name).hitTestable());
    }

    await tap(tester, tab('Trackers'));
    await through('Meals');
    await tap(tester, find.text('Breakfast'));
    await tester.enterText(field('What was it?'), '');
    await tap(tester, button('Save'));
    await tap(tester, find.text('Cancel').last);
    await tap(tester, find.text('Cancel'));
    await through('Temperature');
    await tester.enterText(field('Unit'), '37.5 °C');
    await tap(tester, button('Save tracker'));
    await tap(tester, find.textContaining('Change to °C'));
    await tap(tester, chip('At most'));
    await tap(tester, button('Save tracker'));
    expect(find.text('Enter a number for the daily goal.'), findsOneWidget);
  });
}
