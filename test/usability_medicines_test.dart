import 'package:flutter_test/flutter_test.dart';

import 'usability_helpers.dart';
import 'widget_helpers.dart';

// Medicines and their forms, looked at on every kind of phone. What is looked
// for is in `Inspector`.
void main() {
  setUpAll(loadFont);

  Future<void> medicine(World w, String name) async {
    final all = await w.medicines.medicines();
    await w.go('/medicine/${all.firstWhere((m) => m.name == name).id}');
  }

  group('medicines', () {
    sweep([
      page('/medicines'),
      (
        'medicines yesterday',
        (w) async {
          await w.go('/medicines');
          await w.tap(find.byTooltip('Previous day'));
        },
      ),
      page('/open-doses'),
      page('/medicine'),
      (
        'a medicine with something wrong',
        (w) async {
          await w.go('/medicine');
          await w.tap(button('Save medicine'));
        },
      ),
      ('a medicine at set times', (w) => medicine(w, 'Iron')),
      ('a medicine when needed', (w) => medicine(w, 'Ibuprofen')),
    ]);
  });

  group('medicines whose reminders don’t come', () {
    sweep(
      [page('/medicines'), ('a medicine', (w) => medicine(w, 'Iron'))],
      on: tightSettings,
      before: (w) async => w.phone.allowed = false,
    );
  });
}
