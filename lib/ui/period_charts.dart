import 'dart:math';

import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../domain/day.dart';
import '../domain/health.dart';
import '../domain/period.dart';
import 'common.dart';
import 'health_words.dart';
import 'theme.dart';
import 'tracker_icon.dart';

/// The icon and the colour of a figure. Its name is always next to them.
(Glyph, Hue) lookOf(Figure f) {
  final glyph = switch (f) {
    DoseFigure() => Glyph.pill,
    WorkoutFigure() => glyphOfMetric(DayMetric.exerciseMinutes),
    LoggedFigure() => Glyph.check,
    AverageFigure(:final health?) => glyphOfMetric(health),
    _ => Glyph.ofTracker(f.tracker!),
  };
  // Workouts stand beside steps, which have the colour of the runner.
  return (glyph, f is WorkoutFigure ? Hue.honey : glyph.hue);
}

HueColours coloursOf(BuildContext context, Figure f) =>
    Palette.of(context)[lookOf(f).$2];

/// The heaviest weight, for numbers.
TextStyle? bold(TextStyle? s) => s?.copyWith(
  fontWeight: FontWeight.w700,
  fontVariations: const [FontVariation.weight(700)],
);

/// Text that shrinks where a number is wider than its day.
class _Fitted extends StatelessWidget {
  const _Fitted(this.text, this.style);
  final String text;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 1),
    child: FittedBox(
      fit: BoxFit.scaleDown,
      child: Text(text, style: style, maxLines: 1),
    ),
  );
}

/// "M" for Monday.
String _letter(LocalDay day) => DateFormat('EEEEE').format(day.date);

/// The days of a week, each a button that opens it, with how many things you
/// logged.
class DayStrip extends StatelessWidget {
  const DayStrip(this.summary, {super.key, required this.onDay});
  final PeriodSummary summary;
  final ValueChanged<LocalDay> onDay;

  @override
  Widget build(BuildContext context) => PlainCard(
    padding: const EdgeInsets.fromLTRB(4, 6, 4, 11),
    child: Column(
      children: [
        tightText(
          Row(
            children: [
              for (final day in summary.period.days)
                Expanded(child: _day(context, day)),
            ],
          ),
        ),
        ExcludeSemantics(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: Text(
              'Under each day: how many things you logged',
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
        ),
      ],
    ),
  );

  Widget _day(BuildContext context, LocalDay day) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final small = text.bodySmall?.copyWith(fontSize: 13);
    final future = day.compareTo(summary.today) > 0;
    final isToday = day == summary.today;
    final n = summary.loggedOn(day);
    return DayButton(
      day: day,
      today: summary.today,
      detail: n == 0 ? 'nothing logged' : '$n logged',
      onDay: onDay,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 5),
        child: Column(
          children: [
            Text(_letter(day), style: small),
            const SizedBox(height: 4),
            Container(
              width: 36,
              height: 36,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: isToday
                    ? scheme.primary
                    : n > 0
                    ? Palette.of(context).tint
                    : null,
              ),
              child: _Fitted(
                '${day.date.day}',
                (future ? text.bodySmall : text.titleMedium)?.copyWith(
                  fontSize: 16,
                  color: isToday ? scheme.onPrimary : null,
                ),
              ),
            ),
            const SizedBox(height: 4),
            _Fitted(future ? '' : (n == 0 ? '–' : '$n'), small),
          ],
        ),
      ),
    );
  }
}

/// Opens a day. One that is still to come can't be opened.
class DayButton extends StatelessWidget {
  const DayButton({
    super.key,
    required this.day,
    required this.today,
    required this.detail,
    required this.onDay,
    required this.child,
  });
  final LocalDay day;
  final LocalDay today;
  final String detail;
  final ValueChanged<LocalDay> onDay;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final date = formatDate(day.date, now: today.date);
    final name = day == today ? 'Today, $date' : date;
    final future = day.compareTo(today) > 0;
    final open = future ? null : () => onDay(day);
    return Semantics(
      container: true,
      button: !future,
      label: future ? '$name, not yet' : '$name, $detail',
      hint: future ? null : 'Open this day',
      onTap: open,
      excludeSemantics: true,
      child: InkWell(
        borderRadius: BorderRadius.circular(13),
        onTap: open,
        child: child,
      ),
    );
  }
}

/// A figure on each day of a week, on a card of its colour. A screen reader
/// reads it as one sentence; the days to open are in [DayStrip].
class WeekChart extends StatelessWidget {
  const WeekChart(this.figure, {super.key, required this.height});
  final Figure figure;
  final double height;

  @override
  Widget build(BuildContext context) {
    final colours = coloursOf(context, figure);
    final marks = figure.marks;
    final said = [
      for (final m in marks)
        if (!m.isFuture)
          '${m.isToday ? 'Today' : DateFormat('EEEE').format(m.day.date)}: '
              '${m.spoken}',
    ];
    final letter = Theme.of(context).textTheme.bodySmall
        ?.copyWith(fontSize: 12, height: 1.25, color: colours.on);
    return Semantics(
      label: '${figure.name}, day by day. ${said.join('. ')}.',
      container: true,
      excludeSemantics: true,
      child: tightText(
        CustomPaint(
          foregroundPainter: switch (figure) {
            AverageFigure(:final goalHeight?) => _GoalLine(
              height * (1 - goalHeight),
              colours.deep,
            ),
            _ => null,
          },
          child: Row(
            children: [
              for (final m in marks)
                Expanded(
                  child: Column(
                    children: [
                      SizedBox(
                        height: height,
                        child: Align(
                          alignment: Alignment.bottomCenter,
                          child: _mark(m, colours.deep),
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        _letter(m.day),
                        style: m.isToday ? bold(letter) : letter,
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _mark(DayMark m, Color colour) {
    if (m.isFuture) return const SizedBox();
    if (m.value == null) {
      return _Mark(colour, const Size(14, 3), round: 0);
    }
    if (figure.shape == FigureShape.dots) {
      const gap = 3.0;
      final n = m.dots.length;
      final size = min(16.0, (height - gap * (n - 1)) / n);
      return Column(
        mainAxisSize: MainAxisSize.min,
        spacing: gap,
        children: [
          // From the bottom up, as bars grow.
          for (final dot in m.dots.reversed)
            SizedBox.square(
              dimension: size,
              child: Center(
                child: dot == Dot.later
                    // Much smaller, so that it doesn't look left out.
                    ? _Mark(colour, const Size.square(5))
                    : _Mark(
                        colour,
                        Size.square(size),
                        hollow: dot == Dot.notDone,
                      ),
              ),
            ),
        ],
      );
    }
    return _Mark(
      colour,
      // The smallest amount is still something.
      Size(14, max(5, m.height * height)),
      round: 4,
      // Only outlined on a day that isn't over.
      hollow: _isOutlined(figure, m),
    );
  }
}

/// A bar or a dot, filled or only outlined.
class _Mark extends StatelessWidget {
  const _Mark(this.colour, this.size, {this.round = 20, this.hollow = false});
  final Color colour;
  final Size size;
  final double round;
  final bool hollow;

  @override
  Widget build(BuildContext context) => Container(
    width: size.width,
    height: size.height,
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(round),
      color: hollow ? null : colour,
      border: hollow ? Border.all(color: colour, width: 2) : null,
    ),
  );
}

/// What the marks in the charts of some figures mean. Names only those that
/// are there. The charts are read out in words, and need no key for that.
class FigureKey extends StatelessWidget {
  const FigureKey(this.figures, {super.key, required this.isWeek});
  final List<Figure> figures;

  /// Only the charts of a week have the line of the goal.
  final bool isWeek;

  @override
  Widget build(BuildContext context) {
    final colour = Palette.of(context).soft;
    final marks = [
      for (final f in figures)
        for (final m in f.marks)
          if (!m.isFuture) (f, m),
    ];
    final empty = marks.where((x) => x.$2.value == null);
    final entries = [
      if (empty.isNotEmpty)
        (
          _Mark(colour, const Size(14, 3), round: 0),
          empty.any((x) => x.$1 is DoseFigure)
              ? 'nothing logged or due'
              : 'nothing logged',
        ),
      if (marks.any(
        (x) =>
            _isOutlined(x.$1, x.$2) &&
            // The dots of a week say for each thing if it was done.
            !(isWeek && x.$1.shape == FigureShape.dots),
      ))
        (
          _Mark(colour, const Size(10, 14), round: 3, hollow: true),
          'today so far',
        ),
      if (isWeek && figures.any((f) => f is AverageFigure && f.goal != null))
        (
          CustomPaint(size: const Size(23, 2), painter: _GoalLine(1, colour)),
          'your goal',
        ),
    ];
    if (entries.isEmpty) return const SizedBox();
    return ExcludeSemantics(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(4, 0, 4, 10),
        child: Wrap(
          spacing: 16,
          runSpacing: 4,
          children: [
            for (final (mark, name) in entries)
              Row(
                mainAxisSize: MainAxisSize.min,
                spacing: 6,
                children: [
                  mark,
                  Flexible(
                    child: Text(
                      name,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
                ],
              ),
          ],
        ),
      ),
    );
  }
}

/// Whether the bar of a day is only outlined, because the day isn't over.
bool _isOutlined(Figure f, DayMark m) =>
    m.isToday && f.grows && m.value != null;

/// A dashed line at the goal.
class _GoalLine extends CustomPainter {
  _GoalLine(this.y, this.colour);
  final double y;
  final Color colour;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = colour
      ..strokeWidth = 1.5;
    for (var x = 0.0; x < size.width; x += 9) {
      canvas.drawLine(Offset(x, y), Offset(min(x + 5, size.width), y), paint);
    }
  }

  @override
  bool shouldRepaint(_GoalLine old) => old.y != y || old.colour != colour;
}

/// A figure on each day of a month, too small for numbers or to tap. The
/// calendar has those.
class MonthChart extends StatelessWidget {
  const MonthChart(this.figure, {super.key});
  final Figure figure;

  @override
  Widget build(BuildContext context) => CustomPaint(
    size: const Size(double.infinity, 34),
    painter: _MonthBars(figure, coloursOf(context, figure).deep),
  );
}

class _MonthBars extends CustomPainter {
  _MonthBars(this.figure, this.colour);
  final Figure figure;
  final Color colour;

  @override
  void paint(Canvas canvas, Size size) {
    final slot = size.width / figure.marks.length;
    final width = min(slot * .77, 8.0);
    final paint = Paint()..color = colour;
    for (final (i, m) in figure.marks.indexed) {
      if (m.isFuture) continue;
      // The same marks as in a week, only smaller. Yes and no are bars too.
      final hollow = _isOutlined(figure, m);
      final height = max(
        m.value == null
            ? 1.5
            : hollow
            ? 4.0
            : 2.5,
        m.height * size.height,
      );
      final bar = RRect.fromRectAndRadius(
        Rect.fromLTWH(i * slot, size.height - height, width, height),
        Radius.circular(min(1.5, height / 2)),
      );
      hollow
          ? canvas.drawDRRect(bar, bar.deflate(1), paint)
          : canvas.drawRRect(bar, paint);
    }
  }

  @override
  bool shouldRepaint(_MonthBars old) =>
      old.figure != figure || old.colour != colour;
}

/// The four steps of the calendar, from little to much, and the text on them.
(Color, Color) calendarColours(BuildContext context, Hue hue, int step) {
  final c = Palette.of(context)[hue];
  final dark = Theme.of(context).brightness == Brightness.dark;
  return switch (step) {
    0 => (c.pale, c.on),
    1 => (c.block, c.on),
    2 => (c.strong, c.on),
    _ => (c.deep, dark ? Theme.of(context).colorScheme.surface : Colors.white),
  };
}

/// A month with one figure on each day, as a number and as a colour.
class MonthCalendar extends StatelessWidget {
  const MonthCalendar(
    this.figure, {
    super.key,
    required this.today,
    required this.onDay,
  });
  final Figure figure;
  final LocalDay today;
  final ValueChanged<LocalDay> onDay;

  @override
  Widget build(BuildContext context) {
    final marks = figure.marks;
    final firstWeekday = MaterialLocalizations.of(context).firstDayOfWeekIndex;
    final empty = (marks.first.day.date.weekday - firstWeekday) % 7;
    final rows = ((empty + marks.length) / 7).ceil();
    final text = Theme.of(context).textTheme;
    const inset = EdgeInsets.symmetric(horizontal: 11);
    return PlainCard(
      radius: 28,
      padding: const EdgeInsets.fromLTRB(3, 14, 3, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: inset,
            child: WholeWords(
              figure.title,
              style: text.titleMedium?.copyWith(fontSize: 18),
            ),
          ),
          const SizedBox(height: 10),
          tightText(
            Column(
              children: [
                ExcludeSemantics(
                  child: Row(
                    children: [
                      for (var i = 0; i < 7; i++)
                        Expanded(
                          child: Text(
                            _letter(marks.first.day.addDays(i - empty)),
                            textAlign: TextAlign.center,
                            style: text.bodySmall?.copyWith(fontSize: 13),
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 4),
                for (var r = 0; r < rows; r++)
                  Row(
                    children: [
                      for (var i = r * 7 - empty; i < (r + 1) * 7 - empty; i++)
                        Expanded(
                          child: i < 0 || i >= marks.length
                              ? const SizedBox()
                              : _cell(context, marks[i]),
                        ),
                    ],
                  ),
              ],
            ),
          ),
          if (CalendarKey.isNeededFor(figure))
            Padding(
              padding: inset.copyWith(top: 8),
              child: CalendarKey(figure),
            ),
        ],
      ),
    );
  }

  Widget _cell(BuildContext context, DayMark m) {
    final text = Theme.of(context).textTheme;
    // A no is written, and not coloured like a small yes.
    final coloured =
        m.value != null && !(figure.shape == FigureShape.dots && m.value == 0);
    final (fill, ink) = coloured
        ? calendarColours(context, lookOf(figure).$2, m.step)
        : (null, Palette.of(context).soft);
    final small = text.bodySmall?.copyWith(
      fontSize: 12,
      height: 1.25,
      color: ink,
    );
    final day = Container(
      decoration: BoxDecoration(
        color: fill,
        borderRadius: BorderRadius.circular(m.isToday ? 10 : 13),
        border: coloured
            ? null
            : Border.all(color: Palette.of(context).line, width: 1.5),
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Flexible(
            child: _Fitted(
              '${m.day.date.day}',
              (m.isFuture ? text.bodySmall : text.titleMedium)?.copyWith(
                fontSize: 16,
                height: 1.2,
                color: ink,
              ),
            ),
          ),
          // A dash for nothing, as in a week. A day to come has none.
          if (m.short ?? (m.value == null && !m.isFuture ? '–' : null)
              case final s?)
            Flexible(child: _Fitted(s, m.isToday ? bold(small) : small)),
        ],
      ),
    );
    return DayButton(
      day: m.day,
      today: today,
      detail: m.spoken,
      onDay: onDay,
      child: SizedBox(
        height: 52,
        // The ring around today takes the space between the days.
        child: m.isToday
            ? Container(
                padding: const EdgeInsets.all(2),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: Theme.of(context).colorScheme.primary,
                    width: 2,
                  ),
                ),
                child: day,
              )
            : Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 1.5,
                  vertical: 2,
                ),
                child: day,
              ),
      ),
    );
  }
}

/// What the colours and numbers of a [MonthCalendar] mean.
class CalendarKey extends StatelessWidget {
  const CalendarKey(this.figure, {super.key});
  final Figure figure;

  static bool isNeededFor(Figure f) => f is DoseFigure || f.ends != null;

  @override
  Widget build(BuildContext context) {
    final small = Theme.of(context).textTheme.bodySmall;
    if (figure is DoseFigure) {
      return Text(
        '2/3 means that 2 of 3 doses are marked as taken.',
        style: small,
      );
    }
    final ends = figure.ends!;
    // One scale with a value under each end. With the values beside it, the
    // second one could end up on a line of its own and look like another fact.
    return MergeSemantics(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: largeText(context) ? 400 : 240),
        child: Column(
          children: [
            Row(
              spacing: 4,
              children: [
                for (var step = 0; step < 4; step++)
                  Expanded(
                    child: Container(
                      height: 14,
                      decoration: BoxDecoration(
                        color: calendarColours(
                          context,
                          lookOf(figure).$2,
                          step,
                        ).$1,
                        borderRadius: BorderRadius.circular(5),
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 4),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              spacing: 12,
              children: [
                Flexible(
                  child: Text(
                    ends.$1,
                    style: small,
                    semanticsLabel: 'From ${ends.$1}',
                  ),
                ),
                Flexible(
                  child: Text(
                    ends.$2,
                    style: small,
                    textAlign: TextAlign.end,
                    semanticsLabel: 'to ${ends.$2}',
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
