import 'package:drift/drift.dart';

import '../domain/day.dart';
import '../domain/doses.dart';
import '../domain/marking.dart';
import '../domain/medicine.dart';
import '../domain/reminder_plan.dart';
import '../domain/tracker_type.dart' show InvalidValue;
import 'database.dart';
import 'repository.dart' show Repository, Undoable;

/// What the medicine form hands over.
class MedicineDraft {
  const MedicineDraft({
    required this.name,
    required this.dose,
    required this.times,
    this.weekdays = everyDay,
    this.remind = true,
  });

  static const everyDay = {1, 2, 3, 4, 5, 6, 7};

  final String name;
  final String dose;
  final List<ClockTime> times;
  final Set<int> weekdays;
  final bool remind;
}

/// Everything the screens and reminders may do with medicines.
///
/// Past days never change. What a schedule asked for on a day that is over
/// stays as it was, whatever you change, stop or start later. Answers are only
/// ever removed when you clear one yourself.
class MedicineStore {
  MedicineStore(this.db, {DateTime Function()? now})
    : _now = now ?? DateTime.now;

  final EverybitDatabase db;
  final DateTime Function() _now;

  DateTime get _wall => Moment.fromLocal(_now()).wall;
  LocalDay get _today => LocalDay.ofWall(_wall);

  /// Whole milliseconds, which is what the database keeps.
  DateTime _stamp() => DateTime.fromMillisecondsSinceEpoch(
    _now().millisecondsSinceEpoch,
    isUtc: true,
  );

  // Reading ----------------------------------------------------------------

  SimpleSelectStatement<$MedicinesTable, Medicine> _inOrder() =>
      db.select(db.medicines)..orderBy([
        (m) => OrderingTerm(expression: m.sortOrder),
        (m) => OrderingTerm(expression: m.createdAt),
        (m) => OrderingTerm(expression: m.id),
      ]);

  Stream<List<Medicine>> watchMedicines() => _inOrder().watch();
  Future<List<Medicine>> medicines() => _inOrder().get();

  Stream<List<Schedule>> watchSchedules() => db.select(db.schedules).watch();
  Future<List<Schedule>> schedules() => db.select(db.schedules).get();

  Stream<List<Dose>> watchDoses(LocalDay from, LocalDay to) =>
      _doses(from, to).watch();
  Future<List<Dose>> doses(LocalDay from, LocalDay to) =>
      _doses(from, to).get();

  SimpleSelectStatement<$DosesTable, Dose> _doses(LocalDay from, LocalDay to) =>
      db.select(db.doses)..where((d) => d.day.isBetweenValues('$from', '$to'));

  Future<List<Schedule>> _schedulesOf(String medicineId) => (db.select(
    db.schedules,
  )..where((s) => s.medicineId.equals(medicineId))).get();

  /// Saves everything in [work], or nothing.
  Future<T> _together<T>(Future<T> Function() work) => db.transaction(work);

  // Medicines ----------------------------------------------------------------

  Future<(Medicine, Undoable)> create(MedicineDraft draft) =>
      _together(() async {
        final d = _checked(draft);
        if (d.remind) await _checkRoom(d.times.length, null);
        final maxOrder = db.medicines.sortOrder.max();
        final last = await (db.selectOnly(
          db.medicines,
        )..addColumns([maxOrder])).map((r) => r.read(maxOrder)).getSingle();
        final medicine = Medicine(
          id: Repository.newId(),
          name: d.name,
          dose: d.dose,
          remind: d.remind,
          stopped: false,
          sortOrder: (last ?? -1) + 1,
          createdAt: _stamp(),
        );
        await db.into(db.medicines).insert(medicine);
        await _reschedule(medicine.id, d.times, d.weekdays, d.dose);
        return (
          medicine,
          Undoable(
            () => _together(() async {
              await (db.delete(
                db.schedules,
              )..where((s) => s.medicineId.equals(medicine.id))).go();
              // Refused by the database once a dose has been answered, and
              // then nothing at all is undone. An answer is never thrown away.
              await (db.delete(
                db.medicines,
              )..where((m) => m.id.equals(medicine.id))).go();
            }),
          ),
        );
      });

  /// Saves changes, and returns the first day a new dose or new times count
  /// for, or null when those stayed the same. The name has no days: a new one
  /// is a correction.
  ///
  /// They count from today, unless that would change what today already had.
  /// See [_reschedule].
  Future<(LocalDay?, Undoable)> update(Medicine old, MedicineDraft draft) =>
      _change(old.id, (now) async {
        final d = _checked(draft);
        if (d.remind && !now.stopped) {
          await _checkRoom(d.times.length, now.id);
        }
        await _write(
          now.id,
          MedicinesCompanion(
            name: Value(d.name),
            dose: Value(d.dose),
            remind: Value(d.remind),
          ),
        );
        final rule = currentSchedule(await _schedulesOf(now.id));
        if (rule != null &&
            _same(rule.times, d.times) &&
            _same(rule.weekdays, d.weekdays) &&
            rule.dose == d.dose) {
          return null;
        }
        return _reschedule(
          now.id,
          d.times,
          d.weekdays,
          d.dose,
          running: !now.stopped,
        );
      });

  /// Ends the doses still to come. Those already due or answered today stay.
  Future<Undoable> stop(Medicine m) async {
    final (_, undo) = await _change(m.id, (now) async {
      if (now.stopped) return;
      await _write(m.id, const MedicinesCompanion(stopped: Value(true)));
      final rule = currentSchedule(await _schedulesOf(m.id));
      if (rule != null) {
        await _reschedule(
          m.id,
          rule.times,
          rule.weekdays,
          rule.dose,
          running: false,
        );
      }
    });
    return undo;
  }

  /// Starts a stopped medicine again, with the times it had, and returns the
  /// first day they count for. The days in between stay empty.
  Future<(LocalDay?, Undoable)> restart(Medicine m) =>
      _change(m.id, (now) async {
        if (!now.stopped) return null;
        final rule = currentSchedule(await _schedulesOf(m.id));
        if (rule == null) throw InvalidValue('Add at least one time first.');
        if (now.remind) await _checkRoom(rule.times.length, m.id);
        await _write(m.id, const MedicinesCompanion(stopped: Value(false)));
        return _reschedule(m.id, rule.times, rule.weekdays, rule.dose);
      });

  /// Runs a change to one medicine. Undo puts it and its schedules back
  /// exactly, and leaves every answer alone.
  Future<(T, Undoable)> _change<T>(
    String id,
    Future<T> Function(Medicine now) change,
  ) => _together(() async {
    final before = await (db.select(
      db.medicines,
    )..where((m) => m.id.equals(id))).getSingleOrNull();
    if (before == null) {
      throw InvalidValue(
        'This medicine is no longer here, so nothing was saved.',
      );
    }
    final rules = await _schedulesOf(id);
    final result = await change(before);
    return (
      result,
      Undoable(
        () => _together(() async {
          await _write(id, before.toCompanion(false));
          await (db.delete(
            db.schedules,
          )..where((s) => s.medicineId.equals(id))).go();
          await db.batch((b) => b.insertAll(db.schedules, rules));
        }),
      ),
    );
  });

  Future<void> _write(String id, MedicinesCompanion values) =>
      (db.update(db.medicines)..where((m) => m.id.equals(id))).write(values);

  /// Makes [dose] at [times] on [weekdays] the way a medicine is taken from now
  /// on, and returns the first day that counts for. With [running] false, only
  /// what was already due or answered today stays, and the rest is kept for a
  /// restart as a schedule whose last day is before its first.
  ///
  /// A time that has already passed today is not asked for today, unless it
  /// was due anyway. So a medicine added in the evening doesn't start with a
  /// missed morning.
  ///
  /// It starts tomorrow, and today stays as it was, when today:
  /// - has a dose, due or answered, at a time that is now gone. An open one
  ///   would vanish without a trace. And after one you took, asking for the
  ///   moved one could have you take it twice.
  /// - has an answer, and the dose is new. What you took was the old one.
  Future<LocalDay> _reschedule(
    String id,
    List<ClockTime> times,
    Set<int> weekdays,
    String dose, {
    bool running = true,
  }) async {
    final now = _wall, today = LocalDay.ofWall(now);
    final tomorrow = today.addDays(1), yesterday = today.addDays(-1);
    final old = await _schedulesOf(id);
    final before = timesOn(today, old);
    final answered = {
      for (final d in await doses(today, today))
        if (d.medicineId == id) d.due,
    };
    bool passed(ClockTime t) => !dueWall(today, t).isAfter(now);

    final rule = weekdays.contains(today.date.weekday)
        ? times.toSet()
        : <ClockTime>{};
    final oldDose = doseOn(today, old) ?? dose;
    final wait =
        running &&
        (before.any(
              (t) => (passed(t) || answered.contains(t)) && !rule.contains(t),
            ) ||
            (answered.isNotEmpty && dose != oldDose));
    final doseToday = running && !wait ? dose : oldDose;
    final Set<ClockTime> forToday;
    if (!running) {
      forToday = {
        for (final t in before)
          if (passed(t) || answered.contains(t)) t,
      };
    } else if (wait) {
      forToday = before;
    } else {
      forToday = {
        for (final t in rule)
          if (!passed(t) || before.contains(t)) t,
      };
    }

    // An older schedule that already has just these doses today can run on
    // until tonight. Otherwise it ends yesterday, and today gets its own.
    var covered = forToday.isEmpty;
    for (final s in old) {
      final neverRan =
          s.lastDay != null && s.lastDay!.compareTo(s.firstDay) < 0;
      if (neverRan || s.firstDay.compareTo(today) >= 0) {
        await (db.delete(db.schedules)..where((x) => x.id.equals(s.id))).go();
      } else if (s.lastDay == null || s.lastDay!.compareTo(today) >= 0) {
        final keeps =
            !covered &&
            appliesOn(s, today) &&
            _same(s.times, forToday) &&
            s.dose == doseToday;
        covered = covered || keeps;
        await (db.update(db.schedules)..where((x) => x.id.equals(s.id))).write(
          SchedulesCompanion(lastDay: Value(keeps ? today : yesterday)),
        );
      }
    }

    Future<void> add(
      LocalDay first,
      LocalDay? last,
      Iterable<ClockTime> times,
      Set<int> weekdays,
      String dose,
    ) => db
        .into(db.schedules)
        .insert(
          Schedule(
            id: Repository.newId(),
            medicineId: id,
            firstDay: first,
            lastDay: last,
            times: times.toList()..sort(),
            weekdays: weekdays,
            dose: dose,
          ),
        );

    // Today needs no schedule of its own when the new one gives the same.
    if (running && _same(forToday, rule) && doseToday == dose) {
      await add(today, null, times, weekdays, dose);
      return today;
    }
    if (!covered) {
      await add(today, today, forToday, {today.date.weekday}, doseToday);
    }
    await add(tomorrow, running ? null : today, times, weekdays, dose);
    return wait ? tomorrow : today;
  }

  static bool _same(Iterable<Object> a, Iterable<Object> b) =>
      a.length == b.length && a.toSet().containsAll(b);

  static MedicineDraft _checked(MedicineDraft d) {
    final name = d.name.trim(), dose = d.dose.trim();
    if (name.isEmpty) throw InvalidValue('Give the medicine a name.');
    if (name.length > 60) throw InvalidValue('Use a shorter name.');
    if (dose.isEmpty) {
      throw InvalidValue('Write how much you take, such as 1 tablet.');
    }
    if (dose.length > 60) throw InvalidValue('Use fewer words for the dose.');
    if (d.times.isEmpty) throw InvalidValue('Add at least one time.');
    checkSchedule(d.times, d.weekdays);
    return MedicineDraft(
      name: name,
      dose: dose,
      times: d.times,
      weekdays: d.weekdays,
      remind: d.remind,
    );
  }

  /// Android limits how many reminders one app may set, so this says no before
  /// any would be dropped in silence.
  Future<void> _checkRoom(int times, String? id) async {
    final rules = await schedules();
    var total = times;
    for (final m in await medicines()) {
      if (m.id == id || m.stopped || !m.remind) continue;
      total +=
          currentSchedule(rules.where((s) => s.medicineId == m.id))
              ?.times
              .length ??
          0;
    }
    if (total > maxTimesADay) {
      throw InvalidValue(
        'Everybit can remind you of up to $maxTimesADay doses a day. Turn off '
        'a reminder you don’t need first.',
      );
    }
  }

  // Answers ------------------------------------------------------------------

  /// Marks a dose as taken or skipped, at [at] or else now.
  ///
  /// The database holds one answer per dose, so marking it again, perhaps on
  /// the reminder and in the app at once, never makes a second one. The same
  /// answer again also keeps the time of the first, unless you give a time.
  Future<Undoable> answer(
    String medicineId,
    LocalDay day,
    ClockTime due,
    DoseStatus status, {
    Moment? at,
  }) async {
    final when = at ?? Moment.fromLocal(_now());
    if (when.utc.isAfter(_now().toUtc().add(const Duration(minutes: 1)))) {
      throw InvalidValue('That time hasn’t happened yet.');
    }
    if (day.compareTo(_today) > 0) {
      throw InvalidValue('That day hasn’t come yet.');
    }
    if (at != null &&
        status == DoseStatus.taken &&
        isTooEarly(at.wall, day, due)) {
      throw InvalidValue(tooEarlyToTake);
    }
    return _save(medicineId, day, due, status, when, at);
  }

  Future<Undoable> _save(
    String medicineId,
    LocalDay day,
    ClockTime due,
    DoseStatus status,
    Moment when,
    Moment? at,
  ) async {
    final before = await _answer(medicineId, day, due);
    final now = _stamp();
    // One statement, so that two of these at the same moment can't both think
    // they are first.
    await db
        .into(db.doses)
        .insert(
          Dose(
            id: Repository.newId(),
            medicineId: medicineId,
            day: day,
            due: due,
            status: status,
            at: when.utc,
            offsetMinutes: when.offset.inMinutes,
            createdAt: now,
            updatedAt: now,
          ),
          onConflict: DoUpdate(
            (_) => DosesCompanion(
              status: Value(status),
              at: Value(when.utc),
              offsetMinutes: Value(when.offset.inMinutes),
              updatedAt: Value(now),
            ),
            target: [db.doses.medicineId, db.doses.day, db.doses.due],
            where: at == null
                ? (old) => old.status.equalsValue(status).not()
                : null,
          ),
        );
    return Undoable(() => _putBack(medicineId, day, due, before));
  }

  /// Makes a dose unanswered again.
  Future<Undoable> clearAnswer(Dose dose) async {
    await _remove(dose.medicineId, dose.day, dose.due);
    return Undoable(() => _putBack(dose.medicineId, dose.day, dose.due, dose));
  }

  Expression<bool> _isDose(
    $DosesTable d,
    String medicineId,
    LocalDay day,
    ClockTime due,
  ) =>
      d.medicineId.equals(medicineId) &
      d.day.equalsValue(day) &
      d.due.equalsValue(due);

  Future<Dose?> _answer(String medicineId, LocalDay day, ClockTime due) =>
      (db.select(
        db.doses,
      )..where((d) => _isDose(d, medicineId, day, due))).getSingleOrNull();

  Future<void> _remove(String medicineId, LocalDay day, ClockTime due) =>
      (db.delete(
        db.doses,
      )..where((d) => _isDose(d, medicineId, day, due))).go();

  /// Replaces whatever is there now, so that no second answer can appear.
  Future<void> _putBack(
    String medicineId,
    LocalDay day,
    ClockTime due,
    Dose? before,
  ) => _together(() async {
    await _remove(medicineId, day, due);
    if (before != null) await db.into(db.doses).insert(before);
  });
}
