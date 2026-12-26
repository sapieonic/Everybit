import 'dart:async';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:everybit/data/database.dart';
import 'package:everybit/data/health_store.dart';
import 'package:everybit/data/health_sync.dart';
import 'package:everybit/domain/day.dart';
import 'package:everybit/domain/health.dart';
import 'package:everybit/domain/health_connection.dart';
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
    source.calls.clear();
    later(const Duration(days: 2));
    expect(await sync.run(), isNull);
    expect(source.calls.where((c) => c.startsWith('read')), isEmpty);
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
    expect(await store.lastSync(), isNull);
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
      final read = source.reads.firstWhere((r) => r.kind == steps);
      // A week before the last sync, and the evening before that.
      expect(read.from, zone.startOf(today.addDays(-8)));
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
      expect(source.calls, hasLength(HealthKind.values.length));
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
}
