import 'package:drift/drift.dart';
import 'package:everybit/data/database.dart';

/// Everything in the database as it is kept there, by table. Read without the
/// app's own classes, so that a column they forget still counts. Two of these
/// are equal only when not one value differs.
Future<Map<String, List<String>>> allRows(
  EverybitDatabase db, {
  Set<String> except = const {},
}) async => {
  for (final t in db.allTables)
    if (!except.contains(t.actualTableName))
      t.actualTableName: [
        for (final r
            in await db
                .customSelect('SELECT * FROM ${t.actualTableName}')
                .get())
          '${r.data}',
      ]..sort(),
};

/// What [Faulty] fails with.
class DiskFull implements Exception {
  const DiskFull();
}

/// A database that can fail at any one write, like a phone that runs full or
/// is switched off in the middle of a change.
class Faulty extends QueryInterceptor {
  /// The number of the write that fails, counted from now on. Zero for none.
  int failsAt = 0;
  bool failed = false;

  Future<T> _write<T>(Future<T> Function() write) async {
    if (failsAt > 0 && --failsAt == 0) {
      failed = true;
      throw const DiskFull();
    }
    return write();
  }

  @override
  Future<int> runInsert(QueryExecutor e, String sql, List<Object?> args) =>
      _write(() => e.runInsert(sql, args));
  @override
  Future<int> runUpdate(QueryExecutor e, String sql, List<Object?> args) =>
      _write(() => e.runUpdate(sql, args));
  @override
  Future<int> runDelete(QueryExecutor e, String sql, List<Object?> args) =>
      _write(() => e.runDelete(sql, args));
  @override
  Future<void> runBatched(QueryExecutor e, BatchedStatements all) =>
      _write(() => e.runBatched(all));
  @override
  Future<void> commitTransaction(TransactionExecutor inner) =>
      _write(() => super.commitTransaction(inner));
}
