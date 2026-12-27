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
        if (u.trackerId == t.id)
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

/// Whether the usuals of [old] still mean the same after it gets another type
/// or unit. 750 ml must not turn into 750 L, but a 1 without a unit may well
/// become 1 cup.
bool usualsStillFit(Tracker old, TrackerType type, String? unit) =>
    type == old.type &&
    (old.unit == null ||
        old.unit!.toLowerCase() == (unit ?? '').trim().toLowerCase());

/// Long words cut to one line's worth, for messages and names of usuals.
String shorten(String words) {
  final line = words.trim().replaceAll(RegExp(r'\s+'), ' ').characters;
  return line.length <= 40 ? '$line' : '${line.take(40).string.trimRight()}…';
}
