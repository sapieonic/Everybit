import 'dart:io';
import 'dart:math';

import 'package:drift/drift.dart' show ApplyInterceptor;
import 'package:drift/native.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart' show Database;

import '../platform/key_store.dart';
import 'database.dart';
import 'retry_busy.dart';

/// The saved data is there but cannot be unlocked.
class CannotOpenData implements Exception {
  CannotOpenData(this.reason);
  final Object reason;

  /// Nothing is wrong with the data: this app is too old for it.
  bool get needsNewerApp => originalError(reason) is NewerData;

  /// Leaves the details out: a database error can quote the key.
  @override
  String toString() => 'CannotOpenData (${reason.runtimeType})';
}

/// Opens the newest locked database in [folder], creating it and its key on
/// first run.
///
/// If a database exists but its key is missing or wrong, this throws instead of
/// quietly starting an empty one.
Future<EverybitDatabase> openEverybit(Directory folder, KeyStore keys) async {
  final number = _newest(folder);
  final file = _file(folder, number);
  final String key;
  try {
    var stored = file.existsSync()
        ? await keys.read(_slot(number))
        : await _readOrNull(keys, _slot(number));
    if (!_valid(stored)) {
      if (file.existsSync()) {
        throw StateError('The key to the saved data is missing or not valid.');
      }
      stored = _newKey();
      await keys.write(_slot(number), stored);
      if (await keys.read(_slot(number)) != stored) {
        throw StateError('The phone did not keep the new key.');
      }
    }
    key = stored!;
  } catch (e) {
    throw CannotOpenData(e);
  }
  try {
    // Right after an update, the app and a reminder may both upgrade it.
    return await retryBusy(() => _open(file, key));
  } catch (e) {
    throw CannotOpenData(e);
  }
}

/// Always with a new object, because one that failed to open stays broken.
Future<EverybitDatabase> _open(File file, String key) async {
  final db = EverybitDatabase(
    NativeDatabase.createInBackground(
      file,
      setup: _unlockWith(key),
    ).interceptWith(RetryWhenBusy()),
  );
  try {
    await db.customSelect('SELECT count(*) FROM trackers').get();
    return db;
  } catch (_) {
    await db.close();
    rethrow;
  }
}

/// Opens the saved data from the background, for a widget tap or a reminder's
/// button. Returns null when there is none yet, because only the app itself may
/// create the database and its key.
Future<EverybitDatabase?> openExisting(Directory folder, KeyStore keys) async =>
    _file(folder, _newest(folder)).existsSync()
    ? openEverybit(folder, keys)
    : null;

/// Starts an empty database beside an unreadable one. The old file and its key
/// stay as they are, and come back into use if the new one can't be made.
Future<EverybitDatabase> startFresh(Directory folder, KeyStore keys) async {
  final next = _newest(folder) + 1;
  final slot = _slot(next), key = _newKey();
  try {
    await keys.write(slot, key);
    if (await keys.read(slot) != key) {
      throw StateError('The phone did not keep the new key.');
    }
  } catch (e) {
    throw CannotOpenData(e);
  }
  // Only now does the new file exist, and with that become the newest.
  final file = _file(folder, next);
  try {
    file.createSync();
    return await openEverybit(folder, keys);
  } catch (e) {
    // Such as with a full phone. Nothing was saved in it yet, and left behind it
    // would hide the old one for good.
    for (final suffix in ['', '-journal', '-wal', '-shm']) {
      final left = File('${file.path}$suffix');
      try {
        if (left.existsSync()) left.deleteSync();
      } on FileSystemException {
        // Then the reason below is still the one worth telling.
      }
    }
    throw e is CannotOpenData ? e : CannotOpenData(e);
  }
}

// The first database is everybit-1.db. A fresh start makes everybit-2.db.
File _file(Directory folder, int number) =>
    File(p.join(folder.path, 'everybit-$number.db'));
String _slot(int number) => 'everybit_db_$number';

int _newest(Directory folder) {
  var n = 1;
  while (_file(folder, n + 1).existsSync()) {
    n++;
  }
  return n;
}

bool _valid(String? key) =>
    key != null && RegExp(r'^[0-9a-f]{64}$').hasMatch(key);

/// With no database yet, an unreadable old key protects nothing.
Future<String?> _readOrNull(KeyStore keys, String slot) async {
  try {
    return await keys.read(slot);
  } catch (_) {
    return null;
  }
}

String _newKey() {
  final r = Random.secure();
  return [
    for (var i = 0; i < 32; i++)
      r.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ].join();
}

// A separate function so that only the key is sent to the database's isolate.
void Function(Database) _unlockWith(String key) => (db) {
  // Without this check, a build that lacks encryption would ignore the key
  // and write everything in the clear.
  if (db.select('PRAGMA cipher').isEmpty) {
    throw StateError('This build cannot encrypt the database.');
  }
  db.execute("PRAGMA key = 'raw:$key'");
  // The home screen widget and reminders save from the background, perhaps
  // while the app is saving too. Wait for each other instead of failing.
  db.execute('PRAGMA busy_timeout = 5000');
  db.select('SELECT count(*) FROM sqlite_master');
};
