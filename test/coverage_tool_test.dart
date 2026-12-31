import 'package:flutter_test/flutter_test.dart';

import '../tool/check_coverage.dart';

void main() {
  test('a line counts as run when any part of the split tests ran it', () {
    final files = mergeCoverage([
      'SF:lib/a.dart\nDA:1,0\nDA:2,3\nDA:3,0\nend_of_record\n',
      'SF:lib/a.dart\r\nDA:1,1\r\nDA:2,0\r\nDA:3,0\r\nend_of_record\r\n',
    ]);
    expect(files, {
      'lib/a.dart': {1: 1, 2: 3, 3: 0},
    });
    expect(percentRun(files.values), closeTo(66.67, .01));
  });

  test('code that a tool wrote doesn’t count', () {
    final files = mergeCoverage([
      'SF:lib/data/database.g.dart\nDA:1,0\nend_of_record\n'
          'SF:lib/b.dart\nDA:1,1\nend_of_record\n',
    ]);
    expect(files.keys, ['lib/b.dart']);
    expect(percentRun(files.values), 100);
  });

  test('an empty report is no full coverage', () {
    expect(percentRun(mergeCoverage(['']).values), isNull);
  });
}
