import 'package:flutter_test/flutter_test.dart';

import 'journey.dart';
import 'widget_helpers.dart';

/// Changes to a tracker that are asked about, refused or taken back, and how it
/// looks where it is used.
void main() {
  setUpAll(loadFont);

  group('a tracker', () {
    testWidgets('loses a usual, and has it back with Undo', (tester) async {
      final me = Journey(tester);
      await me.open();
      await me.tab('Trackers');
      await me.tapText('Coffee');
      await me.tapText('New usual');
      await me.type('Name', 'Pot');
      await me.type('Amount', '4');
      await me.tap(button('Save'));
      await me.tap(find.byTooltip('Remove Pot'));
      expect(find.text('Pot removed from usuals'), findsOneWidget);
      expect(find.byTooltip('Remove Pot'), findsNothing);
      await me.tapText('Undo');
      expect(find.byTooltip('Remove Pot'), findsOneWidget);
      await me.back();
      await me.openAdd();
      await me.tapText('Pot');
      await me.tapText('Close');
      await me.tab('Today');
      expect(me.tileSays('Coffee'), '4 cups');
    });

    testWidgets('says which of its usuals another type has no room for, and '
        'Cancel changes nothing', (tester) async {
      final me = Journey(tester);
      await me.open();
      await me.tab('Trackers');
      await me.tapText('Meals');
      for (final words in ['Lentil soup', '3']) {
        await me.tapText('New usual');
        await me.type('What was it?', words);
        await me.tap(button('Save'));
      }
      await me.tapText('Rating 1 to 5');
      await me.tap(button('Save tracker'));
      expect(
        find.text('This usual doesn’t fit any more and will go: Lentil soup.'),
        findsOneWidget,
      );
      await me.tap(find.text('Cancel').last);
      expect(me.path, startsWith('/tracker/'));
      await me.back();
      await me.tapText('Leave');
      expect(await me.repo.usuals(), hasLength(2));
      expect(find.text('Words'), findsOneWidget);
    });

    testWidgets('can lose its unit, which is asked first', (tester) async {
      final me = Journey(tester);
      await me.open();
      await me.log('Coffee', value: '3');
      await me.tab('Trackers');
      await me.tapText('Coffee');
      await me.type('Unit', '');
      await me.tap(button('Save tracker'));
      expect(find.textContaining('3 cups becomes 3, without'), findsOneWidget);
      await me.tap(find.text('Cancel').last);
      await me.settle();
      expect(find.text('Remove the unit?'), findsNothing);
      await me.tap(button('Save tracker'));
      await me.tap(button('Remove'));
      await me.tab('Today');
      expect(me.tileSays('Coffee'), '3');
      await me.tapText('Undo');
      expect(me.tileSays('Coffee'), '3 cups');
    });

    testWidgets('that changes its unit under an amount being typed says so', (
      tester,
    ) async {
      final me = Journey(tester);
      await me.open();
      await me.openTile('Coffee');
      await me.type('Amount', '300');
      for (final (unit, says) in [
        ('ml', 'You typed this when the unit was cup. Now it is ml.'),
        ('', 'You typed this when the unit was cup.'),
      ]) {
        await me.tap(find.byTooltip('Edit tracker'));
        await me.type('Unit', unit);
        await me.tap(button('Save tracker'));
        expect(find.text(says), findsOneWidget);
        expect(find.text('300'), findsOneWidget);
      }
    });

    testWidgets('that could not be moved goes back to its place', (
      tester,
    ) async {
      final me = Journey(tester);
      await me.open();
      await me.tab('Trackers');
      double top(String name) => tester.getTopLeft(find.text(name)).dy;
      await me.breakTable('trackers');
      await me.trackerMenu('Coffee', 'Move up');
      expect(find.textContaining('could not be saved'), findsOneWidget);
      expect(top('Coffee'), greaterThan(top('Water')));
      await me.mendTable('trackers');
      await me.trackerMenu('Coffee', 'Move up');
      expect(top('Coffee'), lessThan(top('Water')));
    });

    testWidgets('is offered when there is none left', (tester) async {
      final me = Journey(tester);
      await me.open();
      for (final name in ['Water', 'Coffee', 'Meals', 'Mood']) {
        await me.trackerMenu(name, 'Delete');
      }
      await me.wait(Journey.messageTime);
      await me.tab('Today');
      await me.tap(button('New tracker'));
      await me.type('Name', 'Tea');
      await me.tap(button('Save tracker'));
      expect(me.path, '/today');
      expect(me.tile('Tea'), findsOneWidget);
    });
  });

  testWidgets('a deleted entry shows its tags and note, to know it by', (
    tester,
  ) async {
    final me = Journey(tester);
    await me.open();
    await me.openTile('Meals');
    await me.type('What was it?', 'Lentil soup');
    await me.type('Note', 'At home');
    await me.type('Tags', 'dinner, warm');
    await me.tap(button('Save'));
    await me.tapText('Meals, Lentil soup');
    await me.tap(find.byTooltip('Delete entry'));
    await me.tapText('1 deleted entry');
    expect(find.text('dinner, warm · At home'), findsOneWidget);
    await me.tapText('Bring back');
    expect(await me.logged(), [('15:40', 'Meals, Lentil soup')]);
    await me.reach(find.text('dinner, warm · At home'));
  });
}
