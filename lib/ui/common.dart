import 'dart:math';

import 'package:intl/intl.dart';
import 'package:flutter/rendering.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../data/repository.dart';
import '../domain/day.dart';
import '../domain/medicine.dart';
import '../domain/period.dart';
import '../domain/tracker_type.dart';
import 'theme.dart';

export '../domain/quick_items.dart' show shorten;

String formatTime(BuildContext context, DateTime wall) =>
    writeTime(wall, hours24: MediaQuery.alwaysUse24HourFormatOf(context));

String formatClock(BuildContext context, ClockTime t) =>
    formatTime(context, DateTime.utc(2000, 1, 1, t.hour, t.minute));

/// "16:00" or "4 pm", short enough to sit under the day line.
String formatHour(BuildContext context, int hour) {
  final at = DateTime.utc(2000, 1, 1, hour);
  return MediaQuery.alwaysUse24HourFormatOf(context)
      ? formatTime(context, at)
      : DateFormat('h a').format(at).toLowerCase();
}

/// "Thu 24 Dec", with the year when it isn't that of [now].
String formatDate(DateTime d, {required DateTime now}) =>
    DateFormat(d.year == now.year ? 'EEE d MMM' : 'EEE d MMM y').format(d);

/// "Today", "Yesterday" or "Thu 24 Dec".
String dayName(LocalDay day, LocalDay today) => switch (today.daysSince(day)) {
  0 => 'Today',
  1 => 'Yesterday',
  _ => formatDate(day.date, now: today.date),
};

/// "Today, Sat 26 Dec" or "Thu 24 Dec".
String dayNameAndDate(LocalDay day, LocalDay today) {
  final name = dayName(day, today);
  final date = formatDate(day.date, now: today.date);
  return name == date ? date : '$name, $date';
}

/// "1 entry" or "1,250 entries".
String counted(int n, String one, String many) =>
    '${NumberFormat('#,##0', 'en').format(n)} ${n == 1 ? one : many}';

/// Added to a message when the entry is not for the current day.
String toDay(LocalDay day, LocalDay today) => switch (dayName(day, today)) {
  'Today' => '',
  'Yesterday' => ' to yesterday',
  final name => ' to $name',
};

/// Opens another screen on top of this one.
extension OpenScreen on BuildContext {
  static bool _opening = false;

  /// Opens [path] once, also when a second tap comes in before the first one
  /// shows. Below the form you save would be another one, just as filled in.
  Future<void> open(String path, {Object? extra}) async {
    if (_opening) return;
    _opening = true;
    WidgetsBinding.instance.addPostFrameCallback((_) => _opening = false);
    await push<void>(path, extra: extra);
  }
}

/// Shows a short message, with Undo when the change can be taken back.
void showMessage(
  ScaffoldMessengerState messenger,
  String text, {
  Undoable? undo,
}) {
  messenger
    ..removeCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        content: Text(text),
        duration: const Duration(seconds: 6),
        // With a screen reader on, a message with Undo waits for you.
        persist:
            undo != null &&
            MediaQuery.accessibleNavigationOf(messenger.context),
        action: undo == null
            ? null
            : SnackBarAction(
                label: 'Undo',
                onPressed: () async {
                  try {
                    await undo.undo();
                  } on InvalidValue catch (e) {
                    showMessage(
                      messenger,
                      'That could not be undone. ${e.message}',
                    );
                  } catch (_) {
                    showMessage(messenger, 'That could not be undone.');
                  }
                },
              ),
      ),
    );
}

/// Runs a change and shows why if it cannot be saved. Returns null then.
Future<T?> trySaving<T extends Object>(
  ScaffoldMessengerState messenger,
  Future<T> Function() change,
) async {
  try {
    return await change();
  } on InvalidValue catch (e) {
    showMessage(messenger, e.message);
  } catch (_) {
    showMessage(messenger, 'That could not be saved. Please try again.');
  }
  return null;
}

/// The space left and right of everything on a screen.
const sides = 16.0;

/// Room at the end of a list on the four main screens, so that neither the round
/// Add button nor a message with Undo covers its last line.
const belowList = 88.0;

/// Whether two things side by side would leave too little room for their text.
///
/// It goes by the room that is left for normal text, so 360 dp wide at 1.3 times
/// the size counts like 277 dp.
bool oneColumn(BuildContext context) {
  final media = MediaQuery.of(context);
  return media.size.width / (media.textScaler.scale(10) / 10) < 280;
}

/// Whether text is so large that what usually fits needs another place.
///
/// [tightText] stops growing at the same size, so text in the one can move out
/// exactly when it would no longer fit.
bool largeText(BuildContext context) =>
    MediaQuery.textScalerOf(context).scale(10) > _tightest * 10;
const _tightest = 1.3;

/// For places with little room, such as seven days side by side: text in them
/// grows less than elsewhere.
Widget tightText(Widget child) =>
    MediaQuery.withClampedTextScaling(maxScaleFactor: _tightest, child: child);

/// The keyboard for an amount with decimals. It holds nothing back: a field that
/// drops the sign of "120/80" shows another number than you meant.
const decimalPad = TextInputType.numberWithOptions(decimal: true);

/// A page on its side or on a large screen: no wider than reads well, and in the
/// middle.
class PageWidth extends StatelessWidget {
  const PageWidth({super.key, required this.child});
  final Widget child;

  static const widest = 560 + 2 * sides;

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final spare = max(0.0, media.size.width - widest) / 2;
    // What lies under a camera at the side is already free.
    EdgeInsets inside(EdgeInsets e) => e.copyWith(
      left: max(0, e.left - spare),
      right: max(0, e.right - spare),
    );
    return ColoredBox(
      color: Theme.of(context).colorScheme.surface,
      child: Center(
        child: SizedBox(
          width: media.size.width - 2 * spare,
          child: MediaQuery(
            data: media.copyWith(
              size: Size(media.size.width - 2 * spare, media.size.height),
              padding: inside(media.padding),
              viewPadding: inside(media.viewPadding),
            ),
            child: child,
          ),
        ),
      ),
    );
  }
}

/// Keeps a number on one line with the word after it, such as "3 skipped", and
/// "8 h 38 min" and "7 of 8" whole.
String keepWhole(String line) => line
    .replaceAllMapped(
      RegExp(r'(\d( h)?) (?=\S)'),
      (m) => '${m[1]!.replaceAll(' ', '\u00a0')}\u00a0',
    )
    .replaceAllMapped(RegExp(r'(?<=\d\u00a0)of (?=\d)'), (_) => 'of\u00a0');

/// The title at the top of a main screen, which has no app bar.
class ScreenTitle extends StatelessWidget {
  const ScreenTitle(this.title, {super.key});
  final String title;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(4, 0, 4, 12),
    child: Semantics(
      header: true,
      child: Text(title, style: Theme.of(context).textTheme.headlineMedium),
    ),
  );
}

/// The title of a screen beside a button. Large text shrinks to fit, so that no
/// word is cut off.
class FittedTitle extends StatelessWidget {
  const FittedTitle(this.title, {super.key});
  final String title;

  @override
  Widget build(BuildContext context) =>
      FittedBox(fit: BoxFit.scaleDown, child: Text(title));
}

/// A name that may take several lines, made smaller only when a word of it
/// would otherwise be broken in two, which happens with large text. A word that
/// would get too small to read is broken after all.
class WholeWords extends StatelessWidget {
  const WholeWords(this.text, {super.key, required this.style, this.maxLines});
  final String text;
  final TextStyle? style;

  /// What is too long for these ends in "…".
  final int? maxLines;

  @override
  Widget build(BuildContext context) {
    final style = DefaultTextStyle.of(context).style.merge(this.style);
    final painter = TextPainter(
      text: TextSpan(text: text, style: style),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
    )..layout();
    final widest = painter.minIntrinsicWidth;
    painter.dispose();
    return _ShrinkToFit(
      widest: widest,
      child: Text(
        text,
        style: style,
        maxLines: maxLines,
        overflow: maxLines == null ? null : TextOverflow.ellipsis,
      ),
    );
  }
}

/// Draws its child smaller when there is less room than [widest], as far as it
/// stays readable. Unlike a [LayoutBuilder], it also works where something
/// asks for its height in advance, such as in a [TileGrid].
class _ShrinkToFit extends SingleChildRenderObjectWidget {
  const _ShrinkToFit({required this.widest, required super.child});
  final double widest;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderShrinkToFit(widest);
  @override
  void updateRenderObject(BuildContext context, _RenderShrinkToFit box) =>
      box.widest = widest;
}

class _RenderShrinkToFit extends RenderProxyBox {
  _RenderShrinkToFit(this._widest);

  double _widest;
  set widest(double v) {
    if (v == _widest) return;
    _widest = v;
    markNeedsLayout();
  }

  double _scale = 1;
  double _scaleIn(double width) =>
      _widest <= width ? 1 : max(.6, width / _widest);

  Size _layout(BoxConstraints box, Size Function(BoxConstraints) child) {
    final scale = _scaleIn(box.maxWidth);
    final inside = BoxConstraints(
      minWidth: box.minWidth / scale,
      maxWidth: box.maxWidth / scale,
    );
    return box.constrain(child(inside) * scale);
  }

  @override
  void performLayout() {
    _scale = _scaleIn(constraints.maxWidth);
    size = _layout(constraints, (box) {
      child!.layout(box, parentUsesSize: true);
      return child!.size;
    });
  }

  @override
  Size computeDryLayout(BoxConstraints constraints) =>
      _layout(constraints, child!.getDryLayout);

  double _height(double width) {
    final scale = _scaleIn(width);
    return child!.getMaxIntrinsicHeight(width / scale) * scale;
  }

  @override
  double computeMinIntrinsicHeight(double width) => _height(width);
  @override
  double computeMaxIntrinsicHeight(double width) => _height(width);

  @override
  double? computeDistanceToActualBaseline(TextBaseline baseline) =>
      switch (child!.getDistanceToActualBaseline(baseline)) {
        null => null,
        final y => y * _scale,
      };

  Matrix4 get _transform => Matrix4.diagonal3Values(_scale, _scale, 1);

  @override
  void paint(PaintingContext context, Offset offset) => _scale == 1
      ? super.paint(context, offset)
      : layer = context.pushTransform(
          needsCompositing,
          offset,
          _transform,
          super.paint,
          oldLayer: layer as TransformLayer?,
        );

  @override
  void applyPaintTransform(RenderBox child, Matrix4 transform) =>
      transform.multiply(_transform);

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) =>
      result.addWithPaintTransform(
        transform: _transform,
        position: position,
        hitTest: (result, position) =>
            super.hitTestChildren(result, position: position),
      );
}

/// The title of a part of a screen, with an optional line below it.
class SectionTitle extends StatelessWidget {
  const SectionTitle(this.title, {super.key, this.detail, this.isNews = false});
  final String title;
  final String? detail;

  /// Whether a screen reader says [detail] by itself when it appears.
  final bool isNews;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 22, 4, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Semantics(
            container: true,
            header: true,
            child: Text(title, style: text.titleMedium?.copyWith(fontSize: 18)),
          ),
          if (detail != null)
            Semantics(
              // Or it is read before the title.
              container: true,
              liveRegion: isNews,
              child: Text(detail!, style: text.bodySmall),
            ),
        ],
      ),
    );
  }
}

/// A plain card on the page: white, or near black in the dark.
class PlainCard extends StatelessWidget {
  const PlainCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(14),
    this.radius = 24,
    this.color,
  });
  final Widget child;
  final EdgeInsets padding;
  final double radius;

  /// Another colour, such as [Palette.tint] for a notice.
  final Color? color;

  @override
  Widget build(BuildContext context) => Semantics(
    // Or a screen reader runs its text together with what is around it.
    container: true,
    child: Material(
      color: color ?? Palette.of(context).card,
      borderRadius: BorderRadius.circular(radius),
      clipBehavior: Clip.antiAlias,
      child: Padding(padding: padding, child: child),
    ),
  );
}

/// Rows in one [PlainCard], with a line between them.
class RowsCard extends StatelessWidget {
  const RowsCard({super.key, required this.rows});
  final List<Widget> rows;

  @override
  Widget build(BuildContext context) => PlainCard(
    padding: EdgeInsets.zero,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (i, row) in rows.indexed) ...[
          if (i > 0) const Divider(height: 1, indent: 14),
          // Or a screen reader reads the whole list out in one go.
          Semantics(container: true, child: row),
        ],
      ],
    ),
  );
}

/// A tile you can press. With a [hue] it is a block of that colour, otherwise a
/// plain card.
class Tile extends StatelessWidget {
  const Tile({
    super.key,
    required this.title,
    this.detail,
    this.hue,
    this.leading,
    this.trailing,
    this.onTap,
  });
  final String title;
  final String? detail;
  final Hue? hue;
  final Widget? leading;
  final Widget? trailing;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final p = Palette.of(context);
    final colours = hue == null ? null : p[hue!];
    return Material(
      color: colours?.block ?? p.card,
      borderRadius: BorderRadius.circular(hue == null ? 20 : 24),
      clipBehavior: Clip.antiAlias,
      child: Semantics(
        button: onTap != null,
        child: InkWell(
          onTap: onTap,
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: hue == null ? 60 : 84),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              child: Row(
                children: [
                  if (leading != null) ...[leading!, const SizedBox(width: 10)],
                  Expanded(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // Names that only differ at the end must not look the
                        // same.
                        WholeWords(
                          title,
                          style: text.bodyLarge?.copyWith(
                            fontSize: 16,
                            color: colours?.on,
                          ),
                          maxLines: 3,
                        ),
                        if (detail != null)
                          Text(
                            detail!,
                            style: text.bodySmall?.copyWith(color: colours?.on),
                            maxLines: 6,
                            overflow: TextOverflow.ellipsis,
                          ),
                      ],
                    ),
                  ),
                  if (trailing != null) ...[
                    const SizedBox(width: 8),
                    trailing!,
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Tiles in two equal columns, or in one when the text is large.
class TileGrid extends StatelessWidget {
  const TileGrid({super.key, required this.tiles, this.wideFirst = false});
  final List<Widget> tiles;

  /// Gives the first of an odd number of tiles the whole width, so that no
  /// gap is left at the end.
  final bool wideFirst;

  static const gap = 10.0;

  @override
  Widget build(BuildContext context) {
    final one = oneColumn(context);
    final rows = <Widget>[];
    var i = 0;
    while (i < tiles.length) {
      if (one || (i == 0 && wideFirst && tiles.length.isOdd)) {
        rows.add(SizedBox(width: double.infinity, child: tiles[i++]));
        continue;
      }
      rows.add(
        IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(child: tiles[i]),
              const SizedBox(width: gap),
              Expanded(
                child: i + 1 < tiles.length ? tiles[i + 1] : const SizedBox(),
              ),
            ],
          ),
        ),
      );
      i += 2;
    }
    return Column(spacing: gap, children: rows);
  }
}

/// The day a screen shows, with arrows to the days beside it. Tapping the day
/// itself opens a calendar, so that an old day is as near as yesterday.
///
/// With a [period], it does the same for the week or the month around [day].
class DayRow extends StatelessWidget {
  const DayRow({
    super.key,
    required this.label,
    required this.day,
    required this.today,
    required this.onChanged,
    this.period,
    this.detail,
  });

  final String label;

  /// A quieter line below [label].
  final String? detail;
  final LocalDay day;
  final LocalDay today;
  final ValueChanged<LocalDay> onChanged;
  final Period? period;

  LocalDay _move(int by) => switch (period?.kind) {
    null => day.addDays(by),
    final kind => Period.move(kind, day, by),
  };

  String get _hint => switch (period?.kind) {
    null => 'Choose a day',
    PeriodKind.week => 'Choose a day in the week to show',
    PeriodKind.month => 'Choose a day in the month to show',
  };

  @override
  Widget build(BuildContext context) => Row(
    children: [
      IconButton(
        tooltip: 'Previous ${period?.kind.word ?? 'day'}',
        onPressed: () => onChanged(_move(-1)),
        icon: const Icon(Icons.chevron_left),
      ),
      Expanded(
        child: Semantics(
          button: true,
          // Read out when the arrows or the switch change it.
          liveRegion: true,
          hint: _hint,
          child: InkWell(
            borderRadius: BorderRadius.circular(16),
            onTap: () async {
              final picked = await pickDay(
                context,
                day,
                today: today,
                title: 'Which day?',
              );
              if (picked != null && context.mounted) onChanged(picked);
            },
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Flexible(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          label,
                          textAlign: TextAlign.center,
                          style: Theme.of(context).textTheme.titleMedium
                              ?.copyWith(fontSize: 19, height: 1.2),
                        ),
                        if (detail != null)
                          Text(
                            detail!,
                            textAlign: TextAlign.center,
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
      IconButton(
        tooltip: 'Next ${period?.kind.word ?? 'day'}',
        onPressed: (period?.last ?? day).compareTo(today) >= 0
            ? null
            : () => onChanged(_move(1)),
        icon: const Icon(Icons.chevron_right),
      ),
    ],
  );
}

/// One of a few answers in a [SimpleDialog]. Flutter's own option doesn't tell a
/// screen reader that it is a button.
class DialogChoice extends StatelessWidget {
  const DialogChoice({super.key, required this.onPressed, required this.child});
  final VoidCallback onPressed;
  final Widget child;

  @override
  Widget build(BuildContext context) => MergeSemantics(
    child: Semantics(
      button: true,
      child: SimpleDialogOption(
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 14),
        onPressed: onPressed,
        child: child,
      ),
    ),
  );
}

/// Shows a calendar, without the days still to come unless there is a [last]
/// day. Null if you cancel. Every day in the app is chosen here.
///
/// The [title] has one line, and on a phone on its side no more room than for
/// "Which day?".
Future<LocalDay?> pickDay(
  BuildContext context,
  LocalDay day, {
  required LocalDay today,
  required String title,
  LocalDay? first,
  LocalDay? last,
}) async {
  DateTime plain(LocalDay d) => DateTime(d.date.year, d.date.month, d.date.day);
  final picked = await showDatePicker(
    context: context,
    initialDate: plain(day),
    firstDate: first == null ? DateTime(2000) : plain(first),
    lastDate: plain(last ?? (day.compareTo(today) > 0 ? day : today)),
    // Until 04:00 the phone is a date ahead.
    currentDate: plain(today),
    helpText: title,
    // Typing a date would mean month first, unlike the rest of the app.
    initialEntryMode: DatePickerEntryMode.calendarOnly,
    // Larger than this, the days no longer fit side by side and lose a digit.
    builder: (context, child) {
      if (MediaQuery.widthOf(context) >= 360) return tightText(child!);
      // On a narrow screen, "September 2026" only fits beside the arrows as long
      // as it doesn't grow at all.
      final theme = Theme.of(context);
      final month = DatePickerTheme.defaults(context).toggleButtonTextStyle;
      final grown = MediaQuery.textScalerOf(context).scale(10) / 10;
      return Theme(
        data: theme.copyWith(
          datePickerTheme: theme.datePickerTheme.copyWith(
            toggleButtonTextStyle: month?.apply(
              color: Palette.of(context).soft,
              fontSizeFactor: 1 / grown.clamp(1, _tightest),
            ),
          ),
        ),
        child: tightText(child!),
      );
    },
  );
  return picked == null
      ? null
      : LocalDay(picked.year, picked.month, picked.day);
}

/// Shows a clock to choose a time on. Null if you cancel. Every time in the app
/// is chosen here.
Future<TimeOfDay?> pickTime(
  BuildContext context, {
  required int hour,
  required int minute,
}) => showTimePicker(
  context: context,
  initialTime: TimeOfDay(hour: hour, minute: minute),
  builder: (context, child) {
    // Larger than this, the numbers of the two rings lie on top of each other.
    if (MediaQuery.widthOf(context) >= 360) return tightText(child!);
    // On a narrow screen the clock itself gets smaller, so it needs all the
    // room there is.
    final theme = Theme.of(context);
    return Theme(
      data: theme.copyWith(
        timePickerTheme: theme.timePickerTheme.copyWith(
          padding: const EdgeInsets.fromLTRB(8, 24, 8, 12),
        ),
      ),
      child: MediaQuery.withNoTextScaling(child: child!),
    );
  },
);

/// Picks the day and the time of an entry.
///
/// You choose the day it counts towards, then the clock time. A time before
/// 04:00 is the night after that day, and the field says so.
class WhenField extends StatefulWidget {
  const WhenField({
    super.key,
    required this.moment,
    required this.now,
    required this.onChanged,
    this.isNow = false,
  });

  final Moment moment;
  final DateTime now;

  /// Gets the new wall-clock time.
  final ValueChanged<DateTime> onChanged;

  /// Shows "Now" in place of the time.
  final bool isNow;

  static const notYet = 'That time hasn’t happened yet.';

  /// Allows a minute of slack, as the pickers have no seconds.
  static bool isInFuture(Moment m, DateTime now) =>
      m.utc.isAfter(now.toUtc().add(const Duration(minutes: 1)));

  @override
  State<WhenField> createState() => _WhenFieldState();
}

class _WhenFieldState extends State<WhenField> {
  /// The day you chose, or null while it is the one shown. A time picked by
  /// mistake can move the entry to the day before, and the right one has to
  /// move it back.
  LocalDay? _chosenDay;

  /// The last time that came from here. Any other starts afresh.
  DateTime? _given;

  @override
  void didUpdateWidget(WhenField old) {
    super.didUpdateWidget(old);
    if (widget.isNow || widget.moment.wall != _given) _chosenDay = null;
  }

  void _give(LocalDay chosen, DateTime wall) {
    _chosenDay = chosen;
    _given = wall;
    widget.onChanged(wall);
  }

  @override
  Widget build(BuildContext context) {
    final (moment, now) = (widget.moment, widget.now);
    final wall = moment.wall;
    final today = LocalDay.ofWall(now);
    final afterMidnight = wall.hour < dayStartHour;
    final future = WhenField.isInFuture(moment, now);
    final error = Theme.of(context).colorScheme.error;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 4,
          children: [
            ActionChip(
              avatar: const Icon(Icons.calendar_today_outlined, size: 18),
              label: Text(dayName(moment.day, today)),
              tooltip: 'Change the day',
              onPressed: () => _pickDay(today),
            ),
            ActionChip(
              avatar: const Icon(Icons.schedule, size: 18),
              label: Text(widget.isNow ? 'Now' : formatTime(context, wall)),
              tooltip: 'Change the time',
              onPressed: _pickTime,
            ),
          ],
        ),
        if (future)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            // It shows up beside what you tapped, so it is read out too.
            child: Semantics(
              liveRegion: true,
              child: Text(
                WhenField.notYet,
                style: Theme.of(context).textTheme.bodySmall
                    ?.copyWith(color: error),
              ),
            ),
          )
        else if (afterMidnight)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              '${formatTime(context, wall)} on ${formatDate(wall, now: now)} counts '
              'towards ${formatDate(moment.day.date, now: now)}, as a day starts at '
              '${formatTime(context, DateTime.utc(2000, 1, 1, dayStartHour))}.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
      ],
    );
  }

  Future<void> _pickDay(LocalDay today) async {
    final moment = widget.moment;
    final day = await pickDay(
      context,
      moment.day,
      today: today,
      title: 'Which day?',
    );
    if (day == null || !mounted) return;
    if (day == moment.day) {
      // "Now" stays "Now", and a day the app moved to is yours from here on.
      _chosenDay = day;
      return;
    }
    _give(day, day.wallAt(moment.wall.hour, moment.wall.minute));
  }

  Future<void> _pickTime() async {
    final wall = widget.moment.wall;
    final picked = await pickTime(
      context,
      hour: wall.hour,
      minute: wall.minute,
    );
    if (picked == null || !mounted) return;
    if (picked.hour == wall.hour && picked.minute == wall.minute) return;
    final chosen = _chosenDay ?? widget.moment.day;
    var next = chosen.wallAt(picked.hour, picked.minute);
    // At 08:00, "01:00" means last night, not the night still to come.
    final phoneNow = Moment.fromLocal(widget.now).wall;
    if (picked.hour < dayStartHour && next.isAfter(phoneNow)) {
      final before = chosen.addDays(-1).wallAt(picked.hour, picked.minute);
      if (!before.isAfter(phoneNow)) next = before;
    }
    _give(chosen, next);
  }
}

/// Asks before Back throws away something you typed. Also holds the screen
/// open while it is [busy] saving.
class KeepTyped extends StatelessWidget {
  const KeepTyped({
    super.key,
    required this.fields,
    required this.changed,
    required this.busy,
    required this.child,
  });

  final List<Listenable> fields;
  final bool Function() changed;
  final bool busy;
  final Widget child;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge(fields),
    child: child,
    builder: (context, child) => PopScope(
      canPop: !busy && !changed(),
      onPopInvokedWithResult: (popped, _) async {
        if (popped || busy) return;
        final leave = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            scrollable: true,
            title: const Text('Leave without saving?'),
            content: const Text('What you changed here will be lost.'),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('Leave'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('Stay'),
              ),
            ],
          ),
        );
        if (leave == true && context.mounted) Navigator.pop(context);
      },
      child: child!,
    ),
  );
}

/// The main button of a form, for a scaffold's `bottomNavigationBar`. That
/// place keeps messages with Undo above the button, never over it, and the
/// padding lifts it above the keyboard.
class BottomButton extends StatelessWidget {
  const BottomButton({super.key, required this.label, required this.onPressed});
  final String label;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
    child: SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(sides, 6, sides, 12),
        child: FilledButton(onPressed: onPressed, child: Text(label)),
      ),
    ),
  );
}

/// A name and its value side by side, as a row in a card. The value goes below
/// when there is no room for both, so that no word is cut in two.
class LabelRow extends StatelessWidget {
  const LabelRow(this.label, this.value, {super.key, this.leading});
  final String label;
  final String value;
  final Widget? leading;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      child: MergeSemantics(
        child: Row(
          children: [
            if (leading != null) ...[leading!, const SizedBox(width: 12)],
            Expanded(
              child: Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 12,
                children: [
                  Text(label, style: text.bodyLarge),
                  Text(value, style: text.bodySmall),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
