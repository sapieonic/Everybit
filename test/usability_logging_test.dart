import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'usability_helpers.dart';
import 'widget_helpers.dart';

// What you log with, looked at on every kind of phone. What is looked for is in
// `Inspector`.
void main() {
  setUpAll(loadFont);

  group('Today and the forms to log', () {
    sweep([
      page('/today'),
      ('yesterday', (w) async => w.tap(find.byTooltip('Previous day'))),
      page('/add'),
      page('/log/water'),
      page('/log/coffee'),
      page('/log/meals'),
      page('/log/mood'),
      page('/log/ate_out'),
      (
        'a form with something wrong',
        (w) async {
          await w.go('/log/${(await w.tracker('Weight')).id}');
          await w.tap(button('Save'));
        },
      ),
      (
        'an entry',
        (w) async {
          final entries = await w.repo.entriesOn(World.today);
          final water = entries.firstWhere((e) => e.trackerId == 'water');
          await w.go('/entry/${water.id}');
        },
      ),
    ]);
  });

  group('questions while you log', () {
    sweep([
      ('the calendar', (w) async => w.tap(w.date)),
      (
        'deleted entries',
        (w) async => w.tap(find.textContaining('deleted entries')),
      ),
      (
        'the calendar of a form',
        (w) async {
          await w.go('/log/mood');
          await w.tap(find.byTooltip('Change the day'));
        },
      ),
      (
        'the clock of a form',
        (w) async {
          await w.go('/log/mood');
          await w.tap(find.byTooltip('Change the time'));
        },
      ),
      (
        'leaving what you typed',
        (w) async {
          await w.go('/log/water');
          await w.tester.enterText(find.byType(TextField).first, '12');
          await w.back();
        },
      ),
    ], on: tightSettings);
  });
}
