import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../data/database.dart';
import '../data/health_store.dart';
import '../data/insights_store.dart';
import '../domain/daily.dart';
import '../domain/day.dart';
import '../domain/day_readings.dart';
import '../domain/health.dart';
import '../domain/links.dart';
import '../domain/score.dart';
import '../domain/sleep.dart';
import '../domain/trends.dart';
import 'common.dart';
import 'health_providers.dart';
import 'providers.dart';

final insightsStoreProvider = Provider(
  (ref) => InsightsStore(ref.watch(repositoryProvider).db),
);

/// One day's health numbers, from midnight to midnight. Empty without any.
final dayNumbersProvider = StreamProvider.autoDispose
    .family<DayNumbers, LocalDay>(
      (ref, day) => ref
          .watch(healthStoreProvider)
          .watchDays(day, day)
          .map((days) => days[day] ?? const {}),
    );

/// What each health number usually was in the four weeks before a day: the
/// middle one. Left out with too few days to say.
final usualNumbersProvider = StreamProvider.autoDispose
    .family<DayNumbers, LocalDay>(
      (ref, day) => ref
          .watch(healthStoreProvider)
          .watchDays(day.addDays(-NormalRange.lookBack), day.addDays(-1))
          .map(
            (days) => {
              for (final m in const [
                DayMetric.asleepMinutes,
                DayMetric.restingHeartRate,
              ])
                m: ?NormalRange.of([for (final d in days.values) ?d[m]])
                    ?.middle,
            },
          ),
    );

/// What the Fitbit measured, ready to draw. The samples are read and thinned
/// out here once, and not each time Today is drawn.
final dayReadingsProvider = StreamProvider.autoDispose
    .family<DayReadings, LocalDay>(
      (ref, day) => ref
          .watch(insightsStoreProvider)
          .watchReadings(day)
          .map((records) => DayReadings.of(day, records)),
    );

final daySleepProvider = StreamProvider.autoDispose.family<DaySleep, LocalDay>(
  (ref, day) => ref.watch(healthStoreProvider).watchSleep(day).map(DaySleep.of),
);

/// All entries of some days, and what was measured on them.
final spanEntriesProvider = StreamProvider.autoDispose
    .family<List<Entry>, DaySpan>(
      (ref, d) => ref.watch(insightsStoreProvider).watchEntries(d.from, d.to),
    );
final spanNumbersProvider = StreamProvider.autoDispose
    .family<Map<LocalDay, DayNumbers>, DaySpan>(
      (ref, d) => ref.watch(healthStoreProvider).watchDays(d.from, d.to),
    );

/// A choice you made on some screen, as it was saved.
final preferenceProvider = StreamProvider.autoDispose.family<String?, String>(
  (ref, key) => ref.watch(insightsStoreProvider).watchPreference(key),
);

/// Saves such a choice, or says that it could not and returns null.
Future<bool?> savePreference(
  BuildContext context,
  WidgetRef ref,
  String key,
  String value,
) => trySaving(ScaffoldMessenger.of(context), () async {
  await ref.read(insightsStoreProvider).setPreference(key, value);
  return true;
});

// Trends ---------------------------------------------------------------------

/// The longest choice on Trends, plus the weeks before it that "normal for
/// you" looks back on.
const _daysLoaded = 90 + NormalRange.lookBack + 1;

/// One summary for each recent day, ending today. Null while loading.
final dailyProvider = Provider.autoDispose<List<DailySummary>?>((ref) {
  final today = ref.watch(todayProvider);
  final span = (from: today.addDays(1 - _daysLoaded), to: today);
  final trackers = ref.watch(trackersProvider).value;
  final entries = ref.watch(spanEntriesProvider(span)).value;
  final health = ref.watch(spanNumbersProvider(span)).value;
  if (trackers == null || entries == null || health == null) return null;
  return summarizeDays(
    from: span.from,
    to: span.to,
    trackers: trackers,
    entries: entries,
    health: health,
  );
});

/// The number and the time you last looked at on Trends.
class TrendChoice {
  const TrendChoice({this.metricId, this.length = 28});

  static const key = 'trend_choice';
  static const lengths = [7, 28, 90];

  final String? metricId;
  final int length;

  factory TrendChoice.decode(String? text) {
    Object? json;
    try {
      json = jsonDecode(text ?? '');
    } on FormatException {
      return const TrendChoice();
    }
    if (json is! Map) return const TrendChoice();
    final (id, length) = (json['metric'], json['days']);
    return TrendChoice(
      metricId: id is String ? id : null,
      length: lengths.contains(length) ? length as int : 28,
    );
  }

  String encode() => jsonEncode({'metric': metricId, 'days': length});
}

// These are null while loading, so that no screen flashes the wrong choice.

final trendChoiceProvider = Provider.autoDispose<TrendChoice?>((ref) {
  final saved = ref.watch(preferenceProvider(TrendChoice.key));
  return saved.hasValue ? TrendChoice.decode(saved.value) : null;
});

/// Makes Trends show the metric with this ID, over [length] days or else as many
/// as before.
Future<void> chooseTrend(
  BuildContext context,
  WidgetRef ref,
  String metricId, {
  int? length,
}) => savePreference(
  context,
  ref,
  TrendChoice.key,
  TrendChoice(
    metricId: metricId,
    length:
        length ?? (ref.read(trendChoiceProvider) ?? const TrendChoice()).length,
  ).encode(),
);

final linkChoiceProvider = Provider.autoDispose<LinkChoice?>((ref) {
  final saved = ref.watch(preferenceProvider(LinkChoice.key));
  final trackers = ref.watch(trackersProvider).value;
  return saved.hasValue && trackers != null
      ? LinkChoice.decode(saved.value, trackers)
      : null;
});
final scoreRulesProvider = Provider.autoDispose<ScoreRules?>((ref) {
  final saved = ref.watch(preferenceProvider(ScoreRules.key));
  return saved.hasValue ? ScoreRules.decode(saved.value) : null;
});
