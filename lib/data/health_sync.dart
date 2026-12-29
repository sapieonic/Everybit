import 'dart:async';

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
/// * The list of changes isn't complete. Android 14's Health Connect leaves out
///   records that were deleted by a stretch of time instead of one by one. So
///   once a day, and on "Sync now", the last 30 days are read again and
///   compared, but only a week of heart rate, which is far more to read. If
///   something has gone unannounced, everything older is compared too.
/// * After a pause, the changes of heart rate would be too much at once. Then the
///   last 30 days are read again and compared instead, and once a week at most
///   everything older. Until that is done, it is owed.
///
/// Each sync has two parts. First comes what is new, for every kind. Then come
/// older days, in pieces, for as long as there are any left to read or compare.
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
  static const _pieceDays = 15;

  /// How far back it goes: what Health Connect always allows, and what it is
  /// asked for with the extra permission.
  static const _daysBack = 30;
  static const _historyDaysBack = 365;

  /// How often to compare. A little less than a day, so that opening the app
  /// each morning is enough.
  static const _compareEvery = Duration(hours: 20);
  static const _compareAtLeastEvery = Duration(days: 7);

  /// After a longer pause, heart rate is read by the day instead.
  static const _changesOfHeartRate = Duration(days: 2);

  /// How often to compare all of it after such pauses.
  static const _lookEvery = Duration(days: 7);

  /// What went wrong the last time, or null.
  HealthProblem? get problem =>
      _failed.isEmpty ? _problem : _problem ?? HealthProblem.failed;
  HealthProblem? _problem;

  /// The kinds that could not be read the last time, although others could.
  /// They are tried again at every sync.
  Set<HealthKind> get failed => {..._failed};
  final _failed = <HealthKind>{};

  Future<HealthProblem?>? _running;
  bool _runningAll = false;

  /// Someone asked for a sync while one was running that already did the job.
  bool _joined = false;

  /// A sync is running that will also answer [_asked].
  bool _listens = false;

  /// Only older days are still being read. A new sync goes in between.
  bool _older = false;
  ({bool force, Completer<HealthProblem?> done})? _asked;

  /// Another source was chosen, so the older days of this one don't matter.
  bool _stop = false;

  /// The last [switchTo].
  _Change? _change;

  DateTime? _pausedUntil;

  /// Brings the saved copy up to date. Returns what went wrong, or null.
  ///
  /// Does nothing before you connect, and nothing much within a few minutes of
  /// the last time unless [force]. Only one sync runs at a time: a second call
  /// waits for the first, or goes in between when that one is only reading
  /// older days. [onOlder] is called when what is new is saved and older days
  /// follow.
  Future<HealthProblem?> run({bool force = false, void Function()? onOlder}) {
    // "Sync now" must not wait for all the older days of a sync that began by
    // itself.
    if (_older || (force && _listens)) {
      final asked = _asked;
      final next = (
        force: force || (asked?.force ?? false),
        done: asked?.done ?? Completer<HealthProblem?>(),
      );
      _asked = next;
      return next.done.future;
    }
    // One that may have skipped the work is no answer to "Sync now".
    if (_running != null && (!force || _runningAll)) {
      _joined = true;
      return _running!;
    }
    return _alone(() async {
      // Another "Sync now" has nothing to add to this one.
      _listens = !force;
      do {
        _joined = false;
        await _recent(force);
        // You left the app for a moment and are back.
      } while (_problem == HealthProblem.interrupted && _joined);
      if (_problem == null || _asked != null) {
        await _readOlder(onOlder);
      } else {
        _listens = false;
      }
      return problem;
    }, all: force);
  }

  /// Switches to the data of another [app]. The new data is read first and
  /// replaces the saved copy in one step, so a failure changes nothing.
  Future<HealthProblem?> switchTo(String app, {void Function()? onOlder}) {
    _stop = true;
    final change = _change = _Change();
    return _alone(() async {
      _stop = false;
      final HealthProblem? wrong;
      try {
        wrong = await _caught(() => _switch(app, change));
      } on _Cancelled {
        return HealthProblem.interrupted;
      }
      if (wrong != null) return wrong;
      _problem = null;
      await _readOlder(onOlder);
      return null;
    }, all: true);
  }

  /// Stops a [switchTo] that is still reading, so that nothing changes. False
  /// when it is too late, because the new data is being saved or already is.
  bool cancelSwitch() {
    final change = _change;
    if (change == null || change.isSaving) return false;
    change.isCancelled = true;
    return true;
  }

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
      } catch (_) {
        return HealthProblem.failed;
      } finally {
        if (identical(_running, mine)) _running = null;
      }
    }();
    _runningAll = all;
    return _running = mine;
  }

  Future<HealthProblem?> _caught(Future<HealthProblem?> Function() work) async {
    try {
      return await work();
    } on HealthSourceException catch (e) {
      return _problemOf(e);
    } on _Cancelled {
      rethrow;
    } catch (_) {
      return HealthProblem.failed;
    }
  }

  HealthProblem _problemOf(HealthSourceException e) {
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

  // What is new --------------------------------------------------------------

  /// Reads what is new, and leaves what went wrong in [problem] and [failed].
  Future<void> _recent(bool force) async {
    final unfinished =
        _problem == HealthProblem.interrupted ||
        _problem == HealthProblem.failed;
    final retry = {..._failed};
    _failed.clear();
    _problem = await _caught(() => _readNew(force || unfinished, retry, force));
  }

  Future<HealthProblem?> _readNew(
    bool everything,
    Set<HealthKind> retry,
    bool force,
  ) async {
    if (await _store.connection() == null) return null;
    await _store.catchUp(_today());
    final access = await _source.access();
    if (_blocked(access) case final problem?) return problem;
    await _saveAccess(access);
    if (access.granted.isEmpty) return HealthProblem.noAccess;

    final now = _now();
    if (!force && _isPaused(now)) {
      _failed.addAll(retry);
      return HealthProblem.tooMany;
    }
    final last = await _store.lastSync();
    final since = last == null ? null : now.difference(last);
    final syncs = await _store.kindSyncs();
    final all =
        everything || since == null || since.isNegative || since >= recent;
    var worked = false;
    for (final kind in _inOrder(access.granted)) {
      final sync = syncs[kind];
      if (!all && sync != null && !sync.lapsed && !retry.contains(kind)) {
        worked = true;
        continue;
      }
      try {
        await _syncKind(kind, sync);
        if (sync != null) {
          await _compareAgain(kind, access.history, force: force);
        }
        worked = true;
      } on HealthSourceException catch (e) {
        if (e.trouble == HealthTrouble.denied && await _switchedOff(kind)) {
          continue;
        }
        // One odd record must not keep the other kinds from being read, but
        // asking a Health Connect that can't answer again is no use.
        if (e.trouble != HealthTrouble.failed) rethrow;
        _failed.add(kind);
      }
    }
    if (_failed.isNotEmpty && !worked) {
      // Then it isn't about any one kind.
      _failed.clear();
      return HealthProblem.failed;
    }
    if (all) await _store.setLastSync(_now());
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

  Future<void> _syncKind(HealthKind kind, KindSync? sync) async {
    final away = sync == null ? Duration.zero : _now().difference(sync.at);
    // Changes come in one batch with every single sample, so a week of heart
    // rate would fill the phone's memory. Days are read page by page.
    final tooMuch = kind == HealthKind.heartRate && away > _changesOfHeartRate;
    if (sync != null && !sync.lapsed && !tooMuch) {
      if (await _readChanges(kind, sync)) return;
    }

    // Without a bookmark that works, start again with the last week. What is
    // older follows in pieces.
    final week = _today().addDays(1 - _firstDays);
    // Only a pause: read from a little before it. The days before that are
    // probably good, and compared later.
    final paused =
        tooMuch && !sync!.lapsed && away < const Duration(days: _pieceDays);
    final start = paused
        ? _earlier(week, _store.zone.dayOf(sync.at).addDays(-2))
        : week;
    final from = sync == null ? start : _later(start, sync.first);
    final read = await _read(kind, from);
    final KindSync after;
    if (sync == null) {
      after = _started(read, from);
    } else {
      // Anything older may have changed too. After a pause, that can wait. A
      // bookmark lasts a month, so one that fails sooner didn't expire: often
      // there was simply too much new data, such as months that Google Health
      // added at once.
      after =
          (paused
                  ? sync.owing(from, _today())
                  : sync.copyWith(
                      compared: read.to,
                      recheck: () => null,
                      recheckTo: () => null,
                      checked: from,
                      owed: false,
                      look: () => null,
                    ))
              .copyWith(bookmark: read.bookmark, at: read.to, lapsed: false)
              // The day it stopped was read only in part, and those after it not
              // at all.
              .missing(_later(_store.zone.dayOf(sync.at), sync.first), from)
              .filled(from, _today().addDays(1));
    }
    await _save(kind, read, after, from);
  }

  static KindSync _started(_Read read, LocalDay first) => KindSync(
    bookmark: read.bookmark,
    first: first,
    at: read.to,
    compared: read.to,
  );

  /// Has the recent days compared again when it is time for it. That happens in
  /// [_readOlder].
  Future<void> _compareAgain(
    HealthKind kind,
    HistoryAccess access, {
    required bool force,
  }) async {
    final sync = (await _store.kindSyncs())[kind]!;
    final now = _now();
    if (!force) {
      final since = sync.compared == null
          ? null
          : now.difference(sync.compared!);
      if (since != null && !since.isNegative && since < _compareEvery) return;
      // Whoever only looks in briefly must get to the end of it, and of the
      // older days, some time. But one piece that can never be read must not
      // hold it back for ever.
      final overdue =
          since != null && (since.isNegative || since >= _compareAtLeastEvery);
      if (!overdue && _pieceOf(kind, sync, access) != null) return;
    }
    await _store.saveSync(
      kind,
      sync.copyWith(recheck: () => _today().addDays(1), compared: now),
    );
  }

  /// [from] is the first day that [read] covers.
  Future<void> _save(
    HealthKind kind,
    _Read read,
    KindSync after,
    LocalDay from,
  ) async {
    final reach = _today().addDays(1 - _daysBack);
    final history = (await _store.connection())?.history == HistoryAccess.on;
    if (history &&
        from.compareTo(reach) < 0 &&
        (await _source.access()).history != HistoryAccess.on) {
      // It was switched off meanwhile, so what is missing may only be hidden.
      throw const HealthSourceException(HealthTrouble.denied);
    }
    // Without the history permission, "not found" may mean "too old to be
    // shown". That is no reason to delete a saved number. The two differ for an
    // hour when the clocks go back.
    final start = _store.zone.startOf(reach);
    final shown = _now().toUtc().subtract(const Duration(days: _daysBack));
    final looking = after.look;
    await _store.saveRead(
      kind,
      records: read.records,
      seen: read.seen,
      from: read.from,
      to: read.to,
      goneFrom: history
          ? null
          : start.isAfter(shown)
          ? start
          : shown,
      sync: after,
      // Then more may have gone, so everything before these days is compared.
      ifGone: after.copyWith(
        checked: _later(after.checked, from),
        recheck: () => null,
        recheckTo: () => null,
        // That includes what was left to look through, unless these days came
        // before it.
        look: looking != null && looking.compareTo(from) <= 0
            ? () => null
            : null,
      ),
    );
  }

  LocalDay _today() => _store.zone.dayOf(_now());
  static LocalDay _later(LocalDay a, LocalDay b) => a.compareTo(b) > 0 ? a : b;
  static LocalDay _earlier(LocalDay a, LocalDay b) =>
      a.compareTo(b) < 0 ? a : b;

  /// Follows the bookmark, page by page. Returns false if it is of no use any
  /// more.
  Future<bool> _readChanges(HealthKind kind, KindSync sync) async {
    final app = (await _store.connection())!.app;
    var current = sync;
    while (true) {
      final started = _now();
      final HealthChanges page;
      try {
        page = await _source.changes(kind, current.bookmark);
      } on HealthSourceException catch (e) {
        // Health Connect doesn't say that a bookmark is bad, only that the call
        // failed. Following it again would fail for ever.
        if (e.trouble == HealthTrouble.failed) return false;
        rethrow;
      }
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

  // Older days ---------------------------------------------------------------

  /// Goes back in time, one piece after another, until the saved copy reaches
  /// as far as it may. Whatever stops it, the next sync carries on from there.
  Future<void> _readOlder(void Function()? onOlder) async {
    _older = true;
    var told = false, stopped = false;
    try {
      while (true) {
        if (_asked case final asked?) {
          _asked = null;
          await _recent(asked.force);
          stopped = _problem != null;
          asked.done.complete(problem);
          continue;
        }
        if (stopped || _stop) return;
        final piece = await _nextPiece();
        // Asked in the meantime.
        if (_asked != null) continue;
        if (piece == null) return;
        if (!told) onOlder?.call();
        told = true;
        try {
          final read = await _read(piece.kind, piece.from, until: piece.until);
          await _save(piece.kind, read, piece.after, piece.from);
        } on HealthSourceException catch (e) {
          if (e.trouble == HealthTrouble.failed) {
            _failed.add(piece.kind);
          } else {
            // The recent days are fine, so this is nothing to bother you with.
            _problemOf(e);
            stopped = true;
          }
        } catch (_) {
          _failed.add(piece.kind);
        }
      }
    } finally {
      _older = _listens = false;
      // Only after an error in the loop itself. Nobody may wait for ever.
      _asked?.done.complete(HealthProblem.failed);
      _asked = null;
    }
  }

  /// The most recent days that still have to be read, over all kinds.
  Future<_Piece?> _nextPiece() async {
    final connection = await _store.connection();
    if (connection == null) return null;
    final syncs = await _store.kindSyncs();
    _Piece? next;
    for (final kind in _inOrder(connection.granted)) {
      final sync = syncs[kind];
      if (sync == null || sync.lapsed || _failed.contains(kind)) continue;
      final piece = _pieceOf(kind, sync, connection.history);
      if (piece != null &&
          (next == null || piece.until.compareTo(next.until) > 0)) {
        next = piece;
      }
    }
    return next;
  }

  _Piece? _pieceOf(HealthKind kind, KindSync sync, HistoryAccess access) {
    final history = access == HistoryAccess.on;
    final oldest = _today().addDays(
      1 - (history ? _historyDaysBack : _daysBack),
    );
    _Piece piece(
      LocalDay until,
      LocalDay limit,
      KindSync Function(LocalDay from) after,
    ) {
      final from = _later(until.addDays(-_pieceDays), limit);
      return (
        kind: kind,
        from: from,
        until: until,
        after: after(from).filled(from, until),
      );
    }

    if (sync.recheck case final until?) {
      final recent = _today().addDays(
        1 - (kind == HealthKind.heartRate ? _firstDays : _daysBack),
      );
      final limit = _later(
        sync.first,
        _earlier(recent, sync.recheckTo ?? recent),
      );
      if (until.compareTo(limit) > 0) {
        return piece(
          until,
          limit,
          (from) => sync.copyWith(
            recheck: () => from.compareTo(limit) > 0 ? from : null,
            recheckTo: from.compareTo(limit) > 0 ? null : () => null,
          ),
        );
      }
    }

    // Days saved before the bookmark was lost, and any gap among them. With the
    // history permission, this goes on to where it was out of reach before.
    final limit = history ? sync.first : _later(sync.first, oldest);
    if (sync.checked.compareTo(limit) > 0) {
      return piece(
        // One day more. On the first day in reach without the permission, a
        // record that was further back before had to stay as it was saved.
        history ? sync.checked.addDays(1) : sync.checked,
        limit,
        (from) => sync.copyWith(checked: from),
      );
    }

    // What is owed after a pause: only where it can be seen, and before going
    // further back, as what is read there now is good.
    var owed = sync.owed;
    if (kind == HealthKind.heartRate && history) {
      final looking = sync.look;
      if (looking != null || owed && _mayLook(sync)) {
        // The last 30 days were compared right after the pause. One day more, as
        // above.
        final until = looking ?? _today().addDays(2 - _daysBack);
        if (until.compareTo(sync.first) > 0) {
          final now = _now();
          return piece(
            until,
            sync.first,
            (from) => sync.copyWith(
              // A pause from now on is owed again.
              owed: looking == null ? false : null,
              looked: looking == null ? now : null,
              look: () => from.compareTo(sync.first) > 0 ? from : null,
            ),
          );
        }
        // Nothing is older than those 30 days yet.
        owed = false;
      }
    }

    if (sync.first.compareTo(oldest) > 0) {
      return piece(
        sync.first,
        oldest,
        (from) => sync.copyWith(first: from, checked: from, owed: owed),
      );
    }
    return null;
  }

  bool _mayLook(KindSync sync) {
    final since = sync.looked == null ? null : _now().difference(sync.looked!);
    return since == null || since.isNegative || since >= _lookEvery;
  }

  // Another source -----------------------------------------------------------

  Future<HealthProblem?> _switch(String app, _Change change) async {
    change.check();
    final access = await _source.access();
    if (_blocked(access) case final problem?) return problem;
    await _saveAccess(access);
    if (access.granted.isEmpty) return HealthProblem.noAccess;
    final first = _today().addDays(1 - _firstDays);
    final syncs = await _store.kindSyncs();
    final broken = <HealthKind>{};
    final seen = <String, DateTime>{};
    final reads = <HealthKind, ({List<SourceRecord> records, KindSync sync})>{};
    for (final kind in _inOrder(access.granted)) {
      final _Read read;
      try {
        read = await _read(kind, first, app: app, change: change);
      } on HealthSourceException catch (e) {
        // A kind that never worked has nothing to lose, and must not stand in
        // the way of the others.
        if (e.trouble != HealthTrouble.failed || syncs[kind] != null) rethrow;
        broken.add(kind);
        continue;
      }
      read.seen.forEach((a, at) => _latest(seen, a, at));
      reads[kind] = (records: read.records, sync: _started(read, first));
    }
    if (reads.isEmpty) return HealthProblem.failed;
    change.check();
    change.isSaving = true;
    await _store.replaceAll(app, reads, seen: seen);
    await _store.setLastSync(_now());
    _failed
      ..clear()
      ..addAll(broken);
    return null;
  }

  /// Reads everything needed for the days from [first] until [until], or until
  /// now. Starts a day earlier, because the first night does too.
  Future<_Read> _read(
    HealthKind kind,
    LocalDay first, {
    LocalDay? until,
    String? app,
    _Change? change,
  }) async {
    final wanted = app ?? (await _store.connection())!.app;
    // Before the read, or a record that arrives during it could be missed.
    final bookmark = until == null ? await _source.bookmark(kind) : '';
    final from = _store.zone.startOf(first.addDays(-1));
    final to = until == null ? _now().toUtc() : _store.zone.startOf(until);
    final records = <SourceRecord>[];
    final seen = <String, DateTime>{};
    await for (final page in _source.read(kind, from, to)) {
      change?.check();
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

/// How far a change to the data of another app has got.
class _Change {
  bool isCancelled = false;

  /// From here on it can't be stopped halfway.
  bool isSaving = false;

  void check() {
    if (isCancelled) throw const _Cancelled();
  }
}

class _Cancelled implements Exception {
  const _Cancelled();
}

/// Older days of one kind to read next, up to [until] without that day itself,
/// and what is known afterwards.
typedef _Piece = ({
  HealthKind kind,
  LocalDay from,
  LocalDay until,
  KindSync after,
});

class _Read {
  const _Read(this.bookmark, this.from, this.to, this.records, this.seen);

  /// Empty for older days, which keep the bookmark they have.
  final String bookmark;
  final DateTime from;
  final DateTime to;
  final List<SourceRecord> records;
  final Map<String, DateTime> seen;
}
