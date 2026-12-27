import 'package:everybit/data/database.dart';
import 'package:everybit/domain/day.dart';
import 'package:everybit/domain/health.dart';
import 'package:everybit/domain/health_connection.dart';
import 'package:everybit/domain/health_summary.dart';
import 'package:everybit/domain/zone.dart';
import 'package:everybit/platform/health_source.dart';
import 'package:timezone/data/latest.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

/// A real time zone, whatever the test machine has. Berlin's clocks go forward
/// on 29 March 2026 and back on 25 October 2026.
class CityZone extends Zone {
  CityZone(this.city) {
    tzdata.initializeTimeZones();
  }

  /// Can change, as when you fly.
  String city;
  tz.Location get _place => tz.getLocation(city);

  @override
  Duration offsetAt(DateTime at) =>
      tz.TZDateTime.from(at, _place).timeZoneOffset;
  @override
  DateTime startOf(LocalDay day) => tz.TZDateTime(
    _place,
    day.date.year,
    day.date.month,
    day.date.day,
  ).toUtc();

  /// The instant a clock there shows this.
  DateTime at(int y, int mo, int d, [int h = 0, int mi = 0]) =>
      DateTime.fromMillisecondsSinceEpoch(
        tz.TZDateTime(_place, y, mo, d, h, mi).millisecondsSinceEpoch,
        isUtc: true,
      );
}

/// A saved record, as the store would make it.
HealthRecord saved(
  Zone zone,
  HealthKind kind,
  DateTime start,
  DateTime end, {
  double? number,
  String? detail,
  Duration? offset,
  String id = 'r',
}) {
  final o = offset ?? zone.offsetAt(start);
  return HealthRecord(
    id: id,
    kind: kind,
    startAt: start,
    endAt: end,
    offsetMinutes: o.inMinutes,
    day: HealthSummary.countsWhereItEnds(kind)
        ? Zone.dayAtOffset(end, offset ?? zone.offsetAt(end))
        : Zone.dayAtOffset(start, o),
    number: number,
    detail: detail,
  );
}

/// Stages one after another, in minutes.
String stages(List<(SleepStage, int)> parts) {
  var at = 0;
  return SleepDetail([
    for (final (stage, minutes) in parts)
      (stage: stage, from: at * 60, to: (at += minutes) * 60),
  ]).encode();
}

/// Behaves like Health Connect: keeps records and a log of what changed, and
/// answers only what is allowed.
class FakeHealthSource implements HealthSource {
  FakeHealthSource(this.now);
  final DateTime Function() now;

  final records = <String, SourceRecord>{};
  final _log = <({HealthKind kind, String id, bool deleted})>[];

  HealthAvailability availability = HealthAvailability.ready;
  Set<HealthKind> supported = {...HealthKind.values};
  Set<HealthKind> granted = {...HealthKind.values};
  HistoryAccess history = HistoryAccess.off;

  /// What you tap in Android's own screens.
  Set<HealthKind> Function(Set<HealthKind> asked) answer = (asked) => asked;
  bool allowHistory = true;
  final asked = <Set<HealthKind>>[];
  int askedHistory = 0, settingsOpened = 0, installs = 0;
  bool hasSettings = true;

  /// Bookmarks up to this one have expired.
  int expiredUpTo = -1;
  int changesPerPage = 1000;
  int recordsPerPage = 3;

  /// Every call to Health Connect, such as `read sleep`.
  final calls = <String>[];
  final reads = <({HealthKind kind, DateTime from, DateTime to})>[];

  /// Runs before each call, to fail it or to change something meanwhile.
  Future<void> Function(String call)? before;

  /// Runs once a read has looked up its records, before it hands them over.
  void Function(HealthKind kind)? found;

  void put(SourceRecord r) {
    records[r.id] = r;
    _log.add((kind: r.kind, id: r.id, deleted: false));
  }

  void delete(String id) {
    final r = records.remove(id)!;
    _log.add((kind: r.kind, id: id, deleted: true));
  }

  /// Like deleting a stretch of time: the list of changes doesn't mention it.
  void deleteUnannounced(String id) => records.remove(id)!;

  Future<void> _call(String name, HealthKind kind) async {
    final call = '$name ${kind.code}';
    calls.add(call);
    await before?.call(call);
    if (!granted.contains(kind)) {
      throw const HealthSourceException(HealthTrouble.denied);
    }
  }

  @override
  Future<HealthAccess> access() async =>
      availability != HealthAvailability.ready
      ? HealthAccess(availability: availability)
      : HealthAccess(
          supported: {...supported},
          granted: {...granted},
          history: history,
        );

  @override
  Future<void> request(Set<HealthKind> kinds) async {
    asked.add(kinds);
    granted = {...granted, ...answer(kinds)};
  }

  @override
  Future<void> requestHistory() async {
    askedHistory++;
    if (allowHistory) history = HistoryAccess.on;
  }

  @override
  Future<bool> openSettings() async {
    settingsOpened++;
    return hasSettings;
  }

  @override
  Future<void> install() async => installs++;

  @override
  Future<String> bookmark(HealthKind kind) async {
    await _call('bookmark', kind);
    return '${_log.length}';
  }

  @override
  Stream<List<SourceRecord>> read(
    HealthKind kind,
    DateTime from,
    DateTime to,
  ) async* {
    reads.add((kind: kind, from: from, to: to));
    await _call('read', kind);
    // Without the history permission, older records are silently left out.
    final oldest = history == HistoryAccess.on
        ? DateTime.utc(2000)
        : now().toUtc().subtract(const Duration(days: 30));
    final list = [
      for (final r in records.values)
        if (r.kind == kind &&
            !r.start.isBefore(from) &&
            !r.start.isBefore(oldest) &&
            r.start.isBefore(to))
          r,
    ];
    found?.call(kind);
    for (var i = 0; i < list.length; i += recordsPerPage) {
      if (i > 0) await _call('page', kind);
      yield list.skip(i).take(recordsPerPage).toList();
    }
  }

  @override
  Future<HealthChanges> changes(HealthKind kind, String bookmark) async {
    await _call('changes', kind);
    final from = int.parse(bookmark);
    if (from <= expiredUpTo) {
      return HealthChanges(bookmark: bookmark, expired: true);
    }
    final page = <({HealthKind kind, String id, bool deleted})>[];
    var i = from;
    for (; i < _log.length && page.length < changesPerPage; i++) {
      if (_log[i].kind == kind) page.add(_log[i]);
    }
    final gone = {
      for (final c in page)
        if (c.deleted) c.id,
    };
    return HealthChanges(
      records: [
        for (final id in {for (final c in page) c.id})
          if (records[id] case final r? when !gone.contains(id)) r,
      ],
      deleted: gone,
      bookmark: '$i',
      hasMore: i < _log.length,
    );
  }
}
