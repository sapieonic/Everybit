import '../data/database.dart';
import 'day.dart';
import 'doses.dart';
import 'explain.dart';
import 'explain_subjects.dart';
import 'explain_words.dart';
import 'links.dart';
import 'metrics.dart';
import 'statements.dart';

/// The days that a question about doses looks at. Without a hint it is the
/// current day and the six before, as on the Medicines screen. "This week" and
/// "last month" are those of the calendar, as in the rest of Explain.
({LocalDay from, LocalDay to, String name}) dosePeriod(
  String question,
  LocalDay today, {
  int firstWeekday = DateTime.sunday % 7,
}) {
  final q = plainWords(question);
  bool asks(String words) => RegExp('\\b($words)\\b').hasMatch(q);
  if (asks('today|this morning')) {
    return (from: today, to: today, name: 'Today');
  }
  if (asks('yesterday')) {
    final day = today.addDays(-1);
    return (from: day, to: day, name: 'Yesterday');
  }
  final time = AskedTime.of(q, today, firstWeekday: firstWeekday);
  if (time.periods.singleOrNull case final p?) {
    return (
      from: p.first,
      to: p.contains(today) ? today : p.last,
      name: capital(periodName(p, today)),
    );
  }
  return asks('months?|(four|4) weeks|(28|30) days')
      ? (from: today.addDays(-27), to: today, name: 'Last 28 days')
      : (from: today.addDays(-6), to: today, name: 'Last 7 days');
}

/// Plain counts of the doses you marked, for all medicines or for those that
/// [question] names. Empty when there is no medicine.
///
/// "Not marked" is its own number. Nobody knows whether those were taken, so
/// they are never called missed.
List<ExplainFact> doseFacts(
  String question, {
  required LocalDay today,
  required List<Medicine> medicines,
  required List<Schedule> schedules,
  required List<Dose> doses,
  required DateTime now,
  int firstWeekday = DateTime.sunday % 7,
}) {
  final p = dosePeriod(question, today, firstWeekday: firstWeekday);
  final named = medicines.where((m) => howMuchNamed(question, m.name) > 0);
  final asked = named.isEmpty ? medicines : named.toList();
  if (asked.isEmpty) return const [];
  final due = [
    for (var d = p.from; d.compareTo(p.to) <= 0; d = d.addDays(1))
      ...dosesOn(
        d,
        medicines: asked.toList(),
        schedules: schedules,
        doses: doses,
        now: now,
      ),
  ];
  bool whenNeeded(Medicine m) =>
      currentSchedule(schedules.where((s) => s.medicineId == m.id))
          ?.whenNeeded ??
      false;
  String counts(Iterable<DueDose> of) {
    final c = DoseCount(of);
    final extra = of
        .where((d) => d.asNeeded && d.state == DoseState.taken)
        .length;
    return [
      if (c.total > 0)
        '${c.taken} taken, ${c.skipped} skipped, ${c.unanswered} not marked'
      else if (extra == 0)
        // Nothing asks for one that you take when you need it.
        asked.every((m) => whenNeeded(m))
            ? 'None marked as taken'
            : 'No doses were due',
      if (extra > 0) '$extra taken when needed',
    ].join(', and ');
  }

  return [
    (
      label: p.name == 'Yesterday' || p.to == today
          ? '${p.name}, up to now'
          : p.name,
      value: counts(due),
    ),
    if (asked.length > 1)
      for (final m in asked)
        // One you stopped long ago has nothing to say.
        if (due.where((d) => d.medicine.id == m.id) case final own
            when own.isNotEmpty)
          (label: m.name, value: counts(own))
        else if (!m.stopped)
          (
            label: m.name,
            value: whenNeeded(m) ? 'None marked as taken' : 'No doses were due',
          ),
  ];
}

/// When you last took each medicine, or those that [question] names, from the
/// last dose of each that you marked as taken in [taken].
List<ExplainFact> lastDoseFacts(
  String question, {
  required LocalDay today,
  required List<Medicine> medicines,
  required Map<String, Dose?> taken,
  ClockFormat clock = clock24,
}) {
  final named = medicines.where((m) => howMuchNamed(question, m.name) > 0);
  return [
    for (final m in named.isEmpty ? medicines : named)
      if (taken[m.id] case final last?)
        (label: m.name, value: 'Last taken ${_takenAt(last, today, clock)}')
      else if (named.isNotEmpty || !m.stopped)
        (label: m.name, value: 'None marked as taken yet'),
  ];
}

String _takenAt(Dose dose, LocalDay today, ClockFormat clock) {
  final wall = Moment(dose.at, Duration(minutes: dose.offsetMinutes)).wall;
  final day = LocalDay.ofWall(wall), days = today.daysSince(day);
  return '${whenWas(day, today)} at ${clock(wall.hour * 60 + wall.minute)}'
      '${wall.hour < dayStartHour ? ' in the night' : ''}'
      '${days < 2 ? '' : ', $days days ago'}';
}
