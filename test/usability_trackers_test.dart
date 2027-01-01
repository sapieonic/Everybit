import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'usability_helpers.dart';
import 'widget_helpers.dart';

// The trackers and their dialogs, looked at on every kind of phone. What is
// looked for is in `Inspector`.
void main() {
  setUpAll(loadFont);

  group('trackers', () {
    sweep([
      page('/trackers'),
      page('/tracker'),
      page('/tracker/water'),
      page('/tracker/meals'),
    ]);
  });

  group('questions about a tracker', () {
    Future<void> edit(World w, String name, String field, String text) async {
      await w.go('/tracker/${(await w.tracker(name)).id}');
      final f = find.widgetWithText(TextField, field);
      await w.reach(f);
      await w.tester.enterText(f, text);
      await w.tester.pumpAndSettle();
      await w.tap(button('Save tracker'));
    }

    sweep([
      (
        'the menu of a tracker',
        (w) async {
          await w.go('/trackers');
          await w.tap(find.byTooltip('Edit or delete Coffee'));
        },
      ),
      (
        'the question before a tracker goes for good',
        (w) async {
          await w.go('/trackers');
          await w.tap(find.byTooltip('Edit or bring back Smoke'));
          await w.tapText('Delete for good');
        },
      ),
      (
        'the icons',
        (w) async {
          await w.go('/tracker/water');
          await w.tap(find.byTooltip(RegExp('^Icon: ')));
        },
      ),
      (
        'a new usual with something wrong',
        (w) async {
          await w.go('/tracker/water');
          await w.tapText('New usual');
          await w.tap(button('Save'));
        },
      ),
      (
        'a new usual of words',
        (w) async {
          await w.go('/tracker/meals');
          await w.tapText('New usual');
        },
      ),
      ('another unit', (w) => edit(w, 'Coffee', 'Unit', 'ml')),
      ('no unit any more', (w) => edit(w, 'Coffee', 'Unit', '')),
      (
        'another type',
        (w) async {
          await w.go('/tracker/coffee');
          await w.tap(find.text('Words'));
          await w.tap(button('Save tracker'));
        },
      ),
      (
        'a type that some entries don’t fit',
        (w) async {
          await w.go('/tracker/meals');
          await w.tap(find.text('Rating 1 to 5'));
          await w.tap(button('Save tracker'));
        },
      ),
    ], on: tightSettings);
  });
}
