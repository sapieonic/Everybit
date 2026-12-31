import 'package:everybit/platform/reminders.dart' show skipButton, takenButton;
import 'package:everybit/ui/medicines_screen.dart';
import 'package:flutter_test/flutter_test.dart';

import 'journey.dart';
import 'widget_helpers.dart';

/// Medicines from the first dose to the last. Today, Medicines and the
/// reminders on the phone always have to agree.
void main() {
  setUpAll(loadFont);

  /// When the phone will remind, and what it will say then.
  List<String> plan(Journey me) =>
      [for (final a in me.reminders.alarms.values) a.reminder.text]..sort();

  List<String> onPhone(Journey me) => [
    for (final r in me.reminders.screen.values) r.text,
  ];

  testWidgets('a course of three days, answered in every way there is', (
    tester,
  ) async {
    final me = Journey(tester, at: DateTime(2026, 12, 24, 7));
    await me.open();
    await me.tab('Trackers');
    await me.tapText('Medicines');
    await me.tap(button('Add a medicine'));
    await me.type('Name', 'Amoxicillin');
    await me.type('Dose', '1 capsule');
    for (final time in ['08:00', '20:00']) {
      await me.tapText('Add a time');
      await me.pickTime(time);
    }
    await me.tapText('Add a last day');
    await me.pickDay(26);
    expect(find.text('That makes 6 doses in all.'), findsOneWidget);
    await me.tap(button('Save medicine'));
    expect(plan(me), hasLength(6));
    await me.back();

    // Taken, from the reminder itself, with the app open behind it.
    await me.tab('Today');
    await me.waitUntil(DateTime(2026, 12, 24, 8, 2));
    expect(onPhone(me), ['Due Thursday at 08:00. 1 capsule']);
    await me.answerReminder(me.reminders.screen.values.single, takenButton);
    expect(onPhone(me), isEmpty);
    expect(find.text('1 of 2 taken today'), findsOneWidget);
    expect(find.textContaining('Next is Amoxicillin at 20:00'), findsOne);

    // A tap on the next one opens Medicines. Skip was a slip, so Undo.
    await me.waitUntil(DateTime(2026, 12, 24, 20, 1));
    me.reminders.tapped.add(me.reminders.screen.values.single);
    await me.settle();
    expect(me.path, '/medicines');
    await me.tapText('Skip');
    expect(find.text('Skipped'), findsOneWidget);
    expect(onPhone(me), isEmpty);
    await me.tapText('Undo');
    expect(find.text('Not marked yet'), findsOneWidget);
    await me.tap(button('Taken'));
    expect(find.text('2 of 2 taken today'), findsOneWidget);
    expect(find.text('Taken at 20:01'), findsOneWidget);
    await me.back();

    // The dose is changed while one of today's is still open.
    await me.waitUntil(DateTime(2026, 12, 25, 8, 5));
    expect(find.text('0 of 2 taken today'), findsOneWidget);
    await me.tap(button('Taken'));
    await me.tap(find.byType(MedicinesTile));
    await me.tap(find.text('Amoxicillin').last);
    await me.type('Dose', '2 capsules');
    await me.tap(button('Save medicine'));
    await me.tapText('No, it changes now');
    expect(plan(me), [
      'Due Friday at 20:00. 1 capsule',
      'Due Saturday at 08:00. 2 capsules',
      'Due Saturday at 20:00. 2 capsules',
    ]);
    await me.waitUntil(DateTime(2026, 12, 25, 20));
    expect(onPhone(me), ['Due Friday at 20:00. 1 capsule']);
    await me.answerReminder(me.reminders.screen.values.single, skipButton);
    expect(find.text('Skipped'), findsOneWidget);

    // The last day: one taken before it was due, and one never answered.
    await me.waitUntil(DateTime(2026, 12, 26, 7, 30));
    await me.tap(button('Taken').first);
    expect(find.text('Taken at 07:30'), findsOneWidget);
    await me.waitUntil(DateTime(2026, 12, 26, 8, 1));
    expect(onPhone(me), isEmpty, reason: 'It was taken already.');
    await me.waitUntil(DateTime(2026, 12, 27, 9));

    // Over: 4 of 6 taken, 1 skipped, 1 open, and nothing more to come.
    expect(find.text('Nothing due today'), findsOneWidget);
    expect(find.text('Finished'), findsOneWidget);
    expect(find.text('4 of 6 doses taken'), findsOneWidget);
    expect(find.text('66%'), findsOneWidget);
    expect([...plan(me), ...onPhone(me)], isEmpty);

    // The open one can still be marked on its own day, and not a day off.
    await me.back();
    await me.tap(find.byTooltip('Previous day'));
    expect(find.text('Saturday 26 December'), findsOneWidget);
    await me.tap(find.byType(MedicinesTile));
    await me.tap(find.textContaining('1 not marked'));
    await me.tapText('Skip');
    await me.back();
    expect(find.text('4 of 6 doses taken'), findsOneWidget);
    expect(find.textContaining('2 skipped'), findsOneWidget);
    expect(find.textContaining('not marked'), findsNothing);
  });

  testWidgets('one for when it is needed never reminds, and its doses can be '
      'moved, removed and brought back', (tester) async {
    final me = Journey(tester, at: DateTime(2026, 12, 25, 23));
    await me.open();
    await me.tab('Trackers');
    await me.tapText('Medicines');
    await me.tap(button('Add a medicine'));
    await me.type('Name', 'Ibuprofen');
    await me.type('Dose', '1 tablet');
    await me.tapText('Only when needed');
    await me.tap(button('Save medicine'));
    expect(me.reminders.alarms, isEmpty);
    expect(find.text('None logged yet'), findsOneWidget);

    await me.tapText('Log one now');
    expect(find.text('Last taken today at 23:00'), findsOneWidget);
    // Past midnight it is still the same day, until 04:00.
    await me.waitUntil(DateTime(2026, 12, 26, 1));
    expect(find.text('Taken at 23:00'), findsOneWidget);
    await me.waitUntil(DateTime(2026, 12, 26, 9));
    expect(find.text('Taken at 23:00'), findsNothing);
    expect(find.text('Last taken yesterday at 23:00'), findsOneWidget);

    await me.tapText('Log one now');
    await me.tapText('Change');
    await me.tapText('Change the time');
    await me.tapText('09:00');
    await me.pickTime('08:15');
    await me.tap(button('Save'));
    expect(find.text('Taken at 08:15'), findsOneWidget);
    expect(find.text('Last taken today at 08:15'), findsOneWidget);
    await me.tapText('Change');
    await me.tapText('Remove this dose');
    expect(find.text('Last taken yesterday at 23:00'), findsOneWidget);
    await me.tapText('Undo');
    expect(find.text('Last taken today at 08:15'), findsOneWidget);
    // It was never due, so it is not a part of what was or wasn't taken.
    expect(find.text('No doses were due yet'), findsOneWidget);
  });
}
