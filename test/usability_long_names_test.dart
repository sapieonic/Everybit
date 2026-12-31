import 'package:flutter_test/flutter_test.dart';

import 'usability_helpers.dart';
import 'widget_helpers.dart';

// Names as long as they can be, with emoji and from right to left, in every
// place that shows one. What is looked for is in `Inspector`.
void main() {
  setUpAll(loadFont);

  Future<void> tracker(World w, String path) async =>
      w.go('$path/${(await w.tracker(longTracker)).id}');

  group('screens with long names', () {
    sweep(
      [
        page('/today'),
        ('the week', (w) => w.tapText('Week')),
        ('the month', (w) => w.tapText('Month')),
        page('/trends'),
        page('/trackers'),
        page('/add'),
        page('/evening'),
        page('/medicines'),
        page('/open-doses'),
        ('a form to log', (w) => tracker(w, '/log')),
        ('the form of a tracker', (w) => tracker(w, '/tracker')),
        (
          'the form of a medicine',
          (w) async {
            final all = await w.medicines.medicines();
            final m = all.firstWhere((m) => m.name == rtlMedicine);
            await w.go('/medicine/${m.id}');
          },
        ),
        (
          'changing a usual',
          (w) async {
            await tracker(w, '/tracker');
            await w.tapText('Usual $longTracker');
          },
        ),
      ],
      contents: Contents.longNames,
      on: tightSettings,
    );
  });
}
