import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../domain/period.dart';
import 'insight_providers.dart';
import 'medicine_providers.dart';
import 'providers.dart';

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
  final entries = ref.watch(spanEntriesProvider(days)).value;
  final health = ref.watch(spanNumbersProvider(days)).value;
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
