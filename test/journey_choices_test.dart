import 'package:everybit/domain/day.dart';
import 'package:everybit/domain/health.dart';
import 'package:everybit/platform/health_source.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'journey.dart';
import 'widget_helpers.dart';

/// Choices deeper in the forms and lists, and what they lead to elsewhere.
void main() {
  setUpAll(loadFont);

  group('habits and nights', () {
    /// 24 days. After a good day with a run, coffee was early and the night has
    /// 8 hours. After a bad day coffee was late, and it has 7.
    Future<Journey> withNights(WidgetTester tester) async {
      final me = Journey(tester);
      await me.repo.addStarters();
      final trackers = {for (final t in await me.repo.trackers()) t.name: t};
      for (var ago = 24; ago > 0; ago--) {
        final day = me.today.addDays(-ago), good = ago.isEven;
        Moment at(int hour) => Moment.fromPhoneWall(day.wallAt(hour, 0));
        await me.repo.addEntry(
          trackers['Mood']!,
          at: at(20),
          number: good ? 4 : 2,
          tags: [if (good) 'run'],
        );
        await me.repo.addEntry(
          trackers['Coffee']!,
          at: at(good ? 9 : 16),
          number: 1,
        );
        await saveNumbers(me.repo, day.addDays(1), {
          DayMetric.asleepMinutes: good ? 480 : 420,
        });
      }
      await me.open();
      await me.tab('Trends');
      return me;
    }

    testWidgets('can be compared by a tag, a rating and a time of day', (
      tester,
    ) async {
      final me = await withNights(tester);
      await me.choose('Habit', 'Tagged “run”');
      await me.reach(find.text('Not tagged “run”'));
      expect(
        me.words,
        containsAllInOrder([
          'You slept 1 h longer the night after',
          'Tagged “run”',
          '12 days',
          '8 h',
          'Not tagged “run”',
          '12 days',
          '7 h',
        ]),
      );

      // Of everything a rating could be split by, it starts where there is
      // something to compare.
      await me.choose('Habit', 'Mood');
      await me.reach(find.text('Mood, 4 or more'));
      expect(find.text('You slept 1 h longer the night after'), findsOne);
      await me.tapText('2 or more');
      await me.reach(find.text('Mood, 2 or more'));
      expect(find.text('Too few days without it'), findsOneWidget);

      await me.choose('Habit', 'Coffee');
      await me.reach(find.text('Coffee after 15:00'));
      expect(find.text('You slept 1 h less the night after'), findsOneWidget);
      await me.tap(find.byTooltip('Change the time'));
      await me.pickTime('17:30');
      await me.reach(find.text('Coffee after 17:30'));
      expect(find.text('Too early to say'), findsOneWidget);
      // Back from another tab, and after a restart, it is still that.
      await me.closedByAndroid();
      await me.open();
      await me.tab('Trends');
      await me.reach(find.text('Coffee after 17:30'));
    });
  });

  group('a medicine', () {
    Future<Journey> withForm(WidgetTester tester) async {
      final me = Journey(tester);
      await me.open();
      await me.tab('Trackers');
      await me.tapText('Medicines');
      await me.tap(button('Add a medicine'));
      await me.type('Name', 'Iron');
      await me.type('Dose', '1 tablet');
      return me;
    }

    testWidgets('has each time once, and any days of the week', (tester) async {
      final me = await withForm(tester);
      for (final time in ['20:00', '08:00', '20:00']) {
        await me.tapText('Add a time');
        await me.pickTime(time);
      }
      expect(find.text('That time is already there.'), findsOneWidget);
      expect(find.text('20:00'), findsOneWidget);

      // It was due at 08:00 today, and taken. Or not, after all.
      await me.tapText('I already took the 08:00 dose today');
      expect(find.textContaining('will be marked as taken'), findsOneWidget);
      await me.tapText('I already took the 08:00 dose today');
      expect(find.textContaining('will be marked as taken'), findsNothing);
      await me.tapText('I already took the 08:00 dose today');

      // Every day but Sunday, which is tomorrow, and with no end after all.
      await me.tap(find.widgetWithText(RawChip, 'Sun'));
      await me.tapText('Add a last day');
      await me.pickDay(2);
      expect(me.words, contains('Last day Sat 2 Jan 2027'));
      await me.tap(find.byTooltip('Remove the last day'));
      await me.tap(button('Save medicine'));

      expect(find.text('Taken at 08:00'), findsOneWidget);
      expect(find.text('1 of 2 taken today'), findsOneWidget);
      expect(
        find.textContaining('Mon, Tue, Wed, Thu, Fri, Sat at 08:00 and 20:00'),
        findsOneWidget,
      );
      await me.waitUntil(DateTime(2026, 12, 28, 9));
      expect(
        [for (final (_, r) in me.reminders.came) r.text],
        ['Due Saturday at 20:00. 1 tablet', 'Due Monday at 08:00. 1 tablet'],
      );
    });

    testWidgets(
      'for when it is needed keeps the dose of today until tomorrow',
      (tester) async {
        final me = await withForm(tester);
        await me.tapText('Only when needed');
        await me.tap(button('Save medicine'));
        await me.tapText('Log one now');
        await me.tap(find.text('Iron').last);
        await me.type('Dose', '2 tablets');
        await me.tap(button('Save medicine'));
        await me.tapText('No, it changes now');
        expect(find.text('2 tablets from tomorrow'), findsOneWidget);
        await me.waitUntil(DateTime(2026, 12, 28, 9));
        expect(find.text('2 tablets from tomorrow'), findsNothing);
        expect(find.text('Last taken Sat 26 Dec at 15:40'), findsOneWidget);
      },
    );
  });

  testWidgets('a week after the first entry, Today leads to the backup', (
    tester,
  ) async {
    final me = Journey(tester);
    await me.open();
    await me.log('Water');
    await me.wait(const Duration(days: 6, hours: 23));
    expect(find.text('Time to back up'), findsNothing);
    await me.wait(const Duration(hours: 18));
    await me.tapText('Time to back up');
    expect(me.path, '/data');
    expect(button('Back up').hitTestable(), findsOneWidget);
  });

  group('when Health Connect does not answer', () {
    testWidgets('connecting says so and can be tried again', (tester) async {
      final me = Journey(tester);
      me.health.before = (_) async =>
          throw const HealthSourceException(HealthTrouble.failed);
      final answer = me.health.answer;
      me.health
        ..granted = {}
        ..answer = (_) => throw StateError('gone');
      await me.open();
      await me.tapText(
        'Connect your Fitbit to see sleep, steps and heart rate',
      );
      await me.tap(button('Continue to Health Connect'));
      expect(
        find.text('Health Connect didn’t answer. Please try again.'),
        findsOneWidget,
      );
      expect(me.path, '/connect');
      me.health
        ..before = null
        ..answer = answer;
      await me.tap(button('Continue to Health Connect'));
      expect(me.path, '/today');
    });

    testWidgets('one that has to be updated first has a way to do that', (
      tester,
    ) async {
      final me = Journey(tester);
      me.health.granted = {};
      await me.open();
      await me.tapText(
        'Connect your Fitbit to see sleep, steps and heart rate',
      );
      await me.tap(button('Continue to Health Connect'));
      me.health.availability = HealthAvailability.needsInstall;
      await me.leave();
      await me.wait(const Duration(minutes: 30));
      await me.comeBack();
      await me.tab('Data');
      await me.tapText('How to fix it');
      expect(me.path, '/connect');
    });
  });
}
