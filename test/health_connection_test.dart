import 'dart:math';

import 'package:everybit/domain/day.dart';
import 'package:everybit/domain/health.dart';
import 'package:everybit/domain/health_connection.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('the days still to be read are right after any order of reading', () {
    final first = LocalDay(2026, 12, 1);
    for (var seed = 0; seed < 200; seed++) {
      final random = Random(seed);
      var sync = KindSync(
        bookmark: 'b',
        first: first,
        at: DateTime.utc(2027, 1, 20),
      );
      final missing = <int>{};
      for (var step = 0; step < 30; step++) {
        // Now and then no day at all, or the wrong way round.
        final from = random.nextInt(40), until = from + random.nextInt(12) - 1;
        final days = {for (var d = from; d < until; d++) d};
        final (a, b) = (first.addDays(from), first.addDays(until));
        if (random.nextBool()) {
          sync = sync.missing(a, b);
          missing.addAll(days);
        } else if (until >= from) {
          sync = sync.filled(a, b);
          missing.removeAll(days);
        }
        final reason = 'seed $seed, step $step: ${sync.gaps}';
        // What is saved must say the same when it is read again.
        for (final s in [sync, KindSync.decode(sync.encode())]) {
          expect(
            [
              for (var d = 0; d < 55; d++)
                if (!s.isWhole(first.addDays(d))) d,
            ],
            missing.toList()..sort(),
            reason: reason,
          );
        }
        // Oldest first, and no day in two of them, or it would be read twice.
        for (var i = 0; i < sync.gaps.length; i++) {
          final g = sync.gaps[i];
          expect(g.from.compareTo(g.to), lessThanOrEqualTo(0), reason: reason);
          if (i > 0) {
            expect(
              sync.gaps[i - 1].to.compareTo(g.from),
              lessThan(0),
              reason: reason,
            );
          }
        }
      }
    }
  });

  test('the connection is the same after a restart', () {
    final at = DateTime.utc(2027, 1, 2, 3, 4, 5, 678);
    final saved = HealthConnection(
      app: 'com.ouraring.oura',
      supported: HealthKind.values.toSet(),
      granted: const {HealthKind.sleep, HealthKind.vo2max},
      history: HistoryAccess.on,
      seen: {'com.strava': at},
    );
    final again = HealthConnection.decode(saved.encode());
    expect(again.app, saved.app);
    expect(again.supported, saved.supported);
    expect(again.granted, saved.granted);
    expect(again.history, HistoryAccess.on);
    expect(again.seen, {'com.strava': at});
    expect(again.off, hasLength(HealthKind.values.length - 2));
  });

  test('an older record doesn’t make an app look less recent', () {
    final old = DateTime.utc(2027), late = DateTime.utc(2027, 1, 5);
    final c = HealthConnection(seen: {'a': late, 'b': old});
    expect(c.seeing({'a': old, 'b': late, 'c': old}).seen, {
      'a': late,
      'b': late,
      'c': old,
    });
  });

  test('the phone’s own steps are one source, whatever they are called', () {
    for (final id in ['1f3a', 'zz9']) {
      expect(healthApp('com.android.healthconnect.phone.$id'), phoneItself);
    }
    expect(healthApp(googleHealthApp), googleHealthApp);
    // An app without a known name still has one to choose it by.
    expect(healthAppName('org.example.watch'), 'org.example.watch');
  });

  test('what is saved with a record comes back the same', () {
    const samples = [(second: 0, bpm: 61.0), (second: 59, bpm: 72.5)];
    expect(
      HeartDetail.decode(const HeartDetail(samples).encode()).samples,
      samples,
    );
    final all = [
      for (final (i, s) in SleepStage.values.indexed)
        (stage: s, from: i * 60, to: i * 60 + 60),
    ];
    expect(SleepDetail.decode(SleepDetail(all).encode()).stages, all);
    for (final (metres, calories) in [(null, null), (5000.5, 320.0)]) {
      final w = ExerciseDetail.decode(
        ExerciseDetail(
          type: 'WALKING',
          metres: metres,
          calories: calories,
        ).encode(),
      );
      expect((w.type, w.metres, w.calories), ('WALKING', metres, calories));
    }
    // Health Connect may give a whole number without a decimal point.
    expect(HeartDetail.decode('{"samples":[[1,60]]}').samples.single.bpm, 60);
  });

  test('the names in saved data stay as they are, and others are refused', () {
    // They are on people's phones and in their backups. A changed one would
    // make those unreadable, so this list may only grow.
    expect(
      [for (final k in HealthKind.values) k.code],
      containsAll([
        'steps', 'distance', 'floors', 'calories', 'exercise', 'sleep', //
        'heart_rate', 'resting_heart_rate', 'variability', 'breathing',
        'skin_temperature', 'vo2max', 'weight', 'body_fat',
      ]),
    );
    expect(
      [for (final m in DayMetric.values) m.code],
      containsAll([
        'steps', 'distance', 'floors', 'calories', 'exercise_minutes', //
        'asleep_minutes', 'in_bed_minutes', 'deep_minutes', 'rem_minutes',
        'light_minutes', 'awake_minutes', 'average_heart_rate',
        'resting_heart_rate', 'variability', 'breathing', 'skin_temperature',
        'vo2max', 'weight', 'body_fat',
      ]),
    );
    expect([
      for (final s in SleepStage.values) s.code,
    ], containsAll(['awake', 'rem', 'light', 'deep', 'asleep']));
    for (final k in HealthKind.values) {
      expect(HealthKind.fromCode(k.code), k);
    }
    for (final m in DayMetric.values) {
      expect(DayMetric.fromCode(m.code), m);
    }
    for (final read in [
      HealthKind.fromCode,
      DayMetric.fromCode,
      SleepStage.fromCode,
    ]) {
      expect(() => read('Steps '), throwsFormatException);
    }
  });
}
