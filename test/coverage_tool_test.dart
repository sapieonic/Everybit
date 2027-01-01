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

  test('it passes from the lowest percent on, and says what is missing', () {
    (bool, String) run(double lowest, List<String> reports) {
      final said = <String>[];
      final passed = check(
        lowest: lowest,
        reports: reports,
        app: ['lib/a.dart', 'lib/unseen.dart', 'lib/data/database.g.dart'],
        say: said.add,
      );
      return (passed, said.join('\n'));
    }

    const half = 'SF:lib/a.dart\nDA:1,0\nDA:2,3\nend_of_record\n';
    final (passed, said) = run(50, [half]);
    expect(passed, isTrue);
    expect(said, contains('  lib/a.dart: 1\n'));
    expect(said, contains('not counted: lib/unseen.dart\n'));
    expect(said, contains('Tests run 50.00% of the lines.'));
    expect(run(50.01, [half]).$1, isFalse);
    expect(run(0, ['']).$1, isFalse);
  });
}
