import 'package:everybit/app.dart';
import 'package:everybit/data/medicine_store.dart';
import 'package:everybit/data/repository.dart';
import 'package:everybit/domain/day.dart';
import 'package:everybit/domain/health.dart';
import 'package:everybit/domain/medicine.dart';
import 'package:everybit/domain/tracker_type.dart';
import 'package:everybit/ui/common.dart';
import 'package:everybit/ui/medicine_providers.dart';
import 'package:everybit/ui/period_charts.dart';
import 'package:everybit/ui/health_words.dart';
import 'package:everybit/ui/link_section.dart';
import 'package:everybit/ui/period_view.dart';
import 'package:everybit/ui/providers.dart';
import 'package:everybit/ui/tab_bar.dart';
import 'package:everybit/ui/theme.dart';
import 'package:everybit/ui/today_screen.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'fake_phone.dart';
import 'sample_days.dart';
import 'widget_helpers.dart';

void main() {
  late Repository repo;
  late FakePhone phone;
  // A Saturday. Set back by [start].
  var now = DateTime(2026, 12, 26, 15, 40);
  final today = LocalDay(2026, 12, 26);

  setUpAll(loadFont);

  /// Tall by default, so that a whole list is built.
  Future<void> start(
    WidgetTester tester, {
    Size size = const Size(390, 3600),
    double textScale = 1,
    Brightness brightness = Brightness.light,
    String country = 'GB',
    Future<void> Function()? before,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final platform = tester.platformDispatcher;
    platform.alwaysUse24HourFormatTestValue = true;
    platform.textScaleFactorTestValue = textScale;
    platform.localeTestValue = Locale('en', country);
    platform.localesTestValue = [Locale('en', country)];
    platform.platformBrightnessTestValue = brightness;
    addTearDown(platform.clearAllTestValues);
    now = DateTime(2026, 12, 26, 15, 40);
    phone = FakePhone(() => Moment.fromLocal(now).wall);
    repo = widgetRepo(now: () => now);
    await repo.addStarters();
    await before?.call();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          repositoryProvider.overrideWithValue(repo),
          remindersProvider.overrideWithValue(phone),
          nowProvider.overrideWithValue(() => now),
        ],
        child: const EverybitApp(),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, Finder f) async {
    await tester.ensureVisible(f);
    await tester.tap(f);
    await tester.pumpAndSettle();
  }

  /// The tab at the bottom, not a word in the page.
  Finder tab(String name) => find.descendant(
    of: find.byType(TabBarWithGap),
    matching: find.text(name),
  );
  Finder choice(String name) =>
      find.descendant(of: find.byType(ViewSwitch), matching: find.text(name));

  /// What the days of the month show.
  final picker = find.byType(Picker<String>);
  Finder picked(String text) =>
      find.descendant(of: picker, matching: find.text(text));
  Future<void> back(WidgetTester tester) async {
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
  }

  TodayView shown(WidgetTester tester) =>
      tester.widget<ViewSwitch>(find.byType(ViewSwitch)).view;
  Finder day(String label) => find.bySemanticsLabel(RegExp('^$label'));

  Future<void> log(LocalDay day, double amount, {int tracker = 0}) async =>
      repo.addEntry(
        (await repo.trackers())[tracker],
        at: Moment.fromPhoneWall(day.wallAt(9, 0)),
        number: amount,
      );

  /// Every kind of card, over two months.
  Future<void> fill() async {
    final s = SampleDays(last: today, count: 60);
    for (final (i, d) in s.health.keys.toList().indexed) {
      if (i % 3 == 0) s.add(s.ateOut, d, 19, number: i.isEven ? 1 : 0);
      if (i % 4 != 0) {
        s.add(s.meals, d, 13, words: 'Dosa', tags: ['outside food']);
      }
      if (i % 5 == 0) {
        s.health[d] = {...s.health[d]!, DayMetric.exerciseMinutes: 45};
      }
    }
    await s.saveTo(repo.db);
    now = DateTime(2026, 11, 20, 5);
    final store = MedicineStore(repo.db, now: () => now);
    final (iron, _) = await store.create(
      const MedicineDraft(
        name: 'Iron',
        dose: '1 tablet',
        times: [ClockTime(9, 0), ClockTime(21, 0)],
      ),
    );
    now = DateTime(2026, 12, 26, 15, 40);
    for (var d = 1; d < 26; d++) {
      await store.answer(
        iron.id,
        LocalDay(2026, 12, d),
        const ClockTime(9, 0),
        d % 6 == 0 ? DoseStatus.skipped : DoseStatus.taken,
      );
    }
  }

  testWidgets('tapping Today again goes to week, month and day', (
    tester,
  ) async {
    await start(tester);
    expect(shown(tester), TodayView.day);
    await tap(tester, tab('Today'));
    expect(shown(tester), TodayView.week);
    expect(find.text('21 to 27 December'), findsOneWidget);
    // Another tab in between changes nothing.
    await tap(tester, tab('Data'));
    await tap(tester, tab('Today'));
    expect(shown(tester), TodayView.week);
    await tap(tester, tab('Today'));
    expect(find.text('December 2026'), findsOneWidget);
    await tap(tester, tab('Today'));
    expect(find.text('Saturday 26 December'), findsOneWidget);
  });

  testWidgets('so does the switch, which says what is chosen', (tester) async {
    final semantics = tester.ensureSemantics();
    await start(tester);
    await tap(tester, choice('Month'));
    expect(shown(tester), TodayView.month);
    expect(
      tester.getSemantics(choice('Month')),
      isSemantics(label: 'Month', isButton: true, isSelected: true),
    );
    await tap(tester, choice('Week'));
    expect(shown(tester), TodayView.week);
    await tap(tester, choice('Day'));
    expect(find.text('Saturday 26 December'), findsOneWidget);
    semantics.dispose();
  });

  testWidgets('Back goes to the day first, and only then leaves', (
    tester,
  ) async {
    await start(tester);
    var left = 0;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'SystemNavigator.pop') left++;
        return null;
      },
    );
    for (final view in ['Week', 'Month']) {
      await tap(tester, choice(view));
      await back(tester);
      expect((shown(tester), left), (TodayView.day, 0));
    }
    // A day opened from the week leads back to it, also from the day before.
    await tap(tester, choice('Week'));
    await tap(tester, find.bySemanticsLabel(RegExp('^Thu.* 24')).first);
    expect(shown(tester), TodayView.day);
    await tap(tester, find.byTooltip('Previous day'));
    await back(tester);
    expect((shown(tester), left), (TodayView.week, 0));
    // From another tab, it goes to what Today showed.
    await tap(tester, choice('Week'));
    await tap(tester, tab('Trends'));
    await back(tester);
    expect(shown(tester), TodayView.week);
    await back(tester);
    expect((shown(tester), left), (TodayView.day, 0));
    await back(tester);
    expect(left, 1);
  });

  testWidgets('the week and month before are there at once', (tester) async {
    await start(tester, before: fill);
    for (final (view, word) in [('Week', 'week'), ('Month', 'month')]) {
      await tap(tester, choice(view));
      await tester.tap(find.byTooltip('Previous $word'));
      // A single frame, with no time to read anything.
      await tester.pump();
      expect(find.text('Back to this $word'), findsOneWidget);
      expect(find.byType(FigureCard), findsWidgets);
      await tester.pumpAndSettle();
    }
  });

  testWidgets('arrows go back and never into the future', (tester) async {
    await start(tester);
    VoidCallback? next(String word) => tester
        .widget<IconButton>(
          find.ancestor(
            of: find.byTooltip('Next $word'),
            matching: find.byType(IconButton),
          ),
        )
        .onPressed;
    await tap(tester, choice('Week'));
    expect(next('week'), isNull);
    await tap(tester, find.byTooltip('Previous week'));
    expect(find.text('14 to 20 December'), findsOneWidget);
    await tap(tester, find.byTooltip('Previous week'));
    expect(find.text('7 to 13 December'), findsOneWidget);
    await tap(tester, find.byTooltip('Next week'));
    await tap(tester, find.byTooltip('Next week'));
    expect(find.text('21 to 27 December'), findsOneWidget);

    await tap(tester, choice('Month'));
    expect(next('month'), isNull);
    await tap(tester, find.byTooltip('Previous month'));
    expect(find.text('November 2026'), findsOneWidget);
    // The other views stay around the same day.
    await tap(tester, choice('Day'));
    expect(find.text('Thursday 26 November'), findsOneWidget);
    await tap(tester, choice('Month'));
    await tap(tester, find.text('Back to this month'));
    expect(find.text('December 2026'), findsOneWidget);
    await tap(tester, choice('Day'));
    expect(find.text('Saturday 26 December'), findsOneWidget);
  });

  testWidgets('the date opens a calendar and shows the week of that day', (
    tester,
  ) async {
    await start(tester);
    await tap(tester, choice('Week'));
    await tap(tester, find.text('21 to 27 December'));
    await tap(
      tester,
      find.descendant(of: find.byType(Dialog), matching: find.text('9')),
    );
    await tap(tester, find.text('OK'));
    expect(find.text('7 to 13 December'), findsOneWidget);
    expect(shown(tester), TodayView.week);
  });

  testWidgets('the week starts where the phone says, in every calendar', (
    tester,
  ) async {
    await start(tester, country: 'IN');
    await tap(tester, choice('Week'));
    expect(find.text('20 to 26 December'), findsOneWidget);
    // The setting changes while the app is open.
    tester.platformDispatcher.localeTestValue = const Locale('en', 'EG');
    tester.platformDispatcher.localesTestValue = const [Locale('en', 'EG')];
    await tester.pumpAndSettle();
    expect(find.text('26 Dec to 1 Jan'), findsOneWidget);
    tester.platformDispatcher.localeTestValue = const Locale('en', 'DE');
    tester.platformDispatcher.localesTestValue = const [Locale('en', 'DE')];
    await tester.pumpAndSettle();
    await tap(tester, choice('Month'));
    // Tuesday the 1st stands in the second column, and Monday the 7th first.
    final (tue, mon) = (day('Tue 1 Dec'), day('Mon 7 Dec'));
    expect(tester.getTopLeft(mon).dx, lessThan(tester.getTopLeft(tue).dx));
    expect(tester.getTopLeft(mon).dx, lessThan(24));
  });

  testWidgets('tapping a day opens it, one to come does nothing', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await start(tester, before: () => log(LocalDay(2026, 12, 22), 250));
    await tap(tester, choice('Week'));
    expect(
      tester.getSemantics(day('Tue 22 Dec')),
      isSemantics(
        label: 'Tue 22 Dec, 1 logged',
        hint: 'Open this day',
        isButton: true,
        hasTapAction: true,
      ),
    );
    expect(day('Mon 21 Dec, nothing logged'), findsOneWidget);
    expect(day('Today, Sat 26 Dec, nothing logged'), findsOneWidget);
    expect(
      tester.getSemantics(day('Sun 27 Dec')),
      isSemantics(
        label: 'Sun 27 Dec, not yet',
        isButton: false,
        hasTapAction: false,
      ),
    );
    await tester.tap(day('Sun 27 Dec'));
    await tester.pumpAndSettle();
    expect(shown(tester), TodayView.week);
    await tap(tester, day('Tue 22 Dec'));
    expect(shown(tester), TodayView.day);
    expect(find.text('Tuesday 22 December'), findsOneWidget);

    await tap(tester, choice('Month'));
    await tap(tester, day('Thu 3 Dec'));
    expect(find.text('Thursday 3 December'), findsOneWidget);
    expect(shown(tester), TodayView.day);

    // The bars are too small for that.
    await tap(tester, find.text('Back to today'));
    await tap(tester, choice('Week'));
    final chart = tester.getRect(find.byType(WeekChart).first);
    await tester.tapAt(
      Offset(chart.left + chart.width * 1.5 / 7, chart.top + 30),
    );
    await tester.pumpAndSettle();
    expect(shown(tester), TodayView.week);
    semantics.dispose();
  });

  testWidgets('Add logs to the day shown, and to today from week and month', (
    tester,
  ) async {
    await start(tester);
    Future<void> add(String title) async {
      await tap(tester, find.byType(AddButton));
      expect(find.text(title), findsOneWidget);
      await tap(tester, find.text('250 ml'));
      await tap(tester, find.text('Close'));
    }

    await tap(tester, find.byTooltip('Previous day'));
    await add('Add to yesterday');
    expect(await repo.entriesOn(today.addDays(-1)), hasLength(1));

    await tap(tester, choice('Week'));
    await tap(tester, find.byTooltip('Previous week'));
    await add('Add to today');
    expect(await repo.entriesOn(today), hasLength(1));
    // Still where it was.
    expect(find.text('14 to 20 December'), findsOneWidget);

    await tap(tester, choice('Month'));
    // With an amount typed in, which goes another way.
    await tap(tester, find.byType(AddButton));
    await tap(tester, find.text('Water').last);
    await tap(tester, button('Save'));
    expect(await repo.entriesOn(today), hasLength(2));
  });

  testWidgets('a week updates when something is logged', (tester) async {
    await start(tester);
    await tap(tester, choice('Week'));
    expect(find.text('Nothing logged yet this week'), findsOneWidget);
    expect(find.textContaining('takes shape here'), findsOneWidget);
    expect(find.byType(FigureCard), findsNothing);
    await log(LocalDay(2026, 12, 22), 500);
    await log(today, 250);
    await tester.pumpAndSettle();
    expect(find.text('2 things logged on 2 days so far'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(FigureCard),
        matching: find.text('a logged day'),
      ),
      findsOneWidget,
    );
    expect(find.text('Up to yesterday, as today isn’t over'), findsOneWidget);
    expect(find.textContaining('takes shape here'), findsNothing);
    expect(
      find.text('Nothing logged yet this week for Coffee, Meals, Mood.'),
      findsOneWidget,
    );
  });

  testWidgets('a chart is one sentence for a screen reader', (tester) async {
    final semantics = tester.ensureSemantics();
    await start(
      tester,
      before: () async {
        await log(LocalDay(2026, 12, 22), 500);
        await log(today, 250);
      },
    );
    await tap(tester, choice('Week'));
    expect(
      find.bySemanticsLabel(
        'Water, day by day. Monday: nothing. Tuesday: 500 ml. '
        'Wednesday: nothing. Thursday: nothing. Friday: nothing. '
        'Today: 250 ml.',
      ),
      findsOneWidget,
    );
    semantics.dispose();
  });

  testWidgets('the month is coloured by what you choose, and remembers it', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await start(tester, before: fill);
    await tap(tester, choice('Month'));
    expect(day(r'Wed 23 Dec, \d h'), findsOneWidget);
    // What it shows is written out, and so is each of the others in the list.
    expect(picked('What to show'), findsOneWidget);
    expect(picked('Sleep'), findsOneWidget);
    await tap(tester, picker);
    for (final name in ['Water', 'Ate out', 'Exercise', 'Medicines']) {
      expect(
        find.descendant(
          of: find.byType(DropdownMenuItem<String>),
          matching: find.text(name),
        ),
        findsOneWidget,
        reason: name,
      );
    }
    await tap(tester, find.text('Medicines').last);
    expect(day('Fri 18 Dec, 0 of 2 taken'), findsOneWidget);
    expect(find.textContaining('2/3 means'), findsOneWidget);
    await tap(tester, choice('Week'));
    await tap(tester, choice('Month'));
    expect(day('Fri 18 Dec, 0 of 2 taken'), findsOneWidget);
    expect(picked('Medicines'), findsOneWidget);
    semantics.dispose();
  });

  testWidgets('the key of the colours is one scale, however large the text', (
    tester,
  ) async {
    for (final (width, scale) in [(390.0, 1.0), (320.0, 2.0)]) {
      await start(
        tester,
        size: Size(width, 3000),
        textScale: scale,
        before: fill,
      );
      await tap(tester, choice('Month'));
      final words = find.descendant(
        of: find.byType(CalendarKey),
        matching: find.byType(Text),
      );
      expect(words, findsNWidgets(2));
      final (low, high) = (
        tester.getRect(words.first),
        tester.getRect(words.last),
      );
      expect(low.top, high.top);
      expect(low.right, lessThan(high.left));
    }
  });

  testWidgets('exercise has the icon that it has everywhere', (tester) async {
    await start(tester, before: fill, size: const Size(390, 5000));
    final icon = glyphOfMetric(DayMetric.exerciseMinutes).icon;
    for (final view in ['Week', 'Month']) {
      await tap(tester, choice(view));
      expect(
        find.descendant(
          of: find.widgetWithText(FigureCard, 'Exercise'),
          matching: find.byIcon(icon),
        ),
        findsOneWidget,
      );
    }
  });

  testWidgets('choosing a figure leaves the page where it is', (tester) async {
    for (final scale in [1.0, 2.0]) {
      await start(
        tester,
        size: const Size(390, 844),
        textScale: scale,
        before: fill,
      );
      await tap(tester, choice('Month'));
      final page = find
          .descendant(
            of: find.byType(PeriodView),
            matching: find.byType(Scrollable),
          )
          .first;
      double offset() => tester.state<ScrollableState>(page).position.pixels;
      expect(offset(), 0);
      await tester.drag(page, const Offset(0, -130));
      await tester.pumpAndSettle();
      final before = offset();
      expect(before, greaterThan(80));
      await tester.tap(picker);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Steps').last);
      await tester.pumpAndSettle();
      expect(picked('Steps'), findsOneWidget);
      expect(offset(), before);
    }
  });

  testWidgets('on its side, the page keeps to the middle', (tester) async {
    await start(tester, size: const Size(844, 390), before: fill);
    for (final view in ['Day', 'Week', 'Month']) {
      await tap(tester, choice(view));
      final page = tester.getRect(find.byType(TodayScreen));
      expect((page.left, page.right), (126, 718));
    }
  });

  testWidgets('on its side, the page has most of the height', (tester) async {
    for (final scale in [1.0, 2.0]) {
      await start(
        tester,
        size: const Size(640, 320),
        textScale: scale,
        before: fill,
      );
      for (final view in ['Day', 'Week', 'Month']) {
        await tap(tester, choice(view));
        final page = find
            .descendant(
              of: find.byType(TodayScreen),
              matching: find.byType(ListView),
            )
            .first;
        expect(tester.getSize(page).height, greaterThan(250), reason: view);
        // The switch is there, and makes room when you scroll.
        expect(choice(view).hitTestable(), findsOneWidget);
        await tester.drag(page, const Offset(0, -150));
        await tester.pumpAndSettle();
        expect(choice(view).hitTestable(), findsNothing);
        await tester.drag(page, const Offset(0, 300));
        await tester.pumpAndSettle();
      }
      expect(
        tester.getSize(find.byType(AddButton)).shortestSide,
        greaterThanOrEqualTo(48),
      );
    }
    // Upright, it stays in place.
    await start(tester, size: const Size(390, 844), before: fill);
    await tester.drag(find.byType(ListView).first, const Offset(0, -300));
    await tester.pumpAndSettle();
    expect(choice('Day').hitTestable(), findsOneWidget);
  });

  testWidgets('each kind of card is there', (tester) async {
    await start(tester, before: fill, size: const Size(390, 5000));
    for (final view in ['Week', 'Month']) {
      await tap(tester, choice(view));
      expect(
        [
          for (final c in tester.widgetList<FigureCard>(
            find.byType(FigureCard),
          ))
            c.figure.name,
        ],
        unorderedEquals([
          'Water', 'Coffee', 'Meals', 'Mood', 'Ate out', //
          'Sleep', 'Steps', 'Resting heart', 'Exercise', 'Medicines',
        ]),
        reason: view,
      );
    }
  });

  testWidgets('a year of data opens as quickly', (tester) async {
    await start(
      tester,
      before: () => SampleDays(last: today, count: 400).saveTo(repo.db),
    );
    await tap(tester, choice('Month'));
    final clock = Stopwatch()..start();
    for (var i = 0; i < 6; i++) {
      await tap(tester, find.byTooltip('Previous month'));
    }
    expect(find.text('June 2026'), findsOneWidget);
    expect(clock.elapsed, lessThan(const Duration(seconds: 8)));
  });

  testWidgets('after a while away, it is the current day again', (
    tester,
  ) async {
    await start(tester);
    await tap(tester, choice('Month'));
    void app(List<AppLifecycleState> states) =>
        states.forEach(tester.binding.handleAppLifecycleStateChanged);
    Future<void> away(Duration time) async {
      app([
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
      ]);
      now = now.add(time);
      app([
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]);
      await tester.pumpAndSettle();
    }

    await away(const Duration(minutes: 1));
    expect(shown(tester), TodayView.month);
    await away(const Duration(hours: 1));
    expect(find.text('Saturday 26 December'), findsOneWidget);
  });

  testWidgets('a reminder leaves the week as it was', (tester) async {
    await start(tester, before: fill);
    await tap(tester, choice('Week'));
    await tap(tester, find.byTooltip('Previous week'));
    phone.tapped.add(null);
    await tester.pumpAndSettle();
    expect(find.text('0 of 2 taken today'), findsOneWidget);
    await tap(tester, find.byTooltip('Back'));
    expect(find.text('14 to 20 December'), findsOneWidget);
  });

  for (final (name, before) in [('data', true), ('no data', false)]) {
    for (final scale in [1.0, 1.5, 2.0]) {
      testWidgets('a small screen, $name, text at $scale', (tester) async {
        await start(
          tester,
          size: const Size(320, 640),
          textScale: scale,
          brightness: scale == 1.5 ? Brightness.dark : Brightness.light,
          before: before ? fill : null,
        );
        for (final view in ['Week', 'Month']) {
          await tap(tester, choice(view));
          // Every row is built on the way down. An overflow fails the test.
          for (var i = 0; i < 30; i++) {
            await tester.drag(
              find.byType(ListView).hitTestable(),
              const Offset(0, -400),
            );
            await tester.pump();
          }
          expect(tester.takeException(), isNull);
        }
      });
    }
  }

  testWidgets('the longest headline fits a small screen with large text', (
    tester,
  ) async {
    await start(
      tester,
      size: const Size(320, 640),
      textScale: 2,
      before: () async {
        final long = await repo.createTracker(
          const TrackerDraft(
            name: 'Intermittentfasting',
            type: TrackerType.amount,
            unit: 'ml',
          ),
        );
        // Four of the five days until yesterday, in both weeks.
        for (final (d, ml) in [
          (14, 1000), (15, 1450), (16, 900), (17, 1250), //
          (21, 1900), (22, 2550), (23, 1600), (24, 2150),
        ]) {
          await repo.addEntry(
            long,
            at: Moment.fromPhoneWall(LocalDay(2026, 12, d).wallAt(9, 0)),
            number: ml.toDouble(),
          );
        }
      },
    );
    await tap(tester, choice('Week'));
    final headline = find.textContaining('Intermittentfasting: ').first;
    final text = tester.renderObject<RenderParagraph>(
      find.descendant(
        of: headline,
        matching: find.byType(RichText),
        matchRoot: true,
      ),
    );
    final words = text.text.toPlainText();
    expect(
      words.replaceAll('\u200b', ''),
      'Intermittentfasting: 2.05 L a logged day, '
      '1.15 L in the same days of the week before',
    );
    expect(text.didExceedMaxLines, isFalse);
    for (final word in RegExp(r'[^\s\u200b]+').allMatches(words)) {
      final boxes = text.getBoxesForSelection(
        TextSelection(baseOffset: word.start, extentOffset: word.end),
      );
      expect(
        boxes.map((b) => b.top.round()).toSet(),
        hasLength(1),
        reason: word[0],
      );
      expect(boxes.last.right, lessThanOrEqualTo(text.size.width + .5));
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('cards are in two columns, and in one with large text', (
    tester,
  ) async {
    await start(tester, before: fill);
    await tap(tester, choice('Week'));
    Rect card(String name) => tester.getRect(
      find.byWidgetPredicate((w) => w is FigureCard && w.figure.name == name),
    );
    expect(card('Steps').top, card('Resting heart').top);
    expect(card('Steps').right, lessThan(card('Resting heart').left));
    expect(card('Sleep').width, 390 - 32);
    expect(card('Medicines').width, 390 - 32);
    tester.platformDispatcher.textScaleFactorTestValue = 1.6;
    await tester.pumpAndSettle();
    expect(card('Steps').width, 390 - 32);
    expect(card('Resting heart').top, greaterThan(card('Steps').bottom));
  });

  testWidgets('the best day opens, and a pain rating has none', (tester) async {
    await start(
      tester,
      before: () async {
        final pain = await repo.createTracker(
          const TrackerDraft(name: 'Headache', type: TrackerType.rating),
        );
        for (final (d, mood) in [(21, 2.0), (22, 5.0), (23, 3.0)]) {
          await repo.addEntry(
            pain,
            at: Moment.fromPhoneWall(LocalDay(2026, 12, d).wallAt(9, 0)),
            number: 6 - mood,
          );
          if (d > 21) {
            await log(LocalDay(2026, 12, d), mood, tracker: 3);
          }
        }
      },
    );
    await tap(tester, choice('Week'));
    // Two days of mood are too few.
    expect(find.text('Best day'), findsNothing);
    await log(LocalDay(2026, 12, 21), 2, tracker: 3);
    await tester.pumpAndSettle();
    expect(find.text('Hardest day'), findsOneWidget);
    await tap(tester, find.text('Best day'));
    expect(shown(tester), TodayView.day);
    expect(find.text('Tuesday 22 December'), findsOneWidget);
    await back(tester);
    expect(shown(tester), TodayView.week);
  });

  testWidgets('cards and the calendar can be read in each of their colours', (
    tester,
  ) async {
    for (final b in Brightness.values) {
      await tester.pumpWidget(
        MaterialApp(
          key: ValueKey(b),
          theme: everybitTheme(b),
          home: const SizedBox(),
        ),
      );
      final context = tester.element(find.byType(SizedBox).last);
      for (final hue in Hue.values) {
        // The bars, and the outline of today.
        final colours = Palette.of(context)[hue];
        expect(
          contrast(colours.deep, colours.block),
          greaterThanOrEqualTo(3),
          reason: '$b $hue',
        );
        // The second step is the colour of a card too.
        for (var step = 0; step < 4; step++) {
          final (fill, ink) = calendarColours(context, hue, step);
          expect(
            contrast(fill, ink),
            greaterThanOrEqualTo(4.5),
            reason: '$b $hue $step',
          );
        }
      }
    }
  });

  testWidgets('sleep of today is in, steps of today are not', (tester) async {
    await start(
      tester,
      before: () async {
        await saveNumbers(repo, LocalDay(2026, 12, 25), {
          DayMetric.asleepMinutes: 400,
          DayMetric.steps: 8000,
        });
        await saveNumbers(repo, today, {
          DayMetric.asleepMinutes: 440,
          DayMetric.steps: 100,
        });
      },
    );
    await tap(tester, choice('Week'));
    Finder big(String text) => find.descendant(
      of: find.byType(FigureCard),
      matching: find.text(text, findRichText: true),
    );
    expect(big('7 h'), findsOneWidget);
    expect(
      tester.getTopLeft(big('8,000')).dx,
      lessThanOrEqualTo(
        tester.getTopLeft(find.byIcon(Icons.directions_walk_rounded)).dx + 1,
      ),
    );
    expect(big(keepWhole('Today so far: 100 steps')), findsOneWidget);
  });

  testWidgets('the key names only the marks that are there', (tester) async {
    Finder key(String name) =>
        find.descendant(of: find.byType(FigureKey), matching: find.text(name));
    await start(tester, before: () => log(LocalDay(2026, 12, 22), 500));
    await tap(tester, choice('Week'));
    expect(key('nothing logged'), findsOneWidget);
    expect(key('today so far'), findsNothing);
    expect(key('your goal'), findsNothing);

    for (var d = 21; d <= 26; d++) {
      await log(LocalDay(2026, 12, d), 500);
    }
    final water = (await repo.trackers()).first;
    await repo.updateTracker(
      water,
      TrackerDraft(
        name: water.name,
        type: water.type,
        unit: water.unit,
        goalKind: GoalKind.atLeast,
        goalValue: 2000,
      ),
    );
    await tester.pumpAndSettle();
    expect(key('nothing logged'), findsNothing);
    expect(key('today so far'), findsOneWidget);
    expect(key('your goal'), findsOneWidget);
    // Its line is only in the charts of a week.
    await tap(tester, choice('Month'));
    expect(key('today so far'), findsOneWidget);
    expect(key('your goal'), findsNothing);
  });

  testWidgets('the month begins with its headline, and marks empty days', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await start(tester, before: () => log(LocalDay(2026, 12, 22), 500));
    await tap(tester, choice('Month'));
    expect(find.text('1 thing logged on 1 day so far'), findsOneWidget);
    await tap(tester, picker);
    await tap(tester, find.text('Water').last);
    Finder dash(String label) =>
        find.descendant(of: day(label), matching: find.text('–'));
    expect(dash('Mon 21 Dec'), findsOneWidget);
    expect(dash('Tue 22 Dec'), findsNothing);
    expect(dash('Sun 27 Dec'), findsNothing);
    semantics.dispose();
  });

  for (final (width, scale) in [
    (360.0, 1.0),
    (390.0, 1.3),
    (360.0, 1.5),
    (320.0, 2.0),
  ]) {
    testWidgets('words and numbers stay whole at $width, text at $scale', (
      tester,
    ) async {
      await start(
        tester,
        size: Size(width, 9000),
        textScale: scale,
        before: () async {
          await fill();
          // Wednesday is the longest day, and the best one.
          await log(LocalDay(2026, 12, 23), 5, tracker: 3);
          final long = await repo.createTracker(
            const TrackerDraft(
              name: 'Intermittentfasting',
              type: TrackerType.rating,
            ),
          );
          await repo.addEntry(
            long,
            at: Moment.fromPhoneWall(LocalDay(2026, 12, 23).wallAt(9, 0)),
            number: 3,
          );
        },
      );
      for (final view in ['Week', 'Month']) {
        await tap(tester, choice(view));
        final texts = find.descendant(
          of: find.byType(PeriodView),
          matching: find.byType(RichText),
        );
        expect(texts, findsAtLeast(40));
        for (final e in texts.evaluate()) {
          final text = e.renderObject! as RenderParagraph;
          final words = text.text.toPlainText();
          for (final word in RegExp(r'[^\s\u200b]+').allMatches(words)) {
            final lines = text
                .getBoxesForSelection(
                  TextSelection(baseOffset: word.start, extentOffset: word.end),
                )
                .map((b) => b.top.round())
                .toSet();
            expect(lines, hasLength(1), reason: '$view: ${word[0]}');
          }
        }
        // In half the width a long one may shrink a little.
        if (width / scale >= 280) continue;
        for (final card in tester.widgetList<FigureCard>(
          find.byType(FigureCard),
        )) {
          final number = find.descendant(
            of: find.byWidget(card),
            matching: find.text(card.figure.big.$1),
          );
          expect(
            tester.getRect(number.first).width,
            closeTo(tester.getSize(number.first).width, .01),
            reason: '$view: ${card.figure.name}',
          );
        }
      }
    });
  }
}
