import 'dart:io';
import 'dart:math';

import 'package:drift/native.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart' show Database;

import '../platform/key_store.dart';
import 'database.dart';

/// The saved data is there but cannot be unlocked.
class CannotOpenData implements Exception {
  CannotOpenData(this.reason);
  final Object reason;

  /// Leaves the details out: a database error can quote the key.
  @override
  String toString() => 'CannotOpenData (${reason.runtimeType})';
}

/// Opens the locked database in [folder], creating it and its key on first run.
///
/// If a database exists but its key is missing or wrong, this throws instead of
/// quietly starting an empty one.
Future<EverybitDatabase> openEverybit(Directory folder, KeyStore keys) async {
  final file = File(p.join(folder.path, 'everybit.db'));
  final exists = file.existsSync();
  final String key;
  try {
    var stored = exists ? await keys.read() : await _readOrNull(keys);
    if (exists && !_valid(stored)) {
      throw StateError('The key to the saved data is missing or not valid.');
    }
    if (!_valid(stored)) {
      stored = _newKey();
      await keys.write(stored);
      if (await keys.read() != stored) {
        throw StateError('The phone did not keep the new key.');
      }
    }
    key = stored!;
  } catch (e) {
    throw CannotOpenData(e);
  }
  final db = EverybitDatabase(
    NativeDatabase.createInBackground(file, setup: _unlockWith(key)),
  );
  try {
    await db.customSelect('SELECT count(*) FROM trackers').get();
    return db;
  } catch (e) {
    await db.close();
    throw CannotOpenData(e);
  }
}

/// Moves an unreadable database out of the way without deleting it.
Future<void> setAsideDatabase(Directory folder, DateTime now) async {
  final stamp = now.toUtc().millisecondsSinceEpoch;
  for (final suffix in ['', '-wal', '-shm', '-journal']) {
    final f = File(p.join(folder.path, 'everybit.db$suffix'));
    if (f.existsSync()) {
      await f.rename(p.join(folder.path, 'unreadable-$stamp.db$suffix'));
    }
  }
}

bool _valid(String? key) =>
    key != null && RegExp(r'^[0-9a-f]{64}$').hasMatch(key);

/// With no database yet, an unreadable old key protects nothing.
Future<String?> _readOrNull(KeyStore keys) async {
  try {
    return await keys.read();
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
  db.select('SELECT count(*) FROM sqlite_master');
};
