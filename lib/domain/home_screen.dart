/// What the widget on the phone's home screen shows, and what may be asked of
/// it.
///
/// Android draws the widget while the app is closed, so what it shows is kept
/// outside the locked database, readable to anyone who can read the app's
/// private files. Keep it to the least that is needed: names of usuals and
/// trackers, and the totals of one day. Never a note, a tag, or the words of an
/// entry.
library;

import 'dart:convert';

import '../data/database.dart';
import 'day.dart';
import 'health.dart';
import 'quick_items.dart';
import 'summary.dart';
import 'tracker_type.dart';

/// A button that logs with one tap.
class HomeButton {
  HomeButton(QuickItem q)
    : title = q.title,
      detail = _detail(q),
      code = tapCode(q);

  final String title;
  final String detail;

  /// Comes back with the tap. See [tapCode].
  final String code;

  static String _detail(QuickItem q) => switch (q.tracker.type) {
    // Here the detail on the Add screen can be the words themselves.
    TrackerType.words => q.tracker.name,
    _ => q.detail,
  };
}

/// One of the day's numbers.
class HomeNumber {
  const HomeNumber(this.label, this.value, {this.empty});

  /// A tracker's value for the day, and what it would be on a day without
  /// entries.
  HomeNumber.of(DaySummary s)
    : label = s.tracker.name,
      value = _join(s.value),
      empty = _join(DaySummary(s.tracker, const []).value);

  final String label;
  final String value;

  /// What to show once the day is over and nothing new is known. Null leaves
  /// the number out.
  final String? empty;

  static String _join((String, String?) v) =>
      [v.$1, if (v.$2 case final rest? when rest.isNotEmpty) rest].join(' ');
}

class HomeScreenContent {
  const HomeScreenContent({
    required this.day,
    required this.buttons,
    required this.numbers,
    this.syncedAt,
  });

  /// The day the numbers are for. Once it is over, Android shows them as empty
  /// by itself, so that yesterday's totals never pass for today's.
  final LocalDay day;
  final List<HomeButton> buttons;
  final List<HomeNumber> numbers;

  /// When Fitbit data last came in, or null if it never did.
  final DateTime? syncedAt;

  /// Read by `WidgetState.kt`.
  String encode() => jsonEncode({
    'day': '$day',
    'buttons': [
      for (final b in buttons)
        {'title': b.title, 'detail': b.detail, 'code': b.code},
    ],
    'numbers': [
      for (final n in numbers)
        {
          'label': n.label,
          'value': n.value,
          if (n.empty != null) 'empty': n.empty,
        },
    ],
    if (syncedAt != null) 'synced': syncedAt!.millisecondsSinceEpoch,
  });
}

const _maxButtons = 4;
const _maxNumbers = 6;

/// Works out what the widget shows on [day].
///
/// [entries] are that day's, and [health] holds its Fitbit numbers.
HomeScreenContent homeScreenContent({
  required LocalDay day,
  required List<Tracker> trackers,
  required List<Usual> usuals,
  required List<Entry> entries,
  required Map<DayMetric, double> health,
  DateTime? syncedAt,
}) {
  final fitbit = [
    if (health[DayMetric.asleepMinutes] case final m?)
      HomeNumber('Slept', _hours(m)),
    if (health[DayMetric.steps] case final s?)
      HomeNumber('Steps', formatNumber(s.roundToDouble())),
  ];
  return HomeScreenContent(
    day: day,
    buttons: [
      for (final q in quickItems(trackers, usuals).take(_maxButtons))
        HomeButton(q),
    ],
    numbers: [
      ...[
        for (final t in trackers)
          if (t.showOnToday && !t.hidden) HomeNumber.of(DaySummary(t, entries)),
      ].take(_maxNumbers - fitbit.length),
      ...fitbit,
    ],
    syncedAt: syncedAt,
  );
}

/// "7 h 14 min"
String _hours(double minutes) {
  final m = minutes.round();
  return m < 60 ? '$m min' : '${m ~/ 60} h ${m % 60} min';
}

/// Stands for exactly what a button logs. If the usual has been changed,
/// hidden or deleted since the widget was drawn, no usual has this code any
/// more, so a tap can never save something other than what the button said.
///
/// The code itself says nothing about the usual, because Android keeps a copy
/// of each tap for a while.
String tapCode(QuickItem q) {
  final text = jsonEncode([
    q.tracker.id,
    q.usual?.id,
    q.title,
    q.detail,
    q.number,
    q.words,
    q.tags,
  ]);
  // FNV-1a, because Dart's own hashCode may differ from run to run.
  var hash = 0xcbf29ce484222325;
  for (final b in utf8.encode(text)) {
    hash = (hash ^ b) * 0x100000001b3;
  }
  return hash.toUnsigned(64).toRadixString(16);
}

/// What the widget says for a short while after a tap.
class HomeScreenNote {
  const HomeScreenNote(this.text, {this.undo}) : isProblem = false;
  const HomeScreenNote.problem(this.text) : undo = null, isProblem = true;

  final String text;

  /// The entry that Undo removes.
  final String? undo;

  /// A problem stays a little longer, as there is more to read.
  final bool isProblem;

  Duration get stays => Duration(seconds: isProblem ? 60 : 30);

  /// Read by `WidgetState.kt`.
  String encode({required DateTime until}) => jsonEncode({
    'text': text,
    if (undo != null) 'undo': undo,
    if (isProblem) 'problem': true,
    'until': until.millisecondsSinceEpoch,
  });
}

/// What Android passes on from the widget while the app may be closed. Only
/// the widget itself can send these.
sealed class HomeScreenRequest {
  const HomeScreenRequest();

  /// Null for anything unknown.
  static HomeScreenRequest? parse(Uri? uri) {
    if (uri == null || uri.scheme != 'everybit' || uri.host != 'widget') {
      return null;
    }
    final q = uri.queryParameters;
    switch (uri.path) {
      case '/log':
        final at = int.tryParse(q['at'] ?? '');
        final code = q['code'];
        return at == null || code == null
            ? null
            : LogUsual(
                code,
                DateTime.fromMillisecondsSinceEpoch(at, isUtc: true),
              );
      case '/undo':
        final entry = q['entry'];
        return entry == null ? null : UndoEntry(entry);
      case '/refresh':
        return const RefreshNumbers();
    }
    return null;
  }
}

class LogUsual extends HomeScreenRequest {
  const LogUsual(this.code, this.at);
  final String code;

  /// When you tapped. Android may pass the tap on later.
  final DateTime at;
}

class UndoEntry extends HomeScreenRequest {
  const UndoEntry(this.entryId);
  final String entryId;
}

/// Sent when the widget has just been added and has nothing to show yet.
class RefreshNumbers extends HomeScreenRequest {
  const RefreshNumbers();
}

/// The only places in the app that the widget can open.
///
/// Any app on the phone can open Everybit with a link, so a link only ever
/// picks one of these. It carries no other data, and it never saves anything.
enum HomeScreenTarget {
  today('everybit://open/today'),
  add('everybit://open/add');

  const HomeScreenTarget(this.link);
  final String link;

  static HomeScreenTarget? parse(Uri uri) =>
      values.where((t) => t.link == '$uri').firstOrNull;
}
