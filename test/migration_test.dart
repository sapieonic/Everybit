import 'package:drift_dev/api/migrations_native.dart';
import 'package:everybit/data/database.dart';
import 'package:flutter_test/flutter_test.dart';

import 'generated_migrations/schema.dart';

void main() {
  final verifier = SchemaVerifier(GeneratedHelper());

  test('an upgrade gives the same tables as a new install', () async {
    for (final from in GeneratedHelper.versions) {
      final db = EverybitDatabase(await verifier.startAt(from));
      await verifier.migrateAndValidate(db, db.schemaVersion);
      await db.close();
    }
  });

  test('entries from version 1 are still there after an upgrade', () async {
    final v1 = await verifier.schemaAt(1);
    v1.rawDatabase.execute('''
      INSERT INTO trackers (id, name, type, unit, sort_order, created_at)
        VALUES ('w', 'Water', 'amount', 'ml', 0, 1);
      INSERT INTO entries (id, tracker_id, at, offset_minutes, day, number,
          note, tags, created_at, updated_at)
        VALUES ('e', 'w', 1798255800000, 330, '2026-12-26', 250.5, 'cold',
          '["a"]', 1, 2);
      INSERT INTO usuals (id, tracker_id, label, number, created_at)
        VALUES ('u', 'w', 'Glass', 250, 1);
      INSERT INTO settings VALUES ('starters_added', 'yes');
    ''');
    final db = EverybitDatabase(v1.newConnection());
    final e = await db.select(db.entries).getSingle();
    expect(
      (e.id, e.trackerId, e.number, e.note, '${e.tags}', '${e.day}'),
      ('e', 'w', 250.5, 'cold', '[a]', '2026-12-26'),
    );
    expect((await db.select(db.usuals).getSingle()).label, 'Glass');
    expect((await db.select(db.settings).getSingle()).value, 'yes');
    expect(await db.select(db.medicines).get(), isEmpty);
    await db.close();
  });

  test('an older app refuses a newer database, and changes nothing', () async {
    final newer = await verifier.schemaAt(2);
    newer.rawDatabase.execute('PRAGMA user_version = 99');
    final db = EverybitDatabase(newer.newConnection());
    await expectLater(
      db.select(db.entries).get(),
      throwsA(predicate((e) => '$e'.contains('newer version of Everybit'))),
    );
    await db.close();
    final version = newer.rawDatabase.select('PRAGMA user_version');
    expect(version.single.values.single, 99);
  });
}
