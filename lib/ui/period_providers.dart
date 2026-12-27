import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/database.dart';
import '../data/health_store.dart';
import '../domain/day.dart';
import '../domain/period.dart';
import 'health_providers.dart';
import 'insight_providers.dart';
import 'medicine_providers.dart';
import 'providers.dart';

typedef _Days = ({LocalDay from, LocalDay to});

final _entriesProvider = StreamProvider.autoDispose.family<List<Entry>, _Days>(
  (ref, d) => ref.watch(insightsStoreProvider).watchEntries(d.from, d.to),
);
final _numbersProvider = StreamProvider.autoDispose
    .family<Map<LocalDay, DayNumbers>, _Days>(
      (ref, d) => ref.watch(healthStoreProvider).watchDays(d.from, d.to),
    );

/// A week or a month next to the one before. Reads only those days, so it
/// stays as quick after years. Null while loading.
final periodProvider = Provider.autoDispose.family<PeriodSummary?, Period>((
  ref,
  period,
) {
  final today = ref.watch(todayProvider);
  final days = (
    from: period.previous.first,
    to: period.contains(today) ? today : period.last,
  );
  final trackers = ref.watch(trackersProvider).value;
  final entries = ref.watch(_entriesProvider(days)).value;
  final health = ref.watch(_numbersProvider(days)).value;
  final doses = ref.watch(daysDosesProvider(days));
  if (trackers == null || entries == null || health == null || doses == null) {
    return null;
  }
  return PeriodSummary(
    period: period,
    today: today,
    trackers: trackers,
    entries: entries,
    health: health,
    doses: doses,
  );
});

/// What the calendar of the month is coloured by, as the ID of a figure. Kept
/// as a preference, so it is in the backup too.
const monthChoiceKey = 'month_choice';
final monthChoiceProvider = StreamProvider.autoDispose<String?>(
  (ref) => ref.watch(insightsStoreProvider).watchPreference(monthChoiceKey),
);
