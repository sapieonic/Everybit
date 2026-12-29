import 'package:drift/drift.dart' show BooleanExpressionOperators, Value;
import 'package:everybit/app.dart';
import 'package:everybit/data/database.dart';
import 'package:everybit/data/health_store.dart';
import 'package:everybit/data/insights_store.dart';
import 'package:everybit/data/repository.dart';
import 'package:everybit/domain/tracker_type.dart';
import 'package:everybit/domain/day.dart';
import 'package:everybit/domain/health.dart';
import 'package:everybit/domain/links.dart';
import 'package:everybit/domain/score.dart';
import 'package:everybit/domain/summary.dart';
import 'package:everybit/ui/charts.dart';
import 'package:everybit/ui/common.dart';
import 'package:everybit/ui/day_hero.dart';
import 'package:everybit/ui/day_line.dart';
import 'package:everybit/ui/insight_providers.dart';
import 'package:everybit/ui/providers.dart';
import 'package:everybit/ui/theme.dart';
import 'package:everybit/ui/tracker_icon.dart';
import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/services.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'sample_days.dart';
import 'widget_helpers.dart';

void main() {
  late Repository repo;
  late InsightsStore store;
  final usualNow = DateTime(2026, 12, 26, 15, 40);
  var now = usualNow;
  setUp(() => now = usualNow);
  final today = LocalDay(2026, 12, 26);

  setUpAll(loadFont);

  /// Tall by default, so that a whole list is built.
  Future<void> start(
    WidgetTester tester, {
    Size size = const Size(390, 2600),
    double textScale = 1,
    Future<void> Function()? before,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    tester.platformDispatcher.alwaysUse24HourFormatTestValue = true;
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
    tester.platformDispatcher.platformBrightnessTestValue = Brightness.light;
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    repo = widgetRepo(now: () => now);
    store = InsightsStore(repo.db);
    await before?.call();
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
    await tester.ensureVisible(f);
    await tester.pump();
    await tester.tap(f);
    await tester.pumpAndSettle();
  }

  Future<void> choose(WidgetTester tester, String field, String option) async {
    await tap(
      tester,
      find.ancestor(
        of: find.text(field),
        matching: find.byType(InputDecorator),
      ),
    );
    await tap(tester, find.text(option).last);
  }

  Future<void> saveRecords(List<HealthRecord> records) =>
      repo.db.batch((b) => b.insertAll(repo.db.healthRecords, records));
  Future<void> synced(DateTime at) => repo.db
      .into(repo.db.settings)
      .insert(
        SettingsCompanion.insert(
          key: HealthStore.lastSyncKey,
          value: at.toUtc().toIso8601String(),
        ),
      );
  Future<String> saved(String key) async => (await (repo.db.select(
    repo.db.preferences,
  )..where((p) => p.key.equals(key))).getSingle()).value;
  DateTime wall(int day, int hour, [int minute = 0]) =>
      DateTime.utc(2026, 12, day, hour, minute);

  String? spoken(WidgetTester tester, Pattern start) => find
      .bySemanticsLabel(RegExp('^$start'))
      .evaluate()
      .map((e) => (e.renderObject!).debugSemantics?.label)
      .firstOrNull;

  group('Today', () {
    testWidgets('only offers to connect a Fitbit without Fitbit data', (
      tester,
    ) async {
      await start(tester, before: () => repo.addStarters());
      expect(find.text('Saturday 26 December'), findsOneWidget);
      expect(find.text('Today'), findsNWidgets(2)); // The day and the tab.
      expect(find.textContaining('Connect your Fitbit'), findsOneWidget);
      expect(find.text('Hour by hour'), findsNothing);
      expect(find.textContaining('asleep'), findsNothing);
      // An old day is not the place to ask.
      await tap(tester, find.byTooltip('Previous day'));
      expect(find.textContaining('Connect your Fitbit'), findsNothing);
    });

    testWidgets('puts entries and a full day of readings on one line', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      await start(
        tester,
        before: () async {
          await repo.addStarters();
          await repo.addEntry(
            (await repo.trackers()).first,
            at: Moment.fromPhoneWall(today.wallAt(9, 0)),
            number: 250,
          );
          await synced(now);
          await saveNumbers(repo, today, {
            DayMetric.asleepMinutes: 434,
            DayMetric.steps: 8214,
          });
          await saveRecords([
            healthRecord(HealthKind.sleep, wall(25, 23, 10), wall(26, 6, 52)),
            healthRecord(
              HealthKind.steps,
              wall(26, 12),
              wall(26, 12, 40),
              number: 1820,
            ),
            // 1,500 samples from midnight on, one record for each half hour.
            for (var i = 0; i < 30; i++)
              healthRecord(
                HealthKind.heartRate,
                wall(26, 0, i * 30),
                wall(26, 0, i * 30 + 29),
                detail: HeartDetail([
                  for (var s = 0; s < 50; s++) (second: s * 30, bpm: 55.0 + i),
                ]).encode(),
              ),
          ]);
        },
      );
      expect(find.text('Today, synced 15:40'), findsOneWidget);
      expect(
        spoken(tester, '7 h 14 min'),
        '7 h 14 min asleep. From 23:10 to 06:52. 1 thing logged',
      );
      expect(find.text('8,214'), findsOneWidget);
      expect(find.text('steps so far'), findsOneWidget);
      final arc = find.descendant(
        of: find.byType(DayHero),
        matching: find.byIcon(Glyph.glass.icon),
      );
      expect(arc, findsOneWidget);
      final p = Palette.of(tester.element(arc));
      final main = Theme.of(tester.element(arc)).colorScheme.primary;
      expect(
        find
            .descendant(
              of: find.byType(DayHero),
              matching: find.byType(CustomPaint),
            )
            .first,
        paints
          ..arc(color: p.track)
          ..arc(color: main)
          ..arc(color: p[Hue.iris].deep)
          ..circle(color: p.card)
          ..circle(color: main),
      );
      expect(find.textContaining('resting'), findsNothing);
      await tester.scrollUntilVisible(
        find.byType(DayLine),
        200,
        scrollable: find.byType(Scrollable).hitTestable().first,
      );
      expect(
        spoken(tester, 'Asleep'),
        'Asleep 04:00 to 06:52. '
        'Heart rate from 63 to 84 bpm, latest 84 at 14:54. '
        'Most steps in one hour: 1,820 from 12:00. '
        'Times logged. Water: 09:00',
      );
      semantics.dispose();
    });

    testWidgets('after a flight west, the arc still goes by the clock', (
      tester,
    ) async {
      await start(
        tester,
        before: () async {
          await repo.addStarters();
          final [water, coffee, ...] = await repo.trackers();
          // 14:00 in India, and then 11:00 in London.
          for (final (t, hour, minutes) in [
            (water, 14, 330),
            (coffee, 11, 0),
          ]) {
            await repo.addEntry(
              t,
              at: Moment.fromWall(
                today.wallAt(hour, 0),
                Duration(minutes: minutes),
              ),
              number: 1,
            );
          }
        },
      );
      Offset at(Glyph g) => tester.getCenter(
        find.descendant(
          of: find.byType(DayHero),
          matching: find.byIcon(g.icon),
        ),
      );
      expect(at(Glyph.coffee).dx, lessThan(at(Glyph.glass).dx - 32));
    });

    testWidgets('steps and heart rate open their own trend', (tester) async {
      final semantics = tester.ensureSemantics();
      await start(
        tester,
        before: () async {
          for (var d = 0; d < 20; d++) {
            await saveNumbers(repo, today.addDays(-d), {
              DayMetric.steps: 8000,
              DayMetric.restingHeartRate: 60,
            });
          }
        },
      );
      expect(
        spoken(tester, 'Resting heart rate'),
        'Resting heart rate 60 bpm, usually 60 bpm',
      );
      await tap(tester, find.text('steps so far'));
      expect(find.textContaining('Steps:'), findsOneWidget);
      await tap(tester, find.text('Today'));
      await tap(tester, find.text('usually 60'));
      expect(find.textContaining('Resting heart rate:'), findsOneWidget);
      semantics.dispose();
    });

    testWidgets('after midnight the steps of the day are final', (
      tester,
    ) async {
      await start(
        tester,
        before: () async {
          now = DateTime(2026, 12, 27, 1, 30);
          await saveNumbers(repo, today, {DayMetric.steps: 8000});
        },
      );
      expect(find.text('steps'), findsOneWidget);
      expect(find.text('steps so far'), findsNothing);
    });

    testWidgets('a sync on another day says which day', (tester) async {
      await start(tester, before: () => synced(DateTime(2026, 12, 25, 23, 5)));
      expect(find.text('Today, synced Fri 25 Dec, 23:05'), findsOneWidget);
      await tap(tester, find.byTooltip('Previous day'));
      expect(find.text('Friday 25 December'), findsOneWidget);
    });

    testWidgets('a reading that can’t be read leaves the entries alone', (
      tester,
    ) async {
      await start(
        tester,
        before: () async {
          await repo.addStarters();
          await repo.addEntry(
            (await repo.trackers()).first,
            at: Moment.fromPhoneWall(today.wallAt(9, 0)),
            number: 250,
          );
          await saveRecords([
            healthRecord(
              HealthKind.heartRate,
              wall(26, 9),
              wall(26, 10),
              detail: 'broken',
            ),
          ]);
        },
      );
      expect(find.text('Water, 250 ml'), findsOneWidget);
      expect(find.text('Heart rate'), findsNothing);
    });
  });

  group('Sleep', () {
    testWidgets('opens from Today, with stages, naps and other days', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      await start(
        tester,
        before: () async {
          await saveNumbers(repo, today, {
            DayMetric.asleepMinutes: 434,
            DayMetric.breathing: 14.2,
          });
          await saveRecords([
            healthRecord(
              HealthKind.sleep,
              wall(25, 23, 10),
              wall(26, 6, 52),
              detail: stages(mockupNight),
            ),
            healthRecord(HealthKind.sleep, wall(26, 14), wall(26, 14, 25)),
            healthRecord(HealthKind.sleep, wall(24, 23), wall(25, 6)),
          ]);
        },
      );
      await tap(tester, find.text('asleep'));
      expect(find.text('Last night, to Sat 26 Dec'), findsOneWidget);
      expect(find.text('7 h 14 min'), findsOneWidget);
      expect(find.text('asleep, out of 7 h 42 min in bed'), findsOneWidget);
      expect(find.text('23:10 to 06:52'), findsOneWidget);
      for (final total in ['28 min', '2 h 4 min', '3 h 58 min', '1 h 12 min']) {
        expect(find.text(total), findsOneWidget, reason: total);
      }
      expect(
        spoken(tester, 'Sleep stages'),
        'Sleep stages from 23:10 to 06:52. Awake, 3 times. REM, 4 times. '
        'Light, 7 times. Deep, 3 times',
      );
      expect(find.text('14.2 /min'), findsOneWidget);
      expect(find.text('Heart rate variability'), findsNothing);
      expect(find.text('14:00 to 14:25'), findsOneWidget);

      // The night before has no stages, and the one before that no record.
      await tap(tester, find.byTooltip('Previous day'));
      expect(find.text('Night to Fri 25 Dec'), findsOneWidget);
      expect(find.text('asleep, out of 7 h in bed'), findsOneWidget);
      expect(find.byType(Hypnogram), findsNothing);
      expect(find.textContaining('no sleep stages'), findsOneWidget);
      expect(find.text('Naps'), findsNothing);
      await tap(tester, find.byTooltip('Previous day'));
      expect(find.text('No sleep recorded'), findsOneWidget);
      await tap(tester, find.byTooltip('Next day'));
      await tap(tester, find.byTooltip('Next day'));
      expect(find.text('Last night, to Sat 26 Dec'), findsOneWidget);
      // Any other night is in the calendar.
      await tap(tester, find.text('Last night, to Sat 26 Dec'));
      await tap(tester, find.text('25'));
      await tap(tester, find.text('OK'));
      expect(find.text('Night to Fri 25 Dec'), findsOneWidget);
      await tap(tester, find.byTooltip('Next day'));
      await tap(tester, find.text('Explain'));
      expect(find.text('Last night you slept 7 h 14 min.'), findsOneWidget);
      semantics.dispose();
    });

    testWidgets('a broken night shows its parts and the time awake', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      await start(
        tester,
        before: () async {
          await saveNumbers(repo, today, {DayMetric.asleepMinutes: 330});
          await saveRecords([
            // The Fitbit shares no stages for a short sleep.
            healthRecord(HealthKind.sleep, wall(25, 22), wall(26, 0, 30)),
            healthRecord(
              HealthKind.sleep,
              wall(26, 3),
              wall(26, 6, 30),
              detail: stages('L60 A30 D60 R60'),
            ),
          ]);
        },
      );
      expect(
        spoken(tester, '5 h 30 min'),
        contains('From 22:00 to 06:30, in 2 parts'),
      );
      await tap(tester, find.text('asleep'));
      expect(find.text('5 h 30 min'), findsOneWidget);
      expect(find.text('22:00 to 06:30, in 2 parts'), findsOneWidget);
      for (final (name, value) in [
        ('22:00 to 00:30', '2 h 30 min'),
        ('Awake in between', '2 h 30 min'),
        ('03:00 to 06:30', '3 h'),
      ]) {
        expect(
          find.widgetWithText(NameAndValue, name).evaluate().length,
          1,
          reason: name,
        );
        expect(
          find.descendant(
            of: find.widgetWithText(NameAndValue, name),
            matching: find.text(value),
          ),
          findsOneWidget,
          reason: name,
        );
      }
      expect(
        find.textContaining('shared no sleep stages for 22:00 to 00:30'),
        findsOneWidget,
      );
      expect(find.text('Naps'), findsNothing);
      semantics.dispose();
    });
  });

  group('Trends', () {
    Future<void> open(
      WidgetTester tester, {
      double coffee = 0,
      double pulse = 0,
      int count = 60,
      Size size = const Size(390, 2600),
      double textScale = 1,
      Future<void> Function(SampleDays s)? also,
    }) async {
      final s = SampleDays(
        last: today,
        count: count,
        lateCoffeeCosts: coffee,
        pulseTrend: pulse,
      );
      await start(
        tester,
        size: size,
        textScale: textScale,
        before: () async {
          await s.saveTo(repo.db);
          await also?.call(s);
        },
      );
      await tap(tester, find.text('Trends'));
    }

    testWidgets('says honestly that there is nothing yet', (tester) async {
      await start(tester, before: () => repo.addStarters());
      await tap(tester, find.text('Trends'));
      expect(find.text('Nothing to show yet'), findsOneWidget);
      expect(find.byType(TrendChart), findsNothing);
      expect(find.text('Set up a score'), findsNothing);
      expect(find.byType(FilledButton), findsNothing);
    });

    testWidgets('average heart rate says which days it leaves out, and why', (
      tester,
    ) async {
      await open(
        tester,
        also: (_) => repo.db.batch((b) {
          for (var back = 0; back < 60; back++) {
            b.insert(
              repo.db.healthDays,
              HealthDay(
                day: today.addDays(-back),
                metric: DayMetric.averageHeartRate,
                value: back == 5 ? 77 : 71,
              ),
            );
          }
          b.deleteWhere(
            repo.db.healthDays,
            (d) =>
                d.day.equals('${today.addDays(-5)}') &
                d.metric.equalsValue(DayMetric.asleepMinutes),
          );
        }),
      );
      await choose(tester, 'What to show', 'Average heart rate');
      expect(
        find.textContaining('1 day without the night is left out'),
        findsOneWidget,
      );
      await tap(tester, find.text('See every day'));
      expect(find.text('77 bpm, left out'), findsOneWidget);
      expect(find.text('Nothing'), findsNothing);
    });

    testWidgets('works with only your own entries', (tester) async {
      await open(tester, also: (_) => repo.db.delete(repo.db.healthDays).go());
      expect(find.byType(TrendChart), findsOneWidget);
      expect(find.textContaining('There are none in the app'), findsOneWidget);
      expect(find.text('Set up a score'), findsNothing);
    });

    testWidgets('a screen reader gets what to show apart from the rest', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      await open(tester);
      final picker = tester.getSemantics(
        find.byType(DropdownButtonFormField<String>).first,
      );
      expect(picker.label, startsWith('What to show'));
      expect(picker.label, isNot(contains('Average')));
      expect(picker.rect.height, lessThan(100));
      semantics.dispose();
    });

    testWidgets('the number and the time you choose are remembered', (
      tester,
    ) async {
      await open(tester, pulse: -14);
      expect(find.textContaining('Time asleep'), findsWidgets);
      await choose(tester, 'What to show', 'Resting heart rate');
      expect(
        find.textContaining('Resting heart rate fell from'),
        findsOneWidget,
      );
      expect(find.textContaining('from 28 of 28 days'), findsOneWidget);
      await tap(tester, find.text('7 days'));
      expect(find.textContaining('A week is too short'), findsOneWidget);
      final kept = TrendChoice.decode(await saved(TrendChoice.key));
      expect((kept.metricId, kept.length), ('health:resting_heart_rate', 7));
    });

    testWidgets('every day can be read as text, missing ones too', (
      tester,
    ) async {
      await open(
        tester,
        also: (s) async {
          await (repo.db.delete(
            repo.db.healthDays,
          )..where((d) => d.day.equalsValue(today.addDays(-1)))).go();
          await (repo.db.update(repo.db.entries)
                ..where((e) => e.day.equalsValue(today.addDays(-2))))
              .write(const EntriesCompanion(note: Value('travel')));
        },
      );
      expect(find.textContaining('from 27 of 28 days'), findsOneWidget);
      await tap(tester, find.text('See every day'));
      expect(find.text('Nothing'), findsOneWidget);
      expect(find.textContaining('travel'), findsOneWidget);
    });

    testWidgets('each point of the chart stands on its own day', (
      tester,
    ) async {
      late SampleDays s;
      await open(tester, also: (made) async => s = made);
      // Nights go up to today, steps up to yesterday.
      for (final (name, metric, last) in [
        ('Time asleep', DayMetric.asleepMinutes, today),
        ('Steps', DayMetric.steps, today.addDays(-1)),
      ]) {
        await choose(tester, 'What to show', name);
        final data = tester.widget<LineChart>(find.byType(LineChart)).data;
        final spots = data.lineBarsData.single.spots;
        expect(spots.map((p) => p.x), [for (var i = 0; i < 28; i++) i]);
        expect(spots.map((p) => p.y), [
          for (var i = 0; i < 28; i++)
            closeTo(s.health[last.addDays(i - 27)]![metric]!, 1e-9),
        ]);
        expect((data.minX, data.maxX), (0, 27));
      }
    });

    testWidgets('a tap or a slide on the chart reads a day', (tester) async {
      final semantics = tester.ensureSemantics();
      late SampleDays s;
      // As small as a phone, so that the page can scroll.
      await open(
        tester,
        size: const Size(390, 700),
        also: (made) async => s = made,
      );
      await choose(tester, 'What to show', 'Steps');
      String said(int ago) {
        final day = today.addDays(-ago);
        return '${formatDate(day.date, now: today.date)}: '
            '${formatNumber(s.health[day]![DayMetric.steps]!)}';
      }

      const hint = 'Tap or slide to read a day.';
      expect(find.text(hint), findsOneWidget);
      final chart = find.byType(LineChart);
      await tester.ensureVisible(chart);
      await tester.pumpAndSettle();
      final box = tester.getRect(chart);
      // The numbers beside the chart take some of its width.
      final data = tester.widget<LineChart>(chart).data;
      final side = data.titlesData.leftTitles.sideTitles.reservedSize;
      Offset at(int ago) => Offset(
        box.left + side + (box.width - side) * (28 - ago) / 27,
        box.center.dy,
      );
      await tester.tapAt(at(5));
      await tester.pumpAndSettle();
      expect(find.text(said(5)), findsOneWidget);
      expect(find.text(hint), findsNothing);
      // It stays, and a slide goes on to other days.
      final finger = await tester.startGesture(at(5));
      for (final ago in [8, 12, 20]) {
        await finger.moveTo(at(ago));
        await tester.pump();
      }
      expect(find.text(said(20)), findsOneWidget);
      await finger.up();
      await tester.pumpAndSettle();
      expect(find.text(said(20)), findsOneWidget);
      // Up and down belongs to the page.
      final page = tester
          .state<ScrollableState>(find.byType(Scrollable).hitTestable().first)
          .position;
      final before = page.pixels;
      await tester.dragFrom(at(14), const Offset(0, -80));
      await tester.pumpAndSettle();
      expect(page.pixels, greaterThan(before));
      expect(find.text(said(20)), findsOneWidget);

      // A screen reader goes a day at a time.
      final node = tester.getSemantics(find.byType(LineChart));
      expect(node.label, startsWith('Steps from '));
      expect(node.value, said(20));
      expect(node.increasedValue, said(19));
      tester.semantics.increase(find.semantics.byLabel(RegExp('^Steps from ')));
      await tester.pumpAndSettle();
      expect(find.text(said(19)), findsOneWidget);
      semantics.dispose();

      // Another time has other days.
      await tap(tester, find.text('7 days'));
      expect(find.text(hint), findsOneWidget);
    });

    testWidgets('marks below the chart name dates, and never overlap', (
      tester,
    ) async {
      for (final (scale, size) in [
        (1.0, const Size(390, 2600)),
        (2.0, const Size(320, 6000)),
      ]) {
        await open(tester, count: 119, size: size, textScale: scale);
        for (final (length, marks) in [
          ('7 days', ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat']),
          ('28 days', ['5 Dec', '12 Dec', '19 Dec', '26 Dec']),
          ('90 days', ['Oct', 'Nov', 'Dec']),
        ]) {
          await tap(tester, find.text(length));
          final found = [
            for (final m in marks)
              for (final e
                  in find
                      .descendant(
                        of: find.byType(TrendChart),
                        matching: find.text(m),
                      )
                      .evaluate())
                tester.getRect(find.byWidget(e.widget)),
          ];
          if (scale == 1) expect(found, hasLength(marks.length));
          expect(found.length, greaterThan(1), reason: length);
          for (var i = 1; i < found.length; i++) {
            expect(found[i].left, greaterThan(found[i - 1].right));
          }
        }
        await tester.pumpWidget(const SizedBox());
      }
    });

    testWidgets('mood over 90 days is drawn and read by week', (tester) async {
      await open(tester, count: 119);
      await choose(tester, 'What to show', 'Mood');
      await tap(tester, find.text('90 days'));
      expect(find.text('Each dot is the average of a week.'), findsOneWidget);
      final chart = find.byType(LineChart);
      final data = tester.widget<LineChart>(chart).data;
      expect(data.lineBarsData.single.spots, hasLength(13));
      await tester.tapAt(
        tester.getRect(chart).centerRight - const Offset(2, 0),
      );
      await tester.pumpAndSettle();
      expect(
        find.textContaining(
          RegExp(r'^Week to Fri 25 Dec: [\d.]+ of 5, from 7 days$'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('a daily habit with nothing else to ask says so', (
      tester,
    ) async {
      await open(tester);
      // The same glass at 09:00 each day.
      await choose(tester, 'Habit', 'Water');
      expect(find.text('Too few days without it'), findsOneWidget);
      expect(find.textContaining('a time or an amount above'), findsOneWidget);
    });

    testWidgets('normal for a workout doesn’t speak of most days', (
      tester,
    ) async {
      await open(
        tester,
        also: (_) async {
          for (var i = 2; i <= 28; i += 2) {
            await saveNumbers(repo, today.addDays(-i), {
              DayMetric.exerciseMinutes: 40,
            });
          }
        },
      );
      await choose(tester, 'What to show', 'Exercise');
      expect(
        find.text(
          'Normal for a day with a workout: 40 min, going by most of those in '
          'the last four weeks',
        ),
        findsOneWidget,
      );
      expect(find.textContaining('Normal for you'), findsNothing);
    });

    testWidgets('late coffee and sleep: pick, read, and find it again', (
      tester,
    ) async {
      await open(tester, coffee: 60);
      expect(find.text('Choose a habit to see the comparison.'), findsOne);
      // Coffee every day leaves nothing to compare with, so it starts with a
      // time.
      await choose(tester, 'Habit', 'Coffee');
      expect(find.text('Coffee after 15:00'), findsOneWidget);
      // Whoever asks for it anyway is told, and gets the way back.
      await tap(tester, find.text('Any at all'));
      expect(find.text('Too few days without it'), findsOneWidget);
      expect(find.textContaining('This was so on 59 of 59 days.'), findsOne);
      expect(find.text('59 days'), findsOneWidget);
      expect(find.text('0 days'), findsOneWidget);
      await tap(
        tester,
        find.widgetWithText(OutlinedButton, 'Coffee after 15:00'),
      );
      expect(find.text('No coffee after 15:00'), findsOneWidget);
      expect(
        find.textContaining(RegExp(r'^You slept .* less the night after$')),
        findsOneWidget,
      );
      expect(find.text('A link, not proof.'), findsOneWidget);
      final kept = LinkChoice.decode(
        await saved(LinkChoice.key),
        await repo.trackers(),
      );
      expect((kept.habit!.kind, kept.habit!.number), (HabitKind.after, 900));
      await choose(tester, 'Compare by', 'Resting heart rate');
      expect(find.text('No clear difference'), findsOneWidget);
      expect(find.text('A link, not proof.'), findsOneWidget);
    });

    testWidgets('Explain gets exactly the numbers on screen', (tester) async {
      // The AI has no part in it.
      final calls = <String>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('everybit/phone_ai'),
        (call) async {
          if (call.method != 'cancel') calls.add(call.method);
          return null;
        },
      );
      await open(tester, coffee: 60);
      // Too few days to compare, so nothing to explain about the link.
      await choose(tester, 'Habit', 'Coffee');
      await tap(tester, find.text('Any at all'));
      expect(find.text('Explain'), findsOneWidget);
      await tap(tester, find.text('After a time'));
      expect(find.text('Explain'), findsNWidgets(2));
      final slept = tester
          .widget<Text>(find.textContaining(RegExp('^You slept .* less')))
          .data!;
      await tap(tester, find.text('Explain').last);
      expect(
        find.textContaining('Is there a link between “Coffee after 15:00”'),
        findsOneWidget,
      );
      expect(find.textContaining(slept), findsOneWidget);
      expect(calls, isEmpty);
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tap(tester, find.text('Ask about your numbers'));
      expect(find.text('What changed this week?'), findsOneWidget);
    });

    testWidgets('a habit of weekends gets a reason in place of averages', (
      tester,
    ) async {
      await open(
        tester,
        also: (s) async {
          final saved = s.entries.length;
          for (var d = s.first; d.compareTo(today) < 0; d = d.addDays(1)) {
            final free = const [5, 6].contains(d.date.weekday);
            s.add(s.ateOut, d, 21, number: free ? 1 : 0);
          }
          await repo.db.batch(
            (b) => b.insertAll(repo.db.entries, s.entries.skip(saved)),
          );
          await store.setPreference(
            LinkChoice.key,
            const LinkChoice(habit: Habit.yes('ate_out')).encode(),
          );
        },
      );
      expect(find.text('Can’t be compared fairly'), findsOneWidget);
      expect(find.textContaining('mostly at weekends'), findsOneWidget);
      expect(find.text('Ate out: yes'), findsNothing);
      expect(find.text('A link, not proof.'), findsNothing);
      // For anyone who sleeps by day.
      expect(find.textContaining('A day runs from 04:00 to'), findsOneWidget);
      expect(find.text('Explain'), findsOneWidget);
    });

    testWidgets('random days make no claim', (tester) async {
      await open(
        tester,
        also: (_) => store.setPreference(
          LinkChoice.key,
          LinkChoice(habit: Habit.after('coffee', 900)).encode(),
        ),
      );
      expect(find.text('No clear difference'), findsOneWidget);
      expect(find.text('Time asleep: no clear change'), findsOneWidget);
      expect(find.textContaining(RegExp('You slept|rose|fell')), findsNothing);
    });

    testWidgets('an amount is typed, and nonsense is refused', (tester) async {
      await open(tester);
      await choose(tester, 'Habit', 'Water');
      await tap(tester, find.text('An amount'));
      expect(find.text('Water, 250 ml or more'), findsOneWidget);
      final field = find.byType(TextField);
      await tester.enterText(field, '1500');
      await tester.pumpAndSettle();
      expect(find.text('Water, 1.5 L or more'), findsOneWidget);
      expect(find.text('Water, under 1.5 L'), findsOneWidget);
      await tester.enterText(field, '0');
      await tester.pumpAndSettle();
      expect(find.textContaining('Enter an amount'), findsOneWidget);
      expect(find.text('Water, 1.5 L or more'), findsOneWidget);
    });

    testWidgets('what the amount means is not cut or covered by large text', (
      tester,
    ) async {
      await open(tester, size: const Size(320, 6000), textScale: 2);
      await choose(tester, 'Habit', 'Water');
      await tap(tester, find.text('An amount'));
      final label = find.text('At least, over the whole day');
      final words = tester.renderObject<RenderParagraph>(
        find.descendant(of: label, matching: find.byType(RichText)),
      );
      expect(words.didExceedMaxLines, isFalse);
      final above = tester.getRect(
        find.widgetWithText(ChoiceChip, 'After a time'),
      );
      expect(tester.getRect(label).top, greaterThanOrEqualTo(above.bottom));
    });

    testWidgets('a new unit reaches the amount, exactly', (tester) async {
      await open(tester);
      await choose(tester, 'Habit', 'Water');
      await tap(tester, find.text('An amount'));
      await tester.enterText(field('At least, over the whole day'), '500');
      await tester.pumpAndSettle();
      final w = (await repo.trackers()).firstWhere((t) => t.name == 'Water');
      await repo.updateTracker(
        w,
        const TrackerDraft(
          name: 'Water',
          type: TrackerType.amount,
          unit: 'glass',
        ),
        factor: 1 / 240,
      );
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<TextField>(field('At least, over the whole day'))
            .controller!
            .text,
        '2.083333333',
      );
    });

    testWidgets('broken saved choices fall back quietly', (tester) async {
      await open(
        tester,
        also: (_) async {
          for (final k in [TrendChoice.key, LinkChoice.key, ScoreRules.key]) {
            await store.setPreference(k, '{"broken');
          }
        },
      );
      expect(find.byType(TrendChart), findsOneWidget);
      expect(find.text('Choose a habit to see the comparison.'), findsOne);
      expect(find.text('Set up a score'), findsOneWidget);
    });

    testWidgets('a score is off until you switch it on, and adds up', (
      tester,
    ) async {
      await open(tester);
      expect(find.textContaining('of 100'), findsNothing);
      await tap(tester, find.text('Set up a score'));
      await tap(tester, find.text('Show my score on Trends'));
      // Quick taps must not get lost while the first is being saved.
      final more = find.byTooltip('Raise the target for Sleep');
      await tester.tap(more);
      await tester.pump();
      await tester.tap(more);
      await tester.pumpAndSettle();
      expect(find.text('8 h'), findsOneWidget);
      await tap(tester, find.text('A lot').first);
      await tap(tester, find.text('Steps'));
      expect(find.text('8,000 steps'), findsNothing);
      await tester.pageBack();
      await tester.pumpAndSettle();
      final rules = ScoreRules.decode(await saved(ScoreRules.key));
      expect(rules.on, isTrue);
      expect(rules.parts.map((p) => (p.measure, p.target, p.weight)), [
        (ScoreMeasure.sleep, 480, 3),
        (ScoreMeasure.restingHeartRate, 1, 2),
      ]);
      expect(find.textContaining('of 100 for today'), findsOneWidget);
      expect(find.textContaining('won’t match'), findsOneWidget);
      expect(find.textContaining(' of 60'), findsOneWidget);
      expect(find.textContaining(' of 40'), findsOneWidget);
    });

    testWidgets('the score has a line over time, by the rules of now', (
      tester,
    ) async {
      await open(
        tester,
        count: 119,
        also: (_) => store.setPreference(
          ScoreRules.key,
          ScoreRules.initial.withOn(true).encode(),
        ),
      );
      expect(find.textContaining('choose “Your own score”'), findsOneWidget);
      await choose(tester, 'What to show', 'Your own score');
      expect(find.textContaining('Your own score: '), findsOneWidget);
      expect(find.textContaining('by the rules you have set now'), findsOne);
      final data = tester.widget<LineChart>(find.byType(LineChart)).data;
      final days = SampleDays(last: today, count: 119).days;
      final rules = ScoreRules.decode(await saved(ScoreRules.key));
      expect(data.lineBarsData.single.spots.map((x) => x.y), [
        for (final d in days.skip(119 - 28)) Score.of(rules, days, d.day).total,
      ]);
      // Without the score, its line goes too.
      await store.setPreference(ScoreRules.key, ScoreRules.initial.encode());
      await tester.pumpAndSettle();
      expect(find.text('Your own score'), findsOneWidget); // The heading.
      expect(find.byType(TrendChart), findsOneWidget);
    });

    testWidgets('a screen reader says what each target belongs to', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      await open(tester);
      await tap(tester, find.text('Set up a score'));
      expect(
        tester.getSemantics(find.text('7 h 30 min')),
        isSemantics(label: 'Sleep, target: 7 h 30 min', isLiveRegion: true),
      );
      await tap(tester, find.byTooltip('Raise the target for Sleep'));
      expect(find.bySemanticsLabel('Sleep, target: 7 h 45 min'), findsOne);
      expect(
        find.bySemanticsLabel(RegExp('^Sleep. Full points from 7 h 45 min')),
        findsOne,
      );
      expect(find.bySemanticsLabel('Sleep: Counts a little'), findsOne);
      semantics.dispose();
    });

    testWidgets('before last night has synced, the score is yesterday’s', (
      tester,
    ) async {
      await open(
        tester,
        also: (_) async {
          await store.setPreference(
            ScoreRules.key,
            ScoreRules.initial.withOn(true).encode(),
          );
          await (repo.db.delete(
            repo.db.healthDays,
          )..where((d) => d.day.equalsValue(today))).go();
        },
      );
      expect(find.textContaining('of 100 for yesterday'), findsOneWidget);
      final s = SampleDays(last: today);
      final total = Score.of(
        ScoreRules.initial,
        s.days,
        today.addDays(-1),
      ).total;
      expect(find.textContaining('$total'), findsWidgets);
      await tap(tester, find.text('Explain').last);
      expect(
        find.text('Your own score for yesterday is $total of 100.'),
        findsOneWidget,
      );
      expect(find.text('Friday 25 December'), findsOneWidget);
    });
  });

  testWidgets('nothing overflows with large text on a small phone', (
    tester,
  ) async {
    await start(
      tester,
      size: const Size(320, 8000),
      textScale: 2,
      before: () async {
        final s = SampleDays(last: today);
        s.trackers[0] = s.water.copyWith(name: 'Water from the kitchen tap');
        await s.saveTo(repo.db);
        await synced(DateTime(2026, 12, 25, 23, 5));
        await saveNumbers(repo, today.addDays(1), {});
        await saveRecords([
          healthRecord(
            HealthKind.sleep,
            wall(25, 23, 10),
            wall(26, 6, 52),
            detail: stages('S60 $mockupNight'),
          ),
          healthRecord(
            HealthKind.steps,
            wall(26, 4),
            wall(26, 4, 40),
            number: 12820,
          ),
          healthRecord(
            HealthKind.heartRate,
            wall(26, 4),
            wall(26, 5),
            detail: const HeartDetail([(second: 0, bpm: 101)]).encode(),
          ),
        ]);
        await store.setPreference(
          LinkChoice.key,
          const LinkChoice(habit: Habit.atLeast('water', 2000)).encode(),
        );
        await store.setPreference(
          ScoreRules.key,
          ScoreRules.initial.withOn(true).encode(),
        );
      },
    );
    // The night stays on one line, and is larger than with normal text.
    final night = find.textContaining(RegExp(r'^\d h \d+ min$')).first;
    expect(tester.getSize(night).height, inInclusiveRange(50, 80));
    await tap(tester, find.textContaining('asleep').first);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tap(tester, find.text('Trends'));
    await tap(tester, find.text('See every day'));
    // The list of days pushes the rest of the page far down.
    await tester.scrollUntilVisible(
      find.text('Change the rules'),
      300,
      scrollable: find.byType(Scrollable).hitTestable().first,
    );
    await tap(tester, find.text('Change the rules'));
    for (final m in ['Exercise', 'Heart rate variability']) {
      await tap(tester, find.text(m));
    }
  });
}
