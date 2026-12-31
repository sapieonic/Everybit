import 'dart:io';

/// How often each line of each file ran, read from `lcov.info` files. The test
/// run is split into parts, and a line counts once any part has run it.
Map<String, Map<int, int>> mergeCoverage(Iterable<String> reports) {
  final files = <String, Map<int, int>>{};
  for (final report in reports) {
    Map<int, int>? lines;
    for (final row in report.split('\n').map((r) => r.trim())) {
      if (row.startsWith('SF:')) {
        lines = files.putIfAbsent(
          row.substring(3).replaceAll(r'\', '/'),
          () => {},
        );
      } else if (row.startsWith('DA:')) {
        final [line, hits, ...] = row.substring(3).split(',');
        lines!.update(
          int.parse(line),
          (n) => n + int.parse(hits),
          ifAbsent: () => int.parse(hits),
        );
      }
    }
  }
  // Written by a tool, not by hand.
  return files..removeWhere((name, _) => name.endsWith('.g.dart'));
}

/// The share of lines that ran, in percent. Null when there are none at all, so
/// that an empty report never passes for a full one.
double? percentRun(Iterable<Map<int, int>> files) {
  var ran = 0, all = 0;
  for (final lines in files) {
    all += lines.length;
    ran += lines.values.where((hits) => hits > 0).length;
  }
  return all == 0 ? null : 100 * ran / all;
}

/// `dart run tool/check_coverage.dart <lowest percent> <lcov.info>...`
///
/// Lists the files with the most lines that no test runs, and fails when less
/// of the app is run than the lowest percent.
void main(List<String> args) {
  final lowest = args.isEmpty ? null : double.tryParse(args.first);
  if (lowest == null || args.length < 2) {
    stderr.writeln('Usage: check_coverage.dart <lowest percent> <lcov.info>…');
    exitCode = 64;
    return;
  }
  final passed = check(
    lowest: lowest,
    reports: args.skip(1).map((path) => File(path).readAsStringSync()),
    app: Directory('lib')
        .listSync(recursive: true)
        .map((f) => f.path.replaceAll(r'\', '/'))
        .where((path) => path.endsWith('.dart')),
    say: stdout.writeln,
  );
  if (!passed) exitCode = 1;
}

/// Whether the tests run enough of [app], the paths of all its files.
bool check({
  required double lowest,
  required Iterable<String> reports,
  required Iterable<String> app,
  required void Function(String line) say,
}) {
  final files = mergeCoverage(reports);
  final gaps = [
    for (final MapEntry(key: name, value: lines) in files.entries)
      (
        name: name,
        lines: [
          for (final MapEntry(:key, :value) in lines.entries)
            if (value == 0) key,
        ]..sort(),
      ),
  ]..sort((a, b) => b.lines.length - a.lines.length);
  say('Lines that no test runs:');
  for (final (:name, :lines) in gaps.take(15)) {
    if (lines.isEmpty) break;
    say(
      '  $name: ${lines.take(20).join(', ')}'
      '${lines.length > 20 ? ' and ${lines.length - 20} more' : ''}',
    );
  }
  // Flutter reports nothing about a file that no test loads, so its lines are
  // missing from the percentage. One that holds only constants has none.
  final unseen = [
    for (final name in app)
      if (!name.endsWith('.g.dart') && !files.containsKey(name)) name,
  ]..sort();
  if (unseen.isNotEmpty) {
    say('Not in the report, so not counted: ${unseen.join(', ')}');
  }
  final percent = percentRun(files.values);
  say(
    'Tests run ${percent?.toStringAsFixed(2) ?? 'none'}% of the lines. '
    'The lowest allowed is $lowest%.',
  );
  return percent != null && percent >= lowest;
}
