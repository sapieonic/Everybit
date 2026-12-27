import 'dart:convert';

import 'day.dart';
import 'health.dart';

/// The Google Health app, which used to be called Fitbit. App listings still
/// show it under its old package name after the rename in May 2026. If a phone
/// turns out to use another, the source can be chosen on the Data screen.
const googleHealthApp = 'com.fitbit.FitbitMobile';

/// Steps that the phone counts by itself, whatever name Health Connect gives
/// them. See [healthApp].
const phoneItself = 'android';

/// One name for each source of data. Since June 2026 the phone's own steps
/// carry a made-up package name that differs for each phone.
String healthApp(String package) =>
    package.startsWith('com.android.healthconnect.phone.')
    ? phoneItself
    : package;

/// What to call the app that some data came from.
String healthAppName(String app) => switch (app) {
  googleHealthApp => 'Google Health',
  phoneItself => 'This phone’s step counter',
  'com.google.android.apps.fitness' => 'Google Fit',
  'com.sec.android.app.shealth' => 'Samsung Health',
  'com.google.android.apps.healthdata' ||
  'com.google.android.healthconnect.controller' => 'Health Connect',
  'com.garmin.android.apps.connectmobile' => 'Garmin Connect',
  'com.strava' => 'Strava',
  'com.withings.wiscale2' => 'Withings',
  'com.ouraring.oura' => 'Oura',
  'com.sapieonic.everybit' => 'Everybit',
  'com.sapieonic.everybit.dev' => 'Everybit dev',
  _ => app,
};

/// Whether Everybit may read data from before the last 30 days.
enum HistoryAccess {
  /// This phone's Health Connect has no such choice.
  unavailable,
  off,
  on,
}

/// What has been set up between Everybit and Health Connect.
class HealthConnection {
  const HealthConnection({
    this.app = googleHealthApp,
    this.supported = const {},
    this.granted = const {},
    this.history = HistoryAccess.unavailable,
    this.seen = const {},
  });

  factory HealthConnection.decode(String json) {
    final m = jsonDecode(json) as Map;
    Set<HealthKind> kinds(String key) => {
      for (final k in m[key] as List) HealthKind.fromCode(k as String),
    };
    return HealthConnection(
      app: m['app'] as String,
      supported: kinds('supported'),
      granted: kinds('granted'),
      history: HistoryAccess.values.byName(m['history'] as String),
      seen: {
        for (final s in (m['seen'] as Map).entries)
          s.key as String: DateTime.fromMillisecondsSinceEpoch(
            s.value as int,
            isUtc: true,
          ),
      },
    );
  }

  /// The one app whose data is kept. The phone counts steps too, and adding
  /// the two together would count every step twice.
  final String app;

  /// What this phone's Health Connect can hold.
  final Set<HealthKind> supported;

  /// What Everybit was allowed to read when it last looked.
  final Set<HealthKind> granted;
  final HistoryAccess history;

  /// Every app that has data here, with the time of its latest record.
  final Map<String, DateTime> seen;

  Set<HealthKind> get off => supported.difference(granted);

  HealthConnection copyWith({
    String? app,
    Set<HealthKind>? supported,
    Set<HealthKind>? granted,
    HistoryAccess? history,
    Map<String, DateTime>? seen,
  }) => HealthConnection(
    app: app ?? this.app,
    supported: supported ?? this.supported,
    granted: granted ?? this.granted,
    history: history ?? this.history,
    seen: seen ?? this.seen,
  );

  /// Adds what was just read to [seen].
  HealthConnection seeing(Map<String, DateTime> latest) => copyWith(
    seen: {
      ...seen,
      for (final MapEntry(key: app, value: at) in latest.entries)
        if (!(seen[app]?.isAfter(at) ?? false)) app: at,
    },
  );

  String encode() => jsonEncode({
    'app': app,
    'supported': [for (final k in supported) k.code],
    'granted': [for (final k in granted) k.code],
    'history': history.name,
    'seen': {
      for (final s in seen.entries) s.key: s.value.millisecondsSinceEpoch,
    },
  });
}

/// Some days in a row, both ends included.
typedef DaySpan = ({LocalDay from, LocalDay to});

/// How far the saved copy of one kind has got.
class KindSync {
  const KindSync({
    required this.bookmark,
    required this.first,
    required this.at,
    LocalDay? checked,
    this.recheck,
    this.compared,
    this.recheckTo,
    this.owed = false,
    this.look,
    this.looked,
    this.gaps = const [],
    this.lapsed = false,
  }) : checked = checked ?? first;

  factory KindSync.decode(String json) {
    final m = jsonDecode(json) as Map;
    LocalDay day(Object? s) => LocalDay.parse(s as String);
    LocalDay? maybeDay(String key) => m[key] == null ? null : day(m[key]);
    DateTime? maybeTime(String key) => m[key] == null
        ? null
        : DateTime.fromMillisecondsSinceEpoch(m[key] as int, isUtc: true);
    return KindSync(
      bookmark: m['bookmark'] as String,
      first: day(m['first']),
      at: DateTime.fromMillisecondsSinceEpoch(m['at'] as int, isUtc: true),
      // Earlier versions had no such notes.
      checked: maybeDay('checked'),
      recheck: maybeDay('recheck'),
      recheckTo: maybeDay('recheckTo'),
      compared: maybeTime('compared'),
      owed: m['owed'] as bool? ?? false,
      look: maybeDay('look'),
      looked: maybeTime('looked'),
      gaps: [
        for (final g in m['gaps'] as List? ?? const [])
          (from: day((g as List).first), to: day(g.last)),
      ],
      lapsed: m['lapsed'] as bool,
    );
  }

  /// Health Connect's token for "what changed since?".
  final String bookmark;

  /// The first day the saved copy covers completely. Earlier days have no
  /// daily numbers, because half a day would look like a lazy one.
  final LocalDay first;

  /// When the saved copy was last up to date.
  final DateTime at;

  /// The bookmark was lost, or a record had gone without a word, and only the
  /// days from here on have been compared with Health Connect since. Those from
  /// [first] up to here still have to be. The same as [first] when there is
  /// nothing to do.
  final LocalDay checked;

  /// The regular look at the recent days goes back in time and has come this
  /// far, or null when it is done. Apart from [checked], so that neither can
  /// make the other forget its place.
  final LocalDay? recheck;

  /// When that last started.
  final DateTime? compared;

  /// It has to go back to this day, although that is further than usual.
  final LocalDay? recheckTo;

  // Only for heart rate. After a pause its changes aren't followed, so any day
  // may have changed, however old. Comparing a year of it is a lot of work and
  // happens at most once a week, so until then it is owed.

  /// Older days may have changed since [look] last began.
  final bool owed;

  /// Everything older is being compared and has come this far back, or null
  /// when that is done. A new pause doesn't send it back to the start, or it
  /// might never reach the end.
  final LocalDay? look;

  /// When that last began.
  final DateTime? looked;

  /// Days after [first] that were never read as a whole, oldest first. Either
  /// that is still to come, or they are out of reach without the history
  /// permission.
  final List<DaySpan> gaps;

  /// The permission was taken away since. The saved numbers stay, and the
  /// missing days are read again once it is back.
  final bool lapsed;

  bool isWhole(LocalDay day) =>
      !gaps.any((g) => day.compareTo(g.from) >= 0 && day.compareTo(g.to) <= 0);

  KindSync copyWith({
    String? bookmark,
    LocalDay? first,
    DateTime? at,
    LocalDay? checked,
    LocalDay? Function()? recheck,
    DateTime? compared,
    LocalDay? Function()? recheckTo,
    bool? owed,
    LocalDay? Function()? look,
    DateTime? looked,
    List<DaySpan>? gaps,
    bool? lapsed,
  }) => KindSync(
    bookmark: bookmark ?? this.bookmark,
    first: first ?? this.first,
    at: at ?? this.at,
    checked: checked ?? this.checked,
    recheck: recheck == null ? this.recheck : recheck(),
    compared: compared ?? this.compared,
    recheckTo: recheckTo == null ? this.recheckTo : recheckTo(),
    owed: owed ?? this.owed,
    look: look == null ? this.look : look(),
    looked: looked ?? this.looked,
    gaps: gaps ?? this.gaps,
    lapsed: lapsed ?? this.lapsed,
  );

  /// Heart rate from before [day] may have changed unnoticed. The last 30 days
  /// before [today] are compared soon, and what is older when its turn comes.
  KindSync owing(LocalDay day, LocalDay today) => copyWith(
    recheck: () => day,
    recheckTo: () => _earlier(recheckTo ?? today, today.addDays(-29)),
    owed: true,
  );

  /// The days from [from] up to [until], without that day itself, have now
  /// been read as a whole.
  KindSync filled(LocalDay from, LocalDay until) => copyWith(
    gaps: [
      for (final g in gaps) ...[
        if (g.from.compareTo(from) < 0)
          (from: g.from, to: _earlier(g.to, from.addDays(-1))),
        if (g.to.compareTo(until) >= 0) (from: _later(g.from, until), to: g.to),
      ],
    ],
  );

  /// Notes that the days from [from] up to [until], without that day itself,
  /// are incomplete.
  KindSync missing(LocalDay from, LocalDay until) {
    if (from.compareTo(until) >= 0) return this;
    final rest = filled(from, until).gaps;
    return copyWith(
      gaps: [...rest, (from: from, to: until.addDays(-1))]
        ..sort((a, b) => a.from.compareTo(b.from)),
    );
  }

  static LocalDay _earlier(LocalDay a, LocalDay b) =>
      a.compareTo(b) < 0 ? a : b;
  static LocalDay _later(LocalDay a, LocalDay b) => a.compareTo(b) > 0 ? a : b;

  String encode() => jsonEncode({
    'bookmark': bookmark,
    'first': '$first',
    'at': at.millisecondsSinceEpoch,
    'checked': '$checked',
    if (recheck != null) 'recheck': '$recheck',
    if (compared != null) 'compared': compared!.millisecondsSinceEpoch,
    if (recheckTo != null) 'recheckTo': '$recheckTo',
    'owed': owed,
    if (look != null) 'look': '$look',
    if (looked != null) 'looked': looked!.millisecondsSinceEpoch,
    'gaps': [
      for (final g in gaps) ['${g.from}', '${g.to}'],
    ],
    'lapsed': lapsed,
  });
}

/// One record as Health Connect gives it, with all of its values.
class SourceRecord {
  const SourceRecord({
    required this.app,
    required this.id,
    required this.kind,
    required this.start,
    required this.end,
    this.number,
    this.detail,
  });

  /// The app that wrote it, from [healthApp].
  final String app;
  final String id;
  final HealthKind kind;
  final DateTime start;
  final DateTime end;
  final double? number;

  /// As in `HealthRecords.detail`.
  final String? detail;
}
