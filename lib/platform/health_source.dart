import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:health/health.dart';

import '../domain/health.dart';
import '../domain/health_connection.dart';
import '../domain/health_summary.dart' show onePerMinute;

/// Whether this phone can share Fitbit data with other apps at all.
enum HealthAvailability {
  ready,

  /// Android 13 and older: Health Connect is an app of its own, and it is
  /// missing or too old.
  needsInstall,

  /// Not on this phone, or not in this profile, such as a work profile.
  missing,
}

/// What Everybit may read right now.
class HealthAccess {
  const HealthAccess({
    this.availability = HealthAvailability.ready,
    this.supported = const {},
    this.granted = const {},
    this.history = HistoryAccess.unavailable,
  });

  final HealthAvailability availability;

  /// The kinds this phone's Health Connect can hold.
  final Set<HealthKind> supported;
  final Set<HealthKind> granted;
  final HistoryAccess history;
}

/// One page of what changed since a bookmark.
class HealthChanges {
  const HealthChanges({
    this.records = const [],
    this.deleted = const {},
    required this.bookmark,
    this.hasMore = false,
    this.expired = false,
  });

  /// New and edited records, from every app, each with all of its values.
  final List<SourceRecord> records;

  /// Only the IDs: Health Connect doesn't say what they were.
  final Set<String> deleted;

  /// For the next call.
  final String bookmark;
  final bool hasMore;

  /// The bookmark can't be used any more. The missing days must be read again.
  final bool expired;
}

enum HealthTrouble {
  /// Too many calls. Health Connect answers again after a while.
  tooMany,

  /// Not allowed, or not while the app is in the background.
  denied,

  /// Health Connect is busy, or stopped answering.
  busy,
  failed,
}

class HealthSourceException implements Exception {
  const HealthSourceException(this.trouble, [this.details = '']);
  final HealthTrouble trouble;
  final String details;
  @override
  String toString() => 'HealthSourceException(${trouble.name}: $details)';
}

/// Where Fitbit data comes from. Everybit only ever reads it.
///
/// Every method may throw a [HealthSourceException].
abstract interface class HealthSource {
  Future<HealthAccess> access();

  /// Shows Android's own screen to allow [kinds]. Look at [access] afterwards:
  /// you may allow only some, and Android stops asking after two refusals.
  Future<void> request(Set<HealthKind> kinds);

  /// Asks to read data from before the last 30 days.
  Future<void> requestHistory();

  /// Opens the place where access can be changed. False if there is none.
  Future<bool> openSettings();

  /// Opens the store to install or update Health Connect.
  Future<void> install();

  /// A bookmark for the changes to [kind] from now on.
  Future<String> bookmark(HealthKind kind);

  /// Every record of [kind], from every app, that starts from [from] up to
  /// [to], in pages. Each comes complete, with all of its values.
  Stream<List<SourceRecord>> read(HealthKind kind, DateTime from, DateTime to);

  /// What changed in [kind] since [bookmark].
  Future<HealthChanges> changes(HealthKind kind, String bookmark);
}

/// Health Connect, through the `health` package. That package uses a preview
/// version of Google's library, so nothing outside this file knows about it.
class PhoneHealthSource implements HealthSource {
  PhoneHealthSource({Health? health, this._now = DateTime.now})
    : _given = health {
    _life = AppLifecycleListener(onHide: () => _left++);
  }
  final Health? _given;
  final DateTime Function() _now;

  /// Whether days from more than 30 days ago may be asked for. Known after
  /// [access].
  bool _history = false;
  late final Health _health = _given ?? Health();

  /// Counts how often the app left the screen.
  ///
  /// Health Connect only shows data to an app on screen. Usually it refuses,
  /// but it isn't documented that it always does, and "there is nothing" would
  /// make the sync delete saved days. A dialog on top of the app doesn't count.
  int _left = 0;
  // Lasts as long as the app.
  // ignore: unused_field
  late final AppLifecycleListener _life;

  /// Fails with [HealthTrouble.denied] when the app is off screen, or was since
  /// [left] was noted.
  void _onScreen([int? left]) {
    final now = WidgetsBinding.instance.lifecycleState;
    if (_left != (left ?? _left) ||
        now == AppLifecycleState.hidden ||
        now == AppLifecycleState.paused ||
        now == AppLifecycleState.detached) {
      throw const HealthSourceException(HealthTrouble.denied, 'off screen');
    }
  }

  static const _settings = MethodChannel('everybit/health_connect');

  static const _types = {
    HealthKind.steps: HealthDataType.STEPS,
    HealthKind.distance: HealthDataType.DISTANCE_DELTA,
    HealthKind.floors: HealthDataType.FLIGHTS_CLIMBED,
    HealthKind.calories: HealthDataType.TOTAL_CALORIES_BURNED,
    HealthKind.exercise: HealthDataType.WORKOUT,
    HealthKind.sleep: HealthDataType.SLEEP_SESSION,
    HealthKind.heartRate: HealthDataType.HEART_RATE,
    HealthKind.restingHeartRate: HealthDataType.RESTING_HEART_RATE,
    HealthKind.variability: HealthDataType.HEART_RATE_VARIABILITY_RMSSD,
    HealthKind.breathing: HealthDataType.RESPIRATORY_RATE,
    HealthKind.skinTemperature: HealthDataType.SKIN_TEMPERATURE,
    HealthKind.vo2max: HealthDataType.VO2_MAX,
    HealthKind.weight: HealthDataType.WEIGHT,
    HealthKind.bodyFat: HealthDataType.BODY_FAT_PERCENTAGE,
  };

  // "Unknown" stages are left out: they say nothing about the night.
  static const _stages = {
    HealthDataType.SLEEP_AWAKE: SleepStage.awake,
    HealthDataType.SLEEP_AWAKE_IN_BED: SleepStage.awake,
    HealthDataType.SLEEP_OUT_OF_BED: SleepStage.awake,
    HealthDataType.SLEEP_REM: SleepStage.rem,
    HealthDataType.SLEEP_LIGHT: SleepStage.light,
    HealthDataType.SLEEP_DEEP: SleepStage.deep,
    HealthDataType.SLEEP_ASLEEP: SleepStage.asleep,
  };

  /// The kinds with many timed values in one record.
  static const _sampled = {HealthKind.heartRate, HealthKind.skinTemperature};

  static const _day = Duration(days: 1);

  @override
  Future<HealthAccess> access() => _guard(() async {
    switch (await _health.getHealthConnectSdkStatus()) {
      case HealthConnectSdkStatus.sdkAvailable:
        break;
      case HealthConnectSdkStatus.sdkUnavailableProviderUpdateRequired:
        return const HealthAccess(
          availability: HealthAvailability.needsInstall,
        );
      case HealthConnectSdkStatus.sdkUnavailable:
        return const HealthAccess(availability: HealthAvailability.missing);
      case null:
        throw const HealthSourceException(HealthTrouble.busy, 'no status');
    }
    final supported = {..._types.keys};
    if (!await _health.isSkinTemperatureAvailable()) {
      supported.remove(HealthKind.skinTemperature);
    }
    final history = !await _health.isHealthDataHistoryAvailable()
        ? HistoryAccess.unavailable
        : await _health.isHealthDataHistoryAuthorized()
        ? HistoryAccess.on
        : HistoryAccess.off;
    _history = history == HistoryAccess.on;
    return HealthAccess(
      supported: supported,
      granted: {
        for (final kind in supported)
          if (await _health.hasPermissions([_types[kind]!]) ?? false) kind,
      },
      history: history,
    );
  });

  @override
  Future<void> request(Set<HealthKind> kinds) => _guard(
    // Without a list of permissions, the package asks to read and never to
    // write.
    () => _health.requestAuthorization([for (final k in kinds) _types[k]!]),
  );

  @override
  Future<void> requestHistory() =>
      _guard(_health.requestHealthDataHistoryAuthorization);

  @override
  Future<bool> openSettings() async {
    try {
      return await _settings.invokeMethod<bool>('openSettings') ?? false;
    } on PlatformException {
      return false;
    }
  }

  @override
  Future<void> install() => _guard(_health.installHealthConnect);

  @override
  Future<String> bookmark(HealthKind kind) => _guard(() async {
    final token = await _health.getChangesToken(types: [_types[kind]!]);
    if (token == null || token.isEmpty) {
      throw HealthSourceException(HealthTrouble.failed, 'no token for $kind');
    }
    return token;
  });

  @override
  Stream<List<SourceRecord>> read(
    HealthKind kind,
    DateTime from,
    DateTime to,
  ) async* {
    _onScreen();
    final left = _left;
    // The package cuts the samples of a record to the time asked for, and a
    // cut record would replace the whole one. So it is asked for a day more on
    // both sides, longer than any one record, and the extra records are left
    // out.
    final sampled = _sampled.contains(kind);
    var first = sampled ? from.subtract(_day) : from;
    if (!_history) {
      // Older records are only left out, but counting samples there, which the
      // package does for heart rate, is refused by Android 14.
      final oldest = _now().subtract(const Duration(days: 30));
      if (first.isBefore(oldest)) first = oldest;
      if (!first.isBefore(to)) return;
    }
    final pages = kind == HealthKind.sleep
        ? Stream.fromFuture(_guard(() => _nights(first, to)))
        : _pages(
            _types[kind]!,
            first,
            sampled ? to.add(_day) : to,
          ).map((points) => _recordsFrom(kind, points));
    await for (final records in pages) {
      _onScreen(left);
      yield [
        for (final r in records)
          if (!r.start.isBefore(from) && r.start.isBefore(to)) r,
      ];
    }
    _onScreen(left);
  }

  @override
  Future<HealthChanges> changes(HealthKind kind, String bookmark) =>
      _guard(() async {
        _onScreen();
        final left = _left;
        final page = await _health.getChanges(
          changesToken: bookmark,
          // Health Connect hides what Everybit wrote itself. Only the test
          // records of a development build are written that way.
          includeSelf: kDebugMode,
        );
        if (page == null) {
          throw HealthSourceException(HealthTrouble.failed, 'no changes');
        }
        final expired = page.changesTokenExpired;
        final deleted = page.deletedRecordIds.toSet();
        final fresh = <HealthDataPoint>[], again = <HealthDataPoint>[];
        for (final p in page.upsertedDataPoints) {
          if (expired || p.type != _types[kind]) continue;
          // A changed night comes without its stages and a changed workout
          // without its totals. And of a record that is both changed and
          // deleted, the page doesn't tell which came last: an app can write a
          // record again under the same ID.
          final incomplete =
              kind == HealthKind.sleep || kind == HealthKind.exercise;
          (incomplete || deleted.contains(p.uuid) ? again : fresh).add(p);
        }
        final reread = await _again(kind, again);
        _onScreen(left);
        return HealthChanges(
          records: [..._recordsFrom(kind, fresh), ...reread],
          deleted: deleted.difference({for (final r in reread) r.id}),
          bookmark: page.nextChangesToken,
          hasMore: page.hasMore,
          expired: expired,
        );
      });

  /// Reads the records behind [points] again. One that has gone in the meantime
  /// is left out: its deletion is in the next changes.
  Future<List<SourceRecord>> _again(
    HealthKind kind,
    List<HealthDataPoint> points,
  ) async {
    final ids = {for (final p in points) p.uuid};
    final starts = [for (final p in points) p.dateFrom.toUtc()]..sort();
    final records = <String, SourceRecord>{};
    for (var i = 0; i < starts.length;) {
      // Records within a few days of each other share one read, as Health
      // Connect limits how often it may be asked.
      var j = i;
      while (j + 1 < starts.length &&
          starts[j + 1].difference(starts[j]) < const Duration(days: 3)) {
        j++;
      }
      final to = starts[j].add(const Duration(milliseconds: 1));
      await for (final page in read(kind, starts[i], to)) {
        for (final r in page) {
          if (ids.contains(r.id)) records[r.id] = r;
        }
      }
      i = j + 1;
    }
    return records.values.toList();
  }

  /// The nights that start from [from] up to [to]. The package reads each stage
  /// separately, so they are put back together by the ID of their night.
  Future<List<SourceRecord>> _nights(DateTime from, DateTime to) async {
    final nights = [
      await for (final page in _pages(HealthDataType.SLEEP_SESSION, from, to))
        ...page,
    ];
    if (nights.isEmpty) return const [];
    final last = nights
        .map((n) => n.dateTo)
        .reduce((a, b) => a.isAfter(b) ? a : b);
    final stages = <HealthDataPoint>[
      for (final type in _stages.keys)
        await for (final page in _pages(type, from, last)) ...page,
    ];
    return _recordsFrom(HealthKind.sleep, nights, stages: stages);
  }

  Stream<List<HealthDataPoint>> _pages(
    HealthDataType type,
    DateTime from,
    DateTime to,
  ) => _health
      .getHealthDataPages(types: [type], startTime: from, endTime: to)
      .map((page) {
        if (page.readPermissionDenied) {
          throw HealthSourceException(HealthTrouble.denied, type.name);
        }
        return page.points;
      })
      .handleError((Object e) => throw _trouble(e));

  /// Puts the package's data points back together as whole records.
  ///
  /// It gives one point for each heart rate sample and each sleep stage. All
  /// points of one record carry the record's own ID, and a record is never
  /// split over two pages.
  static List<SourceRecord> _recordsFrom(
    HealthKind kind,
    List<HealthDataPoint> points, {
    List<HealthDataPoint> stages = const [],
  }) {
    final byId = <String, List<HealthDataPoint>>{};
    for (final p in points) {
      (byId[p.uuid] ??= []).add(p);
    }
    final stagesById = <String, List<HealthDataPoint>>{};
    for (final s in stages) {
      (stagesById[s.uuid] ??= []).add(s);
    }
    return [
      for (final MapEntry(key: id, value: all) in byId.entries)
        _record(
          kind,
          id,
          all..sort((a, b) => a.dateFrom.compareTo(b.dateFrom)),
          stagesById[id] ?? const [],
        ),
    ];
  }

  static SourceRecord _record(
    HealthKind kind,
    String id,
    List<HealthDataPoint> all,
    List<HealthDataPoint> stages,
  ) {
    final start = all.first.dateFrom.toUtc();
    var end = start;
    for (final p in all) {
      if (p.dateTo.isAfter(end)) end = p.dateTo.toUtc();
    }
    int second(DateTime at) => at.difference(start).inSeconds;
    double? number;
    String? detail;
    switch (kind) {
      case HealthKind.heartRate:
        detail = HeartDetail([
          for (final s in onePerMinute([
            for (final p in all) (at: p.dateFrom, bpm: _number(p)),
          ]))
            (second: second(s.at), bpm: s.bpm),
        ]).encode();
      case HealthKind.skinTemperature:
        // Each point is how far it was from your own usual temperature.
        number =
            all
                .map((p) => (p.value as SkinTemperatureHealthValue))
                .fold(0.0, (sum, v) => sum + v.temperatureDelta) /
            all.length;
      case HealthKind.sleep:
        detail = SleepDetail([
          for (final s in [
            ...stages,
          ]..sort((a, b) => a.dateFrom.compareTo(b.dateFrom)))
            (
              stage: _stages[s.type]!,
              from: second(s.dateFrom),
              to: second(s.dateTo),
            ),
        ]).encode();
      case HealthKind.exercise:
        final w = all.first.value as WorkoutHealthValue;
        detail = ExerciseDetail(
          type: w.workoutActivityType.name,
          metres: w.totalDistance?.toDouble(),
          calories: w.totalEnergyBurned?.toDouble(),
        ).encode();
      default:
        number = _number(all.first);
    }
    return SourceRecord(
      app: healthApp(all.first.sourceName),
      id: id,
      kind: kind,
      start: start,
      end: end,
      number: number,
      detail: detail,
    );
  }

  static double _number(HealthDataPoint p) =>
      (p.value as NumericHealthValue).numericValue.toDouble();

  static Future<T> _guard<T>(Future<T> Function() call) async {
    try {
      return await call();
    } catch (e) {
      throw _trouble(e);
    }
  }

  static HealthSourceException _trouble(Object e) => switch (e) {
    HealthSourceException() => e,
    HealthException(:final errorCode) => HealthSourceException(
      switch (errorCode) {
        HealthErrorCode.rateLimitExceeded => HealthTrouble.tooMany,
        HealthErrorCode.permissionDenied => HealthTrouble.denied,
        HealthErrorCode.unavailable => HealthTrouble.busy,
        _ => HealthTrouble.failed,
      },
      '$e',
    ),
    // What the package throws when Health Connect has gone missing.
    UnsupportedError() => HealthSourceException(HealthTrouble.busy, '$e'),
    _ => HealthSourceException(HealthTrouble.failed, '$e'),
  };
}
