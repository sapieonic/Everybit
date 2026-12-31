import 'package:everybit/data/database.dart';
import 'package:everybit/data/health_store.dart';
import 'package:everybit/domain/daily.dart';
import 'package:everybit/domain/day.dart';
import 'package:everybit/domain/tracker_type.dart';
import 'package:flutter_test/flutter_test.dart';

/// A tracker made long before anything in a test.
Tracker trackerOf(
  String id,
  TrackerType type, {
  String? name,
  String? unit,
  double? usualAmount,
  GoalKind? goalKind,
  double? goal,
  DayRule? dayRule,
  bool hidden = false,
  bool showOnToday = true,
}) => Tracker(
  id: id,
  name: name ?? id[0].toUpperCase() + id.substring(1),
  type: type,
  unit: unit,
  usualAmount: usualAmount,
  goalKind: goalKind,
  goalValue: goal,
  dayRule: dayRule,
  showOnToday: showOnToday,
  hidden: hidden,
  sortOrder: 0,
  createdAt: DateTime.utc(2015),
);

/// Entries and health numbers that don't depend on the zone of this machine.
class MadeUpLog {
  final entries = <Entry>[];
  final health = <LocalDay, DayNumbers>{};

  /// Logs at a time on the clock, [offset] minutes ahead of UTC. The entry
  /// gets the day that the app works out for it.
  Entry addAt(
    Tracker t,
    DateTime wall, {
    int offset = 330,
    double? number,
    String? words,
    String? note,
    List<String> tags = const [],
    DateTime? createdAt,
  }) {
    final at = Moment.fromWall(wall, Duration(minutes: offset));
    final e = Entry(
      id: 'e${entries.length}',
      trackerId: t.id,
      at: at.utc,
      offsetMinutes: offset,
      day: at.day,
      number: number,
      words: words,
      note: note,
      tags: tags,
      createdAt: createdAt ?? at.utc,
      updatedAt: createdAt ?? at.utc,
    );
    entries.add(e);
    return e;
  }

  Entry add(
    Tracker t,
    LocalDay day, {
    int hour = 12,
    double? number,
    String? words,
    List<String> tags = const [],
  }) => addAt(t, day.wallAt(hour, 0), number: number, words: words, tags: tags);

  List<DailySummary> days(LocalDay from, LocalDay to, List<Tracker> trackers) =>
      summarizeDays(
        from: from,
        to: to,
        trackers: trackers,
        entries: entries,
        health: health,
      );
}

/// What no text on any screen may have in it.
final _broken = {
  'a number that is none': RegExp(r'NaN|Infinity|null|Instance of'),
  'minus nothing': RegExp(r'-0(?![.\d])'),
  'the tail that computers add': RegExp(r'\d\.\d{7,}'),
  'an exponent': RegExp(r'\de[-+]?\d'),
  'one of several': RegExp(
    r'(?<![\d.,:/])1 (cups|days|nights|steps|things|points|entries|glasses|'
    r'tablets|percentage points)\b',
  ),
  'several of one': RegExp(
    r'(?<![\d.])([2-9]|\d{2,}) (cup|day|night|step|thing|point|glass|tablet|'
    r'percentage point)\b(?!s)',
  ),
  'a gap where a word is missing': RegExp(r'  | [.,]|\(\)|^\s|\s$'),
};

/// Whether [text] is fit to be read by a person.
void expectReadable(String? text, String reason) {
  if (text == null) return;
  for (final MapEntry(key: what, value: pattern) in _broken.entries) {
    if (pattern.hasMatch(text)) fail('$what in "$text" ($reason)');
  }
}

/// The number that a text starts with, thousands separators taken out.
double shownNumber(String text) => double.parse(
  RegExp(r'^-?[\d,]*\.?\d+').firstMatch(text)![0]!.replaceAll(',', ''),
);
