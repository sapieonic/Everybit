import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:everybit/data/database.dart';
import 'package:everybit/data/open_database.dart';
import 'package:everybit/data/repository.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers.dart';

/// Stands in for a later version that adds Fitbit readings and medicines.
class FutureDatabase extends EverybitDatabase {
  FutureDatabase(super.e);
  @override
  int get schemaVersion => 2;
  @override
  MigrationStrategy get migration => MigrationStrategy(
    onUpgrade: (m, from, to) => transaction(() async {
      await customStatement(
        'CREATE TABLE readings (id TEXT PRIMARY KEY, kind TEXT NOT NULL, '
        'day TEXT NOT NULL, value REAL NOT NULL)',
      );
      await customStatement(
        'CREATE TABLE medicines (id TEXT PRIMARY KEY, name TEXT NOT NULL)',
      );
      await customStatement('PRAGMA user_version = $to');
    }),
    beforeOpen: (_) => customStatement('PRAGMA foreign_keys = ON'),
  );
}

void main() {
  late Directory dir;
  late MemoryKeys keys;
  setUp(() {
    dir = Directory.systemTemp.createTempSync('everybit');
    keys = MemoryKeys();
  });
  tearDown(() => dir.deleteSync(recursive: true));

  Future<void> logWater() async {
    final repo = Repository(await openEverybit(dir, keys));
    final w = await repo.createTracker(water);
    await repo.addEntry(
      w,
      at: at(2026, 12, 26, 9),
      number: 250,
      note: 'find-me',
    );
    await repo.db.close();
  }

  test('the file is encrypted and opens again with its key', () async {
    await logWater();
    for (final f in dir.listSync().whereType<File>()) {
      final raw = latin1.decode(f.readAsBytesSync());
      expect(raw.contains('SQLite format 3'), isFalse, reason: f.path);
      expect(raw.contains('find-me'), isFalse, reason: f.path);
    }
    final db = await openEverybit(dir, keys);
    expect((await db.select(db.entries).get()).single.note, 'find-me');
    await db.close();
  });

  test('nothing is saved behind a key the phone did not keep', () async {
    keys.forgets = true;
    await expectLater(openEverybit(dir, keys), throwsA(isA<CannotOpenData>()));
    expect(dir.listSync(), isEmpty);
  });

  test('an entry cannot exist without its tracker', () async {
    await logWater();
    final db = await openEverybit(dir, keys);
    await expectLater(db.delete(db.trackers).go(), throwsException);
    expect(await db.select(db.trackers).get(), hasLength(1));
    await db.close();
  });

  test('a lost or wrong key is reported, never silently replaced', () async {
    await logWater();
    final right = Map.of(keys.keys);
    for (final bad in [null, 'nonsense', 'ab' * 32]) {
      keys.keys.clear();
      if (bad != null) keys.keys[right.keys.single] = bad;
      await expectLater(
        openEverybit(dir, keys),
        throwsA(isA<CannotOpenData>()),
      );
      expect(keys.keys.values, bad == null ? isEmpty : [bad]);
    }
    keys.keys.addAll(right);
    final db = await openEverybit(dir, keys);
    expect(await db.select(db.entries).get(), hasLength(1));
    await db.close();
  });

  test('starting fresh works even if the old key storage is broken', () async {
    await logWater();
    final oldFile = File('${dir.path}/everybit-1.db');
    final before = oldFile.readAsBytesSync();
    keys.broken.add(keys.keys.keys.single);
    await expectLater(openEverybit(dir, keys), throwsA(isA<CannotOpenData>()));

    final fresh = await startFresh(dir, keys);
    expect(await fresh.select(fresh.entries).get(), isEmpty);
    await Repository(fresh).createTracker(water);
    await fresh.close();
    // The next launch opens the new one, and the old file is untouched.
    final again = await openEverybit(dir, keys);
    expect(await again.select(again.trackers).get(), hasLength(1));
    await again.close();
    expect(oldFile.readAsBytesSync(), before);
  });

  test('if a fresh start fails, the old data still opens later', () async {
    await logWater();
    keys.broken.add('everybit_db_2');
    await expectLater(startFresh(dir, keys), throwsA(isA<CannotOpenData>()));
    final db = await openEverybit(dir, keys);
    expect(await db.select(db.entries).get(), hasLength(1));
    await db.close();
  });

  test('a later version can add tables without losing entries', () async {
    final file = File('${dir.path}/plain.db');
    final v1 = Repository(EverybitDatabase(NativeDatabase(file)));
    final w = await v1.createTracker(water);
    final (e, _) = await v1.addEntry(w, at: at(2026, 12, 26, 9), number: 250);
    await v1.db.close();

    final v2 = FutureDatabase(NativeDatabase(file));
    expect(fields(await v2.select(v2.entries).get()), fields([e]));
    await v2.customInsert(
      "INSERT INTO readings VALUES ('a', 'steps', '2026-12-26', 420)",
    );
    await v2.close();

    // Going back to the older app is refused, and nothing is lost.
    final old = EverybitDatabase(NativeDatabase(file));
    await expectLater(
      old.select(old.entries).get(),
      throwsA(predicate((e) => '$e'.contains('newer version of Everybit'))),
    );
    await old.close();
  });
}
