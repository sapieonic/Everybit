import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cryptography/dart.dart';
import 'package:drift/drift.dart' show Value;
import 'package:everybit/backup/backup_codec.dart';
import 'package:everybit/backup/backup_service.dart';
import 'package:everybit/data/database.dart';
import 'package:everybit/data/draft_store.dart';
import 'package:everybit/data/repository.dart';
import 'package:everybit/domain/day.dart';
import 'package:everybit/domain/health.dart';
import 'package:everybit/domain/medicine.dart';
import 'package:everybit/domain/tracker_type.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers.dart';

Future<List<String>> dump(Repository r) async => [
  ...fields(await r.trackers()),
  ...fields(await r.db.select(r.db.entries).get()),
  ...fields(await r.db.select(r.db.usuals).get()),
  ...fields(await r.db.select(r.db.medicines).get()),
  ...fields(await r.db.select(r.db.schedules).get()),
  ...fields(await r.db.select(r.db.doses).get()),
  ...fields(await r.db.select(r.db.explanations).get()),
  ...fields(await r.db.select(r.db.preferences).get()),
];

/// What came after version 1 of the backup.
Future<void> fillMore(Repository r) async {
  final db = r.db;
  final t = DateTime.utc(2026, 12, 20, 3, 30);
  await db
      .into(db.medicines)
      .insert(
        Medicine(
          id: 'm1',
          name: 'Vitamin D',
          dose: '1 tablet',
          remind: true,
          stopped: false,
          sortOrder: 0,
          createdAt: t,
        ),
      );
  for (final (id, first, last) in [
    ('s1', LocalDay(2026, 12, 20), LocalDay(2026, 12, 24)),
    ('s2', LocalDay(2026, 12, 25), null),
  ]) {
    await db
        .into(db.schedules)
        .insert(
          Schedule(
            id: id,
            medicineId: 'm1',
            firstDay: first,
            lastDay: last,
            times: const [ClockTime(9, 0), ClockTime(21, 5)],
            weekdays: const {1, 3, 7},
            dose: last == null ? '1 tablet' : 'half a tablet',
          ),
        );
  }
  await db
      .into(db.doses)
      .insert(
        Dose(
          id: 'd1',
          medicineId: 'm1',
          day: LocalDay(2026, 12, 25),
          due: const ClockTime(21, 5),
          status: DoseStatus.skipped,
          at: t,
          offsetMinutes: 330,
          createdAt: t,
          updatedAt: t,
        ),
      );
  await db
      .into(db.explanations)
      .insert(
        Explanation(
          id: 'x1',
          question: 'Does coffee affect my sleep?',
          answer: 'It may.',
          facts: 'late coffee: 6 h 42 min',
          createdAt: t,
        ),
      );
  await db
      .into(db.preferences)
      .insert(const Preference(key: 'score', value: '{"sleep":8}'));
}

Future<void> fill(Repository r) async {
  final w = await r.createTracker(water);
  final meals = await r.createTracker(
    const TrackerDraft(name: 'Meals', type: TrackerType.words),
  );
  final out = await r.createTracker(
    const TrackerDraft(
      name: 'Ate out',
      type: TrackerType.yesNo,
      icon: 'pizza_from_a_newer_app',
      showOnToday: false,
    ),
  );
  final mood = await r.createTracker(
    const TrackerDraft(name: 'Mood', type: TrackerType.rating),
  );
  final (first, _) = await r.addEntry(w, at: at(2026, 12, 26, 9), number: 250);
  await r.editEntry(first, w, at: at(2026, 12, 26, 9), number: 250.5);
  await r.addEntry(
    meals,
    at: at(2026, 12, 27, 0, 30),
    words: 'पोहा, चाय ☕',
    note: 'late',
    tags: ['outside food'],
  );
  await r.addEntry(out, at: at(2026, 12, 25, 20), number: 0);
  await r.addEntry(mood, at: at(2026, 12, 25, 21), number: 4);
  await r.addUsual(meals, label: 'Breakfast', words: 'poha, tea');
  await r.deleteTracker(mood);
}

void main() {
  const password = 'correct horse ₹';
  final madeAt = DateTime.utc(2026, 12, 26, 10);
  late Repository source, target;
  setUp(() {
    source = memoryRepo(now: ticking());
    target = memoryRepo();
  });
  tearDown(() async {
    await source.db.close();
    await target.db.close();
  });

  test('restores everything you entered on a fresh install', () async {
    await fill(source);
    await fillMore(source);
    final file = await BackupService(
      source,
      cost: quick,
    ).export(password, at: madeAt);
    await target.addStarters(); // As a fresh install would have.
    final service = BackupService(target);
    await service.restore(await service.open(file, password));
    expect(await dump(target), await dump(source));
    expect(await target.watchLastBackup().first, madeAt);
    await target.addStarters(); // The next launch must not add them again.
    expect(await target.trackers(), hasLength(4));
  });

  test('a backup made by version 0.1 still restores', () async {
    await fill(source);
    await fill(target);
    await fillMore(target);
    final service = BackupService(target);
    final old = File('test/fixtures/backup_v1.bin').readAsBytesSync();
    await service.restore(await service.open(old, 'version one'));
    // IDs are random, so compare what they hold.
    List<String> values(List<Entry> all) => [
      for (final e in all) '${e.at} ${e.number} ${e.words} ${e.note} ${e.tags}',
    ];
    final db = source.db;
    expect(
      values(await target.db.select(target.db.entries).get()),
      values(await db.select(db.entries).get()),
    );
    // It replaces everything, so what the old file lacks is gone too.
    expect(await target.db.select(target.db.medicines).get(), isEmpty);
    expect(await target.db.select(target.db.doses).get(), isEmpty);
  });

  test('a backup made by version 0.2.0 still restores', () async {
    final service = BackupService(target);
    // From before each schedule had its own dose.
    final old = File('test/fixtures/backup_v2.bin').readAsBytesSync();
    await service.restore(await service.open(old, 'version two'));
    await fillMore(source);
    await source.db
        .update(source.db.schedules)
        .write(const SchedulesCompanion(dose: Value('1 tablet')));
    final a = target.db, b = source.db;
    expect(await a.select(a.schedules).get(), hasLength(2));
    expect(
      fields(await a.select(a.schedules).get()),
      fields(await b.select(b.schedules).get()),
    );
    expect(
      fields(await a.select(a.doses).get()),
      fields(await b.select(b.doses).get()),
    );
    expect(await a.select(a.entries).get(), isNotEmpty);
  });

  test('says it is version 5, so that 0.3.2 refuses it', () async {
    // 0.3.2 would restore it, and ask for every other day's dose daily.
    final file = await BackupService(
      source,
      cost: quick,
    ).export(password, at: madeAt);
    expect((await BackupCodec.unlock(file, password))['data_version'], 5);
  });

  test('keeps schedules that skip days or have no times', () async {
    await fill(source);
    await fillMore(source);
    final db = source.db;
    await db
        .update(db.trackers)
        .write(const TrackersCompanion(dayRule: Value(DayRule.latest)));
    Schedule schedule(String id, List<ClockTime> times, {int? every}) =>
        Schedule(
          id: id,
          medicineId: 'm1',
          firstDay: LocalDay(2026, 12, 25),
          times: times,
          weekdays: const {1, 2, 3, 4, 5, 6, 7},
          dose: '1 tablet',
          everyDays: every,
          countFrom: every == null ? null : LocalDay(2026, 12, 24),
        );
    await db.batch(
      (b) => b.insertAll(db.schedules, [
        schedule('s3', const [ClockTime(9, 0)], every: 2),
        schedule('s4', const []),
      ]),
    );
    final file = await BackupService(
      source,
      cost: quick,
    ).export(password, at: madeAt);
    final service = BackupService(target);
    await service.restore(await service.open(file, password));
    expect(await dump(target), await dump(source));
  });

  test('unfinished forms stay only for what is still there', () async {
    await fill(source);
    await fillMore(source);
    final file = await BackupService(
      source,
      cost: quick,
    ).export(password, at: madeAt);
    final water = (await source.trackers()).first.id;
    final entry = (await source.db.select(source.db.entries).get()).first.id;
    final drafts = DraftStore(target.db);
    for (final path in [
      '/entry/gone',
      '/entry/$entry',
      '/log/$water',
      '/log/gone',
      '/medicine',
      '/medicine/gone',
      '/medicine/m1',
    ]) {
      await drafts.keep((path: path, title: 'A form', fields: const {}));
    }
    final service = BackupService(target);
    await service.restore(await service.open(file, password));
    expect(
      [for (final d in await drafts.watch().first) d.path],
      unorderedEquals([
        '/entry/$entry',
        '/log/$water',
        '/medicine',
        '/medicine/m1',
      ]),
    );
  });

  test('Fitbit data stays when you restore', () async {
    await fill(source);
    final file = await BackupService(
      source,
      cost: quick,
    ).export(password, at: madeAt);
    final db = target.db;
    await db
        .into(db.healthDays)
        .insert(
          HealthDay(
            day: LocalDay(2026, 12, 26),
            metric: DayMetric.steps,
            value: 8000,
          ),
        );
    final service = BackupService(target);
    await service.restore(await service.open(file, password));
    expect(await db.select(db.healthDays).get(), hasLength(1));
  });

  group('what a restore would take away', () {
    final made = DateTime.utc(2027);
    final later = made.add(const Duration(hours: 1));

    /// When [change] happens after the backup was made.
    Future<BackupLoss?> loss(
      Future<void> Function(EverybitDatabase db) change,
    ) async {
      await fill(source);
      await fillMore(source);
      final service = BackupService(source, cost: quick);
      final file = await service.export(password, at: made);
      final backup = await service.open(file, password);
      await change(source.db);
      return service.lossFrom(backup);
    }

    test('is nothing when nothing was added', () async {
      expect(await loss((_) async {}), isNull);
    });

    test('is nothing on a new phone, which has its first trackers', () async {
      await fill(source);
      final file = await BackupService(
        source,
        cost: quick,
      ).export(password, at: made);
      await target.addStarters();
      final service = BackupService(target);
      expect(
        await service.lossFrom(await service.open(file, password)),
        isNull,
      );
    });

    test('is an entry that was changed', () async {
      final l = await loss((db) async {
        final e = (await db.select(db.entries).get()).first;
        await db
            .update(db.entries)
            .replace(e.copyWith(updatedAt: later, note: const Value('new')));
      });
      expect((l!.doses, l.onlySince), (false, true));
    });

    test('is a dose that was marked, and then it says so', () async {
      final l = await loss(
        (db) => db
            .update(db.doses)
            .write(
              DosesCompanion(
                updatedAt: Value(later),
                status: const Value(DoseStatus.taken),
              ),
            ),
      );
      expect((l!.doses, l.onlySince), (true, true));
    });

    test('is a medicine with another name', () async {
      final l = await loss(
        (db) => db
            .update(db.medicines)
            .write(const MedicinesCompanion(name: Value('Iron'))),
      );
      expect((l!.doses, l.onlySince), (false, true));
    });

    test('is a medicine with other times', () async {
      final l = await loss(
        (db) => db
            .update(db.schedules)
            .write(const SchedulesCompanion(times: Value([ClockTime(7, 0)]))),
      );
      expect((l!.doses, l.onlySince), (false, true));
    });

    test('is no matter of dates when the backup never had it', () async {
      await fill(source);
      await fillMore(source);
      final file = await BackupService(
        target,
        cost: quick,
      ).export(password, at: made);
      final service = BackupService(source);
      final l = await service.lossFrom(await service.open(file, password));
      expect((l!.doses, l.onlySince), (true, false));
    });
  });

  test('a wrong password says so and changes nothing', () async {
    await fill(source);
    await fill(target);
    final before = await dump(target);
    final file = await BackupService(
      source,
      cost: quick,
    ).export(password, at: madeAt);
    for (final wrong in ['', 'correct horse', '$password ']) {
      await expectLater(
        BackupService(target).open(file, wrong),
        throwsA(
          isA<WrongPassword>().having(
            (e) => e.message,
            'message',
            contains('Nothing was changed'),
          ),
        ),
      );
    }
    expect(await dump(target), before);
  });

  test('damaged, cut short and unrelated files are told apart', () async {
    await fill(source);
    final file = await BackupService(
      source,
      cost: quick,
    ).export(password, at: madeAt);
    final service = BackupService(target);
    for (final i in [8, 12, 40, file.length ~/ 2, file.length - 1]) {
      final bad = Uint8List.fromList(file)..[i] ^= 1;
      await expectLater(
        service.open(bad, password),
        throwsA(isA<DamagedBackup>()),
        reason: 'byte $i',
      );
    }
    for (final n in [8, 20, file.length - 1]) {
      await expectLater(
        service.open(Uint8List.sublistView(file, 0, n), password),
        throwsA(isA<DamagedBackup>()),
      );
    }
    for (final other in [Uint8List(0), utf8.encode('just some text file')]) {
      await expectLater(
        service.open(other, password),
        throwsA(isA<NotABackup>()),
      );
    }
  });

  test('a later file format, or one asking for too much memory, is refused '
      'straight away', () async {
    Future<Uint8List> file(int version, Map<String, Object> header) async {
      final h = utf8.encode(jsonEncode(header));
      final body = [
        ...ascii.encode('EVERYBIT'),
        version,
        ...(ByteData(4)..setUint32(0, h.length)).buffer.asUint8List(),
        ...h,
        ...List.filled(32, 0),
      ];
      final sum = await const DartSha256().hash(body);
      return Uint8List.fromList([...body, ...sum.bytes]);
    }

    final service = BackupService(target);
    await expectLater(
      service.open(await file(2, {}), password),
      throwsA(isA<NewerBackup>()),
    );
    final greedy = await file(1, {
      'kdf': 'argon2id',
      'memory': 262145,
      'iterations': 1,
      'salt': base64Encode(List.filled(16, 1)),
      'nonce': base64Encode(List.filled(12, 1)),
      'check': base64Encode(List.filled(32, 1)),
    });
    await expectLater(
      service.open(greedy, password),
      throwsA(isA<DamagedBackup>()),
    );
  });

  test('a file whose contents do not add up is refused', () async {
    await fill(source);
    await fillMore(source);
    final service = BackupService(source, cost: quick);
    final good = await BackupCodec.unlock(
      await service.export(password, at: madeAt),
      password,
    );
    Future<Uint8List> with_(void Function(Map<String, dynamic>) change) async {
      final copy = jsonDecode(jsonEncode(good)) as Map<String, dynamic>;
      change(copy);
      return BackupCodec.lock(copy, password, cost: quick);
    }

    for (final change in <void Function(Map<String, dynamic>)>[
      (m) => m['entries'][0]['tracker'] = 'nobody',
      (m) => m['entries'][0]['number'] = null,
      (m) => m['entries'].add(m['entries'][0]),
      (m) => m['trackers'][0]['type'] = 'mystery',
      (m) => m['entries'][0]['day'] = '2026-02-31',
      (m) => m.remove('usuals'),
      (m) => m['schedules'][0].remove('dose'),
      (m) => m['schedules'][0]['medicine'] = 'nobody',
    ]) {
      await expectLater(
        service.open(await with_(change), password),
        throwsA(isA<DamagedBackup>()),
      );
    }
    // Version 0.2.1 wrote no icons.
    final v3 = await service.open(
      await with_((m) {
        m['data_version'] = 3;
        for (final t in m['trackers'] as List) {
          (t as Map).remove('icon');
        }
      }),
      password,
    );
    expect(v3.trackers, isNotEmpty);
    expect(v3.trackers.every((t) => t.icon == null), isTrue);
    await expectLater(
      service.open(await with_((m) => m['data_version'] = 99), password),
      throwsA(isA<NewerBackup>()),
    );
  });

  test('if restoring fails halfway, everything stays as it was', () async {
    await fill(target);
    await fillMore(target);
    final before = await dump(target);
    await fill(source);
    final service = BackupService(source, cost: quick);
    final good = await service.open(
      await service.export(password, at: madeAt),
      password,
    );
    // Skips the checks in open() so that the database itself has to refuse.
    final broken = BackupContents(
      madeAt: madeAt,
      trackers: good.trackers,
      entries: [...good.entries, good.entries.first],
      usuals: good.usuals,
      medicines: good.medicines,
      schedules: good.schedules,
      doses: good.doses,
      explanations: good.explanations,
      preferences: good.preferences,
    );
    await expectLater(BackupService(target).restore(broken), throwsException);
    expect(await dump(target), before);
  });

  test('the file reveals nothing, and no two are alike', () async {
    await fill(source);
    final service = BackupService(source, cost: quick);
    final a = await service.export(password, at: madeAt);
    final b = await service.export(password, at: madeAt);
    expect(a, isNot(b));
    final text = latin1.decode(a);
    for (final s in ['Water', 'poha', 'Meals', 'tracker']) {
      expect(text.contains(s), isFalse);
    }
  });

  test('the real password setting works and takes real effort', () async {
    await fill(source);
    final service = BackupService(source);
    final clock = Stopwatch()..start();
    final file = await service.export(password, at: madeAt);
    stdout.writeln('Locking took ${clock.elapsedMilliseconds} ms');
    expect((await service.open(file, password)).entries, hasLength(4));
  });
}
