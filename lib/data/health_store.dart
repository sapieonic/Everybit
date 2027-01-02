import 'package:drift/drift.dart';

import '../domain/day.dart';
import '../domain/health.dart';
import '../domain/health_connection.dart';
import '../domain/health_summary.dart';
import '../domain/zone.dart';
import 'database.dart';

/// One day's numbers. A metric with no reading that day is simply not there.
typedef DayNumbers = Map<DayMetric, double>;

/// Everything the app may do with the saved copy of your Fitbit data.
///
/// Screens only read. Only the sync writes.
class HealthStore {
  HealthStore(this.db, {this.zone = const PhoneZone()});
  final EverybitDatabase db;
  final Zone zone;
  late final _summary = HealthSummary(zone);

  /// The daily numbers from [from] to [to], both included. Days without any
  /// reading are left out.
  Stream<Map<LocalDay, DayNumbers>> watchDays(LocalDay from, LocalDay to) =>
      _days(from, to).watch().map(_byDay);
  Future<Map<LocalDay, DayNumbers>> days(LocalDay from, LocalDay to) async =>
      _byDay(await _days(from, to).get());

  SimpleSelectStatement<$HealthDaysTable, HealthDay> _days(
    LocalDay from,
    LocalDay to,
  ) => db.select(db.healthDays)
    ..where((d) => d.day.isBetweenValues('$from', '$to'))
    ..orderBy([(d) => OrderingTerm(expression: d.day)]);

  static Map<LocalDay, DayNumbers> _byDay(List<HealthDay> rows) {
    final days = <LocalDay, DayNumbers>{};
    for (final r in rows) {
      (days[r.day] ??= {})[r.metric] = r.value;
    }
    return days;
  }

  /// The sleep records of the night you woke up from on [day], oldest first.
  /// Naps later that day are in here too.
  Stream<List<HealthRecord>> watchSleep(LocalDay day) =>
      (db.select(db.healthRecords)
            ..where(
              (r) =>
                  r.kind.equalsValue(HealthKind.sleep) & r.day.equalsValue(day),
            )
            // In the same order as for the daily numbers, always.
            ..orderBy([
              (r) => OrderingTerm(expression: r.startAt),
              (r) => OrderingTerm(expression: r.id),
            ]))
          .watch();

  // Freshness ----------------------------------------------------------------

  // Facts about this installation, so in Settings and never in a backup: a new
  // phone has its own Health Connect.
  static const _connection = 'health_connection';
  static const lastSyncKey = 'health_last_sync_at';
  static String _kindKey(HealthKind kind) => 'health_kind_${kind.code}';

  /// When everything Everybit may read was last up to date.
  Stream<DateTime?> watchLastSync() => _watch(lastSyncKey, DateTime.tryParse);
  Future<DateTime?> lastSync() => _get(lastSyncKey, DateTime.tryParse);
  Future<void> setLastSync(DateTime at) =>
      _set(lastSyncKey, at.toUtc().toIso8601String());

  /// How Everybit is connected, or null when you haven't connected it.
  Stream<HealthConnection?> watchConnection() =>
      _watch(_connection, HealthConnection.decode);
  Future<HealthConnection?> connection() =>
      _get(_connection, HealthConnection.decode);

  /// The time of the latest reading of each kind. A kind without any is left
  /// out.
  Stream<Map<HealthKind, DateTime>> watchLatest() => db
      .customSelect(
        // One quick look in the index per kind, instead of reading every row.
        [
          for (final k in HealthKind.values)
            "SELECT '${k.code}' AS kind, (SELECT end_at FROM health_records "
                "WHERE kind = '${k.code}' ORDER BY start_at DESC LIMIT 1) "
                'AS at',
        ].join(' UNION ALL '),
        readsFrom: {db.healthRecords},
      )
      .watch()
      .map(
        (rows) => {
          for (final r in rows)
            if (r.readNullable<int>('at') case final at?)
              HealthKind.fromCode(r.read<String>('kind')):
                  DateTime.fromMillisecondsSinceEpoch(at, isUtc: true),
        },
      );

  Stream<T?> _watch<T>(String key, T? Function(String) read) =>
      _setting(key)
          .watchSingleOrNull()
          .map((s) => s?.value)
          .distinct()
          .map((v) => v == null ? null : read(v));
  Future<T?> _get<T>(String key, T? Function(String) read) async {
    final s = await _setting(key).getSingleOrNull();
    return s == null ? null : read(s.value);
  }

  SimpleSelectStatement<$SettingsTable, Setting> _setting(String key) =>
      db.select(db.settings)..where((s) => s.key.equals(key));

  Future<void> _set(String key, String value) => db
      .into(db.settings)
      .insertOnConflictUpdate(Setting(key: key, value: value));

  // Written by the sync ------------------------------------------------------

  Future<Map<HealthKind, KindSync>> kindSyncs() async {
    final rows = await (db.select(
      db.settings,
    )..where((s) => s.key.like('health_kind_%'))).get();
    final byKey = {for (final r in rows) r.key: r.value};
    return {
      for (final k in HealthKind.values)
        if (byKey[_kindKey(k)] case final json?) k: KindSync.decode(json),
    };
  }

  /// Notes what Everybit may read now, and starts the connection if there is
  /// none yet. Kinds that were switched off keep their saved numbers, and are
  /// marked so that the days in between are read again later.
  Future<void> saveAccess({
    required Set<HealthKind> supported,
    required Set<HealthKind> granted,
    required HistoryAccess history,
  }) => db.transaction(() async {
    final before = await connection() ?? const HealthConnection();
    await _set(
      _connection,
      before
          .copyWith(supported: supported, granted: granted, history: history)
          .encode(),
    );
    for (final MapEntry(key: kind, value: sync)
        in (await kindSyncs()).entries) {
      if (!granted.contains(kind) && !sync.lapsed) {
        await _set(_kindKey(kind), sync.copyWith(lapsed: true).encode());
      }
    }
  });

  /// Saves the result of reading every record of [kind] that starts from [from]
  /// up to [to]. What was saved from that time and no longer exists goes, as
  /// far back as [goneFrom]: before that, Health Connect may not show us all of
  /// what it has, so nothing saved from then is replaced or removed. If anything
  /// did go, [ifGone] is noted instead of [sync].
  Future<void> saveRead(
    HealthKind kind, {
    required List<SourceRecord> records,
    required DateTime from,
    required DateTime to,
    required KindSync sync,
    KindSync? ifGone,
    DateTime? goneFrom,
    Map<String, DateTime> seen = const {},
  }) => db.transaction(() async {
    final ids = {for (final r in records) r.id};
    // Of a record that began out of reach, only the end may have been read. That
    // end is less than a day later, or the record was moved.
    final whole = <String>{};
    if (goneFrom != null) {
      final end = goneFrom.add(const Duration(days: 1));
      final early = {
        for (final r in records)
          if (r.start.isBefore(end)) r.id,
      };
      whole.addAll([
        for (final r in (await _byId(early)).values)
          if (r.startAt.isBefore(goneFrom)) r.id,
      ]);
    }
    final since = goneFrom == null || goneFrom.isBefore(from) ? from : goneFrom;
    final before =
        await (db.select(db.healthRecords)..where(
              (r) =>
                  r.kind.equalsValue(kind) &
                  r.startAt.isBiggerOrEqualValue(_ms(since)) &
                  r.startAt.isSmallerThanValue(_ms(to)),
            ))
            .get();
    final gone = {
      for (final r in before)
        if (!ids.contains(r.id)) r.id,
    };
    await _save(
      kind,
      records: [
        for (final r in records)
          if (!whole.contains(r.id)) r,
      ],
      deleted: gone,
      sync: gone.isEmpty ? sync : ifGone ?? sync,
      seen: seen,
    );
  });

  /// Notes how far a kind has come, without any records.
  Future<void> saveSync(HealthKind kind, KindSync sync) =>
      _set(_kindKey(kind), sync.encode());

  /// Saves one page of changes together with the bookmark that follows it, so
  /// that a crash can neither skip a change nor lose one.
  Future<void> saveChanges(
    HealthKind kind, {
    required List<SourceRecord> records,
    required Set<String> deleted,
    required KindSync sync,
    Map<String, DateTime> seen = const {},
  }) => db.transaction(
    () =>
        _save(kind, records: records, deleted: deleted, sync: sync, seen: seen),
  );

  /// Replaces the whole saved copy with what was read from another [app].
  Future<void> replaceAll(
    String app,
    Map<HealthKind, ({List<SourceRecord> records, KindSync sync})> reads, {
    Map<String, DateTime> seen = const {},
  }) => db.transaction(() async {
    await db.delete(db.healthRecords).go();
    await db.delete(db.healthDays).go();
    await (db.delete(
      db.settings,
    )..where((s) => s.key.like('health_kind_%'))).go();
    final before = await connection() ?? const HealthConnection();
    await _set(_connection, before.copyWith(app: app).seeing(seen).encode());
    for (final MapEntry(key: kind, value: read) in reads.entries) {
      await _save(
        kind,
        records: read.records,
        deleted: const {},
        sync: read.sync,
      );
    }
  });

  static int _ms(DateTime at) => at.millisecondsSinceEpoch;

  /// Must run in a transaction.
  Future<void> _save(
    HealthKind kind, {
    required List<SourceRecord> records,
    required Set<String> deleted,
    required KindSync sync,
    Map<String, DateTime> seen = const {},
  }) async {
    // Only the days from the first complete one are shown. The evening before
    // is kept too, as the first night starts in it.
    final oldest = zone.startOf(sync.first.addDays(-1));
    final keep = [
      for (final r in records)
        if (!r.end.isBefore(oldest) && !deleted.contains(r.id)) r,
    ];
    final kept = {for (final r in keep) r.id};
    final gone = {
      ...deleted,
      for (final r in records)
        if (!kept.contains(r.id)) r.id,
    };

    // A deleted record comes with only its ID, so the days to add up again are
    // looked up from the saved copy first.
    final before = await _byId({...kept, ...gone});
    final days = {for (final r in before.values) ..._summary.daysTouchedBy(r)};
    final rows = [for (final r in keep) _row(r, before[r.id])];
    for (final r in rows) {
      days.addAll(_summary.daysTouchedBy(r));
    }

    for (final ids in _portions(gone.toList(), 500)) {
      await (db.delete(db.healthRecords)..where((r) => r.id.isIn(ids))).go();
    }
    for (final portion in _portions(rows, 1000)) {
      await db.batch(
        (b) => b.insertAllOnConflictUpdate(db.healthRecords, portion),
      );
    }
    if (kind == HealthKind.sleep && (before.isNotEmpty || rows.isNotEmpty)) {
      final changed = [...before.values, ...rows];
      days.addAll(
        await _joinNights(
          changed.map((r) => r.startAt).reduce((a, b) => a.isBefore(b) ? a : b),
          changed.map((r) => r.endAt).reduce((a, b) => a.isAfter(b) ? a : b),
        ),
      );
    }
    // The total of a day that turns out to be incomplete goes. Days inside a
    // gap never had one.
    days.addAll([for (final g in sync.gaps) g.from]);
    await _set(_kindKey(kind), sync.encode());
    if (seen.isNotEmpty) {
      final before = await connection() ?? const HealthConnection();
      await _set(_connection, before.seeing(seen).encode());
    }

    await _addUpAfter(kind, days);
  }

  /// Adds up [days] again for every kind that depends on [kind].
  Future<void> _addUpAfter(HealthKind kind, Set<LocalDay> days) async {
    final syncs = await kindSyncs();
    for (final k in HealthSummary.affectedBy(kind)) {
      if (syncs[k] case final sync?) await _addUp(k, sync, days);
    }
  }

  /// Puts the parts of each night on the same day, also when the part that ties
  /// them together was changed or has gone. Returns the days to add up again.
  /// Only records from [from] to [to] have changed.
  Future<Set<LocalDay>> _joinNights(DateTime from, DateTime to) async {
    const day = Duration(days: 1);
    // A change reaches the parts of a night that began up to a day before it.
    // Those need the ones before them to be looked at too.
    final earliest = from.subtract(day);
    final sleep =
        await (db.select(db.healthRecords)..where(
              (r) =>
                  r.kind.equalsValue(HealthKind.sleep) &
                  r.startAt.isBiggerThanValue(_ms(earliest.subtract(day))) &
                  // A part looks no further than the night that follows it.
                  r.startAt.isSmallerThanValue(_ms(to.add(day * 2))),
            ))
            .get();
    final nights = _summary.daysOfSleep(sleep);
    final days = <LocalDay>{};
    for (final r in sleep) {
      final night = nights[r.id]!;
      if (night == r.day ||
          r.startAt.isBefore(earliest) ||
          r.startAt.isAfter(to.add(day))) {
        continue;
      }
      await (db.update(db.healthRecords)..where((x) => x.id.equals(r.id)))
          .write(HealthRecordsCompanion(day: Value(night)));
      days.addAll([r.day, night]);
    }
    return days;
  }

  static const _caughtUp = 'health_caught_up';

  /// Brings what an earlier version saved in line with the rules of this one.
  /// Does each of these only once.
  ///
  /// 1. Heart rate that reached Health Connect late could be missed for good, so
  ///    the last 30 days are compared from [today], and older ones are owed.
  /// 2. A night with a long break awake was cut in two, and lost its shorter
  ///    part. The numbers of every night are worked out again.
  /// 3. Calories counted twice where two records were about the same time. Those
  ///    of every day are added up again.
  Future<void> catchUp(LocalDay today) => db.transaction(() async {
    final done = await _get(_caughtUp, int.tryParse) ?? 0;
    if (done >= 3) return;
    final syncs = await kindSyncs();
    if (syncs[HealthKind.heartRate] case final sync? when done < 1) {
      await saveSync(HealthKind.heartRate, sync.owing(today.addDays(1), today));
    }
    if (syncs[HealthKind.sleep] case final sync? when done < 2) {
      await _addUpAfter(
        HealthKind.sleep,
        await _joinNights(DateTime.utc(1970, 1, 4), DateTime.utc(3000)),
      );
      // Two parts can already be on the same day.
      await _addUp(HealthKind.sleep, sync, await _daysWith(HealthKind.sleep));
    }
    if (syncs[HealthKind.calories] case final sync?) {
      await _addUp(HealthKind.calories, sync, {
        for (final d in await _daysWith(HealthKind.calories)) ...{
          d,
          d.addDays(1), // One may run past midnight.
        },
      });
    }
    await _set(_caughtUp, '3');
  });

  Future<List<LocalDay>> _daysWith(HealthKind kind) {
    final day = db.healthRecords.day;
    return (db.selectOnly(db.healthRecords, distinct: true)
          ..addColumns([day])
          ..where(db.healthRecords.kind.equalsValue(kind)))
        .map((r) => r.readWithConverter<LocalDay, String>(day)!)
        .get();
  }

  Future<Map<String, HealthRecord>> _byId(Set<String> ids) async => {
    for (final portion in _portions(ids.toList(), 500))
      for (final r in await (db.select(
        db.healthRecords,
      )..where((r) => r.id.isIn(portion))).get())
        r.id: r,
  };

  HealthRecord _row(SourceRecord r, HealthRecord? before) {
    final start = r.start.toUtc(), end = r.end.toUtc();
    // An edit made after a flight must not move the record to another day.
    final offset = before != null && _ms(before.startAt) == _ms(start)
        ? Duration(minutes: before.offsetMinutes)
        : zone.offsetAt(start);
    return HealthRecord(
      id: r.id,
      kind: r.kind,
      startAt: start,
      endAt: end,
      offsetMinutes: offset.inMinutes,
      day: Zone.dayAtOffset(
        HealthSummary.countsWhereItEnds(r.kind) ? end : start,
        // On the night the clocks change, the end has an offset of its own.
        offset == zone.offsetAt(start) &&
                HealthSummary.countsWhereItEnds(r.kind)
            ? zone.offsetAt(end)
            : offset,
      ),
      number: r.number,
      detail: r.detail,
    );
  }

  /// Works out the numbers of [kind] for [days] again, as far back as they are
  /// complete.
  Future<void> _addUp(
    HealthKind kind,
    KindSync sync,
    Iterable<LocalDay> days,
  ) async {
    final inOrder = [
      for (final d in days)
        if (d.compareTo(sync.first) >= 0) d,
    ]..sort();
    // A few days at a time, as a month of heart rate at once would make the
    // screen stutter.
    for (final run in _runs(inOrder, 3)) {
      final records = await _around(run.first, run.last, kind);
      final sleep = HealthSummary.needsSleep(kind)
          ? await _around(run.first, run.last, HealthKind.sleep)
          : const <HealthRecord>[];
      final numbers = {
        for (final day in run)
          if (!HealthSummary.needsWholeDay(kind) || sync.isWhole(day))
            day: _summary.numbers(day, kind, records, sleep: sleep),
      };
      await (db.delete(db.healthDays)..where(
            (d) =>
                d.day.isIn([for (final day in run) '$day']) &
                d.metric.isInValues(HealthSummary.metricsOf(kind)),
          ))
          .go();
      await db.batch(
        (b) => b.insertAll(db.healthDays, [
          for (final MapEntry(key: day, value: metrics) in numbers.entries)
            for (final MapEntry(key: metric, value: value) in metrics.entries)
              HealthDay(day: day, metric: metric, value: value),
        ]),
      );
    }
  }

  /// The records of [kind] that could count towards [first] to [last], whatever
  /// zone they were made in.
  Future<List<HealthRecord>> _around(
    LocalDay first,
    LocalDay last,
    HealthKind kind,
  ) =>
      (db.select(db.healthRecords)
            ..where(
              (r) =>
                  r.kind.equalsValue(kind) &
                  // No single record lasts a week. Without this limit, every
                  // older one would have to be looked at.
                  r.startAt.isBiggerThanValue(_ms(first.addDays(-7).date)) &
                  r.endAt.isBiggerOrEqualValue(_ms(first.addDays(-2).date)) &
                  r.startAt.isSmallerThanValue(_ms(last.addDays(2).date)),
            )
            ..orderBy([
              (r) => OrderingTerm(expression: r.startAt),
              (r) => OrderingTerm(expression: r.id),
            ]))
          .get();

  static Iterable<List<T>> _portions<T>(List<T> all, int size) sync* {
    for (var i = 0; i < all.length; i += size) {
      yield all.sublist(i, i + size > all.length ? all.length : i + size);
    }
  }

  /// [days], in order, cut into pieces of at most [size] days in a row.
  static Iterable<List<LocalDay>> _runs(List<LocalDay> days, int size) sync* {
    var run = <LocalDay>[];
    for (final d in days) {
      if (run.isNotEmpty &&
          (run.length == size || d.daysSince(run.last) != 1)) {
        yield run;
        run = [];
      }
      run.add(d);
    }
    if (run.isNotEmpty) yield run;
  }
}
