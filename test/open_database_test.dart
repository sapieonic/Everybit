import 'dart:convert';
import 'dart:io';

import 'package:everybit/data/open_database.dart';
import 'package:everybit/data/repository.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers.dart';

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

  test('data from a newer version is told apart from broken data', () async {
    await logWater();
    final db = await openEverybit(dir, keys);
    await db.customStatement('PRAGMA user_version = 99');
    await db.close();
    Future<bool> needsNewer() async {
      try {
        await openEverybit(dir, keys);
      } on CannotOpenData catch (e) {
        return e.needsNewerApp;
      }
      fail('opened');
    }

    expect(await needsNewer(), isTrue);
    keys.keys.updateAll((_, _) => '0' * 64);
    expect(await needsNewer(), isFalse);
  });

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

  test('nor does a fresh start that fails halfway hide the old data', () async {
    await logWater();
    // The first read checks the new key. The second one opens the new file.
    keys.failsAtRead = 2;
    await expectLater(startFresh(dir, keys), throwsA(isA<CannotOpenData>()));
    expect(dir.listSync(), hasLength(1));
    final db = await openEverybit(dir, keys);
    expect(await db.select(db.entries).get(), hasLength(1));
    await db.close();
    // And it can still work the next time.
    final fresh = await startFresh(dir, keys);
    expect(await fresh.select(fresh.entries).get(), isEmpty);
    await fresh.close();
  });

  test(
    'the background opens what is there, and never creates anything',
    () async {
      expect(await openExisting(dir, keys), isNull);
      expect(keys.keys, isEmpty);
      expect(dir.listSync(), isEmpty);
      await logWater();
      final db = await openExisting(dir, keys);
      expect(await db!.select(db.entries).get(), hasLength(1));
      await db.close();
    },
  );

  test('the app and the background can save at the same time', () async {
    await logWater();
    final app = Repository(await openEverybit(dir, keys));
    final widget = Repository((await openExisting(dir, keys))!);
    final w = (await app.trackers()).single;
    await Future.wait([
      for (var i = 0; i < 20; i++)
        (i.isEven ? app : widget).addEntry(
          w,
          at: at(2026, 12, 26, 9, i),
          number: 250,
        ),
    ]);
    expect(await app.db.select(app.db.entries).get(), hasLength(21));
    await widget.db.close();
    await app.db.close();
  });
}
