import 'package:drift/drift.dart';

import '../domain/day.dart';
import '../domain/doses.dart';
import '../domain/marking.dart';
import '../domain/medicine.dart';
import '../domain/reminder_plan.dart';
import '../domain/tracker_type.dart' show InputField, InvalidValue;
import 'database.dart';
import 'repository.dart' show Repository, Undoable;

/// What the medicine form hands over.
class MedicineDraft {
  const MedicineDraft({
    required this.name,
    required this.dose,
    required this.times,
    this.weekdays = everyDay,
    this.everyOther,
    this.whenNeeded = false,
    this.lastDay,
    this.remind = true,
    this.taken = const {},
  });

  static const everyDay = {1, 2, 3, 4, 5, 6, 7};

  final String name;
  final String dose;
  final List<ClockTime> times;
  final Set<int> weekdays;

  /// Set for every other day, and the day to count from. It then goes before
  /// [weekdays].
  final LocalDay? everyOther;

  /// Without times, days, a last day or a reminder.
  final bool whenNeeded;

  /// The last day of a course.
  final LocalDay? lastDay;
  final bool remind;

  /// For a new medicine: the doses of today that have passed, and that you say
  /// you took.
  final Set<ClockTime> taken;

  /// How it is taken, starting on [first].
  Schedule ruleFrom(LocalDay first) => Schedule(
    id: '',
    medicineId: '',
    firstDay: first,
    lastDay: whenNeeded ? null : lastDay,
    times: whenNeeded ? const [] : times,
    weekdays: whenNeeded || everyOther != null ? everyDay : weekdays,
    dose: dose,
    everyDays: whenNeeded || everyOther == null ? null : 2,
    countFrom: whenNeeded ? null : everyOther,
  );
}

/// Everything the screens and reminders may do with medicines.
///
/// Past days never change, except for a dose that you say was wrong from the
/// start. What a schedule asked for on a day that is over stays as it was,
/// whatever you change, stop or start later. Answers are only ever removed when
/// you clear one yourself.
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

  /// The last dose of a medicine that you took, whatever day it was.
  Stream<Dose?> watchLastTaken(String medicineId) =>
      _lastTaken(medicineId).watchSingleOrNull();

  Future<Dose?> lastTaken(String medicineId) =>
      _lastTaken(medicineId).getSingleOrNull();

  SimpleSelectStatement<$DosesTable, Dose> _lastTaken(String medicineId) =>
      db.select(db.doses)
        ..where(
          (d) =>
              d.medicineId.equals(medicineId) &
              d.status.equalsValue(DoseStatus.taken),
        )
        ..orderBy([
          (d) => OrderingTerm(expression: d.at, mode: OrderingMode.desc),
        ])
        ..limit(1);

  /// How many doses you marked: all of them, and those that go by the dose the
  /// medicine has now.
  Future<({int all, int now})> marked(String medicineId) async {
    final rules = await _schedulesOf(medicineId);
    final answers = await _answersOf(medicineId);
    return (
      all: answers.length,
      now: countBy(withCurrentDose(rules), answers, rules),
    );
  }

  /// Whether a day gone by has the dose that the medicine has now.
  Future<bool> hadDoseBefore(String medicineId) async =>
      hasEarlierDay(withCurrentDose(await _schedulesOf(medicineId)), _today);

  /// The next dose that is still to come, or null when there is none.
  Future<({LocalDay day, ClockTime due})?> next(String medicineId) async =>
      nextDose(
        await _schedulesOf(medicineId),
        await _answersOf(medicineId),
        _wall,
      );

  Future<List<Dose>> _answersOf(String medicineId) => (db.select(
    db.doses,
  )..where((d) => d.medicineId.equals(medicineId))).get();

  Future<List<Schedule>> _schedulesOf(String medicineId) => (db.select(
    db.schedules,
  )..where((s) => s.medicineId.equals(medicineId))).get();

  /// Saves everything in [work], or nothing.
  Future<T> _together<T>(Future<T> Function() work) => db.transaction(work);

  // Medicines ----------------------------------------------------------------

  Future<(Medicine, Undoable)> create(MedicineDraft draft) =>
      _together(() async {
        final (d, rule) = _checked(draft);
        if (d.remind) await _checkRoom(rule.times.length, null);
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
        final now = _wall, today = LocalDay.ofWall(now);
        for (final t in timesOn(today, [rule]).intersection(d.taken)) {
          final wall = dueWall(today, t);
          if (wall.isAfter(now)) continue;
          final at = Moment.fromPhoneWall(wall);
          await _save(medicine.id, today, t, DoseStatus.taken, at, at);
        }
        final taken = await _answersOf(medicine.id);
        await _reschedule(medicine.id, rule);
        if (d.lastDay != null &&
            taken.isEmpty &&
            nextDose(await _schedulesOf(medicine.id), const [], now) == null) {
          throw InvalidValue(
            'No dose comes before the end of that day.',
            field: InputField.lastDay,
          );
        }
        return (
          medicine,
          Undoable(
            () => _together(() async {
              for (final dose in await _answersOf(medicine.id)) {
                if (taken.contains(dose)) await _delete(dose);
              }
              await _dropSchedules(medicine.id);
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
  /// See [_reschedule]. With [wrongFromStart], a new dose also replaces the one
  /// it had on all days since that one was set.
  Future<(LocalDay?, Undoable)> update(
    Medicine old,
    MedicineDraft draft, {
    bool wrongFromStart = false,
  }) => _change(old.id, (now) async {
    final before = await _schedulesOf(now.id);
    final finished = isFinished(now, before, _today);
    final running = !now.stopped && !finished;
    final (d, wanted) = _checked(draft, running: running);
    if (d.remind && running) {
      await _checkRoom(wanted.times.length, now.id);
    }
    await _write(
      now.id,
      MedicinesCompanion(
        name: Value(d.name),
        dose: Value(d.dose),
        remind: Value(d.remind),
      ),
    );
    final rule = currentSchedule(before);
    if (rule != null &&
        rule.dose == wanted.dose &&
        _same(rule.times, wanted.times) &&
        _same(rule.weekdays, wanted.weekdays) &&
        rule.everyDays == wanted.everyDays &&
        rule.countFrom == wanted.countFrom &&
        (!running || rule.lastDay == wanted.lastDay)) {
      return null;
    }
    if (wrongFromStart) {
      final wrong = withCurrentDose(before).map((s) => s.id);
      await (db.update(db.schedules)..where((s) => s.id.isIn(wrong))).write(
        SchedulesCompanion(dose: Value(d.dose)),
      );
    }
    return _reschedule(
      now.id,
      wanted,
      running: running,
      ended: finished ? rule?.lastDay : null,
    );
  });

  /// Ends the doses still to come. Those already due or answered today stay.
  Future<Undoable> stop(Medicine m) async {
    final (_, undo) = await _change(m.id, (now) async {
      if (now.stopped) return;
      await _write(m.id, const MedicinesCompanion(stopped: Value(true)));
      final rule = currentSchedule(await _schedulesOf(m.id));
      if (rule != null) await _reschedule(m.id, rule, running: false);
    });
    return undo;
  }

  /// Starts a medicine again that was stopped or is finished, with the times it
  /// had and without a last day, and returns the first day they count for. The
  /// days in between stay empty.
  Future<(LocalDay?, Undoable)> restart(Medicine m) =>
      _change(m.id, (now) async {
        final rules = await _schedulesOf(m.id);
        if (!now.stopped && !isFinished(now, rules, _today)) return null;
        final rule = currentSchedule(rules);
        if (rule == null) throw InvalidValue('Add at least one time first.');
        if (now.remind) await _checkRoom(rule.times.length, m.id);
        await _write(m.id, const MedicinesCompanion(stopped: Value(false)));
        return _reschedule(m.id, rule.copyWith(lastDay: const Value(null)));
      });

  /// Removes a medicine that was added by mistake. Only one without a single
  /// mark, so that no record of what you took can go.
  Future<Undoable> delete(Medicine m) => _together(() async {
    final now = await _here(m.id);
    if ((await _answersOf(m.id)).isNotEmpty) {
      throw InvalidValue(
        'You marked a dose of this medicine, so it can only be stopped.',
      );
    }
    final rules = await _schedulesOf(m.id);
    await _dropSchedules(m.id);
    await (db.delete(db.medicines)..where((x) => x.id.equals(m.id))).go();
    return Undoable(
      () => _together(() async {
        await db.into(db.medicines).insert(now);
        await db.batch((b) => b.insertAll(db.schedules, rules));
      }),
    );
  });

  /// The medicine as it is now.
  Future<Medicine> _here(String id) async =>
      await (db.select(
        db.medicines,
      )..where((m) => m.id.equals(id))).getSingleOrNull() ??
      (throw InvalidValue(
        'This medicine is no longer here, so nothing was saved.',
      ));

  Future<void> _dropSchedules(String medicineId) => (db.delete(
    db.schedules,
  )..where((s) => s.medicineId.equals(medicineId))).go();

  /// Runs a change to one medicine. Undo puts it and its schedules back
  /// exactly, and leaves every answer alone. It is refused when that would turn
  /// a dose you took when needed into one that was due, or the other way round.
  Future<(T, Undoable)> _change<T>(
    String id,
    Future<T> Function(Medicine now) change,
  ) => _together(() async {
    final before = await _here(id);
    final rules = await _schedulesOf(id);
    Future<Set<String>> needed() async {
      final rules = await _schedulesOf(id);
      return {
        for (final d in await _answersOf(id))
          if (isAsNeeded(d.day, d.due, rules)) d.id,
      };
    }

    final result = await change(before);
    return (
      result,
      Undoable(
        () => _together(() async {
          final were = await needed();
          await _write(id, before.toCompanion(false));
          await _dropSchedules(id);
          await db.batch((b) => b.insertAll(db.schedules, rules));
          if (!_same(were, await needed())) {
            throw InvalidValue('You marked a dose since then.');
          }
        }),
      ),
    );
  });

  Future<void> _write(String id, MedicinesCompanion values) =>
      (db.update(db.medicines)..where((m) => m.id.equals(id))).write(values);

  /// Makes [rule] the way a medicine is taken from now on, and returns the first
  /// day that counts for. With [running] false, only what was already due or
  /// answered today stays, and the rest is kept for a restart as a schedule
  /// whose last day, [ended] or else today, is before its first.
  ///
  /// A time that has already passed today is not asked for today, unless it was
  /// due anyway or you took it. So a medicine added in the evening doesn't start
  /// with a missed morning.
  ///
  /// It starts tomorrow, and today stays as it was, when today:
  /// - has a dose, due or answered, at a time that is now gone. An open one
  ///   would vanish without a trace. And after one you took, asking for the
  ///   moved one could have you take it twice.
  /// - has an answer, and the dose is new. What you took was the old one.
  ///
  /// Changing to "when needed" asks for nothing, so that starts today, beside
  /// the doses of today that were due or answered.
  Future<LocalDay> _reschedule(
    String id,
    Schedule rule, {
    bool running = true,
    LocalDay? ended,
  }) async {
    final now = _wall, today = LocalDay.ofWall(now);
    final tomorrow = today.addDays(1), yesterday = today.addDays(-1);
    final dose = rule.dose;
    final old = await _schedulesOf(id);
    final before = timesOn(today, old);
    final answered = <ClockTime>{}, needed = <ClockTime>{};
    for (final d in await doses(today, today)) {
      if (d.medicineId != id) continue;
      (isAsNeeded(today, d.due, old) ? needed : answered).add(d.due);
    }
    bool passed(ClockTime t) => !dueWall(today, t).isAfter(now);
    bool settled(ClockTime t) => passed(t) || answered.contains(t);

    final asked = timesOn(today, [
      rule.copyWith(firstDay: today, lastDay: const Value(null)),
    ]);
    final oldDose = doseOn(today, old) ?? dose;
    final neededDose = needed.isEmpty ? dose : neededDoseOn(today, old)!;
    final wait =
        running &&
        (rule.whenNeeded
            ? dose != neededDose
            : needed.isNotEmpty ||
                  before.any((t) => settled(t) && !asked.contains(t)) ||
                  (answered.isNotEmpty && dose != oldDose));
    final doseToday = running && !wait && !rule.whenNeeded ? dose : oldDose;
    final forToday = wait
        ? before
        : !running || rule.whenNeeded
        ? before.where(settled).toSet()
        : {
            for (final t in asked)
              if (!passed(t) || before.contains(t) || answered.contains(t)) t,
          };

    // Today needs no schedule of its own when the new one gives the same.
    final same =
        !rule.whenNeeded && _same(forToday, asked) && doseToday == dose;
    final startsNow = running && !wait && (rule.whenNeeded || same);
    // What today has besides that.
    final rest = [
      if (forToday.isNotEmpty && !(startsNow && same))
        (times: forToday, dose: doseToday),
      if (needed.isNotEmpty && !startsNow)
        (times: const <ClockTime>{}, dose: neededDose),
    ];

    // An older schedule that already has just these doses today can run on
    // until tonight. Otherwise it ends yesterday, and today gets its own.
    for (final s in old) {
      final neverRan =
          s.lastDay != null && s.lastDay!.compareTo(s.firstDay) < 0;
      if (neverRan || s.firstDay.compareTo(today) >= 0) {
        await (db.delete(db.schedules)..where((x) => x.id.equals(s.id))).go();
      } else if (s.lastDay == null || s.lastDay!.compareTo(today) >= 0) {
        final part = rest.indexWhere(
          (r) =>
              appliesOn(s, today) &&
              _same(s.times, r.times) &&
              s.dose == r.dose,
        );
        if (part >= 0) rest.removeAt(part);
        await (db.update(db.schedules)..where((x) => x.id.equals(s.id))).write(
          SchedulesCompanion(lastDay: Value(part >= 0 ? today : yesterday)),
        );
      }
    }

    Future<void> add(LocalDay first, LocalDay? last, Schedule s) => db
        .into(db.schedules)
        .insert(
          s.copyWith(
            id: Repository.newId(),
            medicineId: id,
            firstDay: first,
            lastDay: Value(last),
            times: s.times.toList()..sort(),
          ),
        );

    for (final r in rest) {
      await add(today, today, _dayRule(today, r.times, r.dose));
    }
    if (startsNow) {
      await add(today, rule.lastDay, rule);
    } else if (running) {
      await add(tomorrow, rule.lastDay, rule);
    } else {
      final last = ended ?? today;
      await add(last.addDays(1), last, rule);
    }
    return wait ? tomorrow : today;
  }

  /// A schedule for [day] alone, without its medicine.
  static Schedule _dayRule(LocalDay day, Set<ClockTime> times, String dose) =>
      Schedule(
        id: '',
        medicineId: '',
        firstDay: day,
        lastDay: day,
        times: times.toList(),
        weekdays: {day.date.weekday},
        dose: dose,
      );

  static bool _same(Iterable<Object> a, Iterable<Object> b) =>
      a.length == b.length && a.toSet().containsAll(b);

  /// Says what is wrong with [draft], if anything, without saving it.
  void check(MedicineDraft draft) => _checked(draft);

  /// The draft without spare spaces, and the schedule it asks for.
  (MedicineDraft, Schedule) _checked(MedicineDraft d, {bool running = true}) {
    final name = d.name.trim(), dose = d.dose.trim();
    Never bad(InputField field, String m) =>
        throw InvalidValue(m, field: field);
    if (name.isEmpty) bad(InputField.name, 'Give the medicine a name.');
    if (name.length > 60) bad(InputField.name, 'Use a shorter name.');
    if (dose.isEmpty) {
      bad(InputField.dose, 'Write how much you take, such as 1 tablet.');
    }
    if (dose.length > 60) {
      bad(InputField.dose, 'Use fewer words for the dose.');
    }
    if (!d.whenNeeded && d.times.isEmpty) {
      bad(InputField.times, 'Add at least one time.');
    }
    final checked = MedicineDraft(
      name: name,
      dose: dose,
      times: d.times,
      weekdays: d.weekdays,
      everyOther: d.everyOther,
      whenNeeded: d.whenNeeded,
      lastDay: running ? d.lastDay : null,
      remind: d.remind && !d.whenNeeded,
      taken: d.taken,
    );
    final rule = checked.ruleFrom(_today);
    checkSchedule(
      rule.times,
      rule.weekdays,
      everyDays: rule.everyDays,
      countFrom: rule.countFrom,
    );
    if (rule.lastDay != null && rule.lastDay!.compareTo(_today) < 0) {
      bad(InputField.lastDay, 'Choose today or a later day.');
    }
    return (checked, rule);
  }

  /// Android limits how many reminders one app may set, so this says no before
  /// any would be dropped in silence.
  Future<void> _checkRoom(int times, String? id) async {
    final rules = await schedules();
    var total = times;
    for (final m in await medicines()) {
      final own = rules.where((s) => s.medicineId == m.id);
      if (m.id == id || m.stopped || !m.remind) continue;
      if (isFinished(m, own, _today)) continue;
      total += currentSchedule(own)?.times.length ?? 0;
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
    final when = _past(at);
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

  /// [at], or else now. Nothing can be taken in the future.
  Moment _past(Moment? at) {
    final when = at ?? Moment.fromLocal(_now());
    if (when.utc.isAfter(_now().toUtc().add(const Duration(minutes: 1)))) {
      throw InvalidValue('That time hasn’t happened yet.');
    }
    return when;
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

  // When needed --------------------------------------------------------------
  //
  // Nothing was due, so the time a dose was taken stands in for it. That time
  // is also what tells the doses of one medicine and day apart. For two in the
  // same minute, the second gets the next free one. What you see is always the
  // real time, which is in `at`.

  /// Saves a dose that you took when you needed it, at [at] or else now.
  Future<Undoable> logNeeded(String medicineId, {Moment? at}) =>
      _together(() async {
        final when = _past(at);
        final medicine = await _here(medicineId);
        final rules = await _schedulesOf(medicineId);
        if (!takesWhenNeeded(medicine, rules, when.day)) {
          throw InvalidValue(
            'You don’t take this medicine “when needed” any more.',
          );
        }
        final added = await _allowNeeded(medicineId, when.day, rules);
        final now = _stamp();
        final dose = Dose(
          id: Repository.newId(),
          medicineId: medicineId,
          day: when.day,
          due: const ClockTime(0, 0),
          status: DoseStatus.taken,
          at: when.utc,
          offsetMinutes: when.offset.inMinutes,
          createdAt: now,
          updatedAt: now,
        );
        await _putNeeded(dose, _clockOf(when));
        return Undoable(
          () => _together(() async {
            await _delete(dose);
            await _dropDay(added);
          }),
        );
      });

  /// Corrects when a dose was taken. It moves to another day with its time.
  Future<Undoable> moveNeeded(Dose dose, Moment at) => _together(() async {
    final when = _past(at);
    final before = await (db.select(
      db.doses,
    )..where((d) => d.id.equals(dose.id))).getSingleOrNull();
    if (before == null) {
      throw InvalidValue('This dose is no longer here, so nothing was saved.');
    }
    final rules = await _schedulesOf(dose.medicineId);
    final added = await _allowNeeded(dose.medicineId, when.day, rules);
    await _delete(before);
    await _putNeeded(
      before.copyWith(
        day: when.day,
        at: when.utc,
        offsetMinutes: when.offset.inMinutes,
        updatedAt: _stamp(),
      ),
      _clockOf(when),
    );
    return Undoable(
      () => _together(() async {
        await _delete(before);
        await _putNeeded(before, before.due);
        await _dropDay(added);
      }),
    );
  });

  /// Removes a dose that was logged by mistake.
  Future<Undoable> removeNeeded(Dose dose) async {
    await _delete(dose);
    return Undoable(() => _together(() => _putNeeded(dose, dose.due)));
  }

  static ClockTime _clockOf(Moment m) => ClockTime(m.wall.hour, m.wall.minute);

  Future<void> _delete(Dose dose) =>
      (db.delete(db.doses)..where((d) => d.id.equals(dose.id))).go();

  /// Saves [dose] at [due], or at the nearest minute of its day that is free.
  /// One that its day asks for is never free, or this would pass for its answer.
  Future<void> _putNeeded(Dose dose, ClockTime due) async {
    final used = {
      ...timesOn(dose.day, await _schedulesOf(dose.medicineId)),
      for (final d in await doses(dose.day, dose.day))
        if (d.medicineId == dose.medicineId) d.due,
    };
    final wall = dueWall(dose.day, due);
    for (var i = 0; i < 24 * 60; i++) {
      for (final at in [
        wall.add(Duration(minutes: i)),
        wall.subtract(Duration(minutes: i)),
      ]) {
        final free = ClockTime(at.hour, at.minute);
        if (LocalDay.ofWall(at) != dose.day || used.contains(free)) continue;
        await db.into(db.doses).insert(dose.copyWith(due: free));
        return;
      }
    }
    throw StateError('A day without a free minute.');
  }

  /// Makes sure that a dose on [day] counts as one taken when needed, also from
  /// before you had the medicine in here or took it that way. Returns the
  /// schedule this took, if any.
  Future<String?> _allowNeeded(
    String medicineId,
    LocalDay day,
    List<Schedule> rules,
  ) async {
    if (rules.any((s) => s.whenNeeded && appliesOn(s, day))) return null;
    final current = currentSchedule(rules)!;
    // Later than that, it would pass for how you take it now.
    if (day.compareTo(current.firstDay) >= 0) {
      throw InvalidValue(
        'You didn’t take this medicine “when needed” on that day.',
      );
    }
    final rule = _dayRule(day, const {}, neededDoseOn(day, rules)!);
    final id = Repository.newId();
    await db
        .into(db.schedules)
        .insert(rule.copyWith(id: id, medicineId: medicineId));
    return id;
  }

  /// Takes back what [_allowNeeded] added, unless another dose needs it.
  Future<void> _dropDay(String? schedule) async {
    if (schedule == null) return;
    final rule = await (db.select(
      db.schedules,
    )..where((s) => s.id.equals(schedule))).getSingleOrNull();
    if (rule == null) return;
    final rules = await _schedulesOf(rule.medicineId);
    final used = (await doses(rule.firstDay, rule.firstDay)).any(
      (d) => d.medicineId == rule.medicineId && isAsNeeded(d.day, d.due, rules),
    );
    if (used) return;
    await (db.delete(db.schedules)..where((s) => s.id.equals(schedule))).go();
  }

  // Finding and replacing an answer ------------------------------------------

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
