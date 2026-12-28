import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../data/database.dart';
import '../domain/day.dart';
import '../domain/doses.dart';
import '../domain/medicine.dart';
import 'common.dart';
import 'medicine_providers.dart';
import 'providers.dart';
import 'theme.dart';
import 'tracker_icon.dart';

/// "1 of 2 taken today", for the top of Medicines and the tile on Today.
String takenLine(List<DueDose> doses, {required bool today}) {
  if (doses.isEmpty) return today ? 'Nothing due today' : 'Nothing was due';
  final taken = doses.where((d) => d.state == DoseState.taken).length;
  return '$taken of ${doses.length} taken${today ? ' today' : ''}';
}

/// "every day", "Monday to Friday" or "Mon, Wed".
String describeDays(Set<int> weekdays) {
  if (weekdays.length == 7) return 'every day';
  if (weekdays.length == 5 && !weekdays.contains(6) && !weekdays.contains(7)) {
    return 'Monday to Friday';
  }
  return (weekdays.toList()..sort()).map((d) => shortDays[d - 1]).join(', ');
}

const shortDays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

/// Times in the order of the day, "09:00 and 21:00".
String describeTimes(BuildContext context, List<ClockTime> times) {
  final all = [
    for (final t in [...times]..sort(compareInDay)) formatClock(context, t),
  ];
  return all.length < 2
      ? all.join()
      : '${all.take(all.length - 1).join(', ')} and ${all.last}';
}

String formatClock(BuildContext context, ClockTime t) =>
    formatTime(context, DateTime.utc(2000, 1, 1, t.hour, t.minute));

/// The way in from Today, with a button for a dose that is due. Takes no space
/// until there is a medicine.
class MedicinesTile extends ConsumerStatefulWidget {
  const MedicinesTile({super.key, required this.day});
  final LocalDay day;

  @override
  ConsumerState<MedicinesTile> createState() => _MedicinesTileState();
}

class _MedicinesTileState extends ConsumerState<MedicinesTile> {
  DateTime? _tapped;

  /// How early a dose can be marked from Today.
  static const _early = Duration(hours: 1);

  @override
  Widget build(BuildContext context) {
    final day = widget.day;
    final medicines = ref.watch(medicinesProvider).value;
    final doses = ref.watch(dayDosesProvider(day));
    if (medicines == null || doses == null) return const SizedBox();
    if (doses.isEmpty && medicines.every((m) => m.stopped)) {
      return const SizedBox();
    }
    final today = day == ref.watch(todayProvider);
    final next = today
        ? doses.where((d) => d.answer == null).firstOrNull
        : null;
    // Only a dose that can't be mixed up with another gets a button: with the
    // morning and the evening one both open, a tap would have to guess, and a
    // second tap on the same spot would mark the other.
    final soon = ref.watch(minuteProvider).add(_early);
    final open = [
      if (today)
        for (final d in doses)
          if (d.answer == null && d.wall.isBefore(soon)) d,
    ];
    final late = open.where((d) => d.state == DoseState.due).length;
    final detail = [
      if (ref.watch(remindersBlockedProvider)) 'Your phone blocks reminders',
      if (late > 1)
        '$late doses not marked yet'
      else if (next != null)
        next.state == DoseState.due
            ? '${next.medicine.name} was due at ${formatClock(context, next.due)}'
            : 'Next is ${next.medicine.name} at '
                  '${formatClock(context, next.due)}',
    ].join('\n');

    final p = Palette.of(context);
    final text = Theme.of(context).textTheme;
    final wide = oneColumn(context);
    final button = open.length != 1
        ? null
        : FilledButton(
            style: FilledButton.styleFrom(minimumSize: const Size(72, 48)),
            onPressed: () => _take(open.single),
            child: Text(
              'Taken',
              semanticsLabel: 'Mark ${open.single.medicine.name} as taken',
            ),
          );
    return Padding(
      padding: const EdgeInsets.only(top: TileGrid.gap),
      child: Material(
        color: p.tint,
        borderRadius: BorderRadius.circular(24),
        clipBehavior: Clip.antiAlias,
        child: Semantics(
          container: true,
          button: true,
          hint: 'Open Medicines',
          child: InkWell(
            onTap: () {
              ref.read(medicineDayProvider.notifier).show(day);
              context.push('/medicines');
            },
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      const TrackerIcon.glyph(Glyph.pill, size: 48),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              takenLine(doses, today: today),
                              semanticsLabel:
                                  'Medicines, ${takenLine(doses, today: today)}',
                              style: text.titleMedium,
                            ),
                            if (detail.isNotEmpty)
                              Text(
                                detail,
                                style: text.bodySmall?.copyWith(
                                  color: p.softOnTint,
                                ),
                              ),
                          ],
                        ),
                      ),
                      if (button == null)
                        const Icon(Icons.chevron_right_rounded)
                      else if (!wide) ...[
                        const SizedBox(width: 8),
                        button,
                      ],
                    ],
                  ),
                  if (button != null && wide) ...[
                    const SizedBox(height: 10),
                    button,
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _take(DueDose dose) async {
    // A shaky double tap must leave an Undo that takes the mark back.
    final now = ref.read(nowProvider)();
    if (_tapped != null &&
        now.difference(_tapped!) < const Duration(milliseconds: 800)) {
      return;
    }
    _tapped = now;
    final messenger = ScaffoldMessenger.of(context);
    final time = formatTime(context, Moment.fromLocal(now).wall);
    final due = formatClock(context, dose.due);
    final undo = await trySaving(
      messenger,
      () => ref
          .read(medicineStoreProvider)
          .answer(dose.medicine.id, dose.day, dose.due, DoseStatus.taken),
    );
    if (undo != null) {
      showMessage(
        messenger,
        '${shorten(dose.medicine.name)}, due at $due, taken at $time',
        undo: undo,
      );
    }
  }
}

class MedicinesScreen extends ConsumerWidget {
  const MedicinesScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final day = ref.watch(medicineDayProvider);
    final today = ref.watch(todayProvider);
    final medicines = ref.watch(medicinesProvider).value;
    final schedules = ref.watch(schedulesProvider).value;
    final doses = ref.watch(dayDosesProvider(day));
    // The day before is loaded ahead, so the arrow doesn't flash an empty
    // screen.
    loadAhead(ref, dayDosesProvider(day.addDays(-1)));
    final ready = medicines != null && schedules != null && doses != null;
    return Scaffold(
      appBar: AppBar(title: const Text('Medicines')),
      bottomNavigationBar: BottomButton(
        label: 'Add a medicine',
        onPressed: () => context.push('/medicine'),
      ),
      body: !ready
          ? null
          : ListView(
              padding: const EdgeInsets.fromLTRB(sides, 0, sides, 20),
              children: medicines.isEmpty
                  ? _empty(context)
                  : [
                      const _ReminderNotice(),
                      _DayPicker(day: day, today: today),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(4, 8, 4, 12),
                        child: Text(
                          takenLine(doses, today: day == today),
                          style: Theme.of(context).textTheme.headlineSmall,
                        ),
                      ),
                      if (doses.isNotEmpty) ...[
                        RowsCard(
                          rows: [
                            for (final d in doses) _DoseRow(d, today: today),
                          ],
                        ),
                        const SizedBox(height: TileGrid.gap),
                      ],
                      const _LastDays(),
                      const Padding(
                        padding: EdgeInsets.fromLTRB(4, 12, 4, 0),
                        child: _Promise(),
                      ),
                      ..._list(context, medicines, schedules),
                    ],
            ),
    );
  }

  List<Widget> _empty(BuildContext context) => [
    PlainCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const TrackerIcon.glyph(Glyph.pill, size: 48),
          const SizedBox(height: 14),
          Text(
            'Keep track of your medicines',
            style: Theme.of(context).textTheme.headlineSmall,
          ),
          const SizedBox(height: 8),
          const Text(
            'Add what you take and when. You can then mark each dose as taken '
            'or skipped, and get a reminder when it’s time.',
          ),
          const SizedBox(height: 12),
          const _Promise(),
        ],
      ),
    ),
  ];

  List<Widget> _list(
    BuildContext context,
    List<Medicine> medicines,
    List<Schedule> schedules,
  ) {
    final text = Theme.of(context).textTheme;
    Widget row(Medicine m) {
      final rule = currentSchedule(
        schedules.where((s) => s.medicineId == m.id),
      );
      return ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
        leading: TrackerIcon.glyph(
          Glyph.pill,
          hue: m.stopped ? Hue.stone : null,
        ),
        title: Text(m.name),
        subtitle: Text(
          [
            m.dose,
            if (rule != null)
              '${describeDays(rule.weekdays)} at '
                  '${describeTimes(context, rule.times)}',
            if (!m.stopped && !m.remind) 'no reminder',
          ].join(', '),
          style: text.bodySmall,
        ),
        trailing: Icon(
          Icons.edit_outlined,
          size: 18,
          color: Palette.of(context).soft,
        ),
        onTap: () => context.push('/medicine/${m.id}'),
      );
    }

    final running = medicines.where((m) => !m.stopped);
    final stopped = medicines.where((m) => m.stopped);
    return [
      if (running.isNotEmpty) ...[
        const SectionTitle('Your medicines'),
        RowsCard(rows: [for (final m in running) row(m)]),
      ],
      if (stopped.isNotEmpty) ...[
        const SectionTitle('Stopped', detail: 'Their history is kept.'),
        RowsCard(rows: [for (final m in stopped) row(m)]),
      ],
    ];
  }
}

class _Promise extends StatelessWidget {
  const _Promise();

  @override
  Widget build(BuildContext context) => Text(
    'Everybit keeps a record and reminds you. It never suggests a dose.',
    style: Theme.of(context).textTheme.bodySmall,
  );
}

class _DayPicker extends ConsumerWidget {
  const _DayPicker({required this.day, required this.today});
  final LocalDay day;
  final LocalDay today;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final date = formatDate(day.date, now: today.date);
    final name = dayName(day, today);
    void show(LocalDay d) => ref.read(medicineDayProvider.notifier).show(d);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        DayRow(
          label: name == date ? date : '$name, $date',
          day: day,
          today: today,
          onChanged: show,
        ),
        if (day != today)
          TextButton(
            style: TextButton.styleFrom(padding: EdgeInsets.zero),
            onPressed: () => show(today),
            child: const Text('Back to today'),
          ),
      ],
    );
  }
}

/// Says so when the phone holds reminders back, and how to change that.
class _ReminderNotice extends ConsumerWidget {
  const _ReminderNotice();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final medicines = ref.watch(medicinesProvider).value ?? const [];
    if (!medicines.any((m) => m.remind && !m.stopped)) return const SizedBox();
    final phone = ref.watch(remindersProvider);
    final access = ref.watch(reminderAccessProvider).value;
    final (title, detail, button, fix) = switch (access) {
      (allowed: false, exact: _) => (
        'Your phone blocks reminders',
        'Everybit isn’t allowed to show notifications, so no reminder will '
            'come. Turn on notifications for Everybit, Medicine reminders '
            'included.',
        'Open settings',
        phone.openSettings,
      ),
      _ when ref.watch(reminderKeeperProvider) => (
        'Reminders could not be set',
        'Some may not come. Try again, or restart your phone if this stays.',
        'Try again',
        ref.read(reminderKeeperProvider.notifier).sync,
      ),
      (allowed: true, exact: false) => (
        'Reminders may come late',
        'Your phone decides when to show them, sometimes more than an hour '
            'late. Allow alarms and reminders for Everybit to get them on '
            'time.',
        'Open settings',
        phone.askForExact,
      ),
      _ => (null, null, null, null),
    };
    if (title == null) return const SizedBox();
    final text = Theme.of(context).textTheme;
    final p = Palette.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: PlainCard(
        color: p.tint,
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: text.titleMedium),
            const SizedBox(height: 2),
            Text(detail!, style: text.bodySmall?.copyWith(color: p.softOnTint)),
            TextButton(
              style: TextButton.styleFrom(padding: EdgeInsets.zero),
              onPressed: () async {
                final messenger = ScaffoldMessenger.of(context);
                try {
                  await fix!();
                } catch (_) {
                  showMessage(
                    messenger,
                    'That didn’t open. Find Everybit in your phone’s settings.',
                  );
                }
                if (context.mounted) ref.invalidate(reminderAccessProvider);
              },
              child: Text(button!),
            ),
          ],
        ),
      ),
    );
  }
}

class _LastDays extends ConsumerWidget {
  const _LastDays();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final count = ref.watch(weekDosesProvider);
    if (count == null) return const SizedBox();
    final text = Theme.of(context).textTheme;
    final rest = [
      if (count.skipped > 0) '${count.skipped} skipped',
      if (count.unanswered > 0) '${count.unanswered} not marked',
    ].join(', ');
    return MergeSemantics(
      child: PlainCard(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Last 7 days', style: text.bodyLarge),
                  Text(
                    count.total == 0
                        ? 'No doses were due yet'
                        : '${count.taken} of ${count.total} doses taken',
                    style: text.bodySmall,
                  ),
                  if (rest.isNotEmpty) Text(rest, style: text.bodySmall),
                ],
              ),
            ),
            const SizedBox(width: 12),
            Text(
              count.percent == null ? '–' : '${count.percent}%',
              style: text.titleLarge,
            ),
          ],
        ),
      ),
    );
  }
}

class _DoseRow extends ConsumerWidget {
  const _DoseRow(this.dose, {required this.today});
  final DueDose dose;
  final LocalDay today;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final text = Theme.of(context).textTheme;
    final name = dose.medicine.name;
    final answered = dose.answer != null;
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
              Text('${dose.dose}, ${formatClock(context, dose.due)}'),
              Text(_status(context, ref), style: text.bodySmall),
            ],
          ),
        ),
      ],
    );
    final change = TextButton(
      onPressed: () => _change(context, ref),
      child: Text('Change', semanticsLabel: 'Change $name'),
    );
    return Padding(
      padding: const EdgeInsets.all(14),
      child: answered
          ? oneColumn(context)
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [words, change],
                  )
                : Row(
                    children: [
                      Expanded(child: words),
                      change,
                    ],
                  )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                words,
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: FilledButton(
                        style: FilledButton.styleFrom(
                          padding: _slim,
                          minimumSize: _size,
                        ),
                        onPressed: () =>
                            _answer(context, ref, DoseStatus.taken),
                        child: Text('Taken', semanticsLabel: '$name taken'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: OutlinedButton(
                        style: OutlinedButton.styleFrom(
                          padding: _slim,
                          minimumSize: _size,
                        ),
                        onPressed: () =>
                            _answer(context, ref, DoseStatus.skipped),
                        child: Text('Skip', semanticsLabel: 'Skip $name'),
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

  String _status(BuildContext context, WidgetRef ref) => switch (dose.state) {
    DoseState.taken => 'Taken at ${_when(context, _at(dose.answer!).wall)}',
    DoseState.skipped => 'Skipped',
    DoseState.missed => 'Not marked',
    DoseState.due => 'Not marked yet',
    DoseState.upcoming when !dose.medicine.remind => 'No reminder',
    DoseState.upcoming
        when ref.watch(reminderAccessProvider).value?.allowed == false =>
      'Your phone blocks the reminder',
    DoseState.upcoming => 'Reminder is on',
  };

  static Moment _at(Dose d) => Moment(d.at, Duration(minutes: d.offsetMinutes));

  /// The time, with the date when that is not the day of the dose.
  String _when(BuildContext context, DateTime wall) =>
      LocalDay.ofWall(wall) == dose.day
      ? formatTime(context, wall)
      : '${formatTime(context, wall)} on '
            '${formatDate(wall, now: today.date)}';

  Future<void> _answer(
    BuildContext context,
    WidgetRef ref,
    DoseStatus status, {
    Moment? at,
  }) async {
    final messenger = ScaffoldMessenger.of(context);
    var when = at;
    // On the day itself, a tap means now. Later we can't know, so we ask.
    if (when == null && status == DoseStatus.taken && dose.day != today) {
      when = await _askWhen(context, ref, Moment.fromPhoneWall(dose.wall));
      if (when == null || !context.mounted) return;
    }
    final wall = (when ?? Moment.fromLocal(ref.read(nowProvider)())).wall;
    final name = shorten(dose.medicine.name);
    final done = status == DoseStatus.skipped
        ? '$name skipped'
        : '$name taken at ${_when(context, wall)}';
    final undo = await trySaving(
      messenger,
      () => ref
          .read(medicineStoreProvider)
          .answer(dose.medicine.id, dose.day, dose.due, status, at: when),
    );
    if (undo != null) showMessage(messenger, done, undo: undo);
  }

  Future<Moment?> _askWhen(BuildContext context, WidgetRef ref, Moment start) =>
      showDialog<Moment>(
        context: context,
        builder: (_) => _WhenTaken(start: start, now: ref.read(nowProvider)()),
      );

  Future<void> _change(BuildContext context, WidgetRef ref) async {
    final answer = dose.answer!;
    final taken = answer.status == DoseStatus.taken;
    final choice = await showDialog<_Change>(
      context: context,
      builder: (context) => SimpleDialog(
        title: Text(dose.medicine.name),
        children: [
          for (final c in [
            if (taken) _Change.time else _Change.taken,
            if (taken) _Change.skipped,
            _Change.clear,
          ])
            SimpleDialogOption(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 14),
              onPressed: () => Navigator.pop(context, c),
              child: Text(c.label),
            ),
        ],
      ),
    );
    if (choice == null || !context.mounted) return;
    switch (choice) {
      case _Change.time:
        final when = await _askWhen(context, ref, _at(answer));
        if (when == null || !context.mounted) return;
        await _answer(context, ref, DoseStatus.taken, at: when);
      case _Change.taken:
        await _answer(context, ref, DoseStatus.taken);
      case _Change.skipped:
        await _answer(context, ref, DoseStatus.skipped);
      case _Change.clear:
        final messenger = ScaffoldMessenger.of(context);
        final undo = await trySaving(
          messenger,
          () => ref.read(medicineStoreProvider).clearAnswer(answer),
        );
        if (undo == null) return;
        showMessage(
          messenger,
          '${shorten(dose.medicine.name)} is not marked any more',
          undo: undo,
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

/// Asks when a dose was taken. Starts at [start] and keeps its time zone.
class _WhenTaken extends StatefulWidget {
  const _WhenTaken({required this.start, required this.now});
  final Moment start;
  final DateTime now;

  @override
  State<_WhenTaken> createState() => _WhenTakenState();
}

class _WhenTakenState extends State<_WhenTaken> {
  late Moment _moment = widget.start;

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('When did you take it?'),
    scrollable: true,
    content: WhenField(
      moment: _moment,
      now: widget.now,
      onChanged: (wall) =>
          setState(() => _moment = Moment.fromWall(wall, widget.start.offset)),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: WhenField.isInFuture(_moment, widget.now)
            ? null
            : () => Navigator.pop(context, _moment),
        child: const Text('Save'),
      ),
    ],
  );
}
