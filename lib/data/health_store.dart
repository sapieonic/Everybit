import 'package:drift/drift.dart';

import '../domain/day.dart';
import '../domain/health.dart';
import 'database.dart';

/// One day's numbers. A metric with no reading that day is simply not there.
typedef DayNumbers = Map<DayMetric, double>;

/// Everything the app may do with the saved copy of your Fitbit data.
///
/// Screens only read. Only the sync writes.
class HealthStore {
  HealthStore(this.db);
  final EverybitDatabase db;

  /// The daily numbers from [from] to [to], both included. Days without any
  /// reading are left out.
  Stream<Map<LocalDay, DayNumbers>> watchDays(LocalDay from, LocalDay to) =>
      _days(from, to).watch().map(_byDay);
  Future<Map<LocalDay, DayNumbers>> days(LocalDay from, LocalDay to) async =>
      _byDay(await _days(from, to).get());

  SimpleSelectStatement<$HealthDaysTable, HealthDay> _days(
    LocalDay from,
    LocalDay to,
  ) => db.select(db.healthDays)
    ..where((d) => d.day.isBetweenValues('$from', '$to'))
    ..orderBy([(d) => OrderingTerm(expression: d.day)]);

  static Map<LocalDay, DayNumbers> _byDay(List<HealthDay> rows) {
    final days = <LocalDay, DayNumbers>{};
    for (final r in rows) {
      (days[r.day] ??= {})[r.metric] = r.value;
    }
    return days;
  }

  /// Records of [kinds] that touch the time from [from] up to [to], oldest
  /// first.
  Stream<List<HealthRecord>> watchBetween(
    DateTime from,
    DateTime to,
    Set<HealthKind> kinds,
  ) =>
      (db.select(db.healthRecords)
            ..where(
              (r) =>
                  r.kind.isInValues(kinds) &
                  r.startAt.isSmallerThanValue(
                    to.toUtc().millisecondsSinceEpoch,
                  ) &
                  r.endAt.isBiggerThanValue(
                    from.toUtc().millisecondsSinceEpoch,
                  ),
            )
            ..orderBy([(r) => OrderingTerm(expression: r.startAt)]))
          .watch();

  /// The sleep records of the night you woke up from on [day], oldest first.
  /// Naps later that day are in here too.
  Stream<List<HealthRecord>> watchSleep(LocalDay day) =>
      (db.select(db.healthRecords)
            ..where(
              (r) =>
                  r.kind.equalsValue(HealthKind.sleep) & r.day.equalsValue(day),
            )
            ..orderBy([(r) => OrderingTerm(expression: r.startAt)]))
          .watch();
}
