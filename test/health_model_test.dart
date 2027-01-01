import 'dart:math';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:everybit/data/database.dart';
import 'package:everybit/data/health_store.dart';
import 'package:everybit/data/health_sync.dart';
import 'package:everybit/domain/health.dart';
import 'package:everybit/domain/health_connection.dart';
import 'package:everybit/platform/health_source.dart';
import 'package:flutter_test/flutter_test.dart';

import 'health_helpers.dart';

/// Months of any mix of new, edited and deleted records, days away, failures
/// and permissions that come and go. However it went, once Health Connect
/// answers again the saved copy says what one says that is read afresh.
void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  const kinds = [
    HealthKind.steps,
    HealthKind.sleep,
    HealthKind.restingHeartRate,
    HealthKind.heartRate,
  ];

  for (final history in [false, true]) {
    test('the copy is right in the end, '
        '${history ? 'with' : 'without'} the history permission', () async {
      for (var seed = 0; seed < 12; seed++) {
        await _anyMix(seed, kinds, history: history);
      }
    });
  }
}

Future<void> _anyMix(
  int seed,
  List<HealthKind> kinds, {
  required bool history,
}) async {
  final random = Random(seed);
  final zone = CityZone('Europe/Berlin');
  // The clocks go back in between.
  var now = zone.at(2026, 9, 20, 15);
  final source = FakeHealthSource(() => now)
    ..supported = {...kinds}
    ..granted = {...kinds}
    ..history = history ? HistoryAccess.on : HistoryAccess.off;
  final db = EverybitDatabase(NativeDatabase.memory());
  final store = HealthStore(db, zone: zone);
  var sync = HealthSync(source, store, now: () => now);
  final story = <String>[];
  void tell(String what) => story.add('${zone.dayOf(now)} $what');

  Future<void> connect(HealthStore store) async {
    final a = await source.access();
    await store.saveAccess(
      supported: a.supported,
      granted: a.granted,
      history: a.history,
    );
  }

  var number = 0;
  SourceRecord record(HealthKind kind, String id) {
    final back = random.nextInt(random.nextInt(4) == 0 ? 80 : 8);
    final start = now.subtract(
      Duration(days: back, minutes: 60 + random.nextInt(1000)),
    );
    final minutes = 1 + random.nextInt(kind == HealthKind.sleep ? 500 : 50);
    return SourceRecord(
      app: googleHealthApp,
      id: id,
      kind: kind,
      start: start,
      end: start.add(Duration(minutes: minutes)),
      number: switch (kind) {
        HealthKind.steps => random.nextInt(5000).toDouble(),
        HealthKind.restingHeartRate => 50.0 + random.nextInt(20),
        _ => null,
      },
      detail: switch (kind) {
        HealthKind.sleep => stages([(SleepStage.light, minutes)]),
        HealthKind.heartRate => HeartDetail([
          (second: 0, bpm: 50.0 + random.nextInt(90)),
        ]).encode(),
        _ => null,
      },
    );
  }

  /// Only a comparison can find what goes without a word. It looks back
  /// 30 days, and a week for heart rate, so one must come before that is over.
  DateTime? silentSince;

  /// Moved to another day since the last sync. If one of these went without a
  /// word, only a comparison of its old day could tell.
  final moved = <String>{};

  await connect(store);
  for (var step = 0; step < 60; step++) {
    final ids = source.records.keys.toList();
    switch (random.nextInt(12)) {
      case < 4:
        final r = record(kinds[random.nextInt(kinds.length)], 'r${number++}');
        source.put(r);
        tell('new ${r.kind.code} ${r.id} on ${zone.dayOf(r.start)}');
      case 4 when ids.isNotEmpty:
        final old = source.records[ids[random.nextInt(ids.length)]]!;
        final r = record(old.kind, old.id);
        source.put(r);
        moved.add(r.id);
        tell('${r.id} moved to ${zone.dayOf(r.start)}');
      case 5 when ids.isNotEmpty:
        final id = ids[random.nextInt(ids.length)];
        source.delete(id);
        tell('$id deleted');
      case 6:
        final near = [
          for (final r in source.records.values)
            if (now.difference(r.start).inDays < 5 && !moved.contains(r.id))
              r.id,
        ];
        if (near.isEmpty) continue;
        final id = near[random.nextInt(near.length)];
        source.deleteUnannounced(id);
        silentSince ??= now;
        tell('$id gone without a word');
      case 7:
        final kind = kinds[random.nextInt(kinds.length)];
        final off = !source.granted.remove(kind);
        if (off) source.granted.add(kind);
        tell('${kind.code} ${off ? 'on' : 'off'}');
      case 8:
        sync = HealthSync(source, store, now: () => now);
        tell('app started');
      default:
        final days = silentSince == null
            ? [0, 0, 1, 1, 3, 9, 20][random.nextInt(7)]
            : 0;
        now = now.add(Duration(days: days, minutes: 10 + random.nextInt(600)));
        // Sometimes it stops answering in the middle.
        var calls = random.nextInt(4) == 0 ? random.nextInt(25) : -1;
        final trouble =
            HealthTrouble.values[random.nextInt(HealthTrouble.values.length)];
        source.before = (_) async {
          if (calls-- == 0) throw HealthSourceException(trouble);
        };
        final force = random.nextBool();
        final wrong = await sync.run(force: force);
        source.before = null;
        tell('sync${force ? ' now' : ''}: ${wrong?.name ?? 'fine'}');
        // One that looked at everything.
        if (force && wrong == null && source.granted.length == kinds.length) {
          silentSince = null;
          moved.clear();
        }
    }
  }

  // Everything works again, for as long as the slowest comparison takes.
  source.granted = {...kinds};
  for (final wait in const [
    Duration(hours: 1),
    Duration(days: 8),
    Duration(days: 1),
  ]) {
    now = now.add(wait);
    expect(await sync.run(force: true), isNull, reason: story.join('\n'));
  }

  final afresh = EverybitDatabase(NativeDatabase.memory());
  final right = HealthStore(afresh, zone: zone);
  await connect(right);
  expect(await HealthSync(source, right, now: () => now).run(), isNull);
  final today = zone.dayOf(now);
  // A day in the middle, as what counts at the edge can come from before it.
  final from = today.addDays(history ? -360 : -28);
  final got = await store.days(from, today);
  final want = await right.days(from, today);
  final why = 'seed $seed\n${story.join('\n')}';
  for (var d = from; d.compareTo(today) <= 0; d = d.addDays(1)) {
    expect('${got[d]}', '${want[d]}', reason: '$d with $why');
  }

  // And both add up to what the source has. A walk past midnight counts for
  // both days, by how long it was on each.
  for (var d = from; d.compareTo(today) <= 0; d = d.addDays(1)) {
    final start = zone.startOf(d), end = zone.startOf(d.addDays(1));
    double? steps;
    for (final r in source.records.values) {
      if (r.kind != HealthKind.steps) continue;
      final a = r.start.isAfter(start) ? r.start : start;
      final b = r.end.isBefore(end) ? r.end : end;
      if (!a.isBefore(b)) continue;
      final part =
          b.difference(a).inSeconds / r.end.difference(r.start).inSeconds;
      steps = (steps ?? 0) + r.number! * part;
    }
    expect(
      got[d]?[DayMetric.steps],
      steps == null ? isNull : closeTo(steps, 1e-6),
      reason: 'steps, $d with $why',
    );
  }
  await db.close();
  await afresh.close();
}
