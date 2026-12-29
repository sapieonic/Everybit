import 'package:drift_dev/api/migrations_native.dart';
import 'package:everybit/data/database.dart';
import 'package:everybit/domain/medicine.dart';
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

  test('version 2 gives every schedule the dose of its medicine', () async {
    final v2 = await verifier.schemaAt(2);
    v2.rawDatabase.execute('''
      INSERT INTO medicines (id, name, dose, sort_order, created_at)
        VALUES ('a', 'Iron', '1 tablet', 0, 1), ('b', 'Zinc', '2 drops', 1, 1);
      INSERT INTO schedules
          (id, medicine_id, first_day, last_day, times, weekdays)
        VALUES
          ('a1', 'a', '2026-12-01', '2026-12-09', '["09:00"]', '[1,7]'),
          ('a2', 'a', '2026-12-10', NULL, '["21:00","01:00"]', '[2]'),
          ('b1', 'b', '2026-12-02', NULL, '["09:00"]', '[3]');
      INSERT INTO doses (id, medicine_id, day, due, status, at, offset_minutes,
          created_at, updated_at)
        VALUES ('d', 'a', '2026-12-06', '09:00', 'taken', 5, 330, 5, 5);
    ''');
    final db = EverybitDatabase(v2.newConnection());
    expect(
      [
        for (final s in await db.select(db.schedules).get())
          '${s.id} ${s.medicineId} ${s.firstDay} ${s.lastDay} ${s.times} '
              '${s.weekdays} ${s.dose}',
      ],
      [
        'a1 a 2026-12-01 2026-12-09 [09:00] {1, 7} 1 tablet',
        'a2 a 2026-12-10 null [21:00, 01:00] {2} 1 tablet',
        'b1 b 2026-12-02 null [09:00] {3} 2 drops',
      ],
    );
    expect((await db.select(db.medicines).get()).map((m) => m.dose), [
      '1 tablet',
      '2 drops',
    ]);
    expect((await db.select(db.doses).getSingle()).status, DoseStatus.taken);
    await db.close();
  });

  test('version 3 keeps its trackers, and gives them no icon', () async {
    final v3 = await verifier.schemaAt(3);
    v3.rawDatabase.execute('''
      INSERT INTO trackers (id, name, type, unit, usual_amount, goal_kind,
          goal_value, show_on_today, hidden, sort_order, created_at)
        VALUES ('c', 'Chai', 'amount', 'cup', 1, 'at_most', 3, 0, 1, 7, 5);
    ''');
    final db = EverybitDatabase(v3.newConnection());
    final t = await db.select(db.trackers).getSingle();
    expect(
      (t.name, t.unit, t.usualAmount, t.goalValue, t.hidden, t.sortOrder),
      ('Chai', 'cup', 1, 3, true, 7),
    );
    expect((t.showOnToday, t.icon), (false, null));
    await db.close();
  });

  test('version 4 keeps schedules and trackers as they were', () async {
    final v4 = await verifier.schemaAt(4);
    v4.rawDatabase.execute('''
      INSERT INTO trackers (id, name, type, unit, sort_order, created_at, icon)
        VALUES ('w', 'Weight', 'amount', 'kg', 0, 1, 'scales');
      INSERT INTO medicines (id, name, dose, sort_order, created_at)
        VALUES ('a', 'Iron', '1 tablet', 0, 1);
      INSERT INTO schedules
          (id, medicine_id, first_day, last_day, times, weekdays, dose)
        VALUES ('a1', 'a', '2026-12-01', NULL, '["09:00"]', '[1,7]', 'half');
    ''');
    final db = EverybitDatabase(v4.newConnection());
    final t = await db.select(db.trackers).getSingle();
    expect((t.name, t.icon, t.dayRule), ('Weight', 'scales', null));
    final s = await db.select(db.schedules).getSingle();
    expect(
      ('${s.firstDay}', '${s.times}', '${s.weekdays}', s.dose),
      ('2026-12-01', '[09:00]', '{1, 7}', 'half'),
    );
    expect((s.everyDays, s.countFrom), (null, null));
    expect(await db.select(db.deletedEntries).get(), isEmpty);
    await db.close();
  });

  test('an older app refuses a newer database, and changes nothing', () async {
    final newer = await verifier.schemaAt(2);
    newer.rawDatabase.execute('PRAGMA user_version = 99');
    final db = EverybitDatabase(newer.newConnection());
    await expectLater(db.select(db.entries).get(), throwsA(isA<NewerData>()));
    await db.close();
    final version = newer.rawDatabase.select('PRAGMA user_version');
    expect(version.single.values.single, 99);
  });
}
