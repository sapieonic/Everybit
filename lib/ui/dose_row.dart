import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../data/database.dart';
import '../data/repository.dart' show Undoable;
import '../domain/day.dart';
import '../domain/doses.dart';
import '../domain/marking.dart';
import '../domain/medicine.dart';
import 'common.dart';
import 'form_errors.dart';
import 'medicine_providers.dart';
import 'providers.dart';
import 'tracker_icon.dart';

/// When a dose is due, below the name of its day: "21:00". One after midnight
/// comes by the next date on the calendar, so it says "00:30 tonight" or
/// "00:30 on Sat 26 Dec".
String dueText(BuildContext context, DueDose d, LocalDay today) {
  final time = formatClock(context, d.due);
  if (d.due.hour >= dayStartHour) return time;
  return d.day == today
      ? '$time tonight'
      : '$time on ${formatDate(d.wall, now: today.date)}';
}

/// The same where the day is not above it, such as in a message.
String dueTextWithDay(BuildContext context, DueDose d, LocalDay today) {
  final text = dueText(context, d, today);
  if (d.day == today || d.due.hour < dayStartHour) return text;
  return today.daysSince(d.day) == 1
      ? '$text yesterday'
      : '$text on ${formatDate(d.day.date, now: today.date)}';
}

/// One dose, with its buttons.
class DoseRow extends ConsumerWidget {
  const DoseRow(this.dose, {super.key, required this.today});
  final DueDose dose;
  final LocalDay today;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final text = Theme.of(context).textTheme;
    final name = dose.medicine.name;
    // Two doses of one medicine must not sound the same.
    final which = '$name, ${dueTextWithDay(context, dose, today)}';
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
              Text('${dose.dose}, ${dueText(context, dose, today)}'),
              Text(_status(context, ref), style: text.bodySmall),
            ],
          ),
        ),
      ],
    );
    if (dose.answer case final answer?) {
      final change = TextButton(
        onPressed: () => _change(context, ref, answer),
        child: Text('Change', semanticsLabel: 'Change $which'),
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
    final taken = Text('Taken', semanticsLabel: 'Mark $which, as taken');
    void take() => markTaken(context, ref, dose);
    // One that is not due for a while looks quieter than one that is.
    final early = markTap(dose, ref.watch(minuteProvider)) == MarkTap.early;
    return Padding(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          words,
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: early
                    ? OutlinedButton(
                        style: _outlined,
                        onPressed: take,
                        child: taken,
                      )
                    : FilledButton(
                        style: FilledButton.styleFrom(
                          padding: _slim,
                          minimumSize: _size,
                        ),
                        onPressed: take,
                        child: taken,
                      ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: OutlinedButton(
                  style: _outlined,
                  onPressed: () => markSkipped(context, ref, dose),
                  child: Text('Skip', semanticsLabel: 'Skip $which'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  static const _slim = EdgeInsets.symmetric(horizontal: 8, vertical: 6);
  static const _size = Size(0, 48);
  static final _outlined = OutlinedButton.styleFrom(
    padding: _slim,
    minimumSize: _size,
  );

  String _status(BuildContext context, WidgetRef ref) => switch (dose.state) {
    DoseState.taken =>
      'Taken at ${_when(context, dose, _at(dose.answer!), today)}',
    DoseState.skipped => 'Skipped',
    DoseState.missed => 'Not marked',
    DoseState.due => 'Not marked yet',
    DoseState.upcoming when !dose.medicine.remind => 'No reminder',
    DoseState.upcoming
        when ref.watch(reminderAccessProvider).value?.allowed == false =>
      'Your phone blocks the reminder',
    // Nobody can tell which ones were set before it failed.
    DoseState.upcoming when ref.watch(reminderKeeperProvider) =>
      'Its reminder may not come',
    DoseState.upcoming => 'Reminder is on',
  };

  /// Whoever comes here has picked this dose and what to do with it, so
  /// nothing asks whether it is the right one.
  Future<void> _change(BuildContext context, WidgetRef ref, Dose answer) async {
    final taken = answer.status == DoseStatus.taken;
    final due = dueTextWithDay(context, dose, today);
    final choice = await _choose(
      context,
      title: '${dose.medicine.name}, $due',
      choices: {
        for (final c in [
          if (taken) _Change.time else _Change.taken,
          if (taken) _Change.skipped,
          _Change.clear,
        ])
          c: c.label,
      },
    );
    if (choice == null || !context.mounted) return;
    switch (choice) {
      case _Change.time:
        final when = await askWhenTaken(context, ref, _at(answer), due: dose);
        if (when == null || !context.mounted) return;
        await _save(context, ref, dose, DoseStatus.taken, at: when);
      case _Change.taken:
        await markTaken(context, ref, dose, sure: true);
      case _Change.skipped:
        await markSkipped(context, ref, dose, sure: true);
      case _Change.clear:
        await _saveAnd(
          context,
          '${shorten(dose.medicine.name)}, due at $due, is not marked any more',
          () => ref.read(medicineStoreProvider).clearAnswer(answer),
        );
    }
  }
}

enum _Change {
  time('Change the time'),
  taken('Mark as taken'),
  skipped('Mark as skipped'),
  clear('Clear the mark');

  const _Change(this.label);
  final String label;
}

// Marking a dose ------------------------------------------------------------

/// Marks [dose] as taken: at once when it is due about now, otherwise after a
/// question. See [MarkTap]. With [sure], you already said that it is this one.
Future<void> markTaken(
  BuildContext context,
  WidgetRef ref,
  DueDose dose, {
  bool sure = false,
}) async {
  Moment? when;
  final onTime = Moment.fromPhoneWall(dose.wall);
  switch (_tap(ref, dose)) {
    case MarkTap.now:
      break;
    case MarkTap.early:
      if (!sure && !await _confirmEarly(context, ref, dose, DoseStatus.taken)) {
        return;
      }
    case MarkTap.nowOrThen:
      final due = dueTextWithDay(context, dose, ref.read(todayProvider));
      final choice = await _choose(
        context,
        title: 'When did you take ${shorten(dose.medicine.name)}?',
        choices: {
          _Taken.now: 'Now',
          _Taken.onTime: 'At $due',
          _Taken.other: 'Another time',
        },
      );
      if (choice == null || !context.mounted) return;
      if (choice == _Taken.onTime) when = onTime;
      if (choice == _Taken.other) {
        when = await askWhenTaken(context, ref, onTime, due: dose);
        if (when == null) return;
      }
    case MarkTap.then:
      when = await askWhenTaken(context, ref, onTime, due: dose);
      if (when == null) return;
  }
  if (!context.mounted) return;
  await _save(context, ref, dose, DoseStatus.taken, at: when);
}

enum _Taken { now, onTime, other }

/// Marks [dose] as skipped. Asks first when it isn't due for a while, as
/// [markTaken] does.
Future<void> markSkipped(
  BuildContext context,
  WidgetRef ref,
  DueDose dose, {
  bool sure = false,
}) async {
  if (!sure &&
      _tap(ref, dose) == MarkTap.early &&
      !await _confirmEarly(context, ref, dose, DoseStatus.skipped)) {
    return;
  }
  if (!context.mounted) return;
  await _save(context, ref, dose, DoseStatus.skipped);
}

MarkTap _tap(WidgetRef ref, DueDose dose) =>
    markTap(dose, Moment.fromLocal(ref.read(nowProvider)()).wall);

Moment _at(Dose d) => Moment(d.at, Duration(minutes: d.offsetMinutes));

/// The time, with the date when that is not the day of the dose.
String _when(BuildContext context, DueDose dose, Moment at, LocalDay today) {
  final time = formatTime(context, at.wall);
  return at.day == dose.day
      ? time
      : '$time on ${formatDate(at.wall, now: today.date)}';
}

Future<void> _save(
  BuildContext context,
  WidgetRef ref,
  DueDose dose,
  DoseStatus status, {
  Moment? at,
}) {
  final when = at ?? Moment.fromLocal(ref.read(nowProvider)());
  final today = ref.read(todayProvider);
  final due = dueTextWithDay(context, dose, today);
  final done = status == DoseStatus.skipped
      ? 'skipped'
      : 'taken at ${_when(context, dose, when, today)}';
  return _saveAnd(
    context,
    '${shorten(dose.medicine.name)}, due at $due, $done',
    () => ref
        .read(medicineStoreProvider)
        .answer(dose.medicine.id, dose.day, dose.due, status, at: at),
  );
}

/// Makes a change and says that it is [done], with Undo.
Future<void> _saveAnd(
  BuildContext context,
  String done,
  Future<Undoable> Function() change,
) async {
  final messenger = ScaffoldMessenger.of(context);
  final undo = await trySaving(messenger, change);
  if (undo != null) showMessage(messenger, done, undo: undo);
}

Future<bool> _confirmEarly(
  BuildContext context,
  WidgetRef ref,
  DueDose dose,
  DoseStatus status,
) async {
  final due = dueText(context, dose, ref.read(todayProvider));
  final skip = status == DoseStatus.skipped;
  final yes = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      scrollable: true,
      title: Text(dose.medicine.name),
      content: Text(
        'It’s due at $due. ${skip ? 'Skip it now?' : 'Mark it as taken now?'}',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, true),
          child: Text(skip ? 'Skip it' : 'Mark it'),
        ),
      ],
    ),
  );
  return yes ?? false;
}

/// Lets you pick one of a few things with one tap. Null when you leave.
Future<T?> _choose<T>(
  BuildContext context, {
  required String title,
  required Map<T, String> choices,
}) => showDialog<T>(
  context: context,
  builder: (context) => SimpleDialog(
    title: Text(title),
    children: [
      for (final MapEntry(key: choice, value: label) in choices.entries)
        SimpleDialogOption(
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 14),
          onPressed: () => Navigator.pop(context, choice),
          child: Text(label),
        ),
    ],
  ),
);

/// Asks when a dose was taken. Null when you cancel. Starts at [start] and
/// keeps its time zone. Without a dose in [due], it was taken when needed, so
/// no time is too early.
Future<Moment?> askWhenTaken(
  BuildContext context,
  WidgetRef ref,
  Moment start, {
  DueDose? due,
}) => showDialog<Moment>(
  context: context,
  builder: (_) =>
      _WhenTaken(due: due, start: start, now: ref.read(nowProvider)()),
);

class _WhenTaken extends StatefulWidget {
  const _WhenTaken({required this.due, required this.start, required this.now});
  final DueDose? due;
  final Moment start;
  final DateTime now;

  @override
  State<_WhenTaken> createState() => _WhenTakenState();
}

class _WhenTakenState extends State<_WhenTaken> {
  late Moment _moment = widget.start;

  @override
  Widget build(BuildContext context) {
    final due = widget.due;
    final early = due != null && isTooEarly(_moment.wall, due.day, due.due);
    return AlertDialog(
      title: const Text('When did you take it?'),
      scrollable: true,
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          WhenField(
            moment: _moment,
            now: widget.now,
            onChanged: (wall) => setState(
              () => _moment = Moment.fromWall(wall, widget.start.offset),
            ),
          ),
          if (early) const ErrorLine(tooEarlyToTake),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: early || WhenField.isInFuture(_moment, widget.now)
              ? null
              : () => Navigator.pop(context, _moment),
          child: const Text('Save'),
        ),
      ],
    );
  }
}
