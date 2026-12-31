import 'dart:math';

import 'package:everybit/backup/backup_service.dart';
import 'package:everybit/data/database.dart';
import 'package:everybit/data/repository.dart';
import 'package:everybit/domain/day.dart';
import 'package:everybit/domain/tracker_type.dart';
import 'package:everybit/domain/units.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers.dart';
import 'service_helpers.dart';

/// Uses the store in ways nobody thought of, and holds it to what must be true
/// after any of them.
void main() {
  test('any mix of changes loses nothing, twists nothing, and can be taken '
      'back', () async {
    var refused = 0, undone = 0, late_ = 0, changed = 0;
    for (var seed = 0; seed < 14; seed++) {
      final run = _Run(seed);
      for (var step = 0; step < 130; step++) {
        await run.step();
      }
      await run.checkBackup();
      await run.close();
      refused += run.refused;
      undone += run.undone;
      late_ += run.lateUndone;
      changed += run.changed;
    }
    // Else the test has stopped trying what it is for.
    expect(changed, greaterThan(900));
    expect(refused, greaterThan(50));
    expect(undone, greaterThan(150));
    expect(late_, greaterThan(40));
  }, timeout: const Timeout(Duration(minutes: 2)));
}

class _Run {
  _Run(this.seed) : random = Random(seed) {
    repo = memoryRepo(now: () => now);
  }

  final int seed;
  final Random random;
  late final Repository repo;
  EverybitDatabase get db => repo.db;
  DateTime now = DateTime.utc(2026, 12, 1, 6);
  final log = <String>[];
  int refused = 0, undone = 0, lateUndone = 0, changed = 0;

  /// Undos that were not used at once. Most messages with one go after some
  /// seconds, but with a screen reader they wait.
  final waiting = <(String, Undoable)>[];

  /// Everything that each entry and usual ever said: its value, with the unit
  /// and the type of its tracker.
  final said = <String, Set<String>>{};

  Future<void> close() => db.close();

  String get why =>
      'seed $seed, ended with:\n${log.reversed.take(12).toList().reversed.join('\n')}';

  T pick<T>(List<T> all) => all[random.nextInt(all.length)];
  bool chance(int oneIn) => random.nextInt(oneIn) == 0;

  Future<Map<String, List<String>>> rows() => allRows(db);

  Future<Set<String>> kept() async => {
    for (final e in await db.select(db.entries).get()) e.id,
    for (final e in await db.select(db.deletedEntries).get()) e.id,
  };

  Future<void> step() async {
    // Mostly the next few minutes, at times the next day.
    now = now.add(
      chance(12) ? const Duration(hours: 25) : const Duration(minutes: 7),
    );
    final before = await rows(), had = await kept();
    final (name, removes, change) = await _next();
    log.add(name);
    final Undoable? undo;
    try {
      undo = await change();
    } on InvalidValue catch (e) {
      refused++;
      log.add('  refused: $e');
      expect(
        await rows(),
        before,
        reason: 'A refusal must change nothing. $why',
      );
      return;
    }
    changed++;
    await checkRules();
    if (!removes) {
      expect(await kept(), containsAll(had), reason: 'An entry is gone. $why');
    }
    await remember();
    if (undo == null) return;
    if (chance(3)) {
      await undo.undo();
      undone++;
      log.add('  undone');
      expect(await rows(), before, reason: 'Undo must restore it all. $why');
      await checkRules();
    } else if (chance(3)) {
      waiting.add((name, undo));
    }
  }

  /// What can happen next: its name, whether it may remove an entry for good,
  /// and the change itself.
  Future<(String, bool, Future<Undoable?> Function())> _next() async {
    final all = await repo.trackers();
    final active = [
      for (final t in all)
        if (!t.hidden) t,
    ];
    final entries = await db.select(db.entries).get();
    final deleted = await db.select(db.deletedEntries).get();
    final usuals = await repo.usuals();
    final byId = {for (final t in all) t.id: t};
    if (active.isEmpty) return ('new tracker', false, _create);

    switch (random.nextInt(24)) {
      case 0:
        return ('new tracker', false, _create);
      case 1 || 2 || 3:
        final t = pick(all);
        final next = _draft(t);
        // The numbers follow when the app knows how, as the screen offers.
        final factor = t.type == next.type && t.type == TrackerType.amount
            ? knownFactor(t.unit, next.unit) ?? 1.0
            : 1.0;
        return (
          'change ${_name(t)} to ${next.name} ${next.type.code} ${next.unit}, '
              'times $factor',
          false,
          () => repo.updateTracker(t, next, factor: factor),
        );
      case 4:
        final t = pick(active);
        return (
          'delete ${_name(t)}',
          false,
          () async => (await repo.deleteTracker(t)).undo,
        );
      case 5 || 6 when all.length > active.length:
        final t = pick([
          for (final t in all)
            if (t.hidden) t,
        ]);
        return (
          'bring back ${_name(t)}',
          false,
          () => repo.bringBackTracker(t),
        );
      case 7 when chance(2):
        final t = pick(all);
        return ('erase ${_name(t)}', true, () => repo.deleteForGood(t));
      case 8:
        return (
          'reorder',
          false,
          () => repo.reorderTrackers([
            for (final t in active..shuffle(random)) t.id,
          ]),
        );
      case 9:
        final t = pick(active);
        final next = _draft(t);
        return (
          'replace ${_name(t)} by ${next.name} ${next.type.code} ${next.unit}',
          false,
          () => repo.replaceTracker(t, next),
        );
      case 10 || 11 when usuals.isNotEmpty && chance(2):
        final u = pick(usuals), t = byId[u.trackerId]!;
        if (chance(2)) {
          return ('delete usual ${u.label}', false, () => repo.deleteUsual(u));
        }
        final v = _value(t);
        return (
          'edit usual ${u.label} to $v',
          false,
          () => repo.editUsual(
            u,
            t,
            label: pick(['Glass', 'Usual', u.label]),
            number: v.number,
            words: v.words,
          ),
        );
      case 10 || 11 || 12:
        final t = pick(active), v = _value(t);
        return (
          'usual of ${_name(t)}: $v',
          false,
          () async {
            await repo.addUsual(
              t,
              label: pick(['Glass', 'Small', 'Usual']),
              number: v.number,
              words: v.words,
              tags: chance(3) ? ['Home'] : const [],
            );
            return null;
          },
        );
      case 13 || 14 when entries.isNotEmpty:
        final e = pick(entries), t = byId[e.trackerId]!, v = _value(t);
        return (
          'edit ${_short(e.id)} of ${_name(t)} to $v',
          false,
          () => repo.editEntry(
            e,
            t,
            at: Moment(now, india),
            number: v.number,
            words: v.words,
            note: chance(2) ? 'later' : ' ',
          ),
        );
      case 15 || 16 when entries.isNotEmpty:
        final e = pick(entries);
        return ('delete ${_short(e.id)}', false, () => repo.deleteEntry(e));
      case 17 when deleted.isNotEmpty:
        final d = pick(deleted);
        return (
          'bring back ${_short(d.id)}',
          false,
          () => repo.bringBackEntry(d),
        );
      case 18:
        return (
          'open the app',
          true,
          () async {
            await repo.clearOutTrackers();
            return null;
          },
        );
      case 19 || 20 when waiting.isNotEmpty:
        final (what, undo) = waiting.removeAt(random.nextInt(waiting.length));
        return (
          'late undo of: $what',
          true,
          () async {
            try {
              await undo.undo();
            } on InvalidValue {
              rethrow;
            } catch (e) {
              // The database said no. The app says "That could not be undone."
              throw InvalidValue('$e');
            }
            lateUndone++;
            await _checkSaid();
            return null;
          },
        );
      default:
        final t = pick(active), v = _value(t);
        return (
          'log $v for ${_name(t)}',
          false,
          () async {
            final (_, undo) = await repo.addEntry(
              t,
              at: Moment(
                now.subtract(Duration(hours: random.nextInt(40))),
                india,
              ),
              number: v.number,
              words: v.words,
              note: chance(3) ? 'a note' : null,
              tags: chance(3) ? ['Home', 'home ', ''] : const [],
            );
            return undo;
          },
        );
    }
  }

  static String _short(String id) => id.substring(0, 6);
  static String _name(Tracker t) =>
      '${t.name}(${t.type.code} ${t.unit}${t.hidden ? ', deleted' : ''})';

  Future<Undoable?> _create() async {
    await repo.createTracker(_draft(null));
    return null;
  }

  TrackerDraft _draft(Tracker? from) {
    final type = from != null && chance(2)
        ? from.type
        : pick(TrackerType.values);
    final goal = chance(3) ? pick(GoalKind.values) : null;
    return TrackerDraft(
      name: from != null && chance(2)
          ? from.name
          : pick(['Water', 'water', 'Tea', 'Meals', 'Mood', 'पानी']),
      type: type,
      unit: pick(['ml', 'l', 'cup', 'kg', null]),
      usualAmount: chance(2) ? pick([1.0, 250.0, 0.5]) : from?.usualAmount,
      goalKind: goal,
      goalValue: goal == null ? null : pick([2000.0, 0.0, 3.0]),
      showOnToday: !chance(4),
      dayRule: chance(4) ? DayRule.latest : null,
    );
  }

  ({double? number, String? words}) _value(Tracker t) => switch (t.type) {
    TrackerType.amount => (
      number: pick([250.0, 1.0, 0.1, 1e9, 33.33, 0.0]),
      words: null,
    ),
    TrackerType.rating => (number: 1.0 + random.nextInt(5), words: null),
    TrackerType.yesNo => (number: pick([0.0, 1.0]), words: null),
    TrackerType.words => (
      number: null,
      words: pick(['2 cups of tea', 'no', '500 ml', 'पोहा ☕', '3', '  ']),
    ),
  };

  Future<Map<String, String>> _saying() async {
    final types = {for (final t in await repo.trackers()) t.id: t};
    String say(String tracker, double? n, String? words) {
      final t = types[tracker]!;
      return '${n ?? words} ${t.type.code} ${plainUnit(t.unit)}';
    }

    return {
      for (final e in await db.select(db.entries).get())
        e.id: say(e.trackerId, e.number, e.words),
      for (final u in await repo.usuals())
        u.id: say(u.trackerId, u.number, u.words),
    };
  }

  Future<void> remember() async {
    for (final MapEntry(:key, :value) in (await _saying()).entries) {
      (said[key] ??= {}).add(value);
    }
  }

  /// Taking something back, however late, may bring an old value back, but
  /// never makes 250 ml say 250 cups.
  Future<void> _checkSaid() async {
    for (final MapEntry(:key, :value) in (await _saying()).entries) {
      expect(
        said[key],
        contains(value),
        reason: '${_short(key)} never said this. $why',
      );
    }
  }

  Future<void> checkRules() async {
    final trackers = {for (final t in await repo.trackers()) t.id: t};
    final entries = await db.select(db.entries).get();
    final deleted = await db.select(db.deletedEntries).get();
    final orphans = await db.customSelect('PRAGMA foreign_key_check').get();
    expect(orphans, isEmpty, reason: why);
    for (final e in entries) {
      expect(
        () => checkValue(trackers[e.trackerId]!.type, e.number, e.words),
        returnsNormally,
        reason: '$e does not suit its tracker. $why',
      );
      expect(e.day, Moment(e.at, Duration(minutes: e.offsetMinutes)).day);
    }
    for (final u in await repo.usuals()) {
      expect(
        () => checkValue(trackers[u.trackerId]!.type, u.number, u.words),
        returnsNormally,
        reason: '$u does not suit its tracker. $why',
      );
    }
    expect(
      {for (final e in entries) e.id}
          .intersection({for (final d in deleted) d.id}),
      isEmpty,
      reason: 'An entry is both here and deleted. $why',
    );
    final names = [
      for (final t in trackers.values)
        if (!t.hidden) t.name.toLowerCase(),
    ];
    expect(names.toSet(), hasLength(names.length), reason: why);
  }

  /// Whatever you did, what you have can be backed up and comes back the same.
  Future<void> checkBackup() async {
    final file = await BackupService(
      repo,
      cost: quick,
    ).export('password', at: now);
    final target = memoryRepo();
    final service = BackupService(target);
    await service.restore(await service.open(file, 'password'));
    // Those are on their way out, and facts about this phone stay with it.
    const left = {'deleted_entries', 'settings'};
    final there = await allRows(target.db, except: left);
    final here = await allRows(db, except: left);
    expect(there, here, reason: why);
    expect(
      await service.lossFrom(await service.open(file, 'password')),
      isNull,
    );
    await target.db.close();
  }
}
