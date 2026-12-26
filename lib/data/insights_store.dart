import 'package:drift/drift.dart';

import '../domain/day.dart';
import '../domain/health.dart';
import 'database.dart';

/// What Today, Sleep and Trends read besides [Repository] and [HealthStore],
/// and the choices you make there.
class InsightsStore {
  InsightsStore(this.db);
  final EverybitDatabase db;

  /// Written by the sync when it has finished, as ISO 8601 in UTC.
  static const lastSyncKey = 'health_last_sync_at';

  /// Your entries from [from] to [to], both included, oldest first.
  Stream<List<Entry>> watchEntries(LocalDay from, LocalDay to) =>
      (db.select(db.entries)
            ..where((e) => e.day.isBetweenValues('$from', '$to'))
            ..orderBy([(e) => OrderingTerm(expression: e.at)]))
          .watch();

  /// The records to draw for the 04:00-to-04:00 [day]. Its last hours are the
  /// first of the next calendar day, and so is the night that begins in it.
  Stream<List<HealthRecord>> watchReadings(LocalDay day) =>
      (db.select(db.healthRecords)
            ..where(
              (r) =>
                  r.day.isInValues([day, day.addDays(1)]) &
                  r.kind.isInValues(const [
                    HealthKind.heartRate,
                    HealthKind.steps,
                    HealthKind.sleep,
                  ]),
            )
            ..orderBy([(r) => OrderingTerm(expression: r.startAt)]))
          .watch();

  /// Null when nothing was ever synced.
  Stream<DateTime?> watchLastSync() =>
      (db.select(db.settings)..where((s) => s.key.equals(lastSyncKey)))
          .watchSingleOrNull()
          .map((s) => s == null ? null : DateTime.tryParse(s.value)?.toUtc());

  Stream<String?> watchPreference(String key) => (db.select(
    db.preferences,
  )..where((p) => p.key.equals(key))).watchSingleOrNull().map((p) => p?.value);

  Future<void> setPreference(String key, String value) => db
      .into(db.preferences)
      .insertOnConflictUpdate(Preference(key: key, value: value));
}
