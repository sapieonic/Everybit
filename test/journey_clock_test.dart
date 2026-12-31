import 'package:flutter_test/flutter_test.dart';

import 'journey.dart';
import 'phone_zone.dart';
import 'widget_helpers.dart';

/// Nights with the app open, nights on which the clock changes, and flights.
/// What was logged keeps the day and the time it had where it was logged.
void main() {
  setUpAll(loadFont);

  testWidgets('the app stays open through a night, and the new day begins at '
      '04:00 on its own', (tester) async {
    flyTo(inIndia);
    final me = Journey(tester, at: DateTime(2026, 12, 26, 23, 50));
    await me.open();
    await me.log('Water');
    await me.waitUntil(DateTime(2026, 12, 27, 0, 30));
    await me.log('Mood', value: '2');
    await me.waitUntil(DateTime(2026, 12, 27, 3, 59, 50));
    // Still the evening of the 26th for everyone who is awake.
    expect(find.text('Saturday 26 December'), findsOneWidget);
    expect(await me.logged(), [
      ('00:30', 'Mood, 2 of 5'),
      ('23:50', 'Water, 250 ml'),
    ]);

    await me.wait(const Duration(seconds: 15));
    expect(find.text('Sunday 27 December'), findsOneWidget);
    expect(me.tileSays('Water'), '0 ml');
    await me.log('Coffee');
    expect(await me.logged(), [('04:00', 'Coffee, 1 cup')]);
    await me.tap(find.byTooltip('Previous day'));
    expect((me.tileSays('Water'), me.tileSays('Mood')), ('250 ml', '2 of 5'));
  });

  testWidgets('the new day is there at once, not a minute late', (
    tester,
  ) async {
    final me = Journey(tester, at: DateTime(2026, 12, 27, 3, 59, 20));
    await me.open();
    expect(find.text('Saturday 26 December'), findsOneWidget);
    await tester.pump(DateTime(2026, 12, 27, 4, 0, 2).difference(me.now));
    await me.settle();
    expect(find.text('Sunday 27 December'), findsOneWidget);
  });

  testWidgets('a form that was opened before 04:00 saves to the day it is '
      'saved on, and says so', (tester) async {
    flyTo(inIndia);
    final me = Journey(tester, at: DateTime(2026, 12, 27, 3, 50));
    await me.open();
    await me.openTile('Meals');
    await me.type('What was it?', 'Toast');
    await me.waitUntil(DateTime(2026, 12, 27, 4, 10));
    await me.tap(button('Save'));
    expect(find.text('Meals, Toast added'), findsOneWidget);
    expect(find.text('Sunday 27 December'), findsOneWidget);
    expect(await me.logged(), [('04:10', 'Meals, Toast')]);
  });

  testWidgets('the night that loses an hour still ends at 04:00', (
    tester,
  ) async {
    flyTo(inBerlin);
    // At 02:00 it was 03:00.
    final me = Journey(tester, at: DateTime(2026, 3, 29, 1, 50));
    await me.open();
    await me.log('Water');
    await me.wait(const Duration(minutes: 20));
    await me.log('Mood', value: '3');
    expect(find.text('Saturday 28 March'), findsOneWidget);
    expect(await me.logged(), [
      ('03:10', 'Mood, 3 of 5'),
      ('01:50', 'Water, 250 ml'),
    ]);
    await me.waitUntil(DateTime(2026, 3, 29, 3, 59, 55));
    expect(find.text('Saturday 28 March'), findsOneWidget);
    await me.wait(const Duration(seconds: 10));
    expect(find.text('Sunday 29 March'), findsOneWidget);
    expect(await me.logged(), isEmpty);
  });

  testWidgets('the night with an hour twice keeps both in order', (
    tester,
  ) async {
    flyTo(inBerlin);
    final me = Journey(tester, at: DateTime(2026, 10, 25, 1, 30));
    await me.open();
    for (final mood in ['1', '2', '3']) {
      await me.wait(const Duration(minutes: 45));
      await me.log('Mood', value: mood);
    }
    // 02:15 in summer, then 03:00 which is 02:00 again, then 02:45.
    expect(await me.logged(), [
      ('02:45', 'Mood, 3 of 5'),
      ('02:00', 'Mood, 2 of 5'),
      ('02:15', 'Mood, 1 of 5'),
    ]);
    // Opened and saved without a change, each stays where it is.
    await me.tapText('Mood, 1 of 5');
    await me.type('Note', 'Before the clock changed');
    await me.tap(button('Save'));
    expect((await me.logged()).last, ('02:15', 'Mood, 1 of 5'));
    await me.waitUntil(DateTime(2026, 10, 25, 3, 59, 55));
    expect(find.text('Saturday 24 October'), findsOneWidget);
    await me.wait(const Duration(seconds: 10));
    expect(find.text('Sunday 25 October'), findsOneWidget);
  });

  testWidgets('a flight moves the day and the reminders, not what was logged', (
    tester,
  ) async {
    flyTo(inNewYork);
    final me = Journey(tester, at: DateTime(2026, 12, 26, 19));
    await me.open();
    await me.tab('Trackers');
    await me.tapText('Medicines');
    await me.tap(button('Add a medicine'));
    await me.type('Name', 'Atorvastatin');
    await me.type('Dose', '1 tablet');
    await me.tapText('Add a time');
    await me.pickTime('20:00');
    await me.tap(button('Save medicine'));
    await me.back();
    await me.tab('Today');
    await me.waitUntil(DateTime(2026, 12, 26, 20, 5));
    await me.tap(button('Taken'));
    await me.waitUntil(DateTime(2026, 12, 26, 23, 30));
    await me.log('Water');

    // Ten and a half hours ahead: Sunday, 10:00.
    await me.fly(inIndia);
    expect(find.text('Sunday 27 December'), findsOneWidget);
    expect(me.tileSays('Water'), '0 ml');
    await me.log('Coffee');
    expect(await me.logged(), [('10:00', 'Coffee, 1 cup')]);
    await me.tap(find.byTooltip('Previous day'));
    expect(await me.logged(), [('23:30', 'Water, 250 ml')]);
    await me.tapText('Back to today');

    // The next dose is at 20:00 here, and comes once.
    final before = me.reminders.came.length;
    await me.waitUntil(DateTime(2026, 12, 27, 19, 59));
    expect(me.reminders.came, hasLength(before));
    await me.waitUntil(DateTime(2026, 12, 27, 20, 1));
    expect(me.reminders.came, hasLength(before + 1));
    await me.tap(button('Taken'));

    // And home again, where it is still morning: the same day, with all of it.
    await me.fly(inNewYork);
    expect(me.wall.hour, 9);
    expect(find.text('Sunday 27 December'), findsOneWidget);
    expect(me.tileSays('Coffee'), '1 cup');
    // Taken for this day already, so not once more tonight.
    expect(find.text('1 of 1 taken today'), findsOneWidget);
    await me.waitUntil(DateTime(2026, 12, 27, 23));
    expect(me.reminders.came, hasLength(before + 1));
  });

  testWidgets(
    'a clock that moves to another zone under the open app is noticed '
    'within a minute',
    (tester) async {
      flyTo(inNewYork);
      final me = Journey(tester, at: DateTime(2026, 12, 26, 23, 30));
      await me.open();
      await me.log('Water');
      flyTo(inIndia);
      await me.wait(const Duration(minutes: 1));
      expect(find.text('Sunday 27 December'), findsOneWidget);
      await me.log('Coffee');
      expect(await me.logged(), [('10:01', 'Coffee, 1 cup')]);
    },
  );
}
