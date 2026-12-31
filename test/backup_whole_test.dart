import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/dart.dart';
import 'package:everybit/backup/backup_codec.dart';
import 'package:everybit/backup/backup_service.dart';
import 'package:everybit/data/database.dart';
import 'package:everybit/data/home_screen_store.dart';
import 'package:everybit/data/medicine_store.dart';
import 'package:everybit/data/repository.dart';
import 'package:everybit/domain/day.dart';
import 'package:everybit/domain/doses.dart';
import 'package:everybit/domain/health.dart';
import 'package:everybit/domain/medicine.dart';
import 'package:everybit/domain/tracker_type.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers.dart';
import 'service_helpers.dart';

/// Everything you enter yourself, by table. A backup is the only way to get it
/// back.
const backedUp = {
  'trackers',
  'entries',
  'usuals',
  'medicines',
  'schedules',
  'doses',
  'explanations',
  'preferences',
};

/// Left out on purpose.
const leftOut = {
  // On their way out.
  'deleted_entries',
  // Facts about this phone, and unfinished forms.
  'settings',
  // A copy of what Health Connect has.
  'health_records',
  'health_days',
};

/// Text that breaks what was only tried with plain words.
const awkward = [
  'पोहा, चाय ☕',
  '👩‍👩‍👧‍👦 e\u0301 \u{1F1EE}\u{1F1F3}',
  'שלום \u202E RTL \u202C عربى',
  'two\nlines\r\n\ttab',
  '"quotes" \\ \'; DROP TABLE entries; --',
  '\u0000 \u001F \uFEFF \u2028',
  '{"json": [1, null]}',
];

/// Puts at least one row in every table, with a value in every column.
Future<void> fillAll(EverybitDatabase db) async {
  final long = '${awkward.first} ' * 5000;
  final first = DateTime.fromMillisecondsSinceEpoch(1, isUtc: true);
  final last = DateTime.utc(2099, 12, 31, 23, 59, 59, 999);
  final leap = LocalDay(2028, 2, 29);
  for (final (i, type) in TrackerType.values.indexed) {
    await db
        .into(db.trackers)
        .insert(
          Tracker(
            id: 't$i',
            name: awkward[i],
            type: type,
            unit: awkward[1],
            usualAmount: .1 + .2,
            goalKind: GoalKind.values[i % 2],
            goalValue: 1e9,
            showOnToday: i.isEven,
            hidden: i == 3,
            sortOrder: i * 1000000007 - 5,
            createdAt: i.isEven ? first : last,
            icon: awkward[2],
            dayRule: DayRule.values[i % 2],
          ),
        );
  }
  final values = <String, (double?, String?)>{
    't0': (1e-12, null),
    't1': (0, null),
    't2': (5, null),
    't3': (null, long),
  };
  for (final (i, text) in awkward.indexed) {
    for (final MapEntry(key: t, value: (number, words)) in values.entries) {
      final tags = [text, ...awkward];
      await db
          .into(db.entries)
          .insert(
            Entry(
              id: 'e$t$i',
              trackerId: t,
              at: i.isEven ? first : last,
              offsetMinutes: i.isEven ? -720 : 840,
              day: i.isEven ? LocalDay(1969, 12, 31) : leap,
              number: i == 6 && t == 't0' ? 1e9 : number,
              words: words == null || i == 0 ? words : text,
              note: i == 1 ? null : text,
              tags: tags,
              createdAt: first,
              updatedAt: last,
            ),
          );
      await db
          .into(db.usuals)
          .insert(
            Usual(
              id: 'u$t$i',
              trackerId: t,
              label: text,
              number: number,
              words: words == null ? null : text,
              tags: i.isEven ? tags : const [],
              createdAt: last,
            ),
          );
    }
    await db
        .into(db.medicines)
        .insert(
          Medicine(
            id: 'm$i',
            name: text,
            dose: text,
            remind: i.isEven,
            stopped: i == 3,
            sortOrder: -i,
            createdAt: first,
          ),
        );
    await db
        .into(db.schedules)
        .insert(
          Schedule(
            id: 's$i',
            medicineId: 'm$i',
            firstDay: leap,
            lastDay: i == 0 ? null : leap.addDays(-1),
            times: i == 1
                ? const []
                : const [ClockTime(0, 0), ClockTime(23, 59)],
            weekdays: i == 2 ? const {7, 1, 6} : MedicineDraft.everyDay,
            dose: text,
            everyDays: i.isEven && i != 2 ? 366 : null,
            countFrom: i.isEven && i != 2 ? leap : null,
          ),
        );
    await db
        .into(db.doses)
        .insert(
          Dose(
            id: 'd$i',
            medicineId: 'm$i',
            day: leap,
            due: ClockTime(3 + i, 59),
            status: DoseStatus.values[i % 2],
            at: last,
            offsetMinutes: -210,
            createdAt: first,
            updatedAt: last,
          ),
        );
    await db
        .into(db.explanations)
        .insert(
          Explanation(
            id: 'x$i',
            question: text,
            answer: i == 0 ? long : text,
            facts: text,
            createdAt: last,
          ),
        );
    await db
        .into(db.preferences)
        .insert(Preference(key: 'key $text', value: text));
  }
  await db.into(db.settings).insert(const Setting(key: 'mine', value: 'here'));
  await db
      .into(db.healthDays)
      .insert(HealthDay(day: leap, metric: DayMetric.steps, value: 1));
}

/// A file with the right checksum, as someone could make who wants to do harm.
Future<Uint8List> sealed(List<int> body) async => Uint8List.fromList([
  ...body,
  ...(await const DartSha256().hash(body)).bytes,
]);

void main() {
  const password = 'पासवर्ड 🔑 with spaces ';
  final madeAt = DateTime.utc(2026, 12, 26, 10);
  late Repository source, target;
  setUp(() {
    source = memoryRepo();
    target = memoryRepo();
  });
  tearDown(() async {
    await source.db.close();
    await target.db.close();
  });
  Future<Uint8List> export(Repository r) =>
      BackupService(r, cost: quick).export(password, at: madeAt);
  Future<Map<String, List<String>>> entered(Repository r) =>
      allRows(r.db, except: leftOut);

  test('each table is in the backup, or left out for a reason', () async {
    final tables = {for (final t in source.db.allTables) t.actualTableName};
    expect(
      {...backedUp, ...leftOut},
      tables,
      reason:
          'A table is new or gone. If you enter what it holds yourself, add it '
          'to backup_service.dart and to fillAll() here. If not, say above why '
          'it can be left out.',
    );
    final inside = await BackupCodec.unlock(await export(source), password);
    expect(inside.keys.toSet(), {'data_version', 'made_at', ...backedUp});
  });

  test('every column of what you entered comes back, whatever is in '
      'it', () async {
    await fillAll(source.db);
    for (final t in source.db.allTables) {
      if (!backedUp.contains(t.actualTableName)) continue;
      for (final column in t.$columns) {
        final filled = await source.db
            .customSelect(
              'SELECT count(*) AS n FROM ${t.actualTableName} '
              'WHERE "${column.name}" IS NOT NULL',
            )
            .getSingle();
        expect(
          filled.read<int>('n'),
          greaterThan(0),
          reason:
              '${t.actualTableName}.${column.name} is new. Fill it in here, to '
              'see whether a backup keeps it.',
        );
      }
    }
    final before = await entered(source);
    final service = BackupService(target);
    final backup = await service.open(await export(source), password);
    expect(backup.madeAt, madeAt);
    // Twice, as you may not trust the first time.
    for (var i = 0; i < 2; i++) {
      await service.restore(backup);
      expect(await entered(target), before);
      expect(await target.lastBackup(), madeAt);
      expect(await service.lossFrom(backup), isNull);
    }
    // A backup of what came back is as good as the first.
    final again = await service.open(await export(target), password);
    await BackupService(source).restore(again);
    expect(await entered(source), before);
    // What belongs to the phone stayed there.
    expect(await source.db.select(source.db.settings).get(), hasLength(2));
    expect(await source.db.select(source.db.healthDays).get(), hasLength(1));
  });

  test('an empty app makes a backup too, which empties another', () async {
    await fillAll(target.db);
    final service = BackupService(target);
    final backup = await service.open(await export(source), password);
    final loss = await service.lossFrom(backup);
    expect((loss?.doses, loss?.onlySince), (true, false));
    await service.restore(backup);
    expect((await entered(target)).values, everyElement(isEmpty));
  });

  group('a damaged file', () {
    late Uint8List file;
    setUp(() async {
      await fill(source);
      file = await export(source);
    });

    test('is seen before you type a password, wherever the damage '
        'is', () async {
      await BackupCodec.check(file);
      final random = Random(1);
      for (var i = 0; i < file.length; i++) {
        final bad = Uint8List.fromList(file)..[i] ^= 1 << random.nextInt(8);
        await expectLater(
          BackupCodec.check(bad),
          // The first letters say what kind of file it is.
          throwsA(i < 8 ? isA<NotABackup>() : isA<DamagedBackup>()),
          reason: 'byte $i of ${file.length}',
        );
      }
      for (var n = 0; n < file.length; n++) {
        await expectLater(
          BackupCodec.check(Uint8List.sublistView(file, 0, n)),
          throwsA(n < 8 ? isA<NotABackup>() : isA<DamagedBackup>()),
          reason: 'cut to $n of ${file.length}',
        );
      }
      // Such as a download that went on too long.
      await expectLater(
        BackupCodec.check(Uint8List.fromList([...file, 0])),
        throwsA(isA<DamagedBackup>()),
      );
    });

    test('with a right checksum is still refused, wherever it was '
        'changed', () async {
      final body = file.sublist(0, file.length - 32);
      final header = 13 + ByteData.sublistView(file).getUint32(9);
      final random = Random(2);
      final before = await allRows(target.db);
      final service = BackupService(target);
      for (final i in [
        // All of what is readable, and some of the rest.
        for (var i = 8; i < header + 4; i++) i,
        for (var i = 0; i < 20; i++)
          header + random.nextInt(body.length - header),
        for (var i = 1; i <= 16; i++) body.length - i,
      ]) {
        final bad = Uint8List.fromList(body)..[i] ^= 1 << random.nextInt(8);
        await expectLater(
          service.open(await sealed(bad), password),
          throwsA(isA<BackupProblem>()),
          reason: 'byte $i of ${body.length}, which is now ${bad[i]}',
        );
      }
      expect(await allRows(target.db), before);
    });

    test('that asks for endless work is refused at once', () async {
      final start = [
        ...ascii.encode('EVERYBIT'),
        1, //
      ];
      Future<Uint8List> asking(Object? memory, Object? rounds) async {
        final h = utf8.encode(
          jsonEncode({
            'kdf': 'argon2id',
            'memory': memory,
            'iterations': rounds,
            'salt': base64Encode(List.filled(16, 1)),
            'nonce': base64Encode(List.filled(12, 1)),
            'check': base64Encode(List.filled(32, 1)),
          }),
        );
        return sealed([
          ...start,
          ...(ByteData(4)..setUint32(0, h.length)).buffer.asUint8List(),
          ...h,
          ...List.filled(32, 0),
        ]);
      }

      // This is how a right one of this kind fails.
      await expectLater(
        BackupCodec.unlock(await asking(1024, 1), password),
        throwsA(isA<WrongPassword>()),
      );
      final clock = Stopwatch()..start();
      for (final (memory, rounds) in [
        (1 << 40, 1),
        (0x7fffffffffffffff, 1),
        (1024, 1 << 40),
        (1024, 11),
        (1024, 0),
        (0, 1),
        (-1024, 1),
        (1024, -1),
        (1024.5, 1),
        ('1024', 1),
        (null, null),
      ]) {
        await expectLater(
          BackupCodec.unlock(await asking(memory, rounds), password),
          throwsA(isA<DamagedBackup>()),
          reason: '$memory KiB, $rounds times',
        );
      }
      expect(clock.elapsed, lessThan(const Duration(seconds: 5)));
      // A header that says it is longer than the file.
      for (final length in [0, 1000, 0x7fffffff, 0xffffffff]) {
        await expectLater(
          BackupCodec.unlock(
            await sealed([
              ...start,
              ...(ByteData(4)..setUint32(0, length)).buffer.asUint8List(),
              ...List.filled(64, 0),
            ]),
            password,
          ),
          throwsA(isA<DamagedBackup>()),
          reason: 'a header of $length',
        );
      }
    });
  });

  test('a password counts to the letter', () async {
    await fill(source);
    final file = await export(source);
    for (final wrong in [
      password.trim(),
      password.toUpperCase(),
      password.replaceFirst(' ', '\u00A0'),
      '$password\u0000',
    ]) {
      await expectLater(
        BackupCodec.unlock(file, wrong),
        throwsA(isA<WrongPassword>()),
        reason: wrong,
      );
    }
  });

  test('contents that make no sense are refused, or can at least be used '
      'without harm', () async {
    await fillAll(source.db);
    await source.db.delete(source.db.explanations).go();
    // Short, as this is about the shape of it.
    await source.db.customStatement(
      'UPDATE entries SET words = substr(words, 1, 20) WHERE length(words) > 99',
    );
    final good = await BackupCodec.unlock(await export(source), password);
    final random = Random(5);
    final service = BackupService(target);
    await service.restore(await service.open(await export(source), password));
    var refused = 0;
    for (var i = 0; i < 260; i++) {
      final data = jsonDecode(jsonEncode(good)) as Map<String, dynamic>;
      final what = _spoil(data, random);
      final file = await BackupCodec.lock(data, password, cost: quick);
      final before = await allRows(target.db);
      final BackupContents contents;
      try {
        contents = await service.open(file, password);
      } on BackupProblem {
        refused++;
        expect(await allRows(target.db), before);
        continue;
      } catch (e) {
        fail('$what is refused with $e');
      }
      await service.restore(contents);
      await _use(target, what);
    }
    expect(refused, inInclusiveRange(60, 250));
  });
}

/// Changes one thing somewhere in [data], and says what.
String _spoil(Map<String, dynamic> data, Random random) {
  final junk = [
    null,
    '',
    'junk',
    -1,
    0,
    1.5,
    1e300,
    0x7fffffffffffffff,
    true,
    <Object>[],
    <String, Object>{},
    ['x'],
  ][random.nextInt(12)];
  final key = data.keys.elementAt(random.nextInt(data.length));
  final value = data[key];
  if (value is! List || value.isEmpty || random.nextInt(12) == 0) {
    data[key] = junk;
    return '$key = $junk';
  }
  final i = random.nextInt(value.length);
  final row = value[i] as Map<String, dynamic>;
  final field = row.keys.elementAt(random.nextInt(row.length));
  if (random.nextInt(8) == 0) {
    row.remove(field);
    return '$key[$i] without $field';
  }
  row[field] = junk;
  return '$key[$i].$field = $junk';
}

/// Reads all of it the way the screens and the widget do.
Future<void> _use(Repository repo, String what) async {
  final now = DateTime(2026, 12, 26, 15);
  final medicines = MedicineStore(repo.db, now: () => now);
  try {
    await HomeScreenStore(repo).content(now);
    final all = await medicines.medicines();
    dosesOn(
      LocalDay(2028, 2, 29),
      medicines: all,
      schedules: await medicines.schedules(),
      doses: await medicines.doses(LocalDay(2028, 2, 28), LocalDay(2028, 3, 1)),
      now: now,
    );
    for (final m in all) {
      await medicines.next(m.id);
    }
    await repo.db.select(repo.db.entries).get();
  } catch (e, trace) {
    fail('The app fails on $what: $e\n$trace');
  }
}

/// A few things of each kind, as you would enter them.
Future<void> fill(Repository r) async {
  final w = await r.createTracker(water);
  await r.addEntry(w, at: at(2026, 12, 26, 9), number: 250, note: 'cold');
  await r.addUsual(w, label: 'Bottle', number: 750);
  await MedicineStore(r.db, now: () => DateTime(2026, 12, 26, 12)).create(
    const MedicineDraft(name: 'Iron', dose: '1', times: [ClockTime(21, 0)]),
  );
}
