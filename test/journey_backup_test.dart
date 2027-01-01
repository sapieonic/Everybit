import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'journey.dart';
import 'widget_helpers.dart';

/// A backup, and what it does to a phone that is already in use. What a new,
/// empty phone gets back is in new_phone_test.dart.
void main() {
  setUpAll(loadFont);

  Future<void> addMedicine(Journey me, String name, String time) async {
    await me.tab('Trackers');
    await me.tapText('Medicines');
    await me.tap(button('Add a medicine'));
    await me.type('Name', name);
    await me.type('Dose', '1 tablet');
    await me.tapText('Add a time');
    await me.pickTime(time);
    await me.tap(button('Save medicine'));
    await me.back();
  }

  Set<String> reminded(Journey me) => {
    for (final a in me.reminders.alarms.values) a.name,
  };

  testWidgets('restoring replaces all of the phone it is restored on, once the '
      'right password is there and you are sure', (tester) async {
    final me = Journey(tester);
    await me.open();
    await me.log('Water', value: '750');
    await me.log('Meals', value: 'Lentil soup', note: 'At home');
    await me.log('Mood', value: '4');
    await addMedicine(me, 'Iron', '20:00');
    await me.trackerMenu('Mood', 'Delete');
    await me.tapText('Evening reminder');
    await me.tapText('Remind me to log');
    await me.tap(find.widgetWithText(CheckboxListTile, 'Coffee'));
    await me.back();
    await me.tab('Data');
    await me.tap(button('Back up'));
    await me.type('Password', 'long enough');
    await me.type('Password again', 'long enough');
    await tester.tap(button('Continue'));
    await me.untilThere(find.text('Backup saved'));

    // The other phone has a life of its own: another medicine, an entry, and a
    // change to it that was never saved.
    await me.wait(const Duration(hours: 1));
    me.newPhone();
    await me.open();
    await me.log('Coffee', value: '3');
    await addMedicine(me, 'Zinc', '18:00');
    expect(reminded(me), {'Zinc'});
    await me.tab('Today');
    await me.tapText('Coffee, 3 cups');
    await me.type('Amount', '5');
    await me.closedByAndroid();
    await me.open();
    expect(find.text('Unfinished: Coffee'), findsOneWidget);

    Future<void> openBackup(String password) async {
      await me.tapText('Restore a backup');
      await tester.enterText(find.byType(TextField), password);
      await tester.tap(button('Open'));
    }

    await me.tab('Data');
    await openBackup('long enuogh');
    await me.untilThere(find.textContaining('password doesn’t open this'));
    await me.tapText('Cancel');
    await openBackup('long enough');
    await me.untilThere(find.text('Replace it all?'));
    // Not sure after all: nothing has changed.
    await me.tapText('Cancel');
    await me.tab('Today');
    expect(me.tileSays('Coffee'), '3 cups');
    expect(reminded(me), {'Zinc'});

    await me.tab('Data');
    await openBackup('long enough');
    await me.untilThere(find.text('Replace it all?'));
    await me.tap(button('Replace'));
    await me.untilThere(find.text('Restored 3 entries and 1 medicine'));
    await me.wait(Journey.messageTime);

    // Today, with the deleted tracker still away.
    await me.tab('Today');
    expect(me.tileSays('Water'), '750 ml');
    expect(me.tileSays('Coffee'), '0 cups');
    expect(me.tile('Mood'), findsNothing);
    expect(find.textContaining('Unfinished'), findsNothing);
    expect(await me.logged(), [
      ('15:40', 'Mood, 4 of 5'),
      ('15:40', 'Meals, Lentil soup'),
      ('15:40', 'Water, 750 ml'),
    ]);
    await me.tapText('Week');
    await me.reach(find.text('3 things logged on 1 day so far'));
    await me.tab('Trackers');
    expect(find.text('Deleted'), findsOneWidget);
    await me.tapText('Medicines');
    expect(find.text('Zinc'), findsNothing);
    expect(find.text('Iron'), findsWidgets);
    await me.back();
    await me.tapText('Evening reminder');
    expect(find.text('Next: today at 21:00'), findsOneWidget);
    await me.back();
    // Only what was in the backup reminds from now on.
    expect(reminded(me), {'Iron'});
    await me.waitUntil(DateTime(2026, 12, 26, 21, 1));
    expect([for (final (_, r) in me.reminders.came) r.name], ['Iron']);
    expect(me.evenings.came, hasLength(1));
  });
}
