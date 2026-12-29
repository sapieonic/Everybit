import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../data/database.dart';
import '../domain/day.dart';
import '../domain/doses.dart';
import '../domain/medicine.dart';
import 'common.dart';
import 'dose_row.dart';
import 'medicine_providers.dart';
import 'medicines_screen.dart';
import 'providers.dart';
import 'theme.dart';
import 'tracker_icon.dart';

// Parts of the Medicines screen: how a medicine is taken, in words, and doses
// that are taken only when needed.

/// "today", "tomorrow" or "Mon 28 Dec". By the calendar. In the night, before a
/// new day begins at 04:00, "tomorrow" could mean two days, so it is the date.
String calendarDay(DateTime wall, DateTime now) {
  if (now.hour >= dayStartHour && wall.hour >= dayStartHour) {
    switch (LocalDay.ofWall(wall).daysSince(LocalDay.ofWall(now))) {
      case 0:
        return 'today';
      case 1:
        return 'tomorrow';
    }
  }
  return formatDate(wall, now: now);
}

/// "tomorrow at 08:00" or "on Mon 28 Dec at 08:00".
String describeDose(
  BuildContext context,
  ({LocalDay day, ClockTime due}) dose,
  DateTime now,
) {
  final wall = dueWall(dose.day, dose.due);
  final day = calendarDay(wall, now);
  final on = day.startsWith('to') ? '' : 'on ';
  return '$on$day at ${formatTime(context, wall)}';
}

/// "every day at 09:00, until Fri 1 Jan". With the [answers] of the current day,
/// as a dose you took early is not the next one. [tonight] is the part of [rule]
/// that is left for its first day.
String _describeRule(
  BuildContext context,
  Medicine m,
  Schedule rule,
  DateTime now, {
  required bool finished,
  required List<Dose> answers,
  Schedule? tonight,
}) {
  if (rule.whenNeeded) return 'when needed';
  final days = switch (rule.everyDays) {
    null => describeDays(rule.weekdays),
    2 => 'every other day',
    final n => 'every $n days',
  };
  final how = '$days at ${describeTimes(context, rule.times)}';
  if (m.stopped) return how;
  final last = rule.lastDay;
  if (finished) return '$how, until ${formatDate(last!.date, now: now)}';
  final next = nextDose([?tonight, rule], answers, now);
  final first = next == null
      ? null
      : calendarDay(dueWall(next.day, next.due), now);
  return [
    how,
    if (first != null &&
        tonight == null &&
        rule.firstDay.compareTo(LocalDay.ofWall(now)) > 0)
      'from $first'
    else if (first != null && rule.everyDays != null)
      'next $first',
    if (last != null) 'until ${calendarDay(last.wallAt(12, 0), now)}',
  ].join(', ');
}

/// What is left of [rule] on [today], for one that you added or started again
/// after the first time of the day. Null when there is no such part.
Schedule? _restOf(Schedule rule, Iterable<Schedule> rules, LocalDay today) {
  if (timesOn(today, [rule.copyWith(firstDay: today)]).isEmpty) return null;
  return rules
      .where(
        (s) =>
            s.firstDay == today &&
            s.lastDay == today &&
            s.times.isNotEmpty &&
            s.dose == rule.dose &&
            rule.times.toSet().containsAll(s.times),
      )
      .firstOrNull;
}

/// Your medicines in groups, with how you take each. A tap opens the form.
class MedicineList extends ConsumerWidget {
  const MedicineList({
    super.key,
    required this.medicines,
    required this.schedules,
  });
  final List<Medicine> medicines;
  final List<Schedule> schedules;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final now = ref.watch(minuteProvider);
    final today = LocalDay.ofWall(now);
    final answers = [
      for (final d in ref.watch(dayDosesProvider(today)) ?? const <DueDose>[])
        ?d.answer,
    ];
    final running = <Widget>[], finished = <Widget>[], stopped = <Widget>[];
    for (final m in medicines) {
      final rules = schedules.where((s) => s.medicineId == m.id);
      final done = isFinished(m, rules, today);
      (m.stopped
              ? stopped
              : done
              ? finished
              : running)
          .add(
            _row(
              context,
              m,
              rules,
              now,
              finished: done,
              answers: [
                for (final a in answers)
                  if (a.medicineId == m.id) a,
              ],
            ),
          );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (running.isNotEmpty) ...[
          const SectionTitle('Your medicines'),
          RowsCard(rows: running),
        ],
        if (finished.isNotEmpty) ...[
          const SectionTitle('Finished', detail: 'Their last day is over.'),
          RowsCard(rows: finished),
        ],
        if (stopped.isNotEmpty) ...[
          const SectionTitle('Stopped', detail: 'Their history is kept.'),
          RowsCard(rows: stopped),
        ],
      ],
    );
  }

  Widget _row(
    BuildContext context,
    Medicine m,
    Iterable<Schedule> rules,
    DateTime now, {
    required bool finished,
    required List<Dose> answers,
  }) {
    final rule = currentSchedule(rules);
    final over = m.stopped || finished;
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
      leading: TrackerIcon.glyph(Glyph.pill, hue: over ? Hue.stone : null),
      title: Text(m.name),
      subtitle: Text(
        [
          m.dose,
          if (rule != null)
            _describeRule(
              context,
              m,
              rule,
              now,
              finished: finished,
              answers: answers,
              tonight: _restOf(rule, rules, LocalDay.ofWall(now)),
            ),
          if (!over && !m.remind && rule?.whenNeeded != true) 'no reminder',
        ].join(', '),
        style: Theme.of(context).textTheme.bodySmall,
      ),
      trailing: Icon(
        Icons.edit_outlined,
        size: 18,
        color: Palette.of(context).soft,
      ),
      onTap: () => context.push('/medicine/${m.id}'),
    );
  }
}

final _lastTakenProvider = StreamProvider.autoDispose.family<Dose?, String>(
  (ref, id) => ref.watch(medicineStoreProvider).watchLastTaken(id),
);

Moment _momentOf(Dose d) => Moment(d.at, Duration(minutes: d.offsetMinutes));

/// "14:05", with the date when that isn't on [day].
String _timeOn(BuildContext context, DateTime wall, LocalDay day) {
  final time = formatTime(context, wall);
  return LocalDay.ofWall(wall) == day
      ? time
      : '$time on ${formatDate(LocalDay.ofWall(wall).date, now: day.date)}';
}

/// Medicines that you take only when needed, with a button to log one. Takes no
/// space when there are none.
class NeededSection extends ConsumerWidget {
  const NeededSection(this.day, {super.key});

  /// The day that Medicines shows.
  final LocalDay day;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final medicines = ref.watch(medicinesProvider).value ?? const [];
    final schedules = ref.watch(schedulesProvider).value ?? const [];
    final rows = [
      for (final m in medicines)
        if (schedules.where((s) => s.medicineId == m.id).toList()
            case final rules when takesWhenNeeded(m, rules, day))
          _NeededRow(m, rules, day: day, key: ValueKey(m.id)),
    ];
    if (rows.isEmpty) return const SizedBox();
    return Padding(
      padding: const EdgeInsets.only(bottom: TileGrid.gap),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SectionTitle('When needed'),
          RowsCard(rows: rows),
        ],
      ),
    );
  }
}

class _NeededRow extends ConsumerStatefulWidget {
  const _NeededRow(
    this.medicine,
    this.schedules, {
    super.key,
    required this.day,
  });
  final Medicine medicine;
  final List<Schedule> schedules;
  final LocalDay day;

  @override
  ConsumerState<_NeededRow> createState() => _NeededRowState();
}

class _NeededRowState extends ConsumerState<_NeededRow> {
  bool _busy = false;
  DateTime? _logged;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final name = widget.medicine.name;
    final today = ref.watch(todayProvider);
    final isToday = widget.day == today;
    final dose = neededDoseOn(widget.day, widget.schedules);
    final rule = currentSchedule(widget.schedules);
    // Both fit beside each other on a usual phone.
    const size = Size(0, 48);
    const inside = EdgeInsets.symmetric(horizontal: 12);
    final buttons = [
      if (isToday)
        FilledButton(
          style: FilledButton.styleFrom(minimumSize: size, padding: inside),
          onPressed: _logNow,
          child: Text('Log one now', semanticsLabel: 'Log one $name now'),
        ),
      OutlinedButton(
        style: OutlinedButton.styleFrom(minimumSize: size, padding: inside),
        onPressed: _logThen,
        child: isToday
            ? Text('Another time', semanticsLabel: '$name, at another time')
            : Text('Log one', semanticsLabel: 'Log one $name on this day'),
      ),
    ];
    return Padding(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const TrackerIcon.glyph(Glyph.pill, size: 48),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(name, style: text.titleMedium),
                    Text('$dose'),
                    // What you log today still has the old dose.
                    if (isToday &&
                        rule != null &&
                        rule.firstDay.compareTo(today) > 0 &&
                        rule.dose != dose)
                      Text('${rule.dose} from tomorrow', style: text.bodySmall),
                    if (isToday)
                      if (ref.watch(_lastTakenProvider(widget.medicine.id))
                          case AsyncData(:final value))
                        Text(
                          _last(context, value, today),
                          style: text.bodySmall,
                        ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          if (oneColumn(context))
            for (final (i, b) in buttons.indexed) ...[
              if (i > 0) const SizedBox(height: 8),
              b,
            ]
          else
            Row(
              spacing: 10,
              children: [for (final b in buttons) Expanded(child: b)],
            ),
        ],
      ),
    );
  }

  String _last(BuildContext context, Dose? last, LocalDay today) {
    if (last == null) return 'None logged yet';
    final wall = _momentOf(last).wall;
    final day = switch (dayName(LocalDay.ofWall(wall), today)) {
      'Today' => 'today',
      'Yesterday' => 'yesterday',
      final date => date,
    };
    return 'Last taken $day at ${formatTime(context, wall)}';
  }

  Future<void> _logNow() async {
    // A shaky double tap is one dose.
    final now = ref.read(nowProvider)();
    if (_logged != null &&
        now.difference(_logged!) < const Duration(milliseconds: 800)) {
      return;
    }
    _logged = now;
    await _log(Moment.fromLocal(now));
  }

  Future<void> _logThen() async {
    final wall = Moment.fromLocal(ref.read(nowProvider)()).wall;
    final when = await askWhenTaken(
      context,
      ref,
      Moment.fromPhoneWall(widget.day.wallAt(wall.hour, wall.minute)),
    );
    if (when != null) await _log(when);
  }

  Future<void> _log(Moment when) async {
    if (_busy || !mounted) return;
    _busy = true;
    try {
      final messenger = ScaffoldMessenger.of(context);
      final store = ref.read(medicineStoreProvider);
      final id = widget.medicine.id;
      final time = formatTime(context, when.wall);
      final logged = await store.doses(when.day, when.day);
      if (!mounted) return;
      final same = logged.any(
        (d) =>
            d.medicineId == id &&
            d.status == DoseStatus.taken &&
            formatTime(context, _momentOf(d).wall) == time,
      );
      if (same && !await _another(time)) return;
      if (!mounted) return;
      final done =
          '${shorten(widget.medicine.name)} taken at '
          '${_timeOn(context, when.wall, widget.day)}';
      final undo = await trySaving(
        messenger,
        () => store.logNeeded(id, at: when),
      );
      if (undo != null) showMessage(messenger, done, undo: undo);
    } finally {
      _busy = false;
    }
  }

  /// One tap too many must not become a dose you never took.
  Future<bool> _another(String time) async =>
      await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Log another one?'),
          content: Text('You already logged one at $time.'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const FittedTitle('Log another'),
            ),
          ],
        ),
      ) ??
      false;
}

/// A dose that you took when needed, among the doses of its day.
class NeededDoseRow extends ConsumerWidget {
  const NeededDoseRow(this.dose, {super.key});
  final DueDose dose;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final text = Theme.of(context).textTheme;
    final name = dose.medicine.name;
    final answer = dose.answer!;
    final time = formatTime(context, _momentOf(answer).wall);
    final words = Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const TrackerIcon.glyph(Glyph.pill, size: 48),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(name, style: text.titleMedium),
              Text('${dose.dose}, when needed'),
              Text(
                answer.status == DoseStatus.taken
                    ? 'Taken at $time'
                    : answer.status.label,
                style: text.bodySmall,
              ),
            ],
          ),
        ),
      ],
    );
    final change = TextButton(
      onPressed: () => _change(context, ref),
      child: Text('Change', semanticsLabel: 'Change $name, taken at $time'),
    );
    return Padding(
      padding: const EdgeInsets.all(14),
      child: oneColumn(context)
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [words, change],
            )
          : Row(
              children: [
                Expanded(child: words),
                change,
              ],
            ),
    );
  }

  Future<void> _change(BuildContext context, WidgetRef ref) async {
    final messenger = ScaffoldMessenger.of(context);
    final store = ref.read(medicineStoreProvider);
    final name = shorten(dose.medicine.name);
    final answer = dose.answer!;
    Widget option(BuildContext context, String label, {required bool move}) =>
        SimpleDialogOption(
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 14),
          onPressed: () => Navigator.pop(context, move),
          child: Text(label),
        );
    final move = await showDialog<bool>(
      context: context,
      builder: (context) => SimpleDialog(
        title: Text(dose.medicine.name),
        children: [
          option(context, 'Change the time', move: true),
          option(context, 'Remove this dose', move: false),
        ],
      ),
    );
    if (move == null || !context.mounted) return;
    if (!move) {
      final undo = await trySaving(messenger, () => store.removeNeeded(answer));
      if (undo != null) showMessage(messenger, '$name removed', undo: undo);
      return;
    }
    final when = await askWhenTaken(context, ref, _momentOf(answer));
    if (when == null || !context.mounted) return;
    final done = '$name taken at ${_timeOn(context, when.wall, dose.day)}';
    final undo = await trySaving(
      messenger,
      () => store.moveNeeded(answer, when),
    );
    if (undo != null) showMessage(messenger, done, undo: undo);
  }
}
