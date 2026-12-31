import 'package:flutter_test/flutter_test.dart';

import 'usability_helpers.dart';
import 'widget_helpers.dart';

// A week and a month on Today, looked at on every kind of phone. What is looked
// for is in `Inspector`.
void main() {
  setUpAll(loadFont);

  group('a week and a month', () {
    sweep([
      ('the week', (w) => w.tapText('Week')),
      (
        'the week before',
        (w) async {
          await w.tapText('Week');
          await w.tap(find.byTooltip('Previous week'));
        },
      ),
      ('the month', (w) => w.tapText('Month')),
      (
        'the month before',
        (w) async {
          await w.tapText('Month');
          await w.tap(find.byTooltip('Previous month'));
        },
      ),
    ]);
  });
}
