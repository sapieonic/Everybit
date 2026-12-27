import 'dart:math';

import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../domain/day.dart';
import '../domain/period.dart';
import 'common.dart';
import 'theme.dart';

/// Your own entries, the Fitbit's numbers and medicines each have a colour. It
/// only helps to find your way: every one of them has its name next to it.
Color figureColour(BuildContext context, Figure f) => switch (f) {
  DoseFigure() => Palette.of(context)[Hue.lagoon].deep,
  _ when f.id.startsWith('health:') => Palette.of(context)[Hue.iris].deep,
  _ => Theme.of(context).colorScheme.primary,
};

/// Seven days side by side leave little room, so text in them grows less than
/// elsewhere, as in the calendar for choosing a day. The same numbers stand in
/// full size in the sentences around them.
Widget _tight(Widget child) =>
    MediaQuery.withClampedTextScaling(maxScaleFactor: 1.3, child: child);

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
  Widget build(BuildContext context) => _tight(
    Row(
      children: [
        for (final day in summary.period.days)
          Expanded(child: _day(context, day)),
      ],
    ),
  );

  Widget _day(BuildContext context, LocalDay day) {
    final theme = Theme.of(context);
    final p = Palette.of(context);
    final small = theme.textTheme.bodySmall;
    final future = day.compareTo(summary.today) > 0;
    final isToday = day == summary.today;
    final n = summary.loggedOn(day);
    return DayButton(
      day: day,
      today: summary.today,
      detail: n == 0 ? 'nothing logged' : '$n logged',
      onDay: onDay,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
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
                color: n > 0 ? p.tint : null,
                border: isToday
                    ? Border.all(color: theme.colorScheme.primary, width: 2)
                    : null,
              ),
              child: _Fitted(
                '${day.date.day}',
                future ? small : theme.textTheme.titleMedium,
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
        borderRadius: BorderRadius.circular(10),
        onTap: open,
        child: child,
      ),
    );
  }
}

/// A figure on each day of a week. A screen reader reads it as one sentence;
/// the days to open are in [DayStrip].
class WeekChart extends StatelessWidget {
  const WeekChart(this.figure, {super.key, required this.onDay});
  final Figure figure;
  final ValueChanged<LocalDay> onDay;

  /// The tallest bar, and the room for a number above it.
  static const _bar = 48.0;
  static const _height = _bar + 22;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final small = Theme.of(context).textTheme.bodySmall;
    final marks = figure.marks;
    final said = [
      for (final m in marks)
        if (!m.isFuture)
          '${m.isToday ? 'Today' : DateFormat('EEEE').format(m.day.date)}: '
              '${m.spoken}',
    ];
    final goal = switch (figure) {
      AverageFigure(:final goal) => goal,
      _ => null,
    };
    final top = [
      ?goal,
      for (final m in marks) ?m.value,
    ].fold(0.0, (a, b) => max(a, b));
    final colour = figureColour(context, figure);
    return Semantics(
      label: '${figure.name}, day by day. ${said.join('. ')}.',
      container: true,
      excludeSemantics: true,
      child: _tight(
        Column(
          children: [
            SizedBox(
              height: figure.shape == FigureShape.ticks ? 40 : _height,
              child: CustomPaint(
                painter: switch (figure.shape) {
                  FigureShape.ticks => null,
                  FigureShape.bars => _Goal(
                    goal == null ? null : goal / top * _bar,
                    base: p.line,
                    dashes: p.soft,
                  ),
                  FigureShape.line => _Course([
                    for (final m in marks) m.value == null ? null : _y(m),
                  ], colour),
                },
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final m in marks)
                      Expanded(
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: m.isFuture ? null : () => onDay(m.day),
                          child: switch (figure.shape) {
                            FigureShape.bars => _column(context, m, top),
                            FigureShape.line => _dot(context, m),
                            FigureShape.ticks => Center(
                              child: _tick(context, m),
                            ),
                          },
                        ),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 4),
            Row(
              children: [
                for (final m in marks)
                  Expanded(
                    child: Text(
                      _letter(m.day),
                      textAlign: TextAlign.center,
                      style: m.isToday
                          ? Theme.of(context).textTheme.titleSmall
                                ?.copyWith(fontSize: 13)
                          : small,
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  /// How high the dot of [m] is. The lowest stays clear of the letters.
  static double _y(DayMark m) => 8 + m.level * (_bar - 12);

  /// Filled for a value that is final, only outlined for a day that isn't over.
  BoxDecoration _fill(BuildContext context, DayMark m, {BorderRadius? round}) {
    final colour = figureColour(context, figure);
    final open = m.isToday && figure.grows;
    return BoxDecoration(
      shape: round == null ? BoxShape.circle : BoxShape.rectangle,
      borderRadius: round,
      color: open ? Theme.of(context).colorScheme.surface : colour,
      border: open ? Border.all(color: colour, width: 2) : null,
    );
  }

  Widget _number(BuildContext context, DayMark m) {
    final text = Theme.of(context).textTheme;
    return _Fitted(
      m.short ?? (m.isFuture ? '' : '–'),
      m.short == null
          ? text.bodySmall
          : text.bodySmall?.copyWith(
              color: Theme.of(context).colorScheme.onSurface,
            ),
    );
  }

  Widget _column(BuildContext context, DayMark m, double top) => Column(
    mainAxisAlignment: MainAxisAlignment.end,
    children: [
      Flexible(
        // Keeps the line of the goal from running through a number.
        child: ColoredBox(
          color: Theme.of(context).colorScheme.surfaceContainerHigh,
          child: _number(context, m),
        ),
      ),
      const SizedBox(height: 2),
      if (m.value case final v?)
        Container(
          width: 18,
          // The smallest amount is still something.
          height: top == 0 ? 4 : max(4, v / top * _bar),
          decoration: _fill(
            context,
            m,
            round: const BorderRadius.vertical(top: Radius.circular(5)),
          ),
        ),
    ],
  );

  Widget _dot(BuildContext context, DayMark m) => Column(
    mainAxisAlignment: MainAxisAlignment.end,
    children: [
      Flexible(child: _number(context, m)),
      if (m.value != null) ...[
        const SizedBox(height: 2),
        Container(width: 10, height: 10, decoration: _fill(context, m)),
        SizedBox(height: _y(m) - 5),
      ],
    ],
  );

  Widget _tick(BuildContext context, DayMark m) {
    final scheme = Theme.of(context).colorScheme;
    if (m.value == null) return _number(context, m);
    final done = m.value == 1;
    return Container(
      width: 32,
      height: 32,
      alignment: Alignment.center,
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: done ? figureColour(context, figure) : null,
        border: done
            ? null
            : Border.all(color: Palette.of(context).edge, width: 1.5),
      ),
      child: done
          ? Icon(Icons.check, size: 20, color: scheme.surface)
          : _number(context, m),
    );
  }
}

/// The line that bars stand on, and a dashed one at the goal.
class _Goal extends CustomPainter {
  _Goal(this.height, {required this.base, required this.dashes});
  final double? height;
  final Color base;
  final Color dashes;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawLine(
      Offset(0, size.height),
      Offset(size.width, size.height),
      Paint()..color = base,
    );
    if (height case final h?) {
      final paint = Paint()
        ..color = dashes
        ..strokeWidth = 1.5;
      final y = size.height - h;
      for (var x = 0.0; x < size.width; x += 10) {
        canvas.drawLine(Offset(x, y), Offset(min(x + 6, size.width), y), paint);
      }
    }
  }

  @override
  bool shouldRepaint(_Goal old) =>
      old.height != height || old.base != base || old.dashes != dashes;
}

/// Joins the dots of days next to each other. The line stops where a day is
/// missing.
class _Course extends CustomPainter {
  _Course(this.heights, this.colour);

  /// Above the bottom, or null for a missing day.
  final List<double?> heights;
  final Color colour;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = colour
      ..strokeWidth = 2;
    final width = size.width / heights.length;
    for (var i = 1; i < heights.length; i++) {
      if ((heights[i - 1], heights[i]) case (final a?, final b?)) {
        canvas.drawLine(
          Offset((i - .5) * width, size.height - a),
          Offset((i + .5) * width, size.height - b),
          paint,
        );
      }
    }
  }

  @override
  bool shouldRepaint(_Course old) =>
      old.colour != colour || old.heights.join() != heights.join();
}

/// How strongly a day of the calendar is coloured: four steps, light enough
/// that the text on them can be read.
Color calendarColour(BuildContext context, Figure f, double level) =>
    Color.lerp(
      Theme.of(context).colorScheme.surface,
      figureColour(context, f),
      const [.12, .24, .36, .48][min(3, (level * 4).floor())],
    )!;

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
    final small = Theme.of(context).textTheme.bodySmall;
    return _tight(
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
                      style: small,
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
    );
  }

  Widget _cell(BuildContext context, DayMark m) {
    final theme = Theme.of(context);
    final text = theme.textTheme;
    // A no is written, and not coloured like a small yes.
    final coloured =
        m.value != null && !(figure.shape == FigureShape.ticks && m.value == 0);
    return DayButton(
      day: m.day,
      today: today,
      detail: m.spoken,
      onDay: onDay,
      child: Container(
        height: 48,
        margin: const EdgeInsets.all(1.5),
        padding: const EdgeInsets.symmetric(vertical: 3),
        decoration: BoxDecoration(
          color: coloured ? calendarColour(context, figure, m.level) : null,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: m.isToday
                ? theme.colorScheme.primary
                : m.isFuture
                ? theme.colorScheme.surface
                : Palette.of(context).line,
            width: m.isToday ? 2 : 1,
          ),
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
          children: [
            Flexible(
              child: _Fitted(
                '${m.day.date.day}',
                // The softer text can't be read well on every colour.
                coloured
                    ? text.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurface,
                      )
                    : text.bodySmall,
              ),
            ),
            if (m.short case final s?)
              Flexible(
                child: _Fitted(s, text.titleSmall?.copyWith(fontSize: 13)),
              ),
          ],
        ),
      ),
    );
  }
}

/// What the colours and numbers of a [MonthCalendar] mean.
class CalendarKey extends StatelessWidget {
  const CalendarKey(this.figure, {super.key});
  final Figure figure;

  @override
  Widget build(BuildContext context) {
    final small = Theme.of(context).textTheme.bodySmall;
    if (figure is DoseFigure) {
      return Text(
        '2/3 means that 2 of 3 doses are marked as taken.',
        style: small,
      );
    }
    final ends = figure.ends;
    if (ends == null) return const SizedBox();
    return MergeSemantics(
      child: Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 6,
        runSpacing: 4,
        children: [
          Text(ends.$1, style: small, semanticsLabel: 'From ${ends.$1}'),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final level in const [0.0, .3, .6, 1.0])
                Container(
                  width: 18,
                  height: 14,
                  margin: const EdgeInsets.only(right: 2),
                  decoration: BoxDecoration(
                    color: calendarColour(context, figure, level),
                    borderRadius: BorderRadius.circular(4),
                    border: Border.all(color: Palette.of(context).line),
                  ),
                ),
            ],
          ),
          Text(ends.$2, style: small, semanticsLabel: 'to ${ends.$2}'),
        ],
      ),
    );
  }
}
