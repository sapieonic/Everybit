import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'usability_helpers.dart';
import 'widget_helpers.dart';

// What the app asks about a dose or a medicine, looked at where there is the
// least room. What is looked for is in `Inspector`.
void main() {
  setUpAll(loadFont);

  Future<void> medicine(World w, String name) async {
    final all = await w.medicines.medicines();
    await w.go('/medicine/${all.firstWhere((m) => m.name == name).id}');
  }

  Finder saying(String label) => find.bySemanticsLabel(RegExp(label));

  group('questions about a dose', () {
    sweep([
      (
        'changing a dose',
        (w) async {
          await w.go('/medicines');
          await w.tap(saying('Change Iron'));
        },
      ),
      (
        'when you took it',
        (w) async {
          await w.go('/medicines');
          await w.tap(saying('Change Iron'));
          await w.tapText('Change the time');
        },
      ),
      (
        'a dose long before its time',
        (w) async {
          await w.go('/medicines');
          await w.tap(saying('Mark Iron, 9:00 PM|Mark Iron, 21:00'));
        },
      ),
      (
        'another one when needed',
        (w) async {
          await w.go('/medicines');
          await w.tap(saying('Log one Ibuprofen now'));
          if (find.byType(AlertDialog).evaluate().isEmpty) {
            await w.tap(saying('Log one Ibuprofen now'));
          }
        },
      ),
      (
        'changing one when needed',
        (w) async {
          await w.go('/medicines');
          await w.tap(saying('Change Ibuprofen').first);
        },
      ),
      (
        'the last day',
        (w) async {
          await w.go('/medicine');
          await w.tap(find.text('Add a last day'));
        },
      ),
      (
        'whether the dose was wrong from the start',
        (w) async {
          await medicine(w, 'Iron');
          await w.tester.enterText(
            find.widgetWithText(TextField, 'Dose'),
            '2 tablets',
          );
          await w.tap(button('Save medicine'));
        },
      ),
    ], on: tightSettings);
  });
}
