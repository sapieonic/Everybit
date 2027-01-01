import 'package:everybit/domain/health.dart';
import 'package:everybit/domain/health_connection.dart';
import 'package:everybit/ui/period_view.dart';
import 'package:flutter_test/flutter_test.dart';

import 'health_helpers.dart';
import 'journey.dart';
import 'widget_helpers.dart';

/// A Fitbit that is connected, allowed bit by bit, and disconnected again.
void main() {
  setUpAll(loadFont);

  testWidgets('steps alone, then sleep too, then neither: each screen shows '
      'what may be read, and keeps what it had', (tester) async {
    final me = Journey(tester, at: DateTime(2026, 12, 26, 9));
    final watch = me.health..granted = {};
    // In bed at 23:00, and asleep all the time.
    void sleep(int day, int minutes) {
      final from = DateTime(2026, 12, day - 1, 23);
      watch.put(
        SourceRecord(
          app: googleHealthApp,
          id: 'night $day',
          kind: HealthKind.sleep,
          start: from,
          end: from.add(Duration(minutes: minutes)),
          detail: stages([
            (SleepStage.light, minutes - 90),
            (SleepStage.deep, 90),
          ]),
        ),
      );
    }

    void walk(int day, int hour, double steps) => watch.put(
      SourceRecord(
        app: googleHealthApp,
        id: 'walk $day $hour',
        kind: HealthKind.steps,
        start: DateTime(2026, 12, day, hour),
        end: DateTime(2026, 12, day, hour, 30),
        number: steps,
      ),
    );
    // 6,000 steps a day, and nights of 6, 7 and 8 hours: 7 on average.
    for (var day = 21; day <= 25; day++) {
      walk(day, 12, 4000);
      walk(day, 18, 2000);
    }
    walk(26, 8, 1500);
    sleep(24, 6 * 60);
    sleep(25, 7 * 60);
    sleep(26, 8 * 60);

    watch.answer = (_) => {HealthKind.steps};
    await me.open();
    await me.tapText('Connect your Fitbit to see sleep, steps and heart rate');
    await me.tap(button('Continue to Health Connect'));
    expect(me.path, '/today');
    expect(find.text('1,500'), findsOneWidget);
    expect(find.text('asleep'), findsNothing);
    await me.tapText('Week');
    expect(find.text('Sleep'), findsNothing);
    await me.tapText('Day');

    // Sleep is allowed later, in Android's own settings.
    await me.leave();
    watch.granted = {HealthKind.steps, HealthKind.sleep};
    await me.wait(const Duration(minutes: 30));
    await me.comeBack();
    expect(find.text('8 h'), findsOneWidget);
    expect(find.text('asleep'), findsOneWidget);
    await me.tapText('Week');
    expect(find.text('You slept 7 h a night on average'), findsOneWidget);
    final steps = find.ancestor(
      of: find.text('Steps'),
      matching: find.byType(FigureCard),
    );
    await me.reach(steps);
    expect(
      me.wordsIn(steps),
      containsAll(['6,000', 'a day', 'Today so far: 1,500 steps']),
    );
    await me.tab('Trends');
    await me.reach(find.textContaining('Average 7 h, from 3 of 28 days'));
    await me.tapText('Ask about your numbers');
    expect(await me.ask('How did I sleep last night?'), contains('8 h'));
    expect(await me.ask('How many steps yesterday?'), contains('6,000'));
    await me.back();

    // Google corrects the night while it is on the screen.
    await me.tab('Today');
    await me.tapText('Day');
    await me.tapText('8 h');
    expect(me.path, '/sleep/2026-12-26');
    sleep(26, 8 * 60 + 30);
    await me.leave();
    await me.wait(const Duration(minutes: 30));
    await me.comeBack();
    expect(find.text('8 h 30 min'), findsWidgets);
    expect(find.text('23:00 to 07:30'), findsOneWidget);
    await me.back();

    // Taken back: what is here stays, and what comes after isn't read.
    watch.granted = {};
    sleep(27, 7 * 60);
    walk(26, 12, 3000);
    await me.waitUntil(DateTime(2026, 12, 27, 9));
    await me.leave();
    await me.comeBack();
    expect(find.text('Sunday 27 December'), findsOneWidget);
    expect(find.text('asleep'), findsNothing);
    await me.tap(find.byTooltip('Previous day'));
    expect(find.text('asleep'), findsOneWidget);
    expect(find.text('1,500'), findsOneWidget);

    // And allowed again, it catches up with all of it.
    watch.granted = {HealthKind.steps, HealthKind.sleep};
    await me.leave();
    await me.wait(const Duration(minutes: 30));
    await me.comeBack();
    // After a while away, Today is today again.
    expect(find.text('asleep'), findsOneWidget);
    expect(find.text('7 h'), findsOneWidget);
    await me.tap(find.byTooltip('Previous day'));
    expect(find.text('4,500'), findsOneWidget);
  });
}
