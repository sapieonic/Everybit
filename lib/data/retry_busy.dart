import 'package:drift/drift.dart';
import 'package:drift/isolate.dart';
import 'package:sqlite3/sqlite3.dart';

/// The database runs in an isolate of its own, which wraps its errors.
Object originalError(Object e) =>
    e is DriftRemoteException ? originalError(e.remoteCause) : e;

/// Runs [work], and again when the database was busy.
///
/// The app, the widget and a reminder's button may use the database at the very same
/// moment. SQLite mostly makes one wait for the other, but gives up at once
/// when both waiting would never end. It has then saved nothing, so trying
/// again is safe, as long as [work] is one statement or one transaction.
Future<T> retryBusy<T>(Future<T> Function() work) async {
  for (var left = 10; ; left--) {
    try {
      return await work();
    } catch (e) {
      final cause = originalError(e);
      final busy =
          cause is SqliteException && cause.resultCode == SqlError.SQLITE_BUSY;
      if (!busy || left == 0) rethrow;
      await Future<void>.delayed(const Duration(milliseconds: 30));
    }
  }
}

/// Does the same for every statement on its own. For transactions see
/// `EverybitDatabase.transaction`.
class RetryWhenBusy extends QueryInterceptor {
  @override
  Future<int> runInsert(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) => retryBusy(() => executor.runInsert(statement, args));

  @override
  Future<int> runUpdate(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) => retryBusy(() => executor.runUpdate(statement, args));

  @override
  Future<int> runDelete(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) => retryBusy(() => executor.runDelete(statement, args));

  @override
  Future<List<Map<String, Object?>>> runSelect(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) => retryBusy(() => executor.runSelect(statement, args));
}
