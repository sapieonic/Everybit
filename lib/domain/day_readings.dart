import '../data/database.dart';
import 'day.dart';
import 'health.dart';
import 'zone.dart';

/// A heart rate at a minute of the 04:00-to-04:00 day.
typedef HeartPoint = ({double minute, double bpm});

/// What the Fitbit measured during one 04:00-to-04:00 day, made small enough
/// to draw at once: a day can hold well over a thousand heart rate samples.
class DayReadings {
  DayReadings._({
    required this.heart,
    required this.latestHeart,
    required this.lowest,
    required this.highest,
    required this.stepsByHour,
    required this.asleep,
  });

  static const _day = 24 * 60;

  /// The heart rate line has one point for each ten minutes.
  static const bucket = 10;

  /// After this many minutes without a sample, the line stops and starts
  /// again. Joining the two ends would be a guess.
  static const longestGap = 45;

  /// Unbroken pieces of the heart rate line, oldest first.
  final List<List<HeartPoint>> heart;
  final HeartPoint? latestHeart;
  final double? lowest;
  final double? highest;

  /// Steps in each hour from 04:00, or null where nothing was recorded.
  final List<double?> stepsByHour;

  /// Minutes of the day spent asleep: the end of one night, any naps, and the
  /// start of the next night.
  final List<({double from, double to})> asleep;

  bool get isEmpty =>
      latestHeart == null &&
      asleep.isEmpty &&
      stepsByHour.every((s) => s == null);

  /// [records] may include some from just outside the day.
  factory DayReadings.of(
    LocalDay day,
    List<HealthRecord> records, {
    Zone zone = const PhoneZone(),
  }) {
    final start = day.wallAt(dayStartHour, 0);
    double minuteOf(DateTime wall) => wall.difference(start).inSeconds / 60;
    DateTime wall(HealthRecord r, DateTime at) =>
        at.add(Duration(minutes: r.offsetMinutes));

    final sums = List.filled(_day ~/ bucket, 0.0);
    final minutes = List.filled(_day ~/ bucket, 0.0);
    final counts = List.filled(_day ~/ bucket, 0);
    HeartPoint? latest;
    double? lowest, highest;
    final steps = List<double?>.filled(24, null);
    for (final r in records) {
      final from = minuteOf(wall(r, r.startAt));
      final to = minuteOf(wall(r, r.endAt));
      if (to < 0 || from >= _day) continue;
      if (r.kind == HealthKind.heartRate && r.detail != null) {
        for (final s in HeartDetail.decode(r.detail!).samples) {
          final m = from + s.second / 60;
          if (m < 0 || m >= _day) continue;
          sums[m ~/ bucket] += s.bpm;
          minutes[m ~/ bucket] += m;
          counts[m ~/ bucket]++;
          if (latest == null || m >= latest.minute) {
            latest = (minute: m, bpm: s.bpm);
          }
          if (lowest == null || s.bpm < lowest) lowest = s.bpm;
          if (highest == null || s.bpm > highest) highest = s.bpm;
        }
      } else if (r.kind == HealthKind.steps && r.number != null) {
        // A record that crosses the hour is split by time.
        final length = to - from;
        for (var h = 0; h < 24; h++) {
          final a = from > h * 60 ? from : h * 60.0;
          final b = to < (h + 1) * 60 ? to : (h + 1) * 60.0;
          final part = length <= 0
              ? (from >= h * 60 && from < (h + 1) * 60 ? 1.0 : 0.0)
              : (b - a) / length;
          if (part > 0) steps[h] = (steps[h] ?? 0) + r.number! * part;
        }
      }
    }

    final heart = <List<HeartPoint>>[];
    for (var i = 0; i < counts.length; i++) {
      if (counts[i] == 0) continue;
      final p = (minute: minutes[i] / counts[i], bpm: sums[i] / counts[i]);
      if (heart.isNotEmpty && p.minute - heart.last.last.minute <= longestGap) {
        heart.last.add(p);
      } else {
        heart.add([p]);
      }
    }
    return DayReadings._(
      heart: heart,
      latestHeart: latest,
      lowest: lowest,
      highest: highest,
      stepsByHour: steps,
      asleep: [
        for (final r in records)
          if (r.kind == HealthKind.sleep)
            if ((
                  from: minuteOf(wall(r, r.startAt)).clamp(0, _day).toDouble(),
                  // The clocks may have changed during the night.
                  to: minuteOf(
                    zone.clockAt(
                      r.endAt,
                      start: r.startAt,
                      saved: r.offsetMinutes,
                    ),
                  ).clamp(0, _day).toDouble(),
                )
                case final s when s.to > s.from)
              s,
      ],
    );
  }
}
