import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:everybit/data/database.dart';
import 'package:everybit/data/insights_store.dart';
import 'package:everybit/data/open_database.dart';
import 'package:everybit/data/repository.dart';
import 'package:everybit/domain/tracker_type.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers.dart';
import 'service_helpers.dart';

/// The real, locked file on the disk: what is left of it after damage, after a
/// phone that went off in the middle of a save, and with two using it at once.
void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  late Directory dir;
  late MemoryKeys keys;
  late Map<String, List<String>> saved;
  File file(Directory d) => File('${d.path}/everybit-1.db');

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('everybit');
    keys = MemoryKeys();
    final repo = Repository(
      await openEverybit(dir, keys),
      now: () => DateTime.utc(2026, 12, 26, 10),
    );
    final w = await repo.createTracker(water);
    final meals = await repo.createTracker(
      const TrackerDraft(name: 'Meals', type: TrackerType.words),
    );
    await repo.db.transaction(() async {
      for (var i = 0; i < 40; i++) {
        final at_ = at(2026, 12, 1 + i % 26, 9, i);
        await repo.addEntry(w, at: at_, number: 250.0 + i);
        await repo.addEntry(
          meals,
          at: at_,
          words: 'पोहा $i',
          note: '🍽️ ' * 30,
        );
      }
    });
    saved = await allRows(repo.db);
    await repo.db.close();
  });
  tearDown(() => dir.deleteSync(recursive: true));

  /// What the app can read of [bytes], or null when it says that it can't.
  Future<Map<String, List<String>>?> read(List<int> bytes, String why) async {
    final copy = Directory.systemTemp.createTempSync('everybit');
    try {
      file(copy).writeAsBytesSync(bytes);
      final EverybitDatabase db;
      try {
        db = await openEverybit(copy, keys);
      } on CannotOpenData {
        expect(
          file(copy).readAsBytesSync(),
          bytes,
          reason: 'What can’t be opened must stay as it is. $why',
        );
        return null;
      }
      try {
        return await allRows(db);
      } catch (_) {
        return null;
      } finally {
        await db.close();
      }
    } finally {
      copy.deleteSync(recursive: true);
    }
  }

  test('a file that was cut short is never taken for the whole one', () async {
    final whole = file(dir).readAsBytesSync();
    expect(await read(whole, 'the whole file'), saved);
    for (final length in [
      // Less than a page holds nothing, and counts as a file yet to be filled.
      4096,
      4097,
      whole.length ~/ 2 ~/ 4096 * 4096,
      whole.length - 4096,
      whole.length - 1,
    ]) {
      expect(
        await read(whole.sublist(0, length), 'cut to $length'),
        isNull,
        reason: 'cut to $length of ${whole.length}',
      );
    }
  });

  test('one changed bit shows, and never becomes another number', () async {
    final whole = file(dir).readAsBytesSync();
    final random = Random(3);
    var noticed = 0;
    for (var i = 0; i < 40; i++) {
      final at = random.nextInt(whole.length), bit = 1 << random.nextInt(8);
      final bad = [...whole]..[at] ^= bit;
      final rows = await read(bad, 'byte $at, bit $bit');
      if (rows == null) noticed++;
      // Not every page is needed for this, such as those of an index.
      expect(rows, anyOf(isNull, saved), reason: 'byte $at, bit $bit');
    }
    expect(noticed, greaterThan(10));
  });

  test(
    'a phone that goes off in the middle of a save loses only that',
    () async {
      final db = await openEverybit(dir, keys);
      // So that some of it is on the disk before all of it is done.
      await db.customStatement('PRAGMA cache_size = 2');
      final repo = Repository(db);
      final (w, meals) = switch (await repo.trackers()) {
        [final w, final m] => (w, m),
        _ => fail('two trackers'),
      };
      final before = file(dir).readAsBytesSync();
      final off = Directory.systemTemp.createTempSync('everybit');
      addTearDown(() => off.deleteSync(recursive: true));
      await expectLater(
        db.transaction(() async {
          for (final e in await repo.entriesOf(w.id)) {
            await repo.deleteEntry(e);
          }
          for (var i = 0; i < 60; i++) {
            await repo.addEntry(
              meals,
              at: at(2026, 12, 26, 9),
              words: 'new ' * 200,
            );
          }
          for (final f in dir.listSync().whereType<File>()) {
            f.copySync('${off.path}/${f.uri.pathSegments.last}');
          }
          throw const FormatException('off');
        }),
        throwsFormatException,
      );
      await db.close();
      expect(
        file(off).readAsBytesSync(),
        isNot(before),
        reason: 'Nothing was on its way, so this proves nothing',
      );

      final after = await openEverybit(off, keys);
      expect(await allRows(after), saved);
      await after.close();
    },
  );

  test(
    'with a key that only looks right it says so, without the key',
    () async {
      final right = keys.keys.values.single;
      keys.keys['everybit_db_1'] = right.split('').reversed.join();
      await expectLater(
        openEverybit(dir, keys),
        throwsA(
          isA<CannotOpenData>().having(
            (e) => e.needsNewerApp,
            'newer',
            isFalse,
          ),
        ),
      );
      // A database error quotes the statement that failed, and one has the key.
      final quoting = CannotOpenData(StateError("PRAGMA key = 'raw:$right'"));
      expect('$quoting', isNot(contains(right)));
    },
  );

  test('each installation has a key of its own, of full length', () async {
    final others = <String>{keys.keys.values.single};
    for (var i = 0; i < 3; i++) {
      final other = Directory.systemTemp.createTempSync('everybit');
      final theirs = MemoryKeys();
      await (await openEverybit(other, theirs)).close();
      others.addAll(theirs.keys.values);
      other.deleteSync(recursive: true);
    }
    expect(others, hasLength(4));
    for (final key in others) {
      expect(key, matches(RegExp(r'^[0-9a-f]{64}$')));
      expect(key.split('').toSet().length, greaterThan(6));
    }
  });

  test(
    'the app and the widget never overwrite what the other just read',
    () async {
      final app = await openEverybit(dir, keys);
      final widget = (await openExisting(dir, keys))!;
      // Reads a number, takes its time, and saves one more.
      Future<void> count(EverybitDatabase db) => db.transaction(() async {
        final all = await db.select(db.preferences).get();
        final n = all.isEmpty ? 0 : int.parse(all.single.value);
        await Future<void>.delayed(const Duration(milliseconds: 1));
        await InsightsStore(db).setPreference('n', '${n + 1}');
      });
      await Future.wait([
        for (var i = 0; i < 30; i++) count(i.isEven ? app : widget),
      ]);
      for (final db in [app, widget]) {
        expect((await db.select(db.preferences).get()).single.value, '30');
        await db.close();
      }
    },
  );

  test('a save waits for a long one of the other, and both are kept', () async {
    final app = Repository(await openEverybit(dir, keys));
    final widget = Repository((await openExisting(dir, keys))!);
    final w = (await app.trackers()).first;
    final begun = Completer<void>();
    // As with a restore, or months of heart rate.
    final long = app.db.transaction(() async {
      await app.addEntry(w, at: at(2026, 12, 26, 9), number: 1);
      begun.complete();
      await Future<void>.delayed(const Duration(milliseconds: 700));
      await app.addEntry(w, at: at(2026, 12, 26, 9), number: 2);
    });
    await begun.future;
    // It can read meanwhile, and sees nothing half done.
    expect(await widget.entriesOf(w.id), hasLength(40));
    final (e, _) = await widget.addEntry(w, at: at(2026, 12, 26, 9), number: 3);
    await long;
    expect('${await app.entry(e.id)}', '$e');
    expect(await app.entriesOf(w.id), hasLength(43));
    await widget.db.close();
    await app.db.close();
  });

  test(
    'nothing you typed is readable in any file, also during a save',
    () async {
      final db = await openEverybit(dir, keys);
      await db.customStatement('PRAGMA cache_size = 2');
      final repo = Repository(db);
      final meals = (await repo.trackers()).last;
      await db.transaction(() async {
        for (var i = 0; i < 80; i++) {
          await repo.addEntry(
            meals,
            at: at(2026, 12, 26, 9),
            words: 'find-me ' * 50,
          );
        }
        final files = dir.listSync().whereType<File>().toList();
        expect(files.length, greaterThan(1), reason: 'no journal to look at');
        for (final f in files) {
          final raw = latin1.decode(f.readAsBytesSync());
          for (final secret in [
            'find-me',
            'Meals',
            'CREATE TABLE',
            'trackers',
          ]) {
            expect(
              raw.contains(secret),
              isFalse,
              reason: '$secret in ${f.path}',
            );
          }
        }
      });
      await db.close();
    },
  );
}
