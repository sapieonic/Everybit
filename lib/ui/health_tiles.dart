import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../data/health_store.dart' show DayNumbers;
import '../domain/day.dart';
import '../domain/health.dart';
import '../domain/metrics.dart';
import 'common.dart';
import 'theme.dart';

/// "synced 15:40", with the date when that was on another day.
String syncedText(BuildContext context, DateTime at, DateTime now) {
  final local = at.toLocal();
  final time = formatTime(context, local);
  final sameDay =
      (local.year, local.month, local.day) == (now.year, now.month, now.day);
  return sameDay
      ? 'synced $time'
      : 'synced ${formatDate(local, now: now)}, $time';
}

/// The day's numbers from your Fitbit, under the headline on Today. Shows only
/// what was measured.
class HealthTiles extends StatelessWidget {
  const HealthTiles({super.key, required this.day, required this.numbers});
  final LocalDay day;
  final DayNumbers numbers;

  static const _shown = {
    DayMetric.asleepMinutes,
    DayMetric.steps,
    DayMetric.restingHeartRate,
  };
  static bool hasAny(DayNumbers n) => n.keys.any(_shown.contains);

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final asleep = numbers[DayMetric.asleepMinutes];
    final steps = numbers[DayMetric.steps];
    final resting = numbers[DayMetric.restingHeartRate];
    Widget plain(String text, String spoken) => Chip(
      label: Text(text, semanticsLabel: spoken),
      side: BorderSide(color: p.line, width: 1.5),
    );
    return Wrap(
      spacing: 8,
      children: [
        if (asleep != null)
          ActionChip(
            backgroundColor: p.tint,
            side: BorderSide.none,
            tooltip: 'See your sleep',
            // The arrow tells it apart from the two that only show a number.
            label: Text.rich(
              TextSpan(
                text: 'Slept ${formatMetric(DayMetric.asleepMinutes, asleep)}',
                children: const [
                  WidgetSpan(
                    alignment: PlaceholderAlignment.middle,
                    child: Icon(Icons.chevron_right, size: 18),
                  ),
                ],
              ),
            ),
            onPressed: () => context.push('/sleep/$day'),
          ),
        if (steps != null)
          plain(
            '${formatMetric(DayMetric.steps, steps)} steps',
            '${formatMetric(DayMetric.steps, steps)} steps',
          ),
        if (resting != null)
          plain(
            'Resting ${formatMetric(DayMetric.restingHeartRate, resting)}',
            'Resting heart rate '
                '${formatMetric(DayMetric.restingHeartRate, resting)}',
          ),
      ],
    );
  }
}
