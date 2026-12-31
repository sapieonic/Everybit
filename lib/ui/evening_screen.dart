import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../domain/day.dart';
import '../domain/evening_reminder.dart';
import '../domain/medicine.dart';
import '../domain/reminder_plan.dart' show weekdayNames;
import 'common.dart';
import 'evening_providers.dart';
import 'insight_providers.dart';
import 'medicine_providers.dart';
import 'providers.dart';
import 'reminder_notice.dart';
import 'tracker_icon.dart';

/// Where you turn on the evening reminder. Each change is saved at once.
class EveningScreen extends ConsumerStatefulWidget {
  const EveningScreen({super.key});

  @override
  ConsumerState<EveningScreen> createState() => _EveningScreenState();
}

class _EveningScreenState extends ConsumerState<EveningScreen> {
  /// What you changed here. Kept, because quick taps come before the saved
  /// copy has caught up.
  EveningChoice? _changed;

  /// Returns whether it was saved. If not, the screen shows what still counts.
  Future<bool> _set(EveningChoice choice) async {
    setState(() => _changed = choice);
    final saved = await savePreference(
      context,
      ref,
      EveningChoice.key,
      choice.encode(),
    );
    if (saved == null && mounted) setState(() => _changed = null);
    return saved != null;
  }

  Future<void> _turn(EveningChoice choice, bool on) async {
    final phone = ref.read(remindersProvider);
    if (!await _set(choice.copyWith(on: on)) || !on) return;
    // Only now is it clear what the permission is for.
    await askToShowReminders(phone);
    if (mounted) ref.invalidate(eveningAccessProvider);
  }

  Future<void> _pickTime(EveningChoice choice) async {
    final picked = await pickTime(
      context,
      hour: choice.at.hour,
      minute: choice.at.minute,
    );
    if (picked == null || !mounted) return;
    await _set(choice.copyWith(at: ClockTime(picked.hour, picked.minute)));
  }

  @override
  Widget build(BuildContext context) {
    final choice = _changed ?? ref.watch(eveningChoiceProvider);
    final trackers = ref.watch(trackersProvider).value;
    return Scaffold(
      appBar: AppBar(title: const FittedTitle('Evening reminder')),
      body: SafeArea(
        child: choice == null || trackers == null
            ? const SizedBox()
            : ListView(
                padding: const EdgeInsets.fromLTRB(sides, 4, sides, 24),
                children: [
                  if (choice.on)
                    ReminderNotice(
                      channel: 'Evening reminder',
                      access: ref.watch(eveningAccessProvider).value,
                      failed: ref.watch(eveningKeeperProvider),
                      onRetry: ref.read(eveningKeeperProvider.notifier).sync,
                      onChecked: () => ref.invalidate(eveningAccessProvider),
                    ),
                  RowsCard(
                    rows: [
                      SwitchListTile(
                        contentPadding: _inCard,
                        title: const Text('Remind me to log'),
                        subtitle: choice.on ? _Next(choice) : null,
                        value: choice.on,
                        onChanged: (on) => _turn(choice, on),
                      ),
                      if (choice.on)
                        // Else a screen reader takes it for the whole card.
                        Semantics(
                          container: true,
                          child: ListTile(
                            contentPadding: _inCard,
                            title: const Text('Time'),
                            trailing: Text(
                              formatClock(context, choice.at),
                              style: Theme.of(context).textTheme.titleMedium,
                            ),
                            onTap: () => _pickTime(choice),
                          ),
                        ),
                    ],
                  ),
                  if (choice.on && trackers.any((t) => !t.hidden)) ...[
                    SectionTitle(
                      'What it’s about',
                      detail: choice.pickedIn(trackers).isEmpty
                          ? 'It stays away on days when you have logged '
                                'anything at all. To be asked about certain '
                                'things, pick them here.'
                          : 'It stays away once everything you pick here has '
                                'an entry that day.',
                    ),
                    RowsCard(
                      rows: [
                        for (final t in trackers)
                          if (!t.hidden)
                            CheckboxListTile(
                              contentPadding: _inCard,
                              secondary: oneColumn(context)
                                  ? null
                                  : TrackerIcon(t, size: 40),
                              title: Text(t.name),
                              value: choice.trackers.contains(t.id),
                              onChanged: (_) => _set(
                                choice.copyWith(
                                  trackers: choice.trackers.contains(t.id)
                                      ? choice.trackers.difference({t.id})
                                      : {...choice.trackers, t.id},
                                ),
                              ),
                            ),
                      ],
                    ),
                  ],
                  Padding(
                    padding: const EdgeInsets.fromLTRB(4, 14, 4, 0),
                    child: Text(
                      'It comes once a day, and only when you haven’t logged '
                      '${!choice.on || choice.pickedIn(trackers).isEmpty ? 'yet' : 'what you picked'}. A tap on it opens the place to log. '
                      'Medicines have reminders of their own, so doses don’t '
                      'count here, and neither does Fitbit data.',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
                ],
              ),
      ),
    );
  }
}

const _inCard = EdgeInsets.symmetric(horizontal: 14, vertical: 4);

/// "Next: today at 21:00", so that you can see whether it still comes today.
class _Next extends ConsumerWidget {
  const _Next(this.choice);
  final EveningChoice choice;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final next = ref.watch(nextEveningProvider(choice));
    if (next == null) return const Text('');
    // By the calendar, as anyone reading it will take it.
    final now = ref.watch(minuteProvider);
    final days = DateTime.utc(
      next.at.year,
      next.at.month,
      next.at.day,
    ).difference(DateTime.utc(now.year, now.month, now.day)).inDays;
    final when = switch (days) {
      0 => 'today',
      1 => 'tomorrow',
      _ => formatDate(next.at, now: now),
    };
    final time = formatTime(context, next.at);
    final day = LocalDay.ofWall(now);
    // After midnight, the day you logged for is no longer "today" to a reader.
    final logged = day.date.day == now.day
        ? 'You have logged today'
        : 'You have logged for ${weekdayNames[day.date.weekday - 1]}';
    return Text(
      next.logged && LocalDay.ofWall(next.at) != day
          ? '$logged. Next: $when at $time'
          : 'Next: $when at $time',
    );
  }
}
