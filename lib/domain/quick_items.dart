import 'package:flutter/widgets.dart' show StringCharacters;

import '../data/database.dart';
import 'summary.dart';
import 'tracker_type.dart';

/// Something that logs with one tap, on the Add screen or on the home screen.
typedef QuickItem = ({
  Tracker tracker,

  /// The usual you saved, or null for a tracker's own usual amount.
  Usual? usual,
  String title,
  String detail,
  double? number,
  String? words,
  List<String> tags,
});

/// The note for [q] when it is a meal: its name, as Calories shows what you ate.
String? foodNote(QuickItem q, Tracker? food) =>
    q.tracker.id == food?.id ? q.usual?.label : null;

/// Trackers with an obvious value come first, then the usuals you saved.
/// The order never shuffles, so your thumb learns where things are.
List<QuickItem> quickItems(List<Tracker> trackers, List<Usual> usuals) {
  final active = [
    for (final t in trackers)
      if (!t.hidden) t,
  ];
  return [
    for (final t in active)
      if (t.type == TrackerType.amount && t.usualAmount != null)
        (
          tracker: t,
          usual: null,
          title: t.name,
          detail: formatAmount(t.usualAmount!, t.unit),
          number: t.usualAmount,
          words: null,
          tags: const [],
        )
      else if (t.type == TrackerType.yesNo)
        (
          tracker: t,
          usual: null,
          title: t.name,
          detail: 'Yes',
          number: 1,
          words: null,
          tags: const [],
        ),
    for (final t in active)
      for (final u in usuals)
        if (u.trackerId == t.id && !_isTheTrackerItself(t, u))
          (
            tracker: t,
            usual: u,
            title: u.label,
            detail: t.type == TrackerType.words
                ? (u.label == shorten(u.words!) ? t.name : u.words!)
                : '${t.name}, ${formatValue(t, u.number, u.words)}',
            number: u.number,
            words: u.words,
            tags: u.tags,
          ),
  ];
}

/// Whether [u] is what [t] already logs with one tap. A second button for it
/// would only be in the way, unless you gave it a name or tags of its own.
bool _isTheTrackerItself(Tracker t, Usual u) =>
    u.tags.isEmpty &&
    isNamedAfterValue(t, u) &&
    switch (t.type) {
      TrackerType.amount => u.number == t.usualAmount,
      TrackerType.yesNo => u.number == 1,
      _ => false,
    };

/// Long words cut to one line's worth, for messages and names of usuals.
String shorten(String words) {
  final line = words.trim().replaceAll(RegExp(r'\s+'), ' ').characters;
  return line.length <= 40 ? '$line' : '${line.take(40).string.trimRight()}…';
}

/// A value in one line, for messages. Also what a usual is called that you gave
/// no name of its own.
String shortValue(Tracker t, double? number, String? words) =>
    shorten(formatValue(t, number, words));

/// Whether [u] is only named after its value, so that its name has to change
/// along with it.
bool isNamedAfterValue(Tracker t, Usual u) =>
    u.label == shortValue(t, u.number, u.words) ||
    // Up to 0.2.1 it was "2 cup".
    t.type == TrackerType.amount &&
        u.label == '${formatNumber(u.number!)} ${t.unit}';
