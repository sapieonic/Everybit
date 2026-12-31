import 'package:everybit/domain/health.dart';
import 'package:everybit/domain/health_connection.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'journey.dart';
import 'widget_helpers.dart';

/// When a phone is slow, people tap again. The second tap then comes in before
/// the screen shows anything of the first one. It must not do the same again, and
/// not close the screen that lies under the one it was meant for.
void main() {
  setUpAll(loadFont);

  Future<void> tapTwice(Journey me, Finder f, {required String endsOn}) async {
    await me.tapTwiceAtOnce(f);
    expect(me.tester.takeException(), isNull, reason: 'after $f');
    expect(me.path, endsOn, reason: 'after $f');
  }

  testWidgets('an entry is logged once, changed once and deleted once', (
    tester,
  ) async {
    final me = Journey(tester);
    await me.open();
    await me.openTile('Water');
    await tapTwice(me, button('Save'), endsOn: '/today');
    expect(await me.logged(), [('15:40', 'Water, 250 ml')]);

    await me.tapText('Water, 250 ml');
    await me.type('Amount', '300');
    await tapTwice(me, button('Save'), endsOn: '/today');
    expect(await me.logged(), [('15:40', 'Water, 300 ml')]);
    // One Undo takes back all of it.
    await me.tapText('Undo');
    expect(await me.logged(), [('15:40', 'Water, 250 ml')]);

    await me.tapText('Water, 250 ml');
    await tapTwice(me, find.byTooltip('Delete entry'), endsOn: '/today');
    expect(await me.logged(), isEmpty);
    await me.tapText('Undo');
    expect(await me.logged(), [('15:40', 'Water, 250 ml')]);
  });

  testWidgets('Done on the keyboard logs one entry too', (tester) async {
    final me = Journey(tester);
    await me.open();
    await me.openTile('Water');
    await tester.showKeyboard(field('Amount'));
    await me.pressDoneTwiceAtOnce();
    expect(tester.takeException(), isNull);
    expect(me.path, '/today');
    expect(await me.logged(), [('15:40', 'Water, 250 ml')]);
  });

  testWidgets('a tracker is made once, and only that one is deleted', (
    tester,
  ) async {
    final me = Journey(tester);
    await me.open();
    await me.tab('Trackers');
    await me.tapText('New tracker');
    await me.type('Name', 'Tea');
    await tapTwice(me, button('Save tracker'), endsOn: '/trackers');
    expect(find.text('Tea'), findsOneWidget);

    await me.tapText('Tea');
    await me.tapText('New usual');
    await me.type('Amount', '2');
    await me.tapTwiceAtOnce(button('Save'));
    expect(tester.takeException(), isNull);
    expect(me.path, startsWith('/tracker/'));
    expect(find.textContaining('already have a usual'), findsNothing);
    expect(await me.repo.usuals(), hasLength(1));

    await tapTwice(me, find.text('Delete tracker'), endsOn: '/trackers');
    expect(find.text('Tea'), findsNothing);
    expect(find.text('Mood'), findsOneWidget);
  });

  testWidgets('a tracker and a usual are changed once', (tester) async {
    final me = Journey(tester);
    await me.open();
    await me.tab('Trackers');
    await me.tapText('Water');
    await me.type('Name', 'Still water');
    await tapTwice(me, button('Save tracker'), endsOn: '/trackers');
    expect(find.text('Still water'), findsOneWidget);

    await me.tapText('Still water');
    final form = me.path;
    await me.tapText('New usual');
    await me.type('Amount', '500');
    await me.tap(button('Save'));
    await me.tap(find.text('500 ml').first);
    await me.type('Amount', '750');
    await tapTwice(me, button('Save'), endsOn: form);
    expect((await me.repo.usuals()).single.number, 750);
  });

  testWidgets('a form opens once, so none is left below the one you save', (
    tester,
  ) async {
    final me = Journey(tester);
    await me.open();
    await me.tapTwiceAtOnce(
      find.descendant(of: me.tile('Water'), matching: find.text('Water')),
    );
    expect(me.path, startsWith('/log/'));
    await me.tap(button('Save'));
    expect(me.path, '/today');
    expect(await me.logged(), [('15:40', 'Water, 250 ml')]);
    // And again, once it is closed.
    await me.openTile('Water');
    expect(me.path, startsWith('/log/'));
  });

  testWidgets('another app’s data is chosen once', (tester) async {
    final me = Journey(tester);
    SourceRecord walk(String app, int hour) => SourceRecord(
      app: app,
      id: '$app $hour',
      kind: HealthKind.steps,
      start: DateTime(2026, 12, 26, hour),
      end: DateTime(2026, 12, 26, hour, 40),
      number: 1200,
    );
    me.health
      ..granted = {...HealthKind.values}
      ..put(walk(googleHealthApp, 9))
      ..put(walk('com.google.android.apps.fitness', 11));
    await me.open();
    await me.tapText('Connect your Fitbit to see sleep, steps and heart rate');
    await me.tap(button('Continue to Health Connect'));
    await me.tab('Data');
    await me.tapText('Use another app’s data');
    await me.tap(find.text('Google Fit'));
    await tapTwice(me, button('Use this app'), endsOn: '/data');
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.text('From Google Fit'), findsOneWidget);
  });

  testWidgets('a medicine is added, stopped, started and deleted once', (
    tester,
  ) async {
    final me = Journey(tester);
    await me.open();
    await me.tab('Trackers');
    await me.tapText('Medicines');
    await me.tap(button('Add a medicine'));
    await me.type('Name', 'Ibuprofen');
    await me.type('Dose', '1 tablet');
    await me.tapText('Only when needed');
    await tapTwice(me, button('Save medicine'), endsOn: '/medicines');
    // Once under "When needed" and once under "Your medicines".
    expect(find.text('Log one now'), findsOneWidget);

    for (final (button, says) in const [
      ('Stop this medicine', 'Ibuprofen stopped. Its history is kept.'),
      ('Start again', 'Ibuprofen started again'),
      ('Delete', 'Ibuprofen deleted'),
    ]) {
      await me.tap(find.text('Ibuprofen').last);
      await tapTwice(me, find.text(button), endsOn: '/medicines');
      expect(find.text(says), findsOneWidget);
    }
    expect(find.text('Ibuprofen'), findsNothing);
  });

  testWidgets('both halves of a blood pressure are made once', (tester) async {
    final me = Journey(tester);
    await me.open();
    await me.tab('Trackers');
    await me.tapText('New tracker');
    await me.type('Name', 'Blood pressure');
    await tapTwice(
      me,
      find.widgetWithText(FilledButton, 'Make two trackers'),
      endsOn: '/trackers',
    );
    expect(find.text('Blood pressure, upper'), findsOneWidget);
    expect(find.text('Blood pressure, lower'), findsOneWidget);
  });

  testWidgets('Fitbit is connected once', (tester) async {
    final me = Journey(tester);
    me.health.granted = {};
    await me.open();
    await me.tapText('Connect your Fitbit to see sleep, steps and heart rate');
    await tapTwice(me, button('Continue to Health Connect'), endsOn: '/today');
    expect(me.health.asked, hasLength(1));
  });

  testWidgets('a backup is opened once', (tester) async {
    final me = Journey(tester);
    await me.open();
    await me.tab('Data');
    await me.tap(button('Back up'));
    await me.type('Password', 'long enough');
    await me.type('Password again', 'long enough');
    await tester.tap(button('Continue'));
    await me.untilThere(find.text('Backup saved'));

    await me.tapTwiceAtOnce(find.text('Restore a backup'));
    expect(find.text('Open the backup'), findsOneWidget);
    await me.tapText('Cancel');
    expect(find.text('Open the backup'), findsNothing);
  });
}
