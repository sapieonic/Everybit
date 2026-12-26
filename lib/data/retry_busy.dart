import 'package:drift/isolate.dart';
import 'package:sqlite3/sqlite3.dart';

/// Runs [work], and again when the database was busy.
///
/// The app and a reminder's button may use the database at the very same
/// moment. SQLite mostly makes one wait for the other, but gives up at once
/// when both waiting would never end. It has then saved nothing, so trying
/// again is safe, as long as [work] is one statement or one transaction.
Future<T> retryBusy<T>(Future<T> Function() work) async {
  for (var left = 10; ; left--) {
    try {
      return await work();
    } catch (e) {
      // The database runs in an isolate of its own, which wraps its errors.
      final cause = e is DriftRemoteException ? e.remoteCause : e;
      final busy =
          cause is SqliteException && cause.resultCode == SqlError.SQLITE_BUSY;
      if (!busy || left == 0) rethrow;
      await Future<void>.delayed(const Duration(milliseconds: 30));
    }
  }
}
