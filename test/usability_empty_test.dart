import 'package:flutter_test/flutter_test.dart';

import 'usability_helpers.dart';
import 'widget_helpers.dart';

// Every screen as it is on the first day, with nothing logged. What is looked
// for is in `Inspector`.
void main() {
  setUpAll(loadFont);

  group('screens without anything in them', () {
    sweep([
      page('/today'),
      ('the week', (w) => w.tapText('Week')),
      ('the month', (w) => w.tapText('Month')),
      page('/trends'),
      page('/trackers'),
      page('/data'),
      page('/add'),
      page('/sleep/2026-12-26'),
      page('/score'),
      page('/explain'),
      page('/evening'),
      page('/medicines'),
      page('/open-doses'),
    ], contents: Contents.empty);
  });
}
