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
import 'health_words.dart';
import 'insight_providers.dart';
import 'providers.dart';
import 'theme.dart';
import 'tracker_icon.dart';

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
    final date = formatDate(_day.date, now: today.date);
    return Scaffold(
      appBar: AppBar(title: const Text('Sleep')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(sides, 0, sides, 24),
          children: [
            DayRow(
              label: _day == today ? 'Last night, to $date' : 'Night to $date',
              day: _day,
              today: today,
              onChanged: (d) => setState(() => _day = d),
            ),
            const SizedBox(height: 8),
            ...switch (sleep) {
              AsyncValue(:final value?) => _night(context, value),
              AsyncError() => const [
                PlainCard(
                  padding: EdgeInsets.all(16),
                  child: Text(
                    'This night could not be read from your saved data.',
                  ),
                ),
              ],
              _ => const [],
            },
            if (numbers != null &&
                numbers.containsKey(DayMetric.asleepMinutes)) ...[
              const SizedBox(height: 10),
              ExplainButton(() => topicFromNight(_day, numbers, today)),
            ],
            if (numbers != null && _alongside.any(numbers.containsKey)) ...[
              const SectionTitle('That night and morning'),
              RowsCard(
                rows: [
                  for (final m in _alongside)
                    if (numbers[m] case final v?)
                      _Pair(glyphOfMetric(m), m.label, formatMetric(m, v)),
                ],
              ),
            ],
            if (sleep.value case final s? when s.naps.isNotEmpty) ...[
              const SectionTitle('Naps'),
              RowsCard(
                rows: [
                  for (final n in s.naps)
                    _Pair(
                      Glyph.sleep,
                      _span(context, n),
                      formatMinutes(n.asleep),
                    ),
                ],
              ),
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
        PlainCard(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('No sleep recorded', style: text.headlineSmall),
              const SizedBox(height: 6),
              const Text(
                'Your Fitbit shared nothing for this night. If you wore it, '
                'open Google Health to sync it, then come back.',
              ),
            ],
          ),
        ),
      ];
    }
    return [
      PlainCard(
        padding: const EdgeInsets.fromLTRB(16, 18, 16, 18),
        radius: 28,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(formatMinutes(n.asleep), style: text.displaySmall),
            const SizedBox(height: 2),
            Text('asleep, out of ${formatMinutes(n.inBed)} in bed'),
            const SizedBox(height: 2),
            Text(
              '${_span(context, n)}'
              '${n.pieces > 1 ? ', in ${n.pieces} parts' : ''}',
              style: text.bodySmall,
            ),
            if (n.pieces > 1) ...[
              const SizedBox(height: 14),
              for (final (i, part) in n.parts.indexed) ...[
                if (i > 0) _Stretch('Awake in between', n.breaks[i - 1]),
                _Stretch(_span(context, part), part.asleep, asleep: true),
              ],
            ],
            const SizedBox(height: 20),
            if (n.hasStages) ...[
              Hypnogram(n),
              if (n.parts.where((p) => !p.hasStages).toList() case final none
                  when none.isNotEmpty) ...[
                const SizedBox(height: 14),
                Text(
                  'Your Fitbit shared no sleep stages for '
                  '${none.map((p) => _span(context, p)).join(' and ')}. Time '
                  'you lay awake then may be counted as sleep.',
                ),
              ],
            ] else
              const Text(
                'There are no sleep stages for this night, so time you lay '
                'awake may be counted as sleep.',
              ),
          ],
        ),
      ),
      if (n.hasStages) ...[
        const SizedBox(height: 10),
        PlainCard(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
          child: StageTotals(n),
        ),
      ],
    ];
  }
}

/// One part of a broken night, or the time awake before the next part.
class _Stretch extends StatelessWidget {
  const _Stretch(this.name, this.minutes, {this.asleep = false});
  final String name;
  final double minutes;
  final bool asleep;

  @override
  Widget build(BuildContext context) => MergeSemantics(
    child: Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: NameAndValue(
        name: Text(
          name,
          style: asleep ? null : TextStyle(color: Palette.of(context).soft),
        ),
        value: formatMinutes(minutes),
      ),
    ),
  );
}

class _Pair extends StatelessWidget {
  const _Pair(this.glyph, this.name, this.value);
  final Glyph glyph;
  final String name;
  final String value;

  @override
  Widget build(BuildContext context) => MergeSemantics(
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      child: Row(
        children: [
          TrackerIcon.glyph(glyph, size: 34),
          const SizedBox(width: 12),
          Expanded(
            child: NameAndValue(name: Text(name), value: value),
          ),
        ],
      ),
    ),
  );
}
