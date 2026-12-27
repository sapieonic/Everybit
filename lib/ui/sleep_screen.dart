import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../domain/day.dart';
import '../domain/explain_topics.dart';
import '../domain/health.dart';
import '../domain/metrics.dart';
import '../domain/sleep.dart';
import 'charts.dart';
import 'common.dart';
import 'explain_button.dart';
import 'insight_providers.dart';
import 'providers.dart';

/// The night you woke up from on one day.
class SleepScreen extends ConsumerStatefulWidget {
  const SleepScreen({super.key, required this.day});
  final LocalDay day;

  @override
  ConsumerState<SleepScreen> createState() => _SleepScreenState();
}

class _SleepScreenState extends ConsumerState<SleepScreen> {
  late LocalDay _day = widget.day;

  /// Shown under the sleep itself, when there is a reading.
  static const _alongside = [
    DayMetric.breathing,
    DayMetric.variability,
    DayMetric.restingHeartRate,
  ];

  @override
  Widget build(BuildContext context) {
    final today = ref.watch(todayProvider);
    final sleep = ref.watch(daySleepProvider(_day));
    final numbers = ref.watch(dayNumbersProvider(_day)).value;
    // Loaded ahead, so the arrows don't flash an empty screen.
    for (final d in [_day.addDays(-1), if (_day != today) _day.addDays(1)]) {
      ref.watch(daySleepProvider(d));
      ref.watch(dayNumbersProvider(d));
    }
    final text = Theme.of(context).textTheme;
    final date = formatDate(_day.date, now: today.date);
    return Scaffold(
      appBar: AppBar(title: const Text('Sleep')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
          children: [
            Row(
              children: [
                IconButton(
                  tooltip: 'Previous day',
                  onPressed: () => setState(() => _day = _day.addDays(-1)),
                  icon: const Icon(Icons.chevron_left),
                ),
                Expanded(
                  child: Text(
                    _day == today ? 'Last night, to $date' : 'Night to $date',
                    textAlign: TextAlign.center,
                    style: text.bodyMedium,
                  ),
                ),
                IconButton(
                  tooltip: 'Next day',
                  onPressed: _day.compareTo(today) >= 0
                      ? null
                      : () => setState(() => _day = _day.addDays(1)),
                  icon: const Icon(Icons.chevron_right),
                ),
              ],
            ),
            const SizedBox(height: 8),
            ...switch (sleep) {
              AsyncValue(:final value?) => _night(context, value),
              AsyncError() => [
                const Text(
                  'This night could not be read from your saved data.',
                ),
              ],
              _ => const [],
            },
            if (numbers != null && numbers.containsKey(DayMetric.asleepMinutes))
              ExplainButton(() => topicFromNight(_day, numbers, today)),
            if (numbers != null && _alongside.any(numbers.containsKey)) ...[
              const SizedBox(height: 24),
              Text('That night and morning', style: text.titleMedium),
              const SizedBox(height: 4),
              for (final m in _alongside)
                if (numbers[m] case final v?) ...[
                  const Divider(),
                  _Pair(m.label, formatMetric(m, v)),
                ],
            ],
            if (sleep.value case final s? when s.naps.isNotEmpty) ...[
              const SizedBox(height: 24),
              Text('Naps', style: text.titleMedium),
              const SizedBox(height: 4),
              for (final n in s.naps) ...[
                const Divider(),
                _Pair(_span(context, n), formatMinutes(n.asleep)),
              ],
            ],
          ],
        ),
      ),
    );
  }

  static String _span(BuildContext context, SleepBlock b) =>
      '${formatTime(context, b.start)} to ${formatTime(context, b.wokeAt())}';

  List<Widget> _night(BuildContext context, DaySleep sleep) {
    final text = Theme.of(context).textTheme;
    final n = sleep.night;
    if (n == null) {
      return [
        Text('No sleep recorded', style: text.headlineSmall),
        const SizedBox(height: 6),
        const Text(
          'Your Fitbit shared nothing for this night. If you wore it, open '
          'Google Health to sync it, then come back.',
        ),
      ];
    }
    return [
      Text(formatMinutes(n.asleep), style: text.headlineMedium),
      const SizedBox(height: 2),
      Text('asleep, out of ${formatMinutes(n.inBed)} in bed'),
      const SizedBox(height: 2),
      Text(
        '${_span(context, n)}'
        '${n.pieces > 1 ? ', in ${n.pieces} parts' : ''}',
        style: text.bodySmall,
      ),
      const SizedBox(height: 20),
      if (n.hasStages) ...[
        Hypnogram(n),
        const SizedBox(height: 20),
        StageTotals(n),
      ] else
        const Text(
          'There are no sleep stages for this night, so time awake in between '
          'may be counted as sleep.',
        ),
    ];
  }
}

class _Pair extends StatelessWidget {
  const _Pair(this.name, this.value);
  final String name;
  final String value;

  @override
  Widget build(BuildContext context) => MergeSemantics(
    child: Padding(
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: NameAndValue(name: Text(name), value: value),
    ),
  );
}
