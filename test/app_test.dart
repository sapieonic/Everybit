import 'dart:async';

import 'dart:convert';
import 'dart:typed_data';

import 'package:everybit/app.dart';
import 'package:everybit/backup/backup_service.dart';
import 'package:everybit/data/database.dart';
import 'package:everybit/data/repository.dart';
import 'package:everybit/domain/day.dart';
import 'package:everybit/domain/tracker_type.dart';
import 'package:everybit/ui/common.dart';
import 'package:everybit/ui/providers.dart';
import 'package:everybit/ui/tab_bar.dart';
import 'package:everybit/ui/tracker_tile.dart';
import 'package:everybit/ui/theme.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'helpers.dart';
import 'widget_helpers.dart';

void main() {
  late Repository repo;
  late MemoryFiles files;
  // In whatever time zone the test machine has.
  var now = DateTime(2026, 12, 26, 15, 40);
  final today = LocalDay(2026, 12, 26);

  setUpAll(loadFont);

  Future<void> start(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    tester.platformDispatcher.alwaysUse24HourFormatTestValue = true;
    // Setting a brightness also tells the app to reread the clock setting.
    tester.platformDispatcher.platformBrightnessTestValue = Brightness.light;
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    now = DateTime(2026, 12, 26, 15, 40);
    files = MemoryFiles();
    repo = widgetRepo(now: () => now);
    await repo.addStarters();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          repositoryProvider.overrideWithValue(repo),
          backupFilesProvider.overrideWithValue(files),
          backupServiceProvider.overrideWithValue(
            BackupService(repo, cost: quick),
          ),
          nowProvider.overrideWithValue(() => now),
        ],
        child: const EverybitApp(),
      ),
    );
    await tester.pumpAndSettle();
  }

  Finder button(String text) => text == 'Add'
      ? find.widgetWithText(AddButton, text)
      : find.widgetWithText(FilledButton, text);

  Future<void> tap(WidgetTester tester, Finder f) async {
    await tester.tap(f);
    await tester.pumpAndSettle();
  }

  /// The card about how to begin pushes the lower ones off an empty Today.
  Future<void> openTile(WidgetTester tester, String name) async {
    final tile = find.descendant(
      of: find.byType(TrackerTile),
      matching: find.text(name),
    );
    await tester.ensureVisible(tile);
    await tester.pumpAndSettle();
    await tap(tester, tile);
  }

  /// Scrolls the form until it shows [f].
  Future<void> reach(WidgetTester tester, Finder f) async {
    // Text that was just typed scrolls itself into view first.
    await tester.pumpAndSettle();
    // The form for a tracker is built as a whole.
    if (find.byType(SingleChildScrollView).evaluate().isNotEmpty &&
        f.evaluate().isNotEmpty) {
      await tester.ensureVisible(f);
      await tester.pumpAndSettle();
      return;
    }
    await tester.scrollUntilVisible(
      f,
      150,
      scrollable: find
          .descendant(
            of: find
                .byWidgetPredicate(
                  (w) => w is ListView || w is CustomScrollView,
                )
                .hitTestable(),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.pumpAndSettle();
  }

  /// Scrolls to [f], then taps it.
  Future<void> reachAndTap(WidgetTester tester, Finder f) async {
    await reach(tester, f);
    await tap(tester, f);
  }

  testWidgets('one tap on a tile logs the usual amount, a tap beside it opens '
      'the form', (tester) async {
    await start(tester);
    final plus = find.byTooltip('Log 250 ml of Water');
    await tester.tap(plus);
    await tester.pump(const Duration(milliseconds: 80));
    await tester.tap(plus); // A shaky double tap logs once.
    await tester.pumpAndSettle();
    expect((await repo.entriesOn(today)).single.number, 250);
    expect(find.text('Water, 250 ml added'), findsOneWidget);
    await tap(tester, find.text('Undo'));
    expect(await repo.entriesOn(today), isEmpty);
    // Mood has nothing usual to log.
    expect(find.byTooltip(RegExp('Log .* of Mood')), findsNothing);
    await tap(tester, find.text('Water'));
    expect(field('Amount'), findsOneWidget);
  });

  testWidgets('a tile on an older day logs to that day', (tester) async {
    await start(tester);
    await tap(tester, find.byTooltip('Previous day'));
    await tap(tester, find.byTooltip('Log 250 ml of Water'));
    expect(find.text('Water, 250 ml added to yesterday at 15:40'), findsOne);
    await tap(tester, find.text('Coffee'));
    await tap(tester, button('Save'));
    expect(await repo.entriesOn(today), isEmpty);
    expect(await repo.entriesOn(today.addDays(-1)), hasLength(2));
  });

  testWidgets('a tile says how the day stands', (tester) async {
    await start(tester);
    Finder tile(String name) => find.ancestor(
      of: find.text(name, skipOffstage: false),
      matching: find.byType(TrackerTile, skipOffstage: false),
    );
    String says(String name) => tester
        .widgetList<RichText>(
          find.descendant(
            of: tile(name),
            matching: find.byWidgetPredicate(
              (w) => w is RichText && w.text.toPlainText().length > 1,
            ),
            skipOffstage: false,
          ),
        )
        .last
        .text
        .toPlainText();
    double level(String name) => tester
        .widget<FractionallySizedBox>(
          find.descendant(
            of: tile(name),
            matching: find.byType(FractionallySizedBox, skipOffstage: false),
            skipOffstage: false,
          ),
        )
        .heightFactor!;
    Future<void> goal(String name, String unit, GoalKind kind, double n) async {
      final t = (await repo.trackers()).singleWhere((t) => t.name == name);
      await repo.updateTracker(
        t,
        TrackerDraft(
          name: name,
          type: TrackerType.amount,
          unit: unit,
          goalKind: kind,
          goalValue: n,
        ),
      );
    }

    Future<void> log(String name, {double? number, String? words}) async {
      final t = (await repo.trackers()).singleWhere((t) => t.name == name);
      await repo.addEntry(
        t,
        at: Moment.fromLocal(now),
        number: number,
        words: words,
      );
      await tester.pumpAndSettle();
    }

    expect(says('Coffee'), '0 cups');
    expect(says('Meals'), 'Tap to log');
    expect(says('Mood'), 'Tap to log');

    await goal('Water', 'ml', GoalKind.atLeast, 2000);
    await goal('Coffee', 'cup', GoalKind.atMost, 2);
    await tester.pumpAndSettle();
    expect((says('Water'), level('Water')), ('0 of 2 L', 0));
    expect(says('Coffee'), '0 of at most 2 cups');
    await log('Water', number: 500);
    expect((says('Water'), level('Water')), ('0.5 of 2 L', .25));
    await log('Water', number: 2000);
    expect((says('Water'), level('Water')), ('2.5 of 2 L, goal met', 1));
    await log('Coffee', number: 2);
    expect(says('Coffee'), '2 of at most 2 cups');
    await log('Coffee', number: 1);
    expect(says('Coffee'), '3 of at most 2 cups, 1 cup over');
    await log('Meals', words: 'Dosa');
    expect(says('Meals'), '1 logged');
    await log('Mood', number: 4);
    expect(says('Mood'), '4 of 5');

    await log('Mood', number: 3);
    expect(says('Mood'), '3.5 of 5 on average');

    // "0 of at most 2 cups" would look like a goal you kept.
    await tester.tap(find.byTooltip('Previous day'));
    await tester.pumpAndSettle();
    for (final name in ['Water', 'Coffee', 'Meals', 'Mood']) {
      expect(says(name), 'Not logged', reason: name);
    }
  });

  testWidgets('a usual is logged in two taps from Today, and undone', (
    tester,
  ) async {
    await start(tester);
    expect(find.text('things logged today'), findsOneWidget);
    await tap(tester, button('Add')); // 1
    await tap(tester, find.text('250 ml')); // 2
    final e = (await repo.entriesOn(today)).single;
    expect((e.number, wallHour(e)), (250, (15, 40)));
    expect(find.text('Water, 250 ml added'), findsOneWidget);
    await tap(tester, find.text('Undo'));
    expect(await repo.entriesOn(today), isEmpty);
  });

  testWidgets('a shaky double tap logs once, a second tap later logs again', (
    tester,
  ) async {
    await start(tester);
    await tap(tester, button('Add'));
    await tester.tap(find.text('250 ml'));
    await tester.pump(const Duration(milliseconds: 80));
    await tester.tap(find.text('250 ml'));
    await tester.pumpAndSettle();
    expect(await repo.entriesOn(today), hasLength(1));
    await tester.pump(const Duration(seconds: 1));
    await tap(tester, find.text('250 ml'));
    expect(await repo.entriesOn(today), hasLength(2));
  });

  testWidgets('editing keeps the time zone and an untouched amount', (
    tester,
  ) async {
    await start(tester);
    // Logged abroad, 20 minutes past any real zone so it can't match this one,
    // and far enough east to be in the past wherever the test runs.
    const abroad = Duration(hours: 13, minutes: 20);
    await repo.addEntry(
      (await repo.trackers()).first,
      at: Moment.fromWall(DateTime.utc(2026, 12, 26, 9), abroad),
      number: 1 / 3,
    );
    await tester.pumpAndSettle();
    await reachAndTap(tester, find.text('09:00'));
    await tap(tester, find.byTooltip('Change the time'));
    await tap(tester, find.byIcon(Icons.keyboard_outlined));
    final inputs = find.descendant(
      of: find.byType(Dialog),
      matching: find.byType(TextField),
    );
    await tester.enterText(inputs.first, '8');
    await tap(tester, find.text('OK'));
    await tap(tester, button('Save'));
    final e = (await repo.entriesOn(today)).single;
    expect((wallHour(e), e.offsetMinutes, e.number), ((8, 0), 800, 1 / 3));
  });

  testWidgets('a new tracker can be used straight away', (tester) async {
    await start(tester);
    await tap(tester, button('Add'));
    await tap(tester, find.text('New tracker'));
    await tester.enterText(field('Name'), 'Tea');
    await reach(tester, field('Usual amount'));
    await tester.enterText(field('Unit'), 'cup');
    await tester.enterText(field('Usual amount'), '1');
    await reach(tester, find.text('At most'));
    await tap(tester, find.text('At most'));
    await reach(tester, field('At most, each day'));
    await tester.enterText(field('At most, each day'), '3');
    await tap(tester, button('Save tracker'));
    expect(find.text('Tea is ready to use'), findsOneWidget);
    await tap(tester, find.text('Tea').first);
    expect(find.text('Tea, 1 cup added'), findsOneWidget);
    await tap(tester, find.text('Close'));
    expect(find.textContaining('of at most 3 cups'), findsOneWidget);
    await reach(tester, find.text('Tea, 1 cup'));
  });

  testWidgets('all four types can be logged', (tester) async {
    await start(tester);
    await repo.createTracker(
      const TrackerDraft(name: 'Ate out', type: TrackerType.yesNo),
    );
    await tester.pumpAndSettle();
    await openTile(tester, 'Coffee');
    await tester.enterText(field('Amount'), '1,5');
    await tap(tester, button('Save'));
    await tap(tester, find.text('Meals'));
    await tap(tester, button('Save'));
    expect(find.text('Write a few words first.'), findsOneWidget);
    await tester.enterText(field('What was it?'), 'Dosa');
    await tester.enterText(field('Tags'), 'outside food, late');
    await tap(tester, button('Save'));
    await reachAndTap(tester, find.text('Mood'));
    await tap(tester, button('Save'));
    expect(find.text('Choose a rating from 1 to 5.'), findsOneWidget);
    await tap(tester, find.widgetWithText(ChoiceChip, '4'));
    await tap(tester, button('Save'));
    await reachAndTap(tester, find.text('Ate out'));
    await tap(tester, find.widgetWithText(ChoiceChip, 'No'));
    await tap(tester, button('Save'));
    final all = await repo.entriesOn(today);
    // The test clock stands still, so the order says nothing here.
    expect(
      all.map((e) => e.number ?? e.words),
      unorderedEquals([1.5, 'Dosa', 4, 0]),
    );
    expect(all.singleWhere((e) => e.words != null).tags, [
      'outside food',
      'late',
    ]);
  });

  testWidgets('a saved usual can be logged with one tap from Add', (
    tester,
  ) async {
    await start(tester);
    await openTile(tester, 'Meals');
    await tester.enterText(field('What was it?'), 'poha, tea');
    await tap(tester, find.text('Keep as a usual'));
    await tester.enterText(field('Name for the usual'), 'Breakfast');
    await tap(tester, button('Save'));
    await tap(tester, button('Add'));
    await tap(tester, find.text('Breakfast'));
    expect((await repo.entriesOn(today)).map((e) => e.words), [
      'poha, tea',
      'poha, tea',
    ]);
  });

  testWidgets('edit, undo the edit, delete, undo the delete', (tester) async {
    await start(tester);
    await tap(tester, button('Add'));
    await tap(tester, find.text('250 ml'));
    await tap(tester, find.text('Close'));
    await reachAndTap(tester, find.text('Water, 250 ml'));
    await tester.enterText(field('Amount'), '400');
    await tap(tester, button('Save'));
    expect(find.text('Water, 400 ml'), findsOneWidget);
    await tap(tester, find.text('Undo'));
    expect(find.text('Water, 250 ml'), findsOneWidget);
    await reachAndTap(tester, find.text('Water, 250 ml'));
    await tap(tester, find.byTooltip('Delete entry'));
    expect(await repo.entriesOn(today), isEmpty);
    await tap(tester, find.text('Undo'));
    expect((await repo.entriesOn(today)).single.number, 250);
  });

  testWidgets('adding while looking at yesterday logs to yesterday', (
    tester,
  ) async {
    await start(tester);
    await tap(tester, find.byTooltip('Previous day'));
    await tap(tester, button('Add'));
    expect(find.text('Add to yesterday'), findsOneWidget);
    await tap(tester, find.text('250 ml'));
    expect(await repo.entriesOn(today), isEmpty);
    final e = (await repo.entriesOn(today.addDays(-1))).single;
    expect(wallHour(e), (15, 40));
    await tap(tester, find.text('Close'));
    await tap(tester, find.text('Water').last);
    await tap(tester, button('Save'));
    expect(await repo.entriesOn(today.addDays(-1)), hasLength(2));
  });

  testWidgets('after midnight, an earlier time still means last evening', (
    tester,
  ) async {
    await start(tester);
    now = DateTime(2026, 12, 27, 0, 30);
    await tap(tester, button('Add'));
    expect(find.text('Add to today'), findsOneWidget);
    await tap(tester, find.text('250 ml'));
    await tap(tester, find.byTooltip('Change the time'));
    await tap(tester, find.byIcon(Icons.keyboard_outlined));
    final inputs = find.descendant(
      of: find.byType(Dialog),
      matching: find.byType(TextField),
    );
    await tester.enterText(inputs.first, '22');
    await tester.enterText(inputs.last, '15');
    await tap(tester, find.text('OK'));
    await tap(tester, find.text('250 ml'));
    final all = await repo.entriesOn(today);
    expect(all.map(wallHour), [(22, 15), (0, 30)]);
  });

  testWidgets('a time that has not happened yet is refused', (tester) async {
    await start(tester);
    await tap(tester, button('Add'));
    await tap(tester, find.byTooltip('Change the time'));
    await tap(tester, find.byIcon(Icons.keyboard_outlined));
    final inputs = find.descendant(
      of: find.byType(Dialog),
      matching: find.byType(TextField),
    );
    await tester.enterText(inputs.first, '18');
    await tap(tester, find.text('OK'));
    await tap(tester, find.text('250 ml'));
    expect(await repo.entriesOn(today), isEmpty);
    expect(find.text('That time hasn’t happened yet.'), findsWidgets);
  });

  testWidgets('in the morning, 01:00 means last night', (tester) async {
    await start(tester);
    now = DateTime(2026, 12, 26, 8);
    await tap(tester, button('Add'));
    await tap(tester, find.byTooltip('Change the time'));
    await tap(tester, find.byIcon(Icons.keyboard_outlined));
    final inputs = find.descendant(
      of: find.byType(Dialog),
      matching: find.byType(TextField),
    );
    await tester.enterText(inputs.first, '1');
    await tester.enterText(inputs.last, '00');
    await tap(tester, find.text('OK'));
    expect(find.textContaining('counts towards Fri 25 Dec'), findsOneWidget);
    await tap(tester, find.text('250 ml'));
    expect(
      find.text('Water, 250 ml added to yesterday at 01:00'),
      findsOneWidget,
    );
    final e = (await repo.entriesOn(today.addDays(-1))).single;
    expect(wallHour(e), (1, 0));
    expect(e.at.toLocal().day, 26);
  });

  void app(WidgetTester tester, List<AppLifecycleState> states) =>
      states.forEach(tester.binding.handleAppLifecycleStateChanged);
  const leave = [
    AppLifecycleState.inactive,
    AppLifecycleState.hidden,
    AppLifecycleState.paused,
  ];
  const back = [
    AppLifecycleState.hidden,
    AppLifecycleState.inactive,
    AppLifecycleState.resumed,
  ];

  testWidgets('after a while away, Today shows today again', (tester) async {
    await start(tester);
    await tap(tester, find.byTooltip('Previous day'));
    app(tester, leave);
    now = now.add(const Duration(minutes: 1));
    app(tester, back);
    await tester.pumpAndSettle();
    expect(find.text('Friday 25 December'), findsOneWidget);
    app(tester, leave);
    now = now.add(const Duration(hours: 2));
    app(tester, back);
    await tester.pumpAndSettle();
    expect(find.text('Saturday 26 December'), findsOneWidget);
  });

  testWidgets('the day moves on at 04:00 while the app is open', (
    tester,
  ) async {
    await start(tester);
    now = DateTime(2026, 12, 27, 4, 0, 1);
    await tester.pump(const Duration(hours: 12, minutes: 21));
    await tester.pumpAndSettle();
    expect(find.text('Sunday 27 December'), findsOneWidget);
  });

  testWidgets('undoing while its edit screen is open never fakes a save', (
    tester,
  ) async {
    await start(tester);
    await tap(tester, button('Add'));
    await tap(tester, find.text('250 ml'));
    await tap(tester, find.text('Close'));
    await reachAndTap(tester, find.text('Water, 250 ml'));
    await tap(tester, find.text('Undo'));
    await tap(tester, button('Save'));
    expect(find.textContaining('nothing was saved'), findsOneWidget);
  });

  /// Locking runs in another isolate, so real time has to pass.
  Future<void> settleReal(WidgetTester tester, Finder until) async {
    for (var i = 0; i < 100 && until.evaluate().isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
    await tester.pumpAndSettle();
    expect(until, findsWidgets);
  }

  testWidgets('back up, fail with a wrong password, then restore', (
    tester,
  ) async {
    await start(tester);
    await tap(tester, button('Add'));
    await tap(tester, find.text('250 ml'));
    await tap(tester, find.text('Close'));
    await tap(tester, find.text('Data'));
    expect(find.text('None yet'), findsOneWidget);

    await tap(tester, button('Back up'));
    // Before you choose one, and not only once it was too short.
    expect(find.text('At least 8 characters'), findsOneWidget);
    await tester.enterText(field('Password'), 'short');
    await tap(tester, button('Continue'));
    expect(find.text('Use at least 8 characters.'), findsOneWidget);
    await tester.testTextInput.receiveAction(TextInputAction.next);
    await tester.pumpAndSettle();
    expect(
      tester.widget<TextField>(field('Password again')).focusNode!.hasFocus,
      isTrue,
    );
    await tester.enterText(field('Password'), 'long enough');
    await tester.enterText(field('Password again'), 'long enoug');
    await tap(tester, button('Continue'));
    expect(find.text('The two passwords don’t match.'), findsOneWidget);
    await tester.enterText(field('Password again'), 'long enough');
    await tester.tap(button('Continue'));
    await settleReal(tester, find.text('Backup saved'));
    expect(files.name, 'everybit-2026-12-26-1540.everybit');
    expect(find.text('None yet'), findsNothing);

    // Nothing is lost yet, so there is no such warning.
    await tap(tester, find.text('Restore a backup'));
    await tester.enterText(field('Password'), 'long enough');
    await tester.tap(button('Open'));
    await settleReal(tester, find.text('Replace it all?'));
    expect(find.textContaining('can’t be undone'), findsOneWidget);
    expect(find.textContaining('will be lost'), findsNothing);
    expect(find.text('Back up first'), findsNothing);
    await tap(tester, find.text('Cancel'));

    // Log one more, which the restore should take away again.
    now = now.add(const Duration(minutes: 5));
    await repo.addEntry(
      (await repo.trackers()).first,
      at: Moment.fromLocal(now),
      number: 999,
    );
    await tap(tester, find.text('Restore a backup'));
    await tester.enterText(field('Password'), 'wrong password');
    await tester.tap(button('Open'));
    await settleReal(tester, find.textContaining('doesn’t open this backup'));
    expect(await repo.entriesOn(today), hasLength(2));

    await tester.enterText(field('Password'), 'long enough');
    await tester.tap(button('Open'));
    await settleReal(tester, find.text('Replace it all?'));
    expect(find.textContaining('has 4 trackers and 1 entry'), findsOneWidget);
    expect(
      find.textContaining('score rules, evening reminder and'),
      findsOneWidget,
    );
    expect(
      find.textContaining(
        'What you added or changed since Sat 26 Dec, 15:40 will be lost.',
      ),
      findsOneWidget,
    );
    await tap(tester, find.text('Cancel'));
    expect(await repo.entriesOn(today), hasLength(2));

    // A reminder tapped while it opens shows its screen, which stays.
    await tap(tester, find.text('Restore a backup'));
    await tester.enterText(field('Password'), 'long enough');
    await tester.tap(button('Open'));
    await tester.pump();
    unawaited(GoRouter.of(tester.element(field('Password'))).push('/add'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await settleReal(tester, find.text('Replace it all?'));
    await tap(tester, find.text('Cancel'));
    expect(find.text('Add to today'), findsOneWidget);
    await tap(tester, find.text('Close'));
    expect(field('Password'), findsNothing);

    // Backing up first leads back to the question, with nothing replaced.
    final first = files.saved;
    await tap(tester, find.text('Restore a backup'));
    await tester.enterText(field('Password'), 'long enough');
    await tester.tap(button('Open'));
    await settleReal(tester, find.text('Back up first'));
    await tap(tester, find.text('Back up first'));
    await tap(tester, find.text('Cancel'));
    expect(find.text('Back up first'), findsOneWidget);
    await tap(tester, find.text('Back up first'));
    await tester.enterText(field('Password'), 'long enough');
    await tester.enterText(field('Password again'), 'long enough');
    await tester.tap(button('Continue'));
    await settleReal(
      tester,
      find.textContaining('It is in the backup you just saved.'),
    );
    expect(files.saved, isNot(first));
    expect(find.text('Back up first'), findsNothing);
    expect(await repo.entriesOn(today), hasLength(2));
    await tap(tester, find.text('Cancel'));
    files.saved = first;

    await tap(tester, find.text('Restore a backup'));
    await tester.enterText(field('Password'), 'long enough');
    await tester.tap(button('Open'));
    await settleReal(tester, find.text('Replace it all?'));
    await tap(tester, button('Replace'));
    expect(find.text('Restored 1 entry'), findsOneWidget);
    expect((await repo.entriesOn(today)).single.number, 250);
  });

  testWidgets('an empty Today says how to begin, until the first entry', (
    tester,
  ) async {
    await start(tester);
    final welcome = find.text('Your day starts here');
    expect(welcome, findsOneWidget);
    expect(find.textContaining('Tap Add'), findsOneWidget);
    expect(find.textContaining('curve'), findsOneWidget);
    // Not on other days, nor for the week.
    await tap(tester, find.byTooltip('Previous day'));
    expect(welcome, findsNothing);
    await tap(tester, find.text('Back to today'));
    expect(welcome, findsOneWidget);
    await repo.addEntry(
      (await repo.trackers()).firstWhere((t) => t.name == 'Water'),
      at: Moment.fromLocal(now),
      number: 250,
    );
    await tester.pumpAndSettle();
    expect(welcome, findsNothing);
    // It is about beginning, not about an empty day.
    now = DateTime(2026, 12, 27, 9);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(find.text('things logged today'), findsOneWidget);
    expect(welcome, findsNothing);
  });

  testWidgets('Data tells that there is a widget', (tester) async {
    await start(tester);
    await tap(tester, find.text('Data'));
    await tester.scrollUntilVisible(
      find.text('Log from your home screen'),
      100,
      scrollable: find.byType(Scrollable).hitTestable().first,
    );
    expect(find.textContaining('choose Widgets'), findsOneWidget);
  });

  testWidgets('a wrong file is refused before you type a password', (
    tester,
  ) async {
    await start(tester);
    await tap(tester, find.text('Data'));
    for (final (file, problem) in [
      ('a holiday photo', 'isn’t an Everybit backup'),
      ('EVERYBIT, but cut short', 'damaged or incomplete'),
    ]) {
      files.saved = Uint8List.fromList(utf8.encode(file));
      await tap(tester, find.text('Restore a backup'));
      expect(field('Password'), findsNothing);
      expect(find.textContaining(problem), findsOneWidget);
      expect(find.textContaining('Nothing was changed'), findsOneWidget);
    }
  });

  testWidgets('what can’t be undone shows without scrolling, with large text '
      'on a small phone', (tester) async {
    await start(tester);
    files.saved = await tester.runAsync(
      () => BackupService(
        repo,
        cost: quick,
      ).export('long enough', at: DateTime(2026, 12, 20)),
    );
    await repo.addEntry(
      (await repo.trackers()).first,
      at: Moment.fromLocal(now),
      number: 999,
    );
    tester.view.physicalSize = const Size(640, 1280);
    tester.view.devicePixelRatio = 2;
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    await tester.pumpAndSettle();
    await tap(tester, find.text('Data'));
    await reachAndTap(tester, find.text('Restore a backup'));
    await tester.enterText(field('Password'), 'long enough');
    await tester.tap(button('Open'));
    await settleReal(tester, find.text('Replace it all?'));
    final words = find.textContaining('can’t be undone');
    // Where the last word of the warning ends.
    final p = tester.renderObject<RenderParagraph>(
      find.descendant(of: words, matching: find.byType(RichText)),
    );
    const last = 'undone.';
    final at = p.text.toPlainText().indexOf(last);
    final end = p
        .getBoxesForSelection(
          TextSelection(baseOffset: at, extentOffset: at + last.length),
        )
        .last
        .toRect()
        .bottomRight;
    final visible = tester.getRect(
      find.ancestor(of: words, matching: find.byType(SingleChildScrollView)),
    );
    expect(visible.contains(p.localToGlobal(end) - const Offset(1, 1)), isTrue);
    for (final b in ['Cancel', 'Back up first', 'Replace']) {
      expect(find.text(b).hitTestable(), findsOneWidget, reason: b);
    }
  });

  testWidgets('reminds you once a week has passed without a backup', (
    tester,
  ) async {
    await start(tester);
    expect(find.text('Time to back up'), findsNothing);
    await tap(tester, button('Add'));
    await tap(tester, find.text('250 ml'));
    await tap(tester, find.text('Close'));
    expect(find.text('Time to back up'), findsNothing);
    now = now.add(const Duration(days: 8));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(find.text('Time to back up'), findsOneWidget);
    expect(find.text('things logged today'), findsOneWidget);
  });

  testWidgets('after a while away, Add goes back to now', (tester) async {
    await start(tester);
    await tap(tester, find.byTooltip('Previous day'));
    await tap(tester, button('Add'));
    expect(find.text('Add to yesterday'), findsOneWidget);
    app(tester, leave);
    now = now.add(const Duration(hours: 2));
    app(tester, back);
    await tester.pumpAndSettle();
    expect(find.text('Add to today'), findsOneWidget);
    expect(find.text('Now'), findsOneWidget);
    await tap(tester, find.text('250 ml'));
    expect(wallHour((await repo.entriesOn(today)).single), (17, 40));
  });

  testWidgets('a day picked in the picker is used, and picking the same day '
      'keeps Now', (tester) async {
    await start(tester);
    await tap(tester, button('Add'));
    await tap(tester, find.byTooltip('Change the day'));
    // No typing, which would read 05/12 as 12 May.
    expect(find.byIcon(Icons.edit_outlined).hitTestable(), findsNothing);
    await tap(tester, find.text('OK'));
    expect(find.text('Now'), findsOneWidget);
    await tap(tester, find.byTooltip('Change the day'));
    await tap(tester, find.text('5'));
    await tap(tester, find.text('OK'));
    expect(find.text('Add to Sat 5 Dec'), findsOneWidget);
    await tap(tester, find.text('250 ml'));
    expect(
      find.text('Water, 250 ml added to Sat 5 Dec at 15:40'),
      findsOneWidget,
    );
    expect(await repo.entriesOn(LocalDay(2026, 12, 5)), hasLength(1));
  });

  testWidgets('an old day is a few taps away, a day to come is not', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await start(tester);
    final day = find.text('Saturday 26 December');
    expect(
      tester.getSemantics(day),
      isSemantics(
        label: 'Saturday 26 December\nToday',
        hint: 'Choose a day',
        isButton: true,
        hasTapAction: true,
      ),
    );
    await tap(tester, day);
    await tap(tester, find.text('27'));
    await tap(tester, find.text('OK'));
    expect(day, findsOneWidget);
    await tap(tester, day);
    await tap(tester, find.byTooltip('Previous month'));
    await tap(tester, find.text('3'));
    await tap(tester, find.text('OK'));
    expect(find.text('Tuesday 3 November'), findsOneWidget);
    await tap(tester, button('Add'));
    await tap(tester, find.text('250 ml'));
    expect(await repo.entriesOn(LocalDay(2026, 11, 3)), hasLength(1));
    semantics.dispose();
  });

  testWidgets('the calendar shows today until 04:00', (tester) async {
    await start(tester);
    now = DateTime(2026, 12, 27, 1, 30);
    await tap(tester, find.text('Saturday 26 December'));
    final dialog = tester.widget<DatePickerDialog>(
      find.byType(DatePickerDialog),
    );
    expect(dialog.currentDate, DateTime(2026, 12, 26));
    expect(dialog.lastDate, DateTime(2026, 12, 26));
  });

  testWidgets('large text cuts off neither goals nor the calendar', (
    tester,
  ) async {
    await start(tester);
    tester.view.physicalSize = const Size(640, 1280);
    tester.view.devicePixelRatio = 2;
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    final coffee = (await repo.trackers())[1];
    await repo.updateTracker(
      coffee,
      const TrackerDraft(
        name: 'Coffee',
        type: TrackerType.amount,
        unit: 'cup',
        goalKind: GoalKind.atMost,
        goalValue: 2,
      ),
    );
    await repo.addEntry(coffee, at: Moment.fromLocal(now), number: 3.5);
    await tester.pumpAndSettle();
    bool whole(Finder f) => !tester
        .renderObject<RenderParagraph>(
          find.descendant(
            of: f,
            matching: find.byType(RichText),
            matchRoot: true,
          ),
        )
        .didExceedMaxLines;
    final over = find.textContaining('1.5 cups over');
    await reach(tester, over);
    expect(whole(over), isTrue);
    await tester.drag(
      find.byType(Scrollable).hitTestable().first,
      const Offset(0, 3000),
    );
    await tester.pumpAndSettle();
    await tap(tester, find.text('Sat 26 Dec'));
    for (var d = 10; d <= 31; d++) {
      final digits = tester.renderObject<RenderParagraph>(
        find.descendant(of: find.text('$d'), matching: find.byType(RichText)),
      );
      // One line tall and as wide as it wants to be.
      expect(
        digits.size.width,
        greaterThanOrEqualTo(digits.getMaxIntrinsicWidth(1e9)),
        reason: '$d',
      );
    }
  });

  /// Opens a tracker for editing from the Trackers tab.
  Future<void> openTracker(WidgetTester tester, String name) async {
    await tap(tester, find.text('Trackers').first);
    await reachAndTap(tester, find.text(name).hitTestable());
  }

  Future<Tracker> tracker(String name) async =>
      (await repo.trackers()).singleWhere((t) => t.name == name);

  testWidgets('chai without a unit gets cups, and keeps what was logged', (
    tester,
  ) async {
    await start(tester);
    final chai = await repo.createTracker(
      const TrackerDraft(name: 'Chai', type: TrackerType.amount),
    );
    await repo.addEntry(chai, at: Moment.fromLocal(now), number: 2);
    await tester.pumpAndSettle();
    await openTracker(tester, 'Chai');
    await reach(tester, find.widgetWithText(ChoiceChip, 'cup'));
    await tap(tester, find.widgetWithText(ChoiceChip, 'cup'));
    await tap(tester, button('Save tracker'));
    // Nothing to ask: 2 just becomes 2 cups.
    expect(find.text('Chai saved'), findsOneWidget);
    expect((await tracker('Chai')).unit, 'cup');
    await tap(tester, find.text('Today'));
    await reach(tester, find.text('Chai, 2 cups'));
  });

  testWidgets('chai logged as yes or no turns into cups', (tester) async {
    await start(tester);
    final chai = await repo.createTracker(
      const TrackerDraft(name: 'Chai', type: TrackerType.yesNo),
    );
    await repo.addEntry(chai, at: Moment.fromLocal(now), number: 1);
    await tester.pumpAndSettle();
    await openTracker(tester, 'Chai');
    await tap(tester, find.text('Amount'));
    await reach(tester, field('Unit'));
    await tester.enterText(field('Unit'), 'cup');
    await tap(tester, button('Save tracker'));
    expect(find.text('Change this to amount?'), findsOneWidget);
    expect(find.text('“Yes” becomes 1 cup'), findsOneWidget);
    await tap(tester, find.text('Cancel').last);
    expect((await tracker('Chai')).type, TrackerType.yesNo);
    await tap(tester, button('Save tracker'));
    await tap(tester, button('Change'));
    expect((await tracker('Chai')).type, TrackerType.amount);
    await tap(tester, find.text('Undo'));
    expect((await tracker('Chai')).type, TrackerType.yesNo);
    expect((await repo.entriesOn(today)).single.number, 1);
  });

  testWidgets('a “no” can’t be an amount, so a new tracker can start', (
    tester,
  ) async {
    await start(tester);
    final chai = await repo.createTracker(
      const TrackerDraft(name: 'Chai', type: TrackerType.yesNo),
    );
    await repo.addEntry(chai, at: Moment.fromLocal(now), number: 0);
    await tester.pumpAndSettle();
    await openTracker(tester, 'Chai');
    await tap(tester, find.text('Amount'));
    await tap(tester, button('Save tracker'));
    expect(find.text('Start a new Chai?'), findsOneWidget);
    expect(find.textContaining('such as “No”'), findsOneWidget);
    await tap(tester, find.text('Cancel').last);
    expect((await tracker('Chai')).type, TrackerType.yesNo);
    await tap(tester, button('Save tracker'));
    now = now.add(const Duration(minutes: 1));
    await tap(tester, button('Start new'));
    expect(
      [
        for (final t in await repo.trackers())
          if (t.name == 'Chai') (t.type, t.hidden),
      ],
      [(TrackerType.yesNo, true), (TrackerType.amount, false)],
    );
    expect((await repo.entriesOn(today)).single.number, 0);
    await tap(tester, find.text('Undo'));
    expect((await tracker('Chai')).hidden, isFalse);
  });

  testWidgets('a deleted tracker stays in the history, and can come back', (
    tester,
  ) async {
    await start(tester);
    await repo.addEntry(
      await tracker('Water'),
      at: Moment.fromLocal(now),
      number: 250,
    );
    await tester.pumpAndSettle();
    await tap(tester, find.text('Trackers'));
    await tap(tester, find.byTooltip('Edit or delete Water'));
    await tap(tester, find.text('Delete'));
    expect(find.text('Deleted'), findsOneWidget);
    expect(find.textContaining('stay in your history.'), findsNWidgets(2));
    await tap(tester, find.text('Today'));
    expect(find.byType(TrackerTile), findsNWidgets(3));
    await reach(tester, find.text('Water, 250 ml'));
    expect(find.text('Water, 250 ml'), findsOneWidget);
    await tap(tester, find.text('Week'));
    await reach(tester, find.text('Water (deleted)'));
    expect(find.text('Water (deleted)'), findsOneWidget);
    await tap(tester, find.text('Trackers'));
    await reachAndTap(tester, find.byTooltip('Edit or bring back Water'));
    await tap(tester, find.text('Bring back'));
    expect(find.text('Deleted'), findsNothing);
  });

  testWidgets('a tracker added by mistake goes altogether', (tester) async {
    await start(tester);
    await tap(tester, find.text('Trackers'));
    await tap(tester, find.byTooltip('Edit or delete Coffee'));
    await tap(tester, find.text('Delete'));
    expect(find.text('Coffee deleted'), findsOneWidget);
    expect(find.text('Coffee'), findsNothing);
    expect(find.text('Deleted'), findsNothing);
    await tap(tester, find.text('Undo'));
    expect(find.text('Coffee'), findsOneWidget);
  });

  testWidgets('a unit that says nothing is put right without a question', (
    tester,
  ) async {
    await start(tester);
    // As the app let you save it up to 0.3.1.
    final chai = await repo.createTracker(
      const TrackerDraft(name: 'Chai', type: TrackerType.amount),
    );
    await repo.addEntry(chai, at: Moment.fromLocal(now), number: 2);
    await repo.db.customStatement(
      "UPDATE trackers SET unit = '1' "
      "WHERE name = 'Chai'",
    );
    repo.db.markTablesUpdated([repo.db.trackers]);
    await tester.pumpAndSettle();
    await openTracker(tester, 'Chai');
    await reach(tester, field('Unit'));
    await tap(tester, button('Save tracker'));
    expect(find.textContaining('A unit is a word'), findsOneWidget);
    await tester.enterText(field('Unit'), 'cup');
    await tap(tester, button('Save tracker'));
    expect(find.text('Chai saved'), findsOneWidget);
    expect((await tracker('Chai')).unit, 'cup');
    expect((await repo.entriesOn(today)).single.number, 2);
  });

  testWidgets('another unit asks: keep the numbers, or convert', (
    tester,
  ) async {
    await start(tester);
    var coffee = await tracker('Coffee');
    await repo.addUsual(coffee, label: 'Big mug', number: 2);
    await repo.addEntry(coffee, at: Moment.fromLocal(now), number: 3);

    // The same unit written differently asks nothing.
    await openTracker(tester, 'Coffee');
    await reach(tester, field('Unit'));
    await tester.enterText(field('Unit'), 'Cups');
    await tap(tester, button('Save tracker'));
    expect((await tracker('Coffee')).unit, 'Cups');

    await openTracker(tester, 'Coffee');
    await reach(tester, field('Unit'));
    await tester.enterText(field('Unit'), 'ml');
    await tap(tester, button('Save tracker'));
    expect(find.textContaining('1 entry and 1 usual'), findsOneWidget);
    expect(find.textContaining('3 Cups becomes 3 ml'), findsOneWidget);
    await tap(tester, find.text('Convert them'));
    await tap(tester, button('Save'));
    expect(find.text('Enter a number such as 150'), findsOneWidget);
    await tester.enterText(field('1 Cups is how many ml?'), '150');
    await tester.pumpAndSettle();
    expect(find.text('3 Cups becomes 450 ml'), findsOneWidget);
    await tap(tester, button('Save'));
    coffee = await tracker('Coffee');
    expect((coffee.unit, coffee.usualAmount), ('ml', 150));
    expect((await repo.entriesOn(today)).single.number, 450);
    expect((await repo.usuals()).single.number, 300);

    await openTracker(tester, 'Coffee');
    await reach(tester, field('Unit'));
    await tester.enterText(field('Unit'), 'mug');
    await tap(tester, button('Save tracker'));
    await tap(tester, button('Save'));
    expect((await repo.entriesOn(today)).single.number, 450);
    expect((await tracker('Coffee')).unit, 'mug');
  });

  testWidgets('a converted amount can be used and saved as it is', (
    tester,
  ) async {
    await start(tester);
    // 250 ml in cups of 240 ml.
    await repo.createTracker(
      const TrackerDraft(
        name: 'Chai',
        type: TrackerType.amount,
        unit: 'cup',
        usualAmount: 1.041666667,
        goalKind: GoalKind.atMost,
        goalValue: 2.083333333,
      ),
    );
    await tester.pumpAndSettle();
    await openTracker(tester, 'Chai');
    await tester.enterText(field('Name'), 'Tea');
    await tap(tester, button('Save tracker'));
    final tea = await tracker('Tea');
    expect((tea.usualAmount, tea.goalValue), (1.041666667, 2.083333333));
    await tap(tester, find.text('Today'));
    await reachAndTap(tester, find.text('Tea'));
    await tap(tester, button('Save'));
    expect((await repo.entriesOn(today)).single.number, 1.041666667);
  });

  testWidgets('the goal follows the unit, a number just typed does not, and '
      'an unknown icon stays', (tester) async {
    await start(tester);
    final chai = await repo.createTracker(
      const TrackerDraft(
        name: 'Chai',
        type: TrackerType.amount,
        unit: 'ml',
        usualAmount: 250,
        goalKind: GoalKind.atLeast,
        goalValue: 2000,
        icon: 'from_a_newer_app',
      ),
    );
    await repo.addEntry(chai, at: Moment.fromLocal(now), number: 500);
    await tester.pumpAndSettle();
    await openTracker(tester, 'Chai');
    await reach(tester, field('Unit'));
    await tester.enterText(field('Unit'), 'L');
    await tester.enterText(field('Usual amount'), '0.3');
    await tap(tester, button('Save tracker'));
    await tap(tester, button('Save'));
    final t = await tracker('Chai');
    expect((t.usualAmount, t.goalValue, t.icon), (.3, 2, 'from_a_newer_app'));
    expect((await repo.entriesOn(today)).single.number, .5);
  });

  testWidgets('a unit is never taken away without a question', (tester) async {
    await start(tester);
    final water = await tracker('Water');
    await repo.addEntry(water, at: Moment.fromLocal(now), number: 250);
    await openTracker(tester, 'Water');
    await reach(tester, field('Unit'));
    await tester.enterText(field('Unit'), '');
    await tap(tester, button('Save tracker'));
    expect(find.textContaining('250 ml becomes 250'), findsOneWidget);
    await tap(tester, find.text('Cancel').last);
    expect((await tracker('Water')).unit, 'ml');
    await tap(tester, button('Save tracker'));
    await tap(tester, button('Remove'));
    expect((await tracker('Water')).unit, isNull);
    expect((await repo.entriesOn(today)).single.number, 250);
  });

  testWidgets('tags can go after words became an amount', (tester) async {
    await start(tester);
    final meals = await tracker('Meals');
    final (e, _) = await repo.addEntry(
      meals,
      at: Moment.fromLocal(now),
      words: '2',
      tags: ['outside food'],
    );
    await repo.updateTracker(
      meals,
      const TrackerDraft(name: 'Meals', type: TrackerType.amount),
    );
    await tester.pumpAndSettle();
    await reachAndTap(tester, find.text('Meals, 2'));
    await tester.enterText(field('Tags'), '');
    await tap(tester, button('Save'));
    expect((await repo.entry(e.id))!.tags, isEmpty);
  });

  testWidgets('a known unit converts the usual amount without a question', (
    tester,
  ) async {
    await start(tester);
    await openTracker(tester, 'Water');
    await reach(tester, field('Unit'));
    await tester.enterText(field('Unit'), 'L');
    await tap(tester, button('Save tracker'));
    final water = await tracker('Water');
    expect((water.unit, water.usualAmount), ('L', .25));
  });

  testWidgets('a tracker can be edited from where you log it', (tester) async {
    await start(tester);
    await tap(tester, find.text('Coffee'));
    await tester.enterText(field('Note'), 'strong');
    await tap(tester, find.byTooltip('Edit tracker'));
    await reach(tester, field('Unit'));
    await tester.enterText(field('Unit'), 'mug');
    await tester.enterText(field('Usual amount'), '2');
    await tap(tester, button('Save tracker'));
    expect(field('2'), findsOneWidget);
    await tap(tester, button('Save'));
    final e = (await repo.entriesOn(today)).single;
    expect((e.number, e.note), (2, 'strong'));
    expect((await tracker('Coffee')).unit, 'mug');
  });

  testWidgets('a usual that loses words is named before the change', (
    tester,
  ) async {
    await start(tester);
    final meals = await tracker('Meals');
    await repo.addUsual(meals, label: 'Tiffin', words: '2 dosas with chutney');
    await repo.addUsual(meals, label: 'Two', words: '2');
    await tester.pumpAndSettle();
    await openTracker(tester, 'Meals');
    await tap(tester, find.text('Amount'));
    await tap(tester, button('Save tracker'));
    expect(
      find.text(
        'This usual keeps only the new value, and the rest of it goes: '
        'Tiffin.',
      ),
      findsOneWidget,
    );
  });

  testWidgets('an idea fills in the form, and an icon can be picked', (
    tester,
  ) async {
    await start(tester);
    await tap(tester, button('Add'));
    await tap(tester, find.text('New tracker'));
    // Water is there already.
    expect(find.widgetWithText(ChoiceChip, 'Water'), findsNothing);
    await tap(tester, find.widgetWithText(ChoiceChip, 'Yoga'));
    // A tap can be changed for another one. Typing puts the ideas away.
    await tap(tester, find.widgetWithText(ChoiceChip, 'Chai'));
    await tester.enterText(field('Name'), 'Masala chai');
    await tester.pumpAndSettle();
    expect(find.widgetWithText(ChoiceChip, 'Yoga'), findsNothing);
    await tester.enterText(field('Name'), 'Chai');
    await tester.pumpAndSettle();
    await tap(tester, find.byTooltip('Icon: Teacup. Change it'));
    await tap(tester, find.byTooltip('Coffee'));
    await tap(tester, button('Save tracker'));
    final chai = await tracker('Chai');
    expect(
      (chai.type, chai.unit, chai.usualAmount, chai.icon),
      (TrackerType.amount, 'cup', 1, 'coffee'),
    );
    await tap(tester, find.text('Close'));
    await openTracker(tester, 'Chai');
    await tap(tester, find.byTooltip('Icon: Coffee. Change it'));
    await tap(tester, find.text('Suits the name'));
    await tap(tester, button('Save tracker'));
    expect((await tracker('Chai')).icon, isNull);
  });

  testWidgets('another idea takes nothing over from the one before', (
    tester,
  ) async {
    await start(tester);
    await tap(tester, button('Add'));
    await tap(tester, find.text('New tracker'));
    await tap(tester, find.widgetWithText(ChoiceChip, 'Walk'));
    await reach(tester, find.text('At least'));
    await tap(tester, find.text('At least'));
    await reach(tester, field('At least, each day'));
    await tester.enterText(field('At least, each day'), '45');
    await reach(tester, find.widgetWithText(ChoiceChip, 'Alcohol'));
    await tap(tester, find.widgetWithText(ChoiceChip, 'Alcohol'));
    await tap(tester, button('Save tracker'));
    final alcohol = await tracker('Alcohol');
    expect((alcohol.goalKind, alcohol.goalValue), (null, null));
  });

  testWidgets('the tracker form and its questions fit a small screen with '
      'large text', (tester) async {
    await start(tester);
    tester.view.physicalSize = const Size(640, 1280);
    tester.view.devicePixelRatio = 2;
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    final coffee = await tracker('Coffee');
    await repo.addEntry(coffee, at: Moment.fromLocal(now), number: 3);
    await tester.pumpAndSettle();
    await openTracker(tester, 'Coffee');
    await reach(tester, field('Unit'));
    await tester.enterText(field('Unit'), 'ml');
    await reach(tester, find.text('Show on Today'));
    await tap(tester, button('Save tracker'));
    await tester.ensureVisible(find.text('Convert them'));
    await tap(tester, find.text('Convert them'));
    await tap(tester, find.text('Cancel').last);
    expect((await tracker('Coffee')).unit, 'cup');
  });

  testWidgets('the name for a usual comes into view above the keyboard', (
    tester,
  ) async {
    await start(tester);
    await openTile(tester, 'Meals');
    tester.view.viewInsets = const FakeViewPadding(bottom: 300 * 3);
    await tester.pumpAndSettle();
    await tester.drag(find.byType(WhenField), const Offset(0, -400));
    await tester.pumpAndSettle();
    expect(find.byType(Switch).hitTestable(), findsOneWidget);
    await tap(tester, find.byType(Switch));
    expect(
      tester.getBottomLeft(field('Name for the usual')).dy,
      lessThanOrEqualTo(tester.getTopLeft(button('Save')).dy),
    );
  });

  test('colours can be told apart from what is behind them', () {
    for (final b in Brightness.values) {
      final theme = everybitTheme(b);
      final p = theme.extension<Palette>()!;

      final c = theme.colorScheme;
      for (final (front, behind) in [
        (c.primary, c.surface),
        (c.primary, p.card),
        (c.primary, p.tint),
        (c.onPrimary, c.primary),
        (c.onSurface, c.surface),
        (p.soft, c.surface),
        (p.soft, p.card),
        (p.softOnTint, p.tint),
        for (final h in Hue.values) ...[
          (p[h].on, p[h].block),
          (p[h].on, p[h].strong),
          (p[h].on, p[h].pale),
        ],
      ]) {
        expect(
          contrast(front, behind),
          greaterThanOrEqualTo(4.5),
          reason: '$b, $front on $behind',
        );
      }
      // Bars, dots and lines.
      for (final h in Hue.values) {
        for (final behind in [p[h].block, p.card]) {
          expect(
            contrast(p[h].deep, behind),
            greaterThanOrEqualTo(3),
            reason: '$b, $h',
          );
        }
      }
    }
  });

  testWidgets('Back asks before losing what you typed', (tester) async {
    await start(tester);
    // Nothing typed, nothing asked.
    await tap(tester, find.text('Water'));
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('things logged today'), findsOneWidget);

    await openTile(tester, 'Meals');
    await tester.enterText(field('What was it?'), 'Dosa and chutney');
    await tester.pump();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Leave without saving?'), findsOneWidget);
    await tap(tester, find.text('Stay'));
    expect(find.text('Dosa and chutney'), findsOneWidget);
    await tap(tester, button('Save'));
    expect(await repo.entriesOn(today), hasLength(1));

    await tap(tester, find.text('Trackers'));
    // The message with Undo is large too, and has to go first.
    await tester.pump(const Duration(seconds: 15));
    await tester.pumpAndSettle();
    await reachAndTap(
      tester,
      find.widgetWithText(OutlinedButton, 'New tracker'),
    );
    await tester.enterText(field('Name'), 'Tea');
    await tester.pump();
    await tap(tester, find.text('Cancel'));
    await tap(tester, find.text('Leave'));
    expect(field('Name'), findsNothing);
    expect(await repo.trackers(), hasLength(4));
  });

  testWidgets('Back from another tab goes to Today', (tester) async {
    await start(tester);
    await tap(tester, find.text('Data'));
    expect(find.text('Your data'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('things logged today'), findsOneWidget);
  });

  testWidgets('long words make a short message, and the same usual is kept '
      'once', (tester) async {
    await start(tester);
    final cutTile = find.descendant(
      of: find.byType(Tile),
      matching: find.textContaining('tea…'),
    );
    final long = List.filled(40, 'poha and tea').join(', ');
    for (var i = 0; i < 2; i++) {
      await reachAndTap(tester, find.text('Meals'));
      await tester.enterText(field('What was it?'), long);
      await tap(tester, find.text('Keep as a usual'));
      await tap(tester, button('Save'));
      expect(tester.getSize(find.byType(SnackBar)).height, lessThan(110));
    }
    expect((await repo.entriesOn(today)).map((e) => e.words), [long, long]);
    await tap(tester, button('Add'));
    expect(cutTile, findsOneWidget);
    // Undoing the second one leaves the usual that was already there.
    await tap(tester, find.text('Undo'));
    expect(cutTile, findsOneWidget);
    expect(await repo.entriesOn(today), hasLength(1));
  });

  testWidgets('a long Hindi meal can be kept as a usual', (tester) async {
    await start(tester);
    await openTile(tester, 'Meals');
    await tester.enterText(
      field('What was it?'),
      'सुबह ब्रोकोली और मिक्स्ड वेजिटेबल सैंडविच, ग्रीन टी, थोड़े अंगूर',
    );
    await tap(tester, find.text('Keep as a usual'));
    await tap(tester, button('Save'));
    expect(await repo.entriesOn(today), hasLength(1));
  });

  testWidgets('trackers that differ only at the end can be told apart', (
    tester,
  ) async {
    await start(tester);
    for (final n in ['Blood pressure top', 'Blood pressure bottom']) {
      await repo.createTracker(TrackerDraft(name: n, type: TrackerType.amount));
    }
    await tester.pumpAndSettle();
    await tap(tester, button('Add'));
    for (final n in ['Blood pressure top', 'Blood pressure bottom']) {
      final p = tester.renderObject<RenderParagraph>(
        find.descendant(of: find.text(n), matching: find.byType(RichText)),
      );
      expect(p.didExceedMaxLines, isFalse, reason: n);
    }
  });

  testWidgets('a cancelled or failed file save is never called a backup', (
    tester,
  ) async {
    await start(tester);
    await tap(tester, find.text('Data'));
    for (final (outcome, message) in [
      (() => false, null),
      (() => throw StateError('disk full'), 'Your backup was not saved.'),
    ]) {
      files.outcome = outcome;
      files.name = null;
      await tap(tester, button('Back up'));
      await tester.enterText(field('Password'), 'long enough');
      await tester.enterText(field('Password again'), 'long enough');
      await tester.tap(button('Continue'));
      for (var i = 0; i < 100 && files.name == null; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pump(const Duration(milliseconds: 50));
      }
      await tester.pumpAndSettle();
      expect(files.name, isNotNull);
      expect(find.text('None yet'), findsOneWidget);
      expect(find.text('Backup saved'), findsNothing);
      if (message != null) expect(find.textContaining(message), findsOneWidget);
      expect(
        tester.widget<FilledButton>(button('Back up')).onPressed,
        isNotNull,
      );
    }
  });

  testWidgets('large text leaves both password fields their names', (
    tester,
  ) async {
    await start(tester);
    tester.view.physicalSize = const Size(640, 1400);
    tester.view.devicePixelRatio = 2;
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    await tester.pumpAndSettle();
    await tap(tester, find.text('Data'));
    await reachAndTap(tester, button('Back up'));
    expect(isCut(tester, 'Password'), isFalse);
    expect(isCut(tester, 'Password again'), isFalse);
  });

  testWidgets('a password problem shows above the keyboard', (tester) async {
    await start(tester);
    tester.view.physicalSize = const Size(720, 1280);
    tester.view.devicePixelRatio = 2;
    await tester.pumpAndSettle();
    await tap(tester, find.text('Data'));
    await tap(tester, button('Back up'));
    tester.view.viewInsets = const FakeViewPadding(bottom: 560);
    await tester.enterText(field('Password'), 'short');
    await tester.pumpAndSettle();
    await tap(tester, button('Continue'));
    expect(
      find.text('Use at least 8 characters.').hitTestable(),
      findsOneWidget,
    );
  });

  testWidgets('nothing overflows with large text on a small phone', (
    tester,
  ) async {
    await start(tester);
    tester.view.physicalSize = const Size(720, 1280);
    tester.view.devicePixelRatio = 2;
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    final w = (await repo.trackers()).first;
    await repo.updateTracker(
      w,
      const TrackerDraft(
        name: 'Water from the kitchen',
        type: TrackerType.amount,
        unit: 'ml',
        usualAmount: 250,
        goalKind: GoalKind.atMost,
        goalValue: 12550,
      ),
    );
    await tester.pumpAndSettle();
    await tap(tester, button('Add'));
    await tap(tester, find.text('250 ml'));
    await tap(tester, find.text('Close'));
    await tap(tester, find.text('Trackers'));
    // The message with Undo is large too, and has to go first.
    await tester.pump(const Duration(seconds: 15));
    await tester.pumpAndSettle();
    await reachAndTap(
      tester,
      find.widgetWithText(OutlinedButton, 'New tracker'),
    );
    await tap(tester, find.text('Cancel'));
    await tap(tester, find.text('Data'));
  });

  testWidgets('no name in Trackers is broken in two by the largest text', (
    tester,
  ) async {
    await start(tester);
    tester.view.physicalSize = const Size(640, 1280);
    tester.view.devicePixelRatio = 2;
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    await repo.createTracker(
      const TrackerDraft(
        name: 'Walk with the neighbour’s dog',
        type: TrackerType.amount,
      ),
    );
    await tester.pumpAndSettle();
    await tap(tester, find.text('Trackers').last);
    for (final name in ['Medicines', 'Walk with the neighbour’s dog']) {
      await reach(tester, find.text(name));
      final words = tester.renderObject<RenderParagraph>(find.text(name));
      expect(
        words.size.width,
        greaterThanOrEqualTo(words.getMinIntrinsicWidth(1e9)),
        reason: name,
      );
    }
  });

  testWidgets('the last backup is readable with the largest text', (
    tester,
  ) async {
    await start(tester);
    tester.view.physicalSize = const Size(720, 1280);
    tester.view.devicePixelRatio = 2;
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    // Another year makes the date long.
    await repo.setLastBackup(DateTime(2025, 12, 27, 13, 39));
    await tester.pumpAndSettle();
    await tap(tester, find.text('Data'));
    // No word is broken over two lines.
    final label = tester.renderObject<RenderParagraph>(
      find.text('Your last backup'),
    );
    expect(
      label.size.width,
      greaterThanOrEqualTo(label.getMinIntrinsicWidth(1e9)),
    );
  });
}

(int, int) wallHour(Entry e) {
  final w = e.at.add(Duration(minutes: e.offsetMinutes));
  return (w.hour, w.minute);
}
