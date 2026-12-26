import '../domain/day.dart';
import '../domain/health.dart';
import '../domain/health_connection.dart';
import '../platform/health_source.dart';
import 'health_store.dart';

/// Why the numbers may be older than you would like.
enum HealthProblem {
  /// Health Connect is not on this phone.
  missing,

  /// Health Connect has to be installed or updated first.
  needsInstall,

  /// Every kind is switched off.
  noAccess,

  /// Health Connect wants us to wait a while.
  tooMany,

  /// Health Connect stopped answering, or the app was left halfway.
  interrupted,
  failed,
}

/// Copies Fitbit data from Health Connect into the saved copy.
///
/// How it never misses a change:
///
/// * Each kind has a bookmark of its own, so that switching one kind off or on
///   doesn't touch the others.
/// * A new bookmark is taken before the first read, not after. A record that
///   arrives in between is simply seen twice.
/// * A bookmark is saved in the same transaction as the data it follows. After
///   a crash or an error, the old one is still there and the same step is
///   repeated. Records are saved by their ID, so repeating changes nothing.
class HealthSync {
  HealthSync(this._source, this._store, {DateTime Function()? now})
    : _now = now ?? DateTime.now;

  final HealthSource _source;
  final HealthStore _store;
  final DateTime Function() _now;

  /// Opening the app twice in a row should not ask Health Connect twice.
  static const recent = Duration(minutes: 5);

  /// How long to leave Health Connect alone after it says "too many".
  static const _pause = Duration(minutes: 15);

  /// The first read is a week, so that there is something to see quickly. Older
  /// days follow in pieces, each saved before the next.
  static const _firstDays = 7;
  static const _pieceDays = 14;

  /// How far back it goes: what Health Connect always allows, and what it is
  /// asked for with the extra permission.
  static const _daysBack = 30;
  static const _historyDaysBack = 365;

  /// How much is read again when a bookmark has expired, before the last sync.
  /// A tracker that was away from the phone may deliver older days late.
  static const _overlapDays = 7;

  Future<HealthProblem?>? _running;
  bool _runningAll = false;
  DateTime? _pausedUntil;

  /// Brings the saved copy up to date. Returns what went wrong, or null.
  ///
  /// Does nothing before you connect, and nothing much within a few minutes of
  /// the last time unless [force]. Only one sync runs at a time: a second call
  /// waits for the first. [onOlder] is called when the recent days are done and
  /// older ones follow.
  Future<HealthProblem?> run({bool force = false, void Function()? onOlder}) =>
      // One that may have skipped the work is no answer to "Sync now".
      _running != null && (!force || _runningAll)
      ? _running!
      : _alone(() => _run(force, onOlder), all: force);

  /// Switches to the data of another [app]. The new data is read first and
  /// replaces the saved copy in one step, so a failure changes nothing.
  Future<HealthProblem?> switchTo(String app, {void Function()? onOlder}) =>
      _alone(() => _switch(app, onOlder), all: true);

  Future<HealthProblem?> _alone(
    Future<HealthProblem?> Function() work, {
    required bool all,
  }) {
    final before = _running;
    late final Future<HealthProblem?> mine;
    mine = () async {
      await before;
      try {
        return await work();
      } on HealthSourceException catch (e) {
        return _problem(e);
      } catch (_) {
        return HealthProblem.failed;
      } finally {
        if (identical(_running, mine)) _running = null;
      }
    }();
    _runningAll = all;
    return _running = mine;
  }

  HealthProblem _problem(HealthSourceException e) {
    if (e.trouble == HealthTrouble.tooMany) _pausedUntil = _now().add(_pause);
    return switch (e.trouble) {
      HealthTrouble.tooMany => HealthProblem.tooMany,
      // Being denied something that is allowed means that the app is no longer
      // on screen: Health Connect only answers while it is.
      HealthTrouble.denied || HealthTrouble.busy => HealthProblem.interrupted,
      HealthTrouble.failed => HealthProblem.failed,
    };
  }

  bool _isPaused(DateTime now) {
    final until = _pausedUntil;
    return until != null &&
        now.isBefore(until) &&
        // The clock was set back.
        until.difference(now) <= _pause;
  }

  Future<HealthProblem?> _run(bool force, void Function()? onOlder) async {
    if (await _store.connection() == null) return null;
    final access = await _source.access();
    if (_blocked(access) case final problem?) return problem;
    await _saveAccess(access);
    if (access.granted.isEmpty) return HealthProblem.noAccess;

    final now = _now();
    if (!force && _isPaused(now)) return HealthProblem.tooMany;
    final last = await _store.lastSync();
    final since = last == null ? null : now.difference(last);
    final syncs = await _store.kindSyncs();
    final all = force || since == null || since.isNegative || since >= recent;
    HealthProblem? problem;
    for (final kind in _inOrder(access.granted)) {
      final sync = syncs[kind];
      if (!all && sync != null && !sync.lapsed) continue;
      try {
        await _syncKind(kind, sync, access.history == HistoryAccess.on);
      } on HealthSourceException catch (e) {
        if (e.trouble == HealthTrouble.denied && await _switchedOff(kind)) {
          continue;
        }
        problem = _problem(e);
        // One odd record must not keep the other kinds from being read, but
        // asking a Health Connect that can't answer again is no use.
        if (e.trouble != HealthTrouble.failed) return problem;
      }
    }
    if (problem != null) return problem;
    if (all) await _store.setLastSync(_now());
    await _readOlder(access, onOlder);
    return null;
  }

  static HealthProblem? _blocked(HealthAccess access) =>
      switch (access.availability) {
        HealthAvailability.ready => null,
        HealthAvailability.missing => HealthProblem.missing,
        HealthAvailability.needsInstall => HealthProblem.needsInstall,
      };

  Future<void> _saveAccess(HealthAccess access) => _store.saveAccess(
    supported: access.supported,
    granted: access.granted,
    history: access.history,
  );

  /// Whether [kind] was switched off while the sync was running.
  Future<bool> _switchedOff(HealthKind kind) async {
    final access = await _source.access();
    if (access.availability != HealthAvailability.ready ||
        access.granted.contains(kind)) {
      return false;
    }
    await _saveAccess(access);
    return true;
  }

  /// Heart rate comes last, because it has by far the most to read.
  static Iterable<HealthKind> _inOrder(Set<HealthKind> kinds) => [
    for (final k in HealthKind.values)
      if (k != HealthKind.heartRate && kinds.contains(k)) k,
    if (kinds.contains(HealthKind.heartRate)) HealthKind.heartRate,
  ];

  Future<void> _syncKind(HealthKind kind, KindSync? sync, bool history) async {
    final today = _store.zone.dayOf(_now());
    if (sync == null) {
      final first = today.addDays(1 - _firstDays);
      final read = await _read(kind, first);
      return _store.saveRead(
        kind,
        records: read.records,
        seen: read.seen,
        from: read.from,
        to: read.to,
        sync: KindSync(bookmark: read.bookmark, first: first, at: read.to),
      );
    }
    if (!sync.lapsed && await _readChanges(kind, sync)) return;

    // The bookmark is of no use any more. Read the missing days again.
    final overlap = _store.zone.dayOf(sync.at).addDays(-_overlapDays);
    final oldest = today.addDays(1 - _daysBack);
    var from = overlap.compareTo(sync.first) > 0 ? overlap : sync.first;
    // After a permission was away, only the last 30 days are there to read.
    if (sync.lapsed && !history && from.compareTo(oldest) < 0) from = oldest;
    final read = await _read(kind, from);
    await _store.saveRead(
      kind,
      records: read.records,
      seen: read.seen,
      from: read.from,
      to: read.to,
      // Without the history permission, "not found" may mean "too old to be
      // shown". That is no reason to delete a saved number.
      goneFrom: history ? null : _store.zone.startOf(oldest),
      sync: sync.copyWith(bookmark: read.bookmark, at: read.to, lapsed: false),
    );
  }

  /// Follows the bookmark, page by page. Returns false if it has expired.
  Future<bool> _readChanges(HealthKind kind, KindSync sync) async {
    final app = (await _store.connection())!.app;
    var current = sync;
    while (true) {
      final started = _now();
      final page = await _source.changes(kind, current.bookmark);
      if (page.expired) return false;
      final stuck = page.bookmark == current.bookmark;
      final more = page.hasMore && !stuck;
      current = current.copyWith(
        bookmark: page.bookmark,
        at: more ? null : started,
      );
      await _store.saveChanges(
        kind,
        records: [
          for (final r in page.records)
            if (r.app == app) r,
        ],
        deleted: page.deleted,
        seen: _seen(page.records),
        sync: current,
      );
      if (!more) return true;
    }
  }

  /// Goes back in time, one piece after another, until the saved copy reaches
  /// as far as it may. Whatever stops it, the next sync carries on from there.
  Future<void> _readOlder(HealthAccess access, void Function()? onOlder) async {
    final target = _store.zone
        .dayOf(_now())
        .addDays(
          1 -
              (access.history == HistoryAccess.on
                  ? _historyDaysBack
                  : _daysBack),
        );
    var told = false;
    while (true) {
      final syncs = await _store.kindSyncs();
      final todo = [
        for (final kind in _inOrder(access.granted))
          if (syncs[kind] case final sync?
              when sync.first.compareTo(target) > 0)
            (kind: kind, sync: sync),
      ];
      if (todo.isEmpty) return;
      if (!told) onOlder?.call();
      told = true;
      for (final (:kind, :sync) in todo) {
        final back = sync.first.addDays(-_pieceDays);
        final first = back.compareTo(target) > 0 ? back : target;
        try {
          final read = await _read(kind, first, until: sync.first);
          await _store.saveRead(
            kind,
            records: read.records,
            seen: read.seen,
            from: read.from,
            to: read.to,
            goneFrom: read.to,
            sync: sync.copyWith(first: first),
          );
        } on HealthSourceException catch (e) {
          // The recent days are fine, so this is nothing to bother you with.
          _problem(e);
          return;
        }
      }
    }
  }

  Future<HealthProblem?> _switch(String app, void Function()? onOlder) async {
    final access = await _source.access();
    if (_blocked(access) case final problem?) return problem;
    await _saveAccess(access);
    if (access.granted.isEmpty) return HealthProblem.noAccess;
    final first = _store.zone.dayOf(_now()).addDays(1 - _firstDays);
    final seen = <String, DateTime>{};
    final reads = <HealthKind, ({List<SourceRecord> records, KindSync sync})>{};
    for (final kind in _inOrder(access.granted)) {
      final read = await _read(kind, first, app: app);
      read.seen.forEach((a, at) => _latest(seen, a, at));
      reads[kind] = (
        records: read.records,
        sync: KindSync(bookmark: read.bookmark, first: first, at: read.to),
      );
    }
    await _store.replaceAll(app, reads, seen: seen);
    await _store.setLastSync(_now());
    await _readOlder(access, onOlder);
    return null;
  }

  /// Reads everything needed for the days from [first] until [until], or until
  /// now. Starts a day earlier, because the first night does too.
  Future<_Read> _read(
    HealthKind kind,
    LocalDay first, {
    LocalDay? until,
    String? app,
  }) async {
    final wanted = app ?? (await _store.connection())!.app;
    // Before the read, or a record that arrives during it could be missed.
    final bookmark = until == null ? await _source.bookmark(kind) : '';
    final from = _store.zone.startOf(first.addDays(-1));
    final to = until == null ? _now().toUtc() : _store.zone.startOf(until);
    final records = <SourceRecord>[];
    final seen = <String, DateTime>{};
    await for (final page in _source.read(kind, from, to)) {
      records.addAll(page.where((r) => r.app == wanted));
      _seen(page).forEach((a, at) => _latest(seen, a, at));
    }
    return _Read(bookmark, from, to, records, seen);
  }

  static Map<String, DateTime> _seen(List<SourceRecord> records) {
    final seen = <String, DateTime>{};
    for (final r in records) {
      _latest(seen, r.app, r.end);
    }
    return seen;
  }

  static void _latest(Map<String, DateTime> seen, String app, DateTime at) {
    if (!(seen[app]?.isAfter(at) ?? false)) seen[app] = at;
  }
}

class _Read {
  const _Read(this.bookmark, this.from, this.to, this.records, this.seen);

  /// Empty for older days, which keep the bookmark they have.
  final String bookmark;
  final DateTime from;
  final DateTime to;
  final List<SourceRecord> records;
  final Map<String, DateTime> seen;
}
