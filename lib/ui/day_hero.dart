import 'dart:math';

import 'package:flutter/foundation.dart' show mergeSort;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../data/database.dart';
import '../data/health_store.dart' show DayNumbers;
import 'day_line.dart' show wallOf;
import '../domain/day.dart';
import '../domain/day_arc.dart';
import '../domain/doses.dart';
import '../domain/health.dart';
import '../domain/metrics.dart';
import '../domain/sleep.dart';
import '../domain/trends.dart';
import 'common.dart';
import 'health_providers.dart';
import 'insight_providers.dart';
import 'medicine_providers.dart';
import 'providers.dart';
import 'theme.dart';
import 'tracker_icon.dart';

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

/// The day at a glance: an arc from the evening before to midnight with your
/// sleep and what you logged, and below it what your Fitbit measured.
class DayHero extends ConsumerWidget {
  const DayHero({
    super.key,
    required this.day,
    required this.trackers,
    required this.entries,
  });
  final LocalDay day;
  final List<Tracker> trackers;

  /// Oldest first.
  final List<Entry> entries;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isToday = day == ref.watch(todayProvider);
    final numbers = ref.watch(dayNumbersProvider(day)).value ?? const {};
    final usual = ref.watch(usualNumbersProvider(day)).value ?? const {};
    final sleep = ref.watch(daySleepProvider(day)).value;
    final doses = ref.watch(dayDosesProvider(day)) ?? const [];
    final next = doses
        .where((d) => d.state == DoseState.upcoming)
        .firstOrNull
        ?.wall;
    final now = isToday ? ref.watch(minuteProvider) : null;
    final byId = {for (final t in trackers) t.id: t};
    final things = [
      for (final e in entries)
        if (byId[e.trackerId] case final t?)
          (wall: wallOf(e), glyph: Glyph.ofTracker(t)),
    ];
    // After a flight west, a later entry can have an earlier time on the clock.
    mergeSort(things, compare: (a, b) => a.wall.compareTo(b.wall));
    final asleep = numbers[DayMetric.asleepMinutes];
    final night = sleep?.night;
    final count = entries.length;
    final logged = '${count == 1 ? 'thing' : 'things'} logged';

    final (big, small) = asleep != null
        ? (
            formatMetric(DayMetric.asleepMinutes, asleep),
            [
              'asleep',
              if (usual[DayMetric.asleepMinutes] case final u?)
                'usually ${formatMetric(DayMetric.asleepMinutes, u)}',
            ],
          )
        : ('$count', [isToday ? '$logged today' : logged]);
    final spoken = [
      '$big ${small.join(', ')}',
      if (night != null)
        'From ${formatTime(context, night.start)} to '
            '${formatTime(context, night.wokeAt())}',
      if (asleep != null) '$count $logged',
      if (next != null) 'Next dose at ${formatTime(context, next)}',
    ].join('. ');

    final large = MediaQuery.textScalerOf(context).scale(10) > 13;
    final text = Theme.of(context).textTheme;
    return PlainCard(
      radius: 28,
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          MergeSemantics(
            child: Semantics(
              label: spoken,
              button: asleep != null,
              hint: asleep == null ? null : 'See your sleep',
              child: InkWell(
                onTap: asleep == null
                    ? null
                    : () => context.push('/sleep/$day'),
                child: ExcludeSemantics(
                  child: Column(
                    children: [
                      LayoutBuilder(
                        builder: (context, box) => _Arc(
                          width: min(box.maxWidth - 16, 400),
                          arc: DayArc(
                            day,
                            asleepFrom: night?.start,
                            things: [
                              for (final t in things) t.wall,
                              // Also the first half of a broken night.
                              for (final n in sleep?.naps ?? const []) n.start,
                              ?now,
                              ?next,
                            ],
                          ),
                          sleep: sleep,
                          things: things,
                          now: now,
                          nextDose: next,
                          big: large ? null : big,
                          small: large ? const [] : small,
                          opens: asleep != null,
                        ),
                      ),
                      // Larger text than fits inside the arc goes below it.
                      if (large)
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 14),
                          child: Column(
                            children: [
                              FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Text(
                                  big,
                                  style: text.headlineMedium?.copyWith(
                                    height: 1.2,
                                  ),
                                ),
                              ),
                              Text(
                                small.map(keepWhole).join('\n'),
                                textAlign: TextAlign.center,
                                style: text.bodySmall,
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 10, 14, 14),
            child: _Below(
              numbers: numbers,
              usual: usual,
              // Your Fitbit's day ends at midnight.
              soFar: now != null && !now.isAfter(day.wallAt(0, 0)),
              offerFitbit: switch (ref.watch(healthConnectionProvider)) {
                AsyncData(value: null) => isToday && numbers.isEmpty,
                _ => false,
              },
            ),
          ),
        ],
      ),
    );
  }
}

typedef _Thing = ({DateTime wall, Glyph glyph});

class _Arc extends StatelessWidget {
  const _Arc({
    required this.width,
    required this.arc,
    required this.sleep,
    required this.things,
    required this.now,
    required this.nextDose,
    required this.big,
    required this.small,
    required this.opens,
  });

  final double width;
  final DayArc arc;
  final DaySleep? sleep;
  final List<_Thing> things;

  /// Null on a day that is over.
  final DateTime? now;
  final DateTime? nextDose;

  /// The number in the middle, if there is room, and the lines below it.
  final String? big;
  final List<String> small;

  /// Whether a tap shows more, marked with a small arrow.
  final bool opens;

  static const _chip = 28.0;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final theme = Theme.of(context);
    final text = theme.textTheme;
    final radius = width / 2 - 25;
    final centre = Offset(width / 2, radius + 18);
    final length = pi * radius;
    Offset point(double along) =>
        centre + Offset.fromDirection(pi + along / radius, radius);

    final groups = arcGroups(
      [for (final t in things) (arc.at(t.wall) * length, t)],
      limit: now == null
          ? length - _chip / 2
          : max(arc.at(now!) * length - 22, 0),
    );
    final dose = nextDose == null ? null : arc.at(nextDose!) * length;
    final taken = [
      for (final g in groups) g.centre,
      if (now != null) arc.at(now!) * length,
    ];
    Widget chip(double along, Widget child) => Positioned(
      left: point(along).dx - _chip / 2 - 2,
      top: point(along).dy - _chip / 2 - 2,
      child: child,
    );

    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.3,
      child: Builder(
        builder: (context) {
          final ends = text.bodySmall?.copyWith(fontSize: 13);
          return SizedBox(
            width: width,
            height: centre.dy + 34,
            child: Stack(
              children: [
                Positioned.fill(
                  child: CustomPaint(
                    painter: _ArcPainter(
                      centre: centre,
                      radius: radius,
                      track: p.track,
                      line: theme.colorScheme.primary,
                      asleep: p[Hue.iris].deep,
                      card: p.card,
                      sleep: [
                        for (final b in [?sleep?.night, ...?sleep?.naps])
                          (arc.at(b.start), arc.at(b.wokeAt())),
                      ],
                      awakeFrom: switch (sleep?.night) {
                        final n? => arc.at(n.wokeAt()),
                        null => 0,
                      },
                      now: now == null ? null : arc.at(now!),
                    ),
                  ),
                ),
                for (final g in groups) chip(g.centre, _Chip(g.things)),
                // Left out where it would cover something else.
                if (dose != null && taken.every((t) => (t - dose).abs() >= 32))
                  chip(
                    dose,
                    Container(
                      width: _chip + 4,
                      height: _chip + 4,
                      decoration: BoxDecoration(
                        color: p.card,
                        shape: BoxShape.circle,
                        border: Border.all(color: p[Hue.lagoon].deep, width: 2),
                      ),
                      child: Icon(
                        Glyph.pill.icon,
                        size: 16,
                        color: p[Hue.lagoon].deep,
                      ),
                    ),
                  ),
                Positioned(
                  left: 5,
                  top: centre.dy + 11,
                  child: Text(formatTime(context, arc.start), style: ends),
                ),
                Positioned(
                  right: 5,
                  top: centre.dy + 11,
                  child: Text(formatTime(context, arc.end), style: ends),
                ),
                Positioned(
                  left: 0,
                  right: 0,
                  top: 18 + radius * .33,
                  child: Column(
                    children: [
                      if (big case final big?)
                        SizedBox(
                          width: radius * 1.3,
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              big,
                              style: text.headlineMedium?.copyWith(
                                fontSize: 36,
                                height: 1.2,
                                letterSpacing: -1.6,
                                fontWeight: FontWeight.w700,
                                fontVariations: const [
                                  FontVariation.weight(700),
                                ],
                              ),
                            ),
                          ),
                        ),
                      for (final (i, line) in small.indexed)
                        SizedBox(
                          width: radius * 1.6,
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Row(
                              children: [
                                Text(
                                  line,
                                  style: text.bodySmall?.copyWith(fontSize: 15),
                                ),
                                if (opens && i == 0)
                                  Icon(
                                    Icons.chevron_right_rounded,
                                    size: 18,
                                    color: p.soft,
                                  ),
                              ],
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

/// The newest of the things logged around one time, with a hint of the one
/// before it.
class _Chip extends StatelessWidget {
  const _Chip(this.things);
  final List<_Thing> things;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    Widget circle(Color colour, [Widget? child]) => Container(
      width: _Arc._chip + 4,
      height: _Arc._chip + 4,
      decoration: BoxDecoration(
        color: colour,
        shape: BoxShape.circle,
        border: Border.all(color: p.card, width: 2),
      ),
      child: child,
    );
    final newest = things.last.glyph;
    return Stack(
      clipBehavior: Clip.none,
      children: [
        if (things.length > 1)
          Positioned(
            left: -5,
            child: circle(p[things[things.length - 2].glyph.hue].strong),
          ),
        circle(
          p[newest.hue].block,
          Icon(newest.icon, size: 17, color: p[newest.hue].on),
        ),
      ],
    );
  }
}

class _ArcPainter extends CustomPainter {
  _ArcPainter({
    required this.centre,
    required this.radius,
    required this.track,
    required this.line,
    required this.asleep,
    required this.card,
    required this.sleep,
    required this.awakeFrom,
    required this.now,
  });

  final Offset centre;
  final double radius;
  final Color track, line, asleep, card;

  /// All places go from 0 at the left end to 1 at the right.
  final List<(double, double)> sleep;
  final double awakeFrom;
  final double? now;

  @override
  void paint(Canvas canvas, Size size) {
    final circle = Rect.fromCircle(center: centre, radius: radius);
    void arc(
      double from,
      double to,
      Color colour,
      double width,
      StrokeCap cap,
    ) {
      if (to <= from) return;
      canvas.drawArc(
        circle,
        pi * (1 + from),
        pi * (to - from),
        false,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeCap = cap
          ..strokeWidth = width
          ..color = colour,
      );
    }

    arc(0, 1, track, 16, StrokeCap.round);
    arc(awakeFrom, now ?? 1, line, 4, StrokeCap.butt);
    for (final (from, to) in sleep) {
      arc(from, to, asleep, 16, StrokeCap.round);
    }
    if (now case final now?) {
      final at = centre + Offset.fromDirection(pi * (1 + now), radius);
      canvas
        ..drawCircle(at, 11, Paint()..color = card)
        ..drawCircle(at, 8, Paint()..color = line);
    }
  }

  // Drawn again once a minute at most, which costs nothing.
  @override
  bool shouldRepaint(_ArcPainter old) => true;
}

/// Steps and resting heart rate, or the way to connect your Fitbit.
class _Below extends ConsumerWidget {
  const _Below({
    required this.numbers,
    required this.usual,
    required this.soFar,
    required this.offerFitbit,
  });
  final DayNumbers numbers;
  final DayNumbers usual;

  /// Whether the steps still grow.
  final bool soFar;
  final bool offerFitbit;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final text = Theme.of(context).textTheme;
    if (offerFitbit) {
      return Material(
        color: Theme.of(context).colorScheme.surface,
        borderRadius: BorderRadius.circular(20),
        clipBehavior: Clip.antiAlias,
        child: ListTile(
          leading: Icon(
            Icons.watch_outlined,
            color: Theme.of(context).colorScheme.primary,
          ),
          title: Text(
            'Connect your Fitbit to see sleep, steps and heart rate',
            style: text.bodySmall?.copyWith(
              color: Theme.of(context).colorScheme.onSurface,
            ),
          ),
          trailing: const Icon(Icons.chevron_right_rounded),
          onTap: () => context.push('/connect'),
        ),
      );
    }
    // Keeps it at hand for the tap.
    ref.watch(trendChoiceProvider);
    VoidCallback trend(DayMetric metric) => () {
      trySaving(ScaffoldMessenger.of(context), () async {
        await chooseTrend(ref, HealthTrend(metric));
        return true;
      });
      context.go('/trends');
    };
    final resting = numbers[DayMetric.restingHeartRate];
    final usualResting = usual[DayMetric.restingHeartRate];
    return TileGrid(
      tiles: [
        if (numbers[DayMetric.steps] case final steps?)
          _Number(
            hue: Hue.coral,
            icon: Icons.directions_walk_rounded,
            big: formatMetric(DayMetric.steps, steps),
            small: soFar ? 'steps so far' : 'steps',
            onTap: trend(DayMetric.steps),
          ),
        if (resting != null)
          _Number(
            hue: Hue.rose,
            icon: Icons.favorite_rounded,
            big: usualResting == null
                ? formatMetric(DayMetric.restingHeartRate, resting)
                : '${resting.round()}',
            beside: usualResting == null ? null : 'resting',
            small: usualResting == null
                ? 'resting'
                : 'usually ${usualResting.round()}',
            spoken: [
              'Resting heart rate '
                  '${formatMetric(DayMetric.restingHeartRate, resting)}',
              if (usualResting != null)
                'usually '
                    '${formatMetric(DayMetric.restingHeartRate, usualResting)}',
            ].join(', '),
            onTap: trend(DayMetric.restingHeartRate),
          ),
      ],
      wideFirst: true,
    );
  }
}

class _Number extends StatelessWidget {
  const _Number({
    required this.hue,
    required this.icon,
    required this.big,
    required this.small,
    required this.onTap,
    this.beside,
    this.spoken,
  });
  final Hue hue;
  final IconData icon;
  final String big;

  /// Smaller words after [big], on the same line.
  final String? beside;

  /// The line below.
  final String small;

  /// For the screen reader, when the words on the screen are cut short.
  final String? spoken;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final colours = Palette.of(context)[hue];
    return Material(
      color: colours.block,
      borderRadius: BorderRadius.circular(20),
      clipBehavior: Clip.antiAlias,
      child: Semantics(
        // A stop of its own for the screen reader, after the arc.
        container: true,
        button: true,
        label: spoken ?? '$big $small',
        hint: 'See the trend',
        onTap: onTap,
        excludeSemantics: true,
        child: InkWell(
          onTap: onTap,
          child: Container(
            constraints: const BoxConstraints(minHeight: 62),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: Row(
              children: [
                Icon(icon, size: 24, color: colours.on),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text.rich(
                        TextSpan(
                          text: big,
                          children: [
                            if (beside != null)
                              TextSpan(
                                text: ' $beside',
                                style: const TextStyle(
                                  fontSize: 14,
                                  letterSpacing: 0,
                                ),
                              ),
                          ],
                        ),
                        style: text.titleMedium?.copyWith(
                          fontSize: 20,
                          height: 1.2,
                          letterSpacing: -.5,
                          color: colours.on,
                        ),
                      ),
                      Text(
                        small,
                        style: text.bodySmall?.copyWith(
                          height: 1.2,
                          color: colours.on,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
