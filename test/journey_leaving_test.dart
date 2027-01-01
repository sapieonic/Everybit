import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'journey.dart';
import 'widget_helpers.dart';

/// Leaving with something half done: by Back, for another app, or because
/// saving doesn't work. Nothing that was typed may go without asking.
void main() {
  setUpAll(loadFont);

  String typedIn(WidgetTester tester, String label) =>
      tester.widget<TextField>(field(label)).controller!.text;

  testWidgets('what was typed outlives the app for a day, and no longer', (
    tester,
  ) async {
    final me = Journey(tester);
    await me.open();
    await me.openTile('Meals');
    await me.type('What was it?', 'Lentil soup');
    await me.type('Note', 'At home');

    // Only for a moment: it is just still there, and nothing is unfinished.
    await me.leave();
    await me.comeBack();
    expect(typedIn(tester, 'What was it?'), 'Lentil soup');

    await me.closedByAndroid();
    await me.wait(const Duration(hours: 23));
    await me.open();
    // Another day by now, but it was eaten when it was written.
    await me.tapText('Unfinished: Meals');
    expect(typedIn(tester, 'What was it?'), 'Lentil soup');
    expect(typedIn(tester, 'Note'), 'At home');
    await me.tap(button('Save'));
    expect(find.text('Meals, Lentil soup added to yesterday'), findsOne);
    expect(find.textContaining('Unfinished'), findsNothing);
    await me.tap(find.byTooltip('Previous day'));
    expect(await me.logged(), [('15:40', 'Meals, Lentil soup')]);

    await me.tapText('Back to today');
    await me.openTile('Meals');
    await me.type('What was it?', 'Toast');
    await me.closedByAndroid();
    await me.wait(const Duration(hours: 25));
    await me.open();
    expect(find.textContaining('Unfinished'), findsNothing);
    await me.openTile('Meals');
    expect(typedIn(tester, 'What was it?'), '');
  });

  testWidgets('a draft of a tracker that is deleted waits until it is back', (
    tester,
  ) async {
    final me = Journey(tester);
    await me.open();
    await me.log('Coffee');
    await me.openTile('Coffee');
    await me.type('Amount', '3');
    await me.closedByAndroid();
    await me.open();
    expect(find.text('Unfinished: Coffee'), findsOneWidget);

    await me.trackerMenu('Coffee', 'Delete');
    await me.tab('Today');
    expect(find.text('Unfinished: Coffee'), findsNothing);
    await me.trackerMenu('Coffee', 'Bring back');
    await me.tab('Today');
    await me.tapText('Unfinished: Coffee');
    expect(typedIn(tester, 'Amount'), '3');
    await me.tap(button('Save'));
    expect(me.tileSays('Coffee'), '4 cups');
  });

  group('when the phone cannot save', () {
    // What to break, where to type, and how it shows once it has worked.
    testWidgets('an entry says so, keeps every word, and saves the next time', (
      tester,
    ) async {
      final me = Journey(tester);
      await me.open();
      await me.openTile('Meals');
      await me.type('What was it?', 'Lentil soup');
      await me.type('Note', 'At home');
      await me.type('Tags', 'dinner');
      await me.breakTable('entries');
      await me.tap(button('Save'));
      expect(
        find.text('That could not be saved. Please try again.'),
        findsOneWidget,
      );
      expect(me.path, startsWith('/log/'));
      expect(
        [
          for (final f in ['What was it?', 'Note', 'Tags']) typedIn(tester, f),
        ],
        ['Lentil soup', 'At home', 'dinner'],
      );

      await me.mendTable('entries');
      await me.tap(button('Save'));
      expect(await me.logged(), [('15:40', 'Meals, Lentil soup')]);

      // Deleting is no different: the entry is still there, and says so.
      await me.tapText('Meals, Lentil soup');
      await me.breakTable('entries');
      await me.tap(find.byTooltip('Delete entry'));
      expect(find.textContaining('could not be saved'), findsOneWidget);
      expect(typedIn(tester, 'Note'), 'At home');
      await me.back();
      expect(await me.logged(), [('15:40', 'Meals, Lentil soup')]);
      // And so is a plus on a tile.
      await me.tap(find.byTooltip('Log 250 ml of Water'));
      expect(find.textContaining('could not be saved'), findsOneWidget);
      expect(me.tileSays('Water'), '0 ml');
    });

    testWidgets('Undo says so too, and what it was for stays', (tester) async {
      final me = Journey(tester);
      await me.open();
      await me.tap(find.byTooltip('Log 250 ml of Water'));
      await me.breakTable('entries');
      await me.tapText('Undo');
      expect(find.text('That could not be undone.'), findsOneWidget);
      expect(me.tileSays('Water'), '250 ml');
    });

    testWidgets('a tracker and a medicine keep their forms', (tester) async {
      final me = Journey(tester);
      await me.open();
      await me.tab('Trackers');
      await me.tapText('New tracker');
      await me.type('Name', 'Tea');
      await me.type('Unit', 'glass');
      await me.breakTable('trackers');
      await me.tap(button('Save tracker'));
      expect(find.textContaining('could not be saved'), findsOneWidget);
      expect(
        (typedIn(tester, 'Name'), typedIn(tester, 'Unit')),
        ('Tea', 'glass'),
      );
      await me.mendTable('trackers');
      await me.tap(button('Save tracker'));
      expect(me.path, '/trackers');
      expect(find.text('Amount in glasses'), findsOneWidget);

      await me.breakTable('trackers');
      await me.trackerMenu('Tea', 'Delete');
      expect(find.textContaining('could not be saved'), findsOneWidget);
      expect(find.text('Tea'), findsOneWidget);

      await me.tapText('Medicines');
      await me.tap(button('Add a medicine'));
      await me.type('Name', 'Ibuprofen');
      await me.type('Dose', '1 tablet');
      await me.tapText('Only when needed');
      await me.breakTable('medicines');
      await me.tap(button('Save medicine'));
      expect(find.textContaining('could not be saved'), findsOneWidget);
      expect(
        (typedIn(tester, 'Name'), typedIn(tester, 'Dose')),
        ('Ibuprofen', '1 tablet'),
      );
      await me.mendTable('medicines');
      await me.tap(button('Save medicine'));

      await me.breakTable('doses');
      await me.tapText('Log one now');
      expect(find.textContaining('could not be saved'), findsOneWidget);
      expect(find.text('None logged yet'), findsOneWidget);
    });
  });

  testWidgets("the phone's Back closes one thing at a time, and asks before it "
      'drops what was typed', (tester) async {
    final me = Journey(tester);
    await me.open();
    await me.tab('Trackers');
    await me.tapText('Water');
    await me.type('Name', 'Tap water');
    expect(await me.back(), isTrue);
    expect(find.text('Leave without saving?'), findsOneWidget);
    // Back again only closes the question.
    expect(await me.back(), isTrue);
    expect(me.path, startsWith('/tracker/'));
    expect(typedIn(tester, 'Name'), 'Tap water');
    await me.back();
    await me.tapText('Leave');
    expect(me.path, '/trackers');
    expect(find.text('Tap water'), findsNothing);

    // From another tab it goes to Today, from the week to a single day, and
    // only then out of the app.
    expect(await me.back(), isTrue);
    expect(me.path, '/today');
    await me.tapText('Week');
    expect(await me.back(), isTrue);
    expect(find.text('Saturday 26 December'), findsOneWidget);
    expect(await me.back(), isFalse);
  });
}
