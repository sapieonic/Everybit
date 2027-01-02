import 'dart:async';
import 'dart:convert';

import 'package:drift/drift.dart' show Value, driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:everybit/data/database.dart';
import 'package:everybit/data/health_store.dart';
import 'package:everybit/data/health_sync.dart';
import 'package:everybit/data/insights_store.dart';
import 'package:everybit/domain/day.dart';
import 'package:everybit/domain/health.dart';
import 'package:everybit/domain/health_connection.dart';
import 'package:everybit/domain/sleep.dart';
import 'package:everybit/platform/health_source.dart';
import 'package:flutter_test/flutter_test.dart';

import 'health_helpers.dart';

void main() {
  late CityZone zone;
  late DateTime now;
  late EverybitDatabase db;
  late HealthStore store;
  late FakeHealthSource source;
  late HealthSync sync;

  final today = LocalDay(2026, 12, 26);
  const steps = HealthKind.steps, sleep = HealthKind.sleep;

  setUp(() async {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    zone = CityZone('Asia/Kolkata');
    now = zone.at(2026, 12, 26, 15, 40);
    db = EverybitDatabase(NativeDatabase.memory());
    store = HealthStore(db, zone: zone);
    source = FakeHealthSource(() => now);
    sync = HealthSync(source, store, now: () => now);
  });
  tearDown(() => db.close());

  Future<void> connect() async {
    final a = await source.access();
    await store.saveAccess(
      supported: a.supported,
      granted: a.granted,
      history: a.history,
    );
  }

  /// [hour] on the day [back] days ago.
  DateTime t(int back, int hour, [int minute = 0]) {
    final d = today.addDays(-back).date;
    return zone.at(d.year, d.month, d.day, hour, minute);
  }

  SourceRecord walk(
    String id,
    int back,
    double count, {
    int hour = 10,
    String app = googleHealthApp,
  }) => SourceRecord(
    app: app,
    id: id,
    kind: steps,
    start: t(back, hour),
    end: t(back, hour + 1),
    number: count,
  );

  SourceRecord night(String id, int back, {int minutes = 420}) => SourceRecord(
    app: googleHealthApp,
    id: id,
    kind: sleep,
    start: t(back + 1, 23),
    end: t(back + 1, 23).add(Duration(minutes: minutes)),
    detail: stages([(SleepStage.light, minutes)]),
  );

  Future<double?> number(int back, DayMetric metric) async {
    final day = today.addDays(-back);
    return (await store.days(day, day))[day]?[metric];
  }

  Future<double?> stepsOn(int back) => number(back, DayMetric.steps);
  Future<Map<LocalDay, DayNumbers>> allDays() =>
      store.days(LocalDay(2000, 1, 1), LocalDay(2100, 1, 1));
  Future<List<String>> ids() async =>
      [for (final r in await db.select(db.healthRecords).get()) r.id]..sort();
  void later(Duration d) => now = now.add(d);

  test('does nothing before you connect', () async {
    source.put(walk('a', 0, 100));
    expect(await sync.run(force: true), isNull);
    expect(source.calls, isEmpty);
    expect(await ids(), isEmpty);
  });

  test('the first sync reads the last 30 days, whole days only', () async {
    source.put(walk('today', 0, 100));
    source.put(walk('29', 29, 200));
    // Still within 30 days, but the morning of that day is not.
    source.put(walk('30', 30, 300, hour: 20));
    source.put(night('night', 29));
    await connect();
    var older = 0;
    expect(await sync.run(onOlder: () => older++), isNull);
    expect(older, 1);
    expect(await stepsOn(0), 100);
    expect(await stepsOn(29), 200);
    expect(await stepsOn(30), isNull);
    expect(await number(29, DayMetric.asleepMinutes), 420);
    expect(await store.lastSync(), now);
    final first = {for (final s in (await store.kindSyncs()).values) s.first};
    expect(first, {today.addDays(-29)});
  });

  test('with the history permission it goes back a year, once', () async {
    source.history = HistoryAccess.on;
    source.put(walk('old', 364, 5));
    source.put(walk('older', 400, 5));
    await connect();
    expect(await sync.run(), isNull);
    expect(await stepsOn(364), 5);
    expect(await ids(), ['old']);
    source.reads.clear();
    later(const Duration(days: 2));
    expect(await sync.run(), isNull);
    // Only the last days are compared, not the whole year.
    final earliest = source.reads
        .map((r) => r.from)
        .reduce((a, b) => a.isBefore(b) ? a : b);
    expect(now.difference(earliest).inDays, 30);
  });

  test('history allowed later is added to what is there', () async {
    source.put(walk('a', 3, 10));
    source.put(walk('b', 60, 20));
    await connect();
    await sync.run();
    expect(await stepsOn(60), isNull);
    source.history = HistoryAccess.on;
    later(const Duration(hours: 1));
    await sync.run();
    expect(await stepsOn(60), 20);
    expect(await stepsOn(3), 10);
  });

  test('later syncs follow the bookmark: new, edited and deleted', () async {
    source.put(walk('a', 1, 100));
    source.put(walk('b', 2, 100));
    source.put(night('n', 1));
    await connect();
    await sync.run();
    source.calls.clear();

    later(const Duration(hours: 1));
    source.put(walk('c', 0, 50));
    source.put(walk('a', 1, 70)); // Edited.
    source.delete('b');
    source.put(night('n', 1, minutes: 300));
    expect(await sync.run(), isNull);
    expect(await stepsOn(0), 50);
    expect(await stepsOn(1), 70);
    expect(await stepsOn(2), isNull);
    expect(await number(1, DayMetric.asleepMinutes), 300);
    expect(source.calls.where((c) => c.startsWith('read')), isEmpty);
  });

  test('a record edited to another day leaves the old one', () async {
    source.put(walk('a', 1, 100));
    await connect();
    await sync.run();
    later(const Duration(hours: 1));
    source.put(walk('a', 2, 100));
    await sync.run();
    expect(await stepsOn(1), isNull);
    expect(await stepsOn(2), 100);
  });

  test('only the affected days are worked out again', () async {
    source.put(walk('a', 1, 100));
    source.put(walk('b', 5, 100));
    await connect();
    await sync.run();
    // A mark that would be overwritten if the day was touched.
    await db.customStatement('UPDATE health_days SET value = 1');
    later(const Duration(hours: 1));
    source.put(walk('c', 1, 50, hour: 12));
    await sync.run();
    expect(await stepsOn(1), 150);
    expect(await stepsOn(5), 1);
  });

  test(
    'a night that arrives later moves the readings of its evening',
    () async {
      source.put(
        SourceRecord(
          app: googleHealthApp,
          id: 'v',
          kind: HealthKind.variability,
          start: t(1, 23, 30),
          end: t(1, 23, 30),
          number: 44,
        ),
      );
      await connect();
      await sync.run();
      expect(await number(1, DayMetric.variability), 44);
      later(const Duration(hours: 1));
      source.put(night('n', 0));
      await sync.run();
      expect(await number(1, DayMetric.variability), isNull);
      expect(await number(0, DayMetric.variability), 44);
    },
  );

  test('changes come in pages, each saved with its own bookmark', () async {
    await connect();
    await sync.run();
    source.changesPerPage = 2;
    for (var i = 0; i < 5; i++) {
      source.put(walk('r$i', 0, 10, hour: i));
    }
    later(const Duration(hours: 1));
    // Fails on the third page.
    var pages = 0;
    source.before = (call) async {
      if (call == 'changes steps' && ++pages == 3) {
        throw const HealthSourceException(HealthTrouble.busy);
      }
    };
    final before = await store.lastSync();
    expect(await sync.run(), HealthProblem.interrupted);
    expect(await stepsOn(0), 40);
    expect(await store.lastSync(), before);
    source.before = null;
    expect(await sync.run(), isNull);
    expect(await stepsOn(0), 50);
  });

  test('a record that arrives during the first read is not missed', () async {
    await connect();
    source.found = (kind) {
      if (kind != steps) return;
      source.found = null;
      source.put(walk('late', 0, 10));
    };
    expect(await sync.run(), isNull);
    expect(await stepsOn(0), isNull);
    later(const Duration(hours: 1));
    await sync.run();
    expect(await stepsOn(0), 10);
  });

  test('a failure in the first read saves nothing of that kind', () async {
    for (var i = 0; i < 5; i++) {
      source.put(walk('r$i', 0, 10, hour: i));
    }
    source.put(night('n', 0));
    await connect();
    source.before = (call) async {
      if (call == 'page steps') {
        throw const HealthSourceException(HealthTrouble.failed);
      }
    };
    expect(await sync.run(), HealthProblem.failed);
    expect(sync.failed, {steps});
    expect((await store.kindSyncs()).keys, isNot(contains(steps)));
    // The other kinds are there already.
    expect(await number(0, DayMetric.asleepMinutes), 420);
    source.before = null;
    expect(await sync.run(), isNull);
    expect(await stepsOn(0), 50);
  });

  test(
    'a crash while saving changes neither the data nor the bookmark',
    () async {
      source.put(walk('a', 0, 10));
      await connect();
      await sync.run();
      final before = (await store.kindSyncs())[steps]!.bookmark;
      later(const Duration(hours: 1));
      source.put(walk('b', 0, 10, hour: 12));
      await db.customStatement(
        'CREATE TRIGGER crash BEFORE INSERT ON health_days '
        "BEGIN SELECT RAISE(ABORT, 'crash'); END",
      );
      expect(await sync.run(), HealthProblem.failed);
      expect(await ids(), ['a']);
      expect(await stepsOn(0), 10);
      expect((await store.kindSyncs())[steps]!.bookmark, before);
      await db.customStatement('DROP TRIGGER crash');
      expect(await sync.run(), isNull);
      expect(await stepsOn(0), 20);
    },
  );

  group('a record deleted without a word', () {
    Future<void> start() async {
      for (final back in [0, 3, 25]) {
        source.put(walk('$back', back, 100));
      }
      await connect();
      await sync.run();
      expect(await ids(), containsAll(['0', '25', '3']));
    }

    test('goes within a day', () async {
      await start();
      source
        ..deleteUnannounced('3')
        ..deleteUnannounced('25');
      later(const Duration(hours: 1));
      await sync.run();
      expect(await stepsOn(3), 100);
      later(const Duration(hours: 20));
      expect(await sync.run(), isNull);
      expect(await ids(), ['0']);
      expect(await stepsOn(3), isNull);
      expect(await stepsOn(25), isNull);

      // And not again until the next day.
      source.reads.clear();
      later(const Duration(hours: 1));
      await sync.run();
      expect(source.reads, isEmpty);
    });

    test('goes at once with Sync now, also today', () async {
      await start();
      source.deleteUnannounced('0');
      later(const Duration(minutes: 1));
      expect(await sync.run(force: true), isNull);
      expect(await ids(), ['25', '3']);
      expect(await stepsOn(0), isNull);
    });

    test('has everything older compared too', () async {
      source.history = HistoryAccess.on;
      source.put(walk('200', 200, 100));
      await start();
      source.deleteUnannounced('200');
      later(const Duration(days: 1));
      await sync.run();
      // Nothing recent has gone, so there is no reason to look that far.
      expect(await ids(), contains('200'));
      source.deleteUnannounced('25');
      later(const Duration(days: 1));
      expect(await sync.run(), isNull);
      expect(await ids(), ['0', '3']);
    });

    test('is found although the app is closed in the middle', () async {
      source.history = HistoryAccess.on;
      await start();
      for (final back in [3, 25]) {
        source.deleteUnannounced('$back');
      }
      var reads = 0;
      source.before = (call) async {
        if (call == 'read steps' && ++reads == 2) {
          throw const HealthSourceException(HealthTrouble.denied);
        }
      };
      later(const Duration(days: 1));
      await sync.run();
      expect(await ids(), ['0', '25']);
      source.before = null;
      sync = HealthSync(source, store, now: () => now);
      later(const Duration(hours: 1));
      expect(await sync.run(), isNull);
      expect(await ids(), ['0']);
    });

    test('may be too old to be shown, and then it stays', () async {
      source.history = HistoryAccess.on;
      source.put(walk('60', 60, 100));
      await start();
      source.history = HistoryAccess.off;
      source.deleteUnannounced('3');
      later(const Duration(days: 1));
      expect(await sync.run(), isNull);
      expect(await ids(), ['0', '25', '60']);
    });

    test('is looked for in a week of heart rate only', () async {
      await start();
      source.reads.clear();
      later(const Duration(days: 1));
      await sync.run();
      final from = [
        for (final r in source.reads)
          if (r.kind == HealthKind.heartRate) r.from,
      ].reduce((a, b) => a.isBefore(b) ? a : b);
      expect(now.difference(from).inDays, 7);
    });

    /// Opens the app once a day, for only [reads] reads.
    Future<void> shortVisits(int days, {int reads = 14}) async {
      for (var i = 0; i < days; i++) {
        later(const Duration(days: 1));
        var count = 0;
        source.before = (call) async {
          if (call.startsWith('read') && ++count > reads) {
            throw const HealthSourceException(HealthTrouble.denied);
          }
        };
        sync = HealthSync(source, store, now: () => now);
        await sync.run();
      }
      source.before = null;
    }

    SourceRecord pulse(int back) => SourceRecord(
      app: googleHealthApp,
      id: 'h$back',
      kind: HealthKind.heartRate,
      start: t(back, 10),
      end: t(back, 11),
      detail: HeartDetail([(second: 0, bpm: 60)]).encode(),
    );

    test(
      'waits until the first year is in, however short the visits',
      () async {
        source.history = HistoryAccess.on;
        await connect();
        await shortVisits(60);
        for (final s in (await store.kindSyncs()).values) {
          expect('${s.first}'.compareTo('2026-02-15'), isNegative);
        }
      },
    );
    test('is reached in short visits too', () async {
      source.history = HistoryAccess.on;
      source
        ..put(walk('25', 25, 100))
        ..put(walk('0', 0, 100));
      await connect();
      await sync.run();
      source.deleteUnannounced('25');
      await shortVisits(3);
      expect(await ids(), ['0']);
    });
    test('leaves older gaps to be filled once history is allowed', () async {
      source.put(walk('m0', 0, 1000, hour: 9));
      await connect();
      await sync.run();
      later(const Duration(days: 40));
      for (var back = -40; back <= 0; back++) {
        source.put(walk('e$back', back, 500, hour: 18));
      }
      source.expiredUpTo = 1;
      expect(await sync.run(), isNull);
      expect(await stepsOn(-5), isNull);
      later(const Duration(days: 1));
      expect(await sync.run(), isNull);
      source.history = HistoryAccess.on;
      later(const Duration(hours: 1));
      expect(await sync.run(force: true), isNull);
      for (var i = 0; i < 5; i++) {
        later(const Duration(days: 1));
        expect(await sync.run(), isNull);
      }
      expect((await store.kindSyncs())[steps]!.gaps, isEmpty);
      expect(await stepsOn(-5), 500);
    });
    test('has the older days compared once history is allowed', () async {
      source.history = HistoryAccess.on;
      source
        ..put(walk('60', 60, 100))
        ..put(walk('3', 3, 100))
        ..put(walk('0', 0, 100));
      await connect();
      await sync.run();
      source.history = HistoryAccess.off;
      source
        ..deleteUnannounced('60')
        ..deleteUnannounced('3');
      later(const Duration(days: 1));
      await sync.run();
      expect(await ids(), ['0', '60']);
      later(const Duration(days: 1));
      await sync.run();
      source.history = HistoryAccess.on;
      later(const Duration(hours: 1));
      await sync.run(force: true);
      expect(await ids(), ['0']);
    });
    test('goes from heart rate after ten days away', () async {
      source.history = HistoryAccess.on;
      for (var b = 0; b < 30; b++) {
        source.put(pulse(b));
      }
      await connect();
      await sync.run();
      for (final id in [...source.records.keys]) {
        source.deleteUnannounced(id);
      }
      later(const Duration(days: 10));
      await sync.run();
      for (var i = 0; i < 40; i++) {
        later(const Duration(days: 1));
        await sync.run(force: true);
      }
      expect(await ids(), isEmpty);
    });
    test('goes from heart rate after a few days away', () async {
      source.history = HistoryAccess.on;
      for (var b = 0; b < 60; b++) {
        source.put(pulse(b));
      }
      await connect();
      await sync.run();
      later(const Duration(days: 1));
      await sync.run();
      for (final id in [...source.records.keys]) {
        source.deleteUnannounced(id);
      }
      later(const Duration(days: 4));
      await sync.run();
      later(const Duration(days: 1));
      await sync.run();
      expect(await ids(), isEmpty);
    });
    test('is found although an older piece always fails', () async {
      source.history = HistoryAccess.on;
      source
        ..put(walk('0', 0, 100))
        ..put(walk('3', 3, 100))
        ..put(walk('5', 5, 100));
      await connect();
      await sync.run();
      source.deleteUnannounced('5');
      source.before = (call) async {
        if (call == 'read steps' &&
            now.difference(source.reads.last.from).inDays > 100) {
          throw const HealthSourceException(HealthTrouble.failed);
        }
      };
      later(const Duration(days: 1));
      await sync.run();
      expect(await ids(), ['0', '3']);
      source.deleteUnannounced('3');
      for (var i = 0; i < 10; i++) {
        later(const Duration(days: 1));
        await sync.run();
      }
      expect(await ids(), ['0']);
    });
    test('is found although the first year can never be read', () async {
      source.history = HistoryAccess.on;
      source.before = (call) async {
        if (call == 'read steps' &&
            now.difference(source.reads.last.from).inDays > 100) {
          throw const HealthSourceException(HealthTrouble.failed);
        }
      };
      await start();
      source.deleteUnannounced('3');
      for (var i = 0; i < 10; i++) {
        later(const Duration(days: 1));
        sync = HealthSync(source, store, now: () => now);
        await sync.run();
      }
      expect(await ids(), ['0', '25']);
    });

    test('is not one that was hidden during the read', () async {
      source.history = HistoryAccess.on;
      source
        ..put(walk('60', 60, 100))
        ..put(walk('3', 3, 100))
        ..put(walk('0', 0, 100));
      await connect();
      await sync.run();
      source.deleteUnannounced('3');
      later(const Duration(days: 1));
      var n = 0;
      source.before = (call) async {
        if (call == 'read steps' && ++n == 4) {
          source.history = HistoryAccess.off;
        }
      };
      await sync.run();
      source.before = null;
      expect(await ids(), ['0', '60']);
    });
    test('is not one that is hidden when the clocks go back', () async {
      zone.city = 'Europe/Berlin';
      now = zone.at(2026, 11, 9, 20);
      SourceRecord w(String id, DateTime at) => SourceRecord(
        app: googleHealthApp,
        id: id,
        kind: sleep,
        start: at,
        end: at.add(const Duration(hours: 7)),
        detail: stages([(SleepStage.light, 420)]),
      );
      source.put(w('night', zone.at(2026, 10, 12, 0, 20)));
      source.put(w('other', zone.at(2026, 11, 8, 0, 20)));
      await connect();
      await sync.run();
      expect(await ids(), ['night', 'other']);
      now = zone.at(2026, 11, 10, 23, 40);
      expect(await sync.run(), isNull);
      expect(source.records.keys, contains('night'));
      expect(await ids(), ['night', 'other']);
    });
    test('is not one that arrives during the comparison', () async {
      source
        ..put(walk('0', 0, 1))
        ..put(walk('10', 10, 1));
      await connect();
      await sync.run();
      later(const Duration(days: 1));
      source.found = (k) {
        if (k == steps && !source.records.containsKey('x')) {
          source.put(walk('x', 9, 1));
        }
      };
      await sync.run();
      await sync.run(force: true);
      expect(await ids(), ['0', '10', 'x']);
    });
  });

  group('an expired bookmark', () {
    test('rereads the missing days and drops what has gone', () async {
      source.put(walk('a', 1, 100));
      source.put(walk('b', 2, 100));
      await connect();
      await sync.run();
      later(const Duration(days: 40));
      source.put(walk('new', -38, 7));
      source.put(walk('late', 1, 5, hour: 12));
      source.history = HistoryAccess.on;
      source.delete('b');
      source.expiredUpTo = 2;
      source.reads.clear();
      expect(await sync.run(), isNull);
      expect(await stepsOn(-38), 7);
      expect(await stepsOn(1), 105);
      expect(await stepsOn(2), isNull);
      // The last week first, and the evening before that.
      final read = source.reads.firstWhere((r) => r.kind == steps);
      expect(read.from, zone.startOf(today.addDays(40 - 7)));
    });

    test('follows a record that was moved to another day', () async {
      source
        ..put(walk('a', 5, 100))
        ..put(walk('b', 0, 1));
      await connect();
      await sync.run();
      later(const Duration(days: 40));
      source.put(walk('a', -38, 70));
      source.expiredUpTo = 2;
      expect(await sync.run(), isNull);
      expect(await stepsOn(-38), 70);
      expect(await stepsOn(5), isNull);
    });

    test('never deletes what may only be too old to be shown', () async {
      source.put(walk('old', 1, 100));
      await connect();
      await sync.run();
      later(const Duration(days: 40));
      source.expiredUpTo = 1;
      expect(await sync.run(), isNull);
      expect(await stepsOn(1), 100);
    });
  });

  test('after a pause, heart rate is read by the day and not as one batch of '
      'changes', () async {
    const heart = HealthKind.heartRate;
    SourceRecord pulse(String id, int back, double bpm) => SourceRecord(
      app: googleHealthApp,
      id: id,
      kind: heart,
      start: t(back, 10),
      end: t(back, 11),
      detail: HeartDetail([(second: 0, bpm: bpm)]).encode(),
    );
    final calls = <String>[];
    source.before = (call) async => calls.add(call);
    Future<List<LocalDay>> days() async =>
        (await store.days(today.addDays(-40), today.addDays(40))).entries
            .where((e) => e.value[DayMetric.averageHeartRate] != null)
            .map((e) => e.key)
            .toList();

    source.put(pulse('old', 20, 60));
    await connect();
    await sync.run();
    calls.clear();
    later(const Duration(hours: 5));
    source.put(pulse('a', 0, 70));
    await sync.run();
    expect(calls, contains('changes heart_rate'));

    later(const Duration(days: 9));
    source.put(pulse('b', -1, 80));
    source.put(pulse('c', -9, 90));
    calls.clear();
    source.reads.clear();
    expect(await sync.run(), isNull);
    expect(calls, isNot(contains('changes heart_rate')));
    expect(calls, contains('changes steps'));
    // Every day is there. What is new was read first, and the older days were
    // compared a piece at a time.
    expect(await days(), [
      today.addDays(-20),
      today,
      today.addDays(1),
      today.addDays(9),
    ]);
    final reads = source.reads.where((r) => r.kind == heart);
    expect(now.difference(reads.first.from).inDays, lessThanOrEqualTo(12));
    for (final r in reads) {
      expect(r.to.difference(r.from).inDays, lessThanOrEqualTo(16));
    }

    // After more than two weeks, the older days follow in pieces.
    later(const Duration(days: 20));
    source.put(pulse('d', -12, 95));
    expect(await sync.run(), isNull);
    expect(await days(), contains(today.addDays(12)));
  });

  group('heart rate that arrives late during a pause', () {
    const heart = HealthKind.heartRate;
    void pulse(String id, int back, [double bpm = 60]) => source.put(
      SourceRecord(
        app: googleHealthApp,
        id: id,
        kind: heart,
        start: t(back, 10),
        end: t(back, 11),
        detail: HeartDetail([(second: 0, bpm: bpm)]).encode(),
      ),
    );
    Future<double?> average(int back) =>
        number(back, DayMetric.averageHeartRate);
    Future<KindSync> state() async => (await store.kindSyncs())[heart]!;

    /// How often a day 200 days ago was read since the last time.
    int looks() {
      // Every read starts a day early, for what crosses midnight.
      final day = t(200, 10), dayBefore = t(201, 10);
      final n = source.reads
          .where(
            (r) =>
                r.kind == heart &&
                r.from.isBefore(dayBefore) &&
                r.to.isAfter(day),
          )
          .length;
      source.reads.clear();
      return n;
    }

    test('is found within the last 30 days, also when edited or deleted, but '
        'not one that is hidden', () async {
      pulse('hidden', 28);
      pulse('edited', 15);
      pulse('deleted', 14);
      await connect();
      await sync.run();
      later(const Duration(days: 4));
      pulse('new', 20, 70);
      pulse('edited', 15, 80);
      source.delete('deleted');
      expect(await sync.run(), isNull);
      expect(await average(20), 70);
      expect(await average(15), 80);
      expect(await average(14), isNull);
      expect(await average(28), 60);
      expect((await state()).recheckTo, isNull);
    });

    test('is found further back too, but not looked for more than once a week, '
        'and not forgotten', () async {
      source.history = HistoryAccess.on;
      await connect();
      await sync.run();
      looks();

      later(const Duration(days: 3));
      pulse('a', 200, 61);
      await sync.run();
      expect(await average(200), 61);
      expect(looks(), 1);

      // Again, so soon that it has to wait.
      later(const Duration(days: 3));
      pulse('b', 201, 62);
      await sync.run();
      expect(await average(201), isNull);
      expect(looks(), 0);
      expect((await state()).owed, isTrue);

      // The app was closed, and from now on it is opened every day.
      sync = HealthSync(source, store, now: () => now);
      for (var i = 0; i < 5; i++) {
        later(const Duration(days: 1));
        await sync.run();
      }
      expect(await average(201), 62);
      expect(looks(), 1);
      expect((await state()).owed, isFalse);
      for (var i = 0; i < 9; i++) {
        later(const Duration(days: 1));
        await sync.run();
      }
      expect(looks(), 0);
    });

    test('is found although every look back is interrupted, with a new pause '
        'in between', () async {
      source.history = HistoryAccess.on;
      await connect();
      await sync.run();
      pulse('a', 330, 61);
      var pieces = 0;
      source.before = (call) async {
        if (call == 'read heart_rate' &&
            source.reads.last.to.isBefore(t(30, 0)) &&
            ++pieces > 6) {
          throw const HealthSourceException(HealthTrouble.busy);
        }
      };
      for (var i = 0; i < 4; i++) {
        later(const Duration(days: 3));
        // By now, the look back has passed this day.
        if (i == 2) pulse('b', 60, 62);
        pieces = 0;
        sync = HealthSync(source, store, now: () => now);
        await sync.run();
        // It carried on instead of starting again.
        expect(await average(330), i < 3 ? isNull : 61, reason: '$i');
        if (i == 2) expect(await average(60), isNull);
      }
      source.before = null;
      for (var i = 0; i < 8; i++) {
        later(const Duration(days: 1));
        await sync.run();
      }
      expect(await average(60), 62);
    });

    for (final off in [false, true]) {
      test('is found on the first day in reach, although it was further back '
          'before${off ? ', and heart rate was off' : ''}', () async {
        source.history = HistoryAccess.on;
        pulse('a', 45);
        await connect();
        await sync.run();
        source.history = HistoryAccess.off;
        if (off) {
          source.granted.remove(heart);
          later(const Duration(hours: 1));
          await sync.run();
          source.granted.add(heart);
        }
        later(const Duration(days: 3));
        pulse('a', 26, 70);
        // Without the permission, this can't be told from the visible end of a
        // record that began out of reach.
        await sync.run();
        expect(await average(26), isNull);
        source.history = HistoryAccess.on;
        later(const Duration(hours: 1));
        await sync.run();
        expect(await average(26), 70);
        expect(await average(45), isNull);
      });
    }

    test('is found although something else has gone without a word', () async {
      source.history = HistoryAccess.on;
      pulse('gone', 200);
      await connect();
      await sync.run();
      source.history = HistoryAccess.off;
      // Everything older has to be compared, and can't be yet.
      later(const Duration(days: 16));
      await sync.run();
      // This arrives when it is already too old to be shown, but is not as old
      // as what was left to compare.
      later(const Duration(days: 12));
      pulse('late', 8, 70);
      source.deleteUnannounced('gone');
      await sync.run();
      expect(await average(8), isNull);
      source.history = HistoryAccess.on;
      later(const Duration(hours: 1));
      await sync.run();
      expect(await average(200), isNull);
      expect(await average(8), 70);
    });

    test(
      'is not looked for twice when history is allowed after a pause',
      () async {
        await connect();
        for (var i = 0; i < 20; i++) {
          later(const Duration(days: 3));
          await sync.run();
        }
        expect((await state()).owed, isTrue);
        looks();
        // This day was read long ago. The other is still to come.
        pulse('known', 26, 64);
        pulse('far', 200, 61);
        later(const Duration(days: 3));
        source.history = HistoryAccess.on;
        await sync.run();
        expect(looks(), 1);
        expect(await average(200), 61);
        expect(await average(26), 64);
        expect((await state()).owed, isFalse);
        for (var i = 0; i < 9; i++) {
          later(const Duration(days: 1));
          await sync.run();
        }
        expect(looks(), 0);
      },
    );

    test('waits for the history permission', () async {
      source.history = HistoryAccess.on;
      await connect();
      await sync.run();
      source.history = HistoryAccess.off;
      later(const Duration(days: 3));
      pulse('a', 200, 61);
      await sync.run();
      expect(await average(200), isNull);
      later(const Duration(days: 1));
      source.history = HistoryAccess.on;
      await sync.run();
      expect(await average(200), 61);
    });

    test('was missed by an earlier version, and is found once', () async {
      source.history = HistoryAccess.on;
      pulse('near', 20);
      pulse('far', 200);
      await connect();
      await sync.run();
      // As that version left it.
      await db.delete(db.healthRecords).go();
      await db.delete(db.healthDays).go();
      final old = jsonDecode((await state()).encode()) as Map
        ..remove('owed')
        ..remove('looked');
      await store.saveSync(heart, KindSync.decode(jsonEncode(old)));
      expect((await state()).owed, isFalse);
      await (db.delete(
        db.settings,
      )..where((s) => s.key.equals('health_caught_up'))).go();

      later(const Duration(hours: 1));
      looks();
      sync = HealthSync(source, store, now: () => now);
      expect(await sync.run(), isNull);
      expect(await average(20), 60);
      expect(await average(200), 60);
      expect(looks(), 1);
      for (var i = 0; i < 9; i++) {
        later(const Duration(days: 1));
        await sync.run();
      }
      expect(looks(), 0);
    });
  });

  group('a night with a part that ended before midnight', () {
    SourceRecord part(
      String id,
      DateTime start,
      int minutes, {
      HealthKind kind = sleep,
    }) => SourceRecord(
      app: googleHealthApp,
      id: id,
      kind: kind,
      start: start,
      end: start.add(Duration(minutes: minutes)),
      detail: stages([(SleepStage.light, minutes)]),
    );
    late SourceRecord early, rest;
    setUp(() {
      early = part('early', t(2, 22), 100);
      rest = part('rest', t(1, 0, 30), 360);
    });

    /// Asleep on the day before and on the day you woke up, as the totals and
    /// as the Sleep screen say.
    Future<(double?, double?)> asleep() async {
      final all = <double?>[];
      for (final back in [2, 1]) {
        final total = await number(back, DayMetric.asleepMinutes);
        final night = DaySleep.of(
          await store.watchSleep(today.addDays(-back)).first,
        ).night;
        expect(night?.asleep.toDouble(), total, reason: '$back days ago');
        all.add(total);
      }
      return (all.first, all.last);
    }

    Future<void> next() async {
      later(const Duration(hours: 1));
      expect(await sync.run(), isNull);
    }

    test(
      'is one night, with its readings and its place on the day line',
      () async {
        source.put(early);
        source.put(rest);
        for (final (id, at, value) in [
          ('v1', t(2, 22, 30), 40.0),
          ('v2', t(1, 3), 60.0),
        ]) {
          source.put(
            SourceRecord(
              app: googleHealthApp,
              id: id,
              kind: HealthKind.variability,
              start: at,
              end: at,
              number: value,
            ),
          );
        }
        await connect();
        await sync.run();
        expect(await asleep(), (null, 460.0));
        expect(await number(1, DayMetric.variability), 50);
        expect(await number(2, DayMetric.variability), isNull);
        final evening = await InsightsStore(db)
            .watchReadings(today.addDays(-2))
            .first;
        expect(evening.where((r) => r.kind == sleep).map((r) => r.id), [
          'early',
          'rest',
        ]);
      },
    );

    test('is put together whichever part comes first', () async {
      await connect();
      source.put(early);
      await sync.run();
      expect(await asleep(), (100.0, null));
      source.put(rest);
      await next();
      expect(await asleep(), (null, 460.0));

      source.delete('early');
      await next();
      expect(await asleep(), (null, 360.0));
      source.put(early);
      await next();
      expect(await asleep(), (null, 460.0));
    });

    test('comes apart when the other part goes, moves or shrinks', () async {
      source.put(early);
      source.put(rest);
      await connect();
      await sync.run();
      source.delete('rest');
      await next();
      expect(await asleep(), (100.0, null));

      source.put(rest);
      await next();
      expect(await asleep(), (null, 460.0));
      // Now more than six hours later.
      source.put(part('rest', t(1, 5, 45), 100));
      await next();
      expect(await asleep(), (100.0, 100.0));
      source.put(rest);
      await next();
      expect(await asleep(), (null, 460.0));
      // The early part is now a doze, more than two hours before the rest.
      source.put(part('early', t(2, 21, 40), 40));
      await next();
      expect(await asleep(), (null, 360.0));
    });

    test('has any number of parts, and a nap before 20:00 is none', () async {
      source.put(part('nap', t(2, 19, 30), 45));
      source.put(part('a', t(2, 20, 30), 30));
      source.put(part('b', t(2, 22), 60));
      source.put(rest);
      await connect();
      await sync.run();
      expect(await asleep(), (null, 450.0));
      final before = DaySleep.of(
        await store.watchSleep(today.addDays(-2)).first,
      );
      expect(before.naps.single.asleep, 45);
      // Without the part in the middle, the first is too long before the rest.
      source.delete('b');
      await next();
      expect(await number(1, DayMetric.asleepMinutes), 360);
    });

    test('is one night after a long break awake', () async {
      source.put(early);
      source.put(part('rest', t(1, 3), 210));
      await connect();
      await sync.run();
      expect(await asleep(), (null, 310.0));
    });

    test('that an earlier version cut short is added up again once', () async {
      // Both parts end on the same day, so only the numbers change.
      source.put(part('early', t(2, 22), 150));
      source.put(part('rest', t(1, 3), 210));
      await connect();
      await sync.run();
      expect(await asleep(), (null, 360.0));
      Future<void> asBefore() =>
          (db.update(db.healthDays)
                ..where((d) => d.metric.equalsValue(DayMetric.asleepMinutes)))
              .write(const HealthDaysCompanion(value: Value(210)));
      Future<void> caughtUp(String version) => db
          .into(db.settings)
          .insertOnConflictUpdate(
            Setting(key: 'health_caught_up', value: version),
          );
      final heart = (await store.kindSyncs())[HealthKind.heartRate]!.encode();

      await asBefore();
      await caughtUp('1');
      // Even if Health Connect has nothing to say.
      source.availability = HealthAvailability.missing;
      later(const Duration(hours: 1));
      await sync.run();
      expect(await asleep(), (null, 360.0));
      // What the version before did by itself isn't done again.
      expect((await store.kindSyncs())[HealthKind.heartRate]!.encode(), heart);

      await asBefore();
      later(const Duration(hours: 1));
      await sync.run();
      expect(await number(1, DayMetric.asleepMinutes), 210);
    });

    test('that an earlier version split is put together once', () async {
      source.put(early);
      source.put(rest);
      await connect();
      await sync.run();
      // As that version left it.
      Future<void> split() async {
        final evening = today.addDays(-2);
        await (db.update(db.healthRecords)..where((r) => r.id.equals('early')))
            .write(HealthRecordsCompanion(day: Value(evening)));
        await (db.update(db.healthDays)
              ..where((d) => d.metric.equalsValue(DayMetric.asleepMinutes)))
            .write(const HealthDaysCompanion(value: Value(360)));
        await db
            .into(db.healthDays)
            .insert(
              HealthDay(
                day: evening,
                metric: DayMetric.asleepMinutes,
                value: 100,
              ),
            );
      }

      await split();
      await (db.delete(
        db.settings,
      )..where((s) => s.key.equals('health_caught_up'))).go();
      expect(await asleep(), (100.0, 360.0));
      // Even if Health Connect has nothing to say.
      source.availability = HealthAvailability.missing;
      later(const Duration(hours: 1));
      await sync.run();
      expect(await asleep(), (null, 460.0));

      await split();
      later(const Duration(hours: 1));
      await sync.run();
      expect(await asleep(), (100.0, 360.0));
    });
  });

  test('calories that an earlier version counted twice are added up again '
      'once', () async {
    SourceRecord burned(String id, DateTime from, int hours, double kcal) =>
        SourceRecord(
          app: googleHealthApp,
          id: id,
          kind: HealthKind.calories,
          start: from,
          end: from.add(Duration(hours: hours)),
          number: kcal,
        );
    source.put(burned('day', t(2, 0), 24, 2300));
    source.put(burned('run', t(2, 18), 1, 600));
    await connect();
    await sync.run();
    expect(await number(2, DayMetric.calories), 2300);

    Future<void> asBefore() =>
        (db.update(db.healthDays)
              ..where((d) => d.metric.equalsValue(DayMetric.calories)))
            .write(const HealthDaysCompanion(value: Value(2900)));
    await asBefore();
    await db
        .into(db.settings)
        .insertOnConflictUpdate(
          const Setting(key: 'health_caught_up', value: '2'),
        );
    // Even if Health Connect has nothing to say.
    source.availability = HealthAvailability.missing;
    later(const Duration(hours: 1));
    await sync.run();
    expect(await number(2, DayMetric.calories), 2300);

    await asBefore();
    later(const Duration(hours: 1));
    await sync.run();
    expect(await number(2, DayMetric.calories), 2900);
  });

  test('months of data that arrive at once are all read', () async {
    // Connected before Google Health was allowed to share.
    await connect();
    await sync.run();
    later(const Duration(hours: 1));
    for (var back = 0; back < 30; back++) {
      source.put(walk('r$back', back, 100));
    }
    // Too much for one page, which looks the same as an expired bookmark.
    source.expiredUpTo = 0;
    expect(await sync.run(), isNull);
    for (var back = 0; back < 30; back++) {
      expect(await stepsOn(back), 100, reason: '$back days ago');
    }
  });

  test('rereading older days carries on after an interruption', () async {
    source.put(walk('a', 20, 100));
    await connect();
    await sync.run();
    later(const Duration(hours: 1));
    source.put(walk('b', 20, 11, hour: 12));
    source.expiredUpTo = 1;
    var reads = 0;
    source.before = (call) async {
      if (call == 'read steps' && ++reads == 2) {
        throw const HealthSourceException(HealthTrouble.denied);
      }
    };
    expect(await sync.run(), isNull);
    expect(await stepsOn(20), 100);
    source.before = null;
    later(const Duration(minutes: 1));
    expect(await sync.run(), isNull);
    expect(await stepsOn(20), 111);
  });

  test('a bookmark that is refused is replaced', () async {
    await connect();
    await sync.run();
    later(const Duration(hours: 1));
    source.put(walk('a', 0, 100));
    source.before = (call) async {
      if (call == 'changes steps') {
        throw const HealthSourceException(HealthTrouble.failed);
      }
    };
    expect(await sync.run(), isNull);
    expect(await stepsOn(0), 100);
  });

  test('a kind that always fails holds up nothing else', () async {
    const skin = HealthKind.skinTemperature;
    source.put(walk('a', 0, 100));
    source.put(walk('b', 20, 100));
    source.put(walk('other', 0, 5, app: phoneItself));
    await connect();
    source.before = (call) async {
      if (call.endsWith(skin.code)) {
        throw const HealthSourceException(HealthTrouble.failed);
      }
    };
    for (var i = 0; i < 2; i++) {
      expect(await sync.run(), HealthProblem.failed);
      expect(sync.failed, {skin});
      expect(await store.lastSync(), now);
      expect(await stepsOn(0), 100);
      expect(await stepsOn(20), 100);
      later(const Duration(hours: 1));
    }
    // Nor does it stand in the way of another source.
    expect(await sync.switchTo(phoneItself), isNull);
    expect(await stepsOn(0), 5);
    source.before = null;
    later(const Duration(minutes: 1));
    expect(await sync.run(), isNull);
    expect(sync.failed, isEmpty);
    expect((await store.kindSyncs())[skin]!.first, today.addDays(-29));
  });

  test('when everything fails, nothing counts as synced', () async {
    await connect();
    source.before = (_) async =>
        throw const HealthSourceException(HealthTrouble.failed);
    expect(await sync.run(), HealthProblem.failed);
    expect(sync.failed, isEmpty);
    expect(await store.lastSync(), isNull);
  });

  test('coming back in the middle of a sync finishes it', () async {
    source.put(walk('a', 0, 100));
    await connect();
    final gate = Completer<void>();
    var calls = 0;
    source.before = (call) async {
      if (calls++ > 0) return;
      await gate.future;
      throw const HealthSourceException(HealthTrouble.denied);
    };
    final first = sync.run();
    await pumpEventQueue();
    // Back on screen, while the old call has yet to fail.
    final second = sync.run();
    gate.complete();
    expect(await Future.wait([first, second]), [null, null]);
    expect(await stepsOn(0), 100);
  });

  test('an interrupted sync is repeated the next time, however soon', () async {
    await connect();
    await sync.run();
    source.put(walk('a', 0, 100));
    source.before = (_) async =>
        throw const HealthSourceException(HealthTrouble.denied);
    expect(await sync.run(force: true), HealthProblem.interrupted);
    source.before = null;
    expect(await sync.run(), isNull);
    expect(await stepsOn(0), 100);
  });

  test('Sync now goes in between the older days', () async {
    source.put(walk('old', 25, 7));
    await connect();
    final gate = Completer<void>();
    final older = Completer<void>();
    var reads = 0;
    source.before = (call) async {
      if (call == 'read steps' && ++reads == 2) await gate.future;
    };
    final first = sync.run(onOlder: older.complete);
    await older.future;
    await pumpEventQueue();
    source.put(walk('new', 0, 100));
    var tapped = false;
    final tap = sync.run(force: true).then((p) {
      tapped = true;
      return p;
    });
    // The rest of the older days has to wait for the tap.
    source.before = (call) async {
      if (call == 'read distance') expect(tapped, isTrue);
    };
    gate.complete();
    expect(await tap, isNull);
    expect(await stepsOn(0), 100);
    expect(await stepsOn(25), isNull);
    expect(await first, isNull);
    expect(await stepsOn(25), 7);
  });

  test('Sync now, asked for while an automatic sync looks for what is new, '
      'comes before the older days too', () async {
    source.put(walk('a', 0, 100));
    await connect();
    final reading = Completer<void>(), gate = Completer<void>();
    source.before = (call) async {
      if (call != 'read steps') return;
      if (source.reads.last.to.isBefore(t(5, 0))) {
        // The older days take for ever.
        await gate.future;
      } else if (!reading.isCompleted) {
        reading.complete();
        await Future<void>.delayed(Duration.zero);
      }
    };
    final first = sync.run();
    await reading.future;
    final asked = [sync.run(force: true), sync.run(force: true)];
    for (final a in asked) {
      expect(await a.timeout(const Duration(seconds: 5)), isNull);
    }
    expect(await stepsOn(0), 100);
    gate.complete();
    expect(await first, isNull);
  });

  test('Sync now is answered when the sync before it fails', () async {
    source.put(walk('a', 0, 100));
    await connect();
    late Future<HealthProblem?> asked;
    var failed = false;
    source.before = (call) async {
      if (failed) return;
      failed = true;
      asked = sync.run(force: true);
      throw const HealthSourceException(HealthTrouble.busy);
    };
    await sync.run();
    expect(await asked.timeout(const Duration(seconds: 5)), isNull);
    expect(await stepsOn(0), 100);
  });

  test('a new source doesn’t wait for the older days of the last', () async {
    source.put(walk('mine', 25, 7));
    source.put(walk('theirs', 25, 9, app: phoneItself));
    await connect();
    late Future<HealthProblem?> switched;
    await sync.run(onOlder: () => switched = sync.switchTo(phoneItself));
    // Left off after a piece, well before the 30th day.
    final first = (await store.kindSyncs())[HealthKind.weight]!.first;
    expect(first, today.addDays(-6));
    expect(await switched, isNull);
    expect(await stepsOn(25), 9);
    expect(await ids(), ['theirs']);
  });

  group('permissions', () {
    test('one that is added later reads just that kind, at once', () async {
      source.granted = {steps};
      source.put(night('n', 0));
      await connect();
      await sync.run();
      expect(await number(0, DayMetric.asleepMinutes), isNull);
      source.calls.clear();
      source.granted = {steps, sleep};
      later(const Duration(minutes: 1)); // Too soon for the others.
      expect(await sync.run(), isNull);
      expect(await number(0, DayMetric.asleepMinutes), 420);
      expect(source.calls.where((c) => c.endsWith('steps')), isEmpty);
    });

    test('one that is taken away keeps its numbers, and catches up when it is '
        'back', () async {
      source.put(walk('a', 0, 100));
      await connect();
      await sync.run();
      source.granted = {...HealthKind.values}..remove(steps);
      later(const Duration(days: 3));
      expect(await sync.run(), isNull);
      expect((await store.connection())!.off, {steps});
      expect(await stepsOn(0), 100);

      source.put(walk('b', -2, 50));
      source.granted = {...HealthKind.values};
      later(const Duration(minutes: 1));
      expect(await sync.run(), isNull);
      expect(await stepsOn(-2), 50);
      expect(await stepsOn(0), 100);
      expect((await store.connection())!.off, isEmpty);
    });

    test(
      'off for more than a month, no half day is shown as a whole one',
      () async {
        // One walk in the morning, and one after the last sync that day.
        source.put(walk('m0', 0, 1000, hour: 9));
        source.put(
          SourceRecord(
            app: googleHealthApp,
            id: 'kg',
            kind: HealthKind.weight,
            start: t(0, 8),
            end: t(0, 8),
            number: 70,
          ),
        );
        await connect();
        await sync.run();
        expect(await stepsOn(0), 1000);
        source.granted = {sleep};
        later(const Duration(minutes: 10));
        await sync.run();
        // Nothing changes while it is off.
        expect(await stepsOn(0), 1000);
        later(const Duration(days: 40));
        source.put(walk('e0', 0, 1000, hour: 18));
        for (var back = -40; back < 0; back++) {
          source.put(walk('m$back', back, 1000, hour: 9));
          source.put(walk('e$back', back, 1000, hour: 18));
        }
        source.granted = {...HealthKind.values};
        expect(await sync.run(), isNull);
        // Now the 40th day: 30 days back is in the middle of day 10.
        expect(await stepsOn(-9), isNull);
        expect(await stepsOn(-10), isNull);
        expect(await stepsOn(-11), 2000);
        expect(await stepsOn(-39), 2000);
        // The day it was switched off was never read to its end. A weight is
        // right all the same.
        expect(await stepsOn(0), isNull);
        expect(await number(0, DayMetric.weight), 70);

        // A late change doesn't bring half a day back.
        source.put(walk('m0', 0, 1100, hour: 9));
        later(const Duration(hours: 1));
        expect(await sync.run(), isNull);
        expect(await stepsOn(0), isNull);

        // The missing days are read once they can be.
        source.history = HistoryAccess.on;
        later(const Duration(hours: 1));
        expect(await sync.run(), isNull);
        expect(await stepsOn(0), 2100);
        expect(await stepsOn(-10), 2000);
        expect((await store.kindSyncs())[steps]!.gaps, isEmpty);
      },
    );

    test('with none left, it says so and keeps everything', () async {
      source.put(walk('a', 0, 100));
      await connect();
      await sync.run();
      source.granted = {};
      expect(await sync.run(force: true), HealthProblem.noAccess);
      expect(await stepsOn(0), 100);
    });

    test('taken away in the middle of a sync stops only that kind', () async {
      source.put(night('n', 0));
      await connect();
      source.before = (call) async {
        if (call == 'read steps') {
          source.granted = {...source.granted}..remove(steps);
        }
      };
      expect(await sync.run(), isNull);
      expect((await store.connection())!.off, {steps});
      expect(await number(0, DayMetric.asleepMinutes), 420);
    });

    test('a refusal because the app is off screen is not "off"', () async {
      await connect();
      source.before = (_) async =>
          throw const HealthSourceException(HealthTrouble.denied);
      expect(await sync.run(), HealthProblem.interrupted);
      expect((await store.connection())!.off, isEmpty);
    });
  });

  group('asking Health Connect', () {
    test('is skipped for a few minutes, unless you tap Sync now', () async {
      await connect();
      await sync.run();
      source.calls.clear();
      later(const Duration(minutes: 4));
      await sync.run();
      expect(source.calls, isEmpty);
      await sync.run(force: true);
      expect(
        source.calls.where((c) => c.startsWith('changes')),
        hasLength(HealthKind.values.length),
      );
      source.calls.clear();
      later(const Duration(minutes: 6));
      await sync.run();
      expect(source.calls, isNotEmpty);
    });

    test('happens even after the clock was set back', () async {
      await connect();
      await sync.run();
      source.calls.clear();
      later(const Duration(days: -1));
      await sync.run();
      expect(source.calls, isNotEmpty);
    });

    test('stops at a limit, keeps the bookmark and waits a while', () async {
      source.put(walk('a', 0, 10));
      await connect();
      await sync.run();
      final before = (await store.kindSyncs())[steps]!.bookmark;
      source.put(walk('b', 0, 10, hour: 12));
      later(const Duration(hours: 1));
      source.calls.clear();
      source.before = (_) async =>
          throw const HealthSourceException(HealthTrouble.tooMany);
      expect(await sync.run(), HealthProblem.tooMany);
      expect(source.calls, hasLength(1));
      expect((await store.kindSyncs())[steps]!.bookmark, before);

      source.before = null;
      later(const Duration(minutes: 5));
      expect(await sync.run(), HealthProblem.tooMany);
      expect(source.calls, hasLength(1));
      later(const Duration(minutes: 11));
      expect(await sync.run(), isNull);
      expect(await stepsOn(0), 20);
    });

    test('a limit while reading older days is made up for later', () async {
      source.put(walk('old', 20, 10));
      await connect();
      var reads = 0;
      source.before = (call) async {
        if (call == 'read steps' && ++reads == 2) {
          throw const HealthSourceException(HealthTrouble.tooMany);
        }
      };
      expect(await sync.run(), isNull);
      expect(await store.lastSync(), now);
      expect(await stepsOn(20), isNull);
      source.before = null;
      later(const Duration(minutes: 20));
      expect(await sync.run(), isNull);
      expect(await stepsOn(20), 10);
    });

    test('happens once at a time', () async {
      source.put(walk('a', 0, 10));
      await connect();
      final gate = Completer<void>();
      source.before = (_) => gate.future;
      final all = [sync.run(), sync.run(), sync.run(force: true)];
      await pumpEventQueue();
      expect(source.calls, hasLength(1));
      gate.complete();
      expect(await Future.wait(all), [null, null, null]);
      expect(source.calls.where((c) => c == 'bookmark steps'), hasLength(1));
      expect(await stepsOn(0), 10);
    });

    test('needs Health Connect', () async {
      await connect();
      source.availability = HealthAvailability.needsInstall;
      expect(await sync.run(), HealthProblem.needsInstall);
      source.availability = HealthAvailability.missing;
      expect(await sync.run(), HealthProblem.missing);
    });
  });

  group('the source', () {
    const phone = phoneItself, other = 'com.sec.android.app.shealth';

    test('only Google Health counts, and the others are noted', () async {
      source.put(walk('mine', 0, 100));
      source.put(walk('phone', 0, 90, app: phone));
      await connect();
      await sync.run();
      expect(await stepsOn(0), 100);
      expect(await ids(), ['mine']);
      later(const Duration(hours: 1));
      source.put(walk('samsung', 0, 80, app: other));
      await sync.run();
      expect(await stepsOn(0), 100);
      expect((await store.connection())!.seen.keys, {
        googleHealthApp,
        phone,
        other,
      });
    });

    test('switching replaces everything, and follows the new app', () async {
      source.put(walk('mine', 0, 100));
      source.put(walk('mine too', 20, 100));
      source.put(walk('theirs', 0, 80, app: other));
      source.put(walk('theirs too', 25, 80, app: other));
      await connect();
      await sync.run();
      expect(await sync.switchTo(other), isNull);
      expect(await ids(), ['theirs', 'theirs too']);
      expect(await stepsOn(0), 80);
      expect(await stepsOn(20), isNull);
      expect(await stepsOn(25), 80);
      later(const Duration(hours: 1));
      source.put(walk('mine again', 0, 1));
      source.put(walk('theirs again', 0, 5, app: other, hour: 12));
      await sync.run();
      expect(await stepsOn(0), 85);
    });

    test('a failure while switching changes nothing', () async {
      source.put(walk('mine', 0, 100));
      source.put(walk('theirs', 0, 80, app: other));
      await connect();
      await sync.run();
      final before = await allDays();
      source.before = (call) async {
        if (call == 'read heart_rate') {
          throw const HealthSourceException(HealthTrouble.tooMany);
        }
      };
      expect(await sync.switchTo(other), HealthProblem.tooMany);
      expect(await allDays(), before);
      expect((await store.connection())!.app, googleHealthApp);
      expect(await ids(), ['mine']);
    });

    test(
      'switching can be cancelled while it reads, and changes nothing',
      () async {
        source.put(walk('mine', 0, 100));
        source.put(walk('theirs', 0, 80, app: other));
        await connect();
        await sync.run();
        final before = await allDays();
        expect(sync.cancelSwitch(), isFalse);
        var reads = 0;
        source.before = (call) async {
          if (!call.startsWith('read ')) return;
          reads++;
          if (call == 'read steps') expect(sync.cancelSwitch(), isTrue);
        };
        expect(await sync.switchTo(other), HealthProblem.interrupted);
        final stoppedAt = reads;
        expect(stoppedAt, lessThan(HealthKind.values.length));
        expect(await allDays(), before);
        expect((await store.connection())!.app, googleHealthApp);
        expect(await ids(), ['mine']);
        // The next sync works as ever, and so does the next change.
        source.before = null;
        expect(await sync.run(force: true), isNull);
        expect(await sync.switchTo(other), isNull);
        expect(await ids(), ['theirs']);
        expect(sync.cancelSwitch(), isFalse);
      },
    );

    test('the phone’s own steps have one name', () {
      expect(healthApp('com.android.healthconnect.phone.jd5bdd3'), phone);
      expect(healthApp(other), other);
    });
  });

  test('an edit after a flight stays on its day', () async {
    final early = SourceRecord(
      app: googleHealthApp,
      id: 'a',
      kind: steps,
      start: t(0, 1),
      end: t(0, 2),
      number: 10,
    );
    source.put(early);
    await connect();
    await sync.run();
    expect(await stepsOn(0), 10);
    zone.city = 'America/New_York';
    later(const Duration(hours: 1));
    source.put(
      SourceRecord(
        app: googleHealthApp,
        id: 'a',
        kind: steps,
        start: early.start,
        end: early.end,
        number: 20,
      ),
    );
    await sync.run();
    expect(await stepsOn(0), 20);
    expect(await stepsOn(1), isNull);
  });

  test('screens hear about the last sync and the latest readings', () async {
    final latest = store.watchLatest();
    expect(await latest.first, isEmpty);
    source.put(walk('a', 1, 1));
    source.put(walk('b', 0, 1));
    source.put(night('n', 0));
    await connect();
    await sync.run();
    expect(await latest.first, {steps: t(0, 11), sleep: t(0, 6)});
    expect(await store.watchLastSync().first, now);
    expect((await store.watchSleep(today).first).single.id, 'n');
    // Today and Trends look for the time of the last sync under this name.
    final row = await (db.select(
      db.settings,
    )..where((s) => s.key.equals('health_last_sync_at'))).getSingle();
    expect(row.value, now.toUtc().toIso8601String());
    expect(row.value, endsWith('Z'));
  });

  test('gaps are cut, filled and remembered', () {
    LocalDay d(int n) => today.addDays(n);
    final whole = KindSync(bookmark: 'b', first: d(-60), at: now);
    expect(whole.missing(d(-3), d(-3)).gaps, isEmpty);
    final gap = whole.missing(d(-40), d(-20));
    expect(gap.gaps, [(from: d(-40), to: d(-21))]);
    final cut = gap.filled(d(-30), d(-25));
    expect(cut.gaps, [(from: d(-40), to: d(-31)), (from: d(-25), to: d(-21))]);
    expect(
      [-41, -40, -31, -30, -26, -25, -21, -20].where((n) => cut.isWhole(d(n))),
      [-41, -30, -26, -20],
    );
    expect(cut.missing(d(-35), d(-10)).gaps, [
      (from: d(-40), to: d(-36)),
      (from: d(-35), to: d(-11)),
    ]);
    expect(KindSync.decode(cut.encode()).gaps, cut.gaps);
    // As the first version saved it.
    final old = KindSync.decode(
      '{"bookmark":"b","first":"${d(-29)}","at":0,"lapsed":false}',
    );
    expect(old.checked, d(-29));
    expect(old.gaps, isEmpty);
  });
}
