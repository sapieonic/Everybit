import 'dart:math';

import 'package:fl_chart/fl_chart.dart';
import 'package:intl/intl.dart' show DateFormat;
import 'package:material_ui/material_ui.dart';

import '../domain/health.dart';
import '../domain/metrics.dart';
import '../domain/score.dart';
import '../domain/sleep.dart';
import '../domain/trends.dart';
import 'common.dart';
import 'theme.dart';

Color stageColour(Palette p, SleepStage s) => switch (s) {
  SleepStage.awake => p.stageAwake,
  SleepStage.rem => p.stageRem,
  SleepStage.light || SleepStage.asleep => p.stageLight,
  SleepStage.deep => p.stageDeep,
};

/// The stages of a night over time, with a row for each, awake on top.
class Hypnogram extends StatelessWidget {
  const Hypnogram(this.night, {super.key});
  final SleepBlock night;

  static const _rowHeight = 28.0;
  static const _nameWidth = 60.0;

  @override
  Widget build(BuildContext context) {
    final small = Theme.of(context).textTheme.bodySmall;
    final p = Palette.of(context);
    final rows = _rowsOf(night);
    return Semantics(
      container: true,
      label:
          'Sleep stages from ${formatTime(context, night.start)} to '
          '${formatTime(context, night.wokeAt())}. '
          '${rows.map((s) => '${s.label}, '
              '${night.stages.where((x) => x.stage == s).length} times').join('. ')}',
      excludeSemantics: true,
      child: Column(
        children: [
          Row(
            children: [
              SizedBox(
                width: _nameWidth,
                child: Column(
                  children: [
                    for (final s in rows)
                      Container(
                        height: _rowHeight,
                        padding: const EdgeInsets.only(right: 6),
                        alignment: Alignment.centerLeft,
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(s.label, style: small),
                        ),
                      ),
                  ],
                ),
              ),
              Expanded(
                child: CustomPaint(
                  size: Size.fromHeight(_rowHeight * rows.length),
                  painter: _Stages(night, rows, p),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Padding(
            padding: const EdgeInsets.only(left: _nameWidth),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              spacing: 8,
              children: [
                // With large text on a small phone, both only fit when smaller.
                for (final at in [night.start, night.wokeAt()])
                  Flexible(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(formatTime(context, at), style: small),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// The four usual rows, and a fifth only for sleep of an unknown stage.
  static List<SleepStage> _rowsOf(SleepBlock n) => [
    for (final s in SleepStage.values)
      if (s != SleepStage.asleep || n.minutesOf(s) > 0) s,
  ];
}

class _Stages extends CustomPainter {
  _Stages(this.night, this.rows, this.p);
  final SleepBlock night;
  final List<SleepStage> rows;
  final Palette p;

  @override
  void paint(Canvas canvas, Size size) {
    final whole = night.end.difference(night.start).inSeconds;
    final height = size.height / rows.length;
    double x(DateTime t) =>
        t.difference(night.start).inSeconds / whole * size.width;
    final hairline = Paint()
      ..color = p.line
      ..strokeWidth = 1;
    for (var i = 0; i < rows.length; i++) {
      final y = (i + .5) * height;
      canvas.drawLine(Offset(0, y), Offset(size.width, y), hairline);
    }
    for (final s in night.stages) {
      final (left, right) = (x(s.from), x(s.to));
      final top = rows.indexOf(s.stage) * height + 4;
      canvas.drawRRect(
        RRect.fromLTRBR(
          left,
          top,
          // A short stage stays visible, a long one leaves a gap to the next.
          max(left + 1.5, right - 1),
          top + height - 8,
          const Radius.circular(3),
        ),
        Paint()..color = stageColour(p, s.stage),
      );
    }
  }

  @override
  bool shouldRepaint(_Stages old) => old.night != night || old.p != p;
}

/// How long each stage lasted, as a bar and in numbers.
class StageTotals extends StatelessWidget {
  const StageTotals(this.night, {super.key});
  final SleepBlock night;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final rows = Hypnogram._rowsOf(night);
    final most = rows.map(night.minutesOf).reduce(max);
    return Column(
      children: [
        for (final s in rows)
          LabelledBar(
            name: s.label,
            value: formatMinutes(night.minutesOf(s)),
            fraction: night.minutesOf(s) / most,
            colour: stageColour(p, s),
          ),
      ],
    );
  }
}

/// A name on the left and its value on the right. When the text is too large
/// for that, the value moves below, so that no word is cut in two.
class NameAndValue extends StatelessWidget {
  const NameAndValue({super.key, required this.name, required this.value});
  final Widget name;
  final String value;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: double.infinity,
    child: Wrap(
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.end,
      spacing: 12,
      children: [
        name,
        Text(value, style: Theme.of(context).textTheme.titleMedium),
      ],
    ),
  );
}

/// A name and a value above a bar. The bar is left out without a [fraction].
class LabelledBar extends StatelessWidget {
  const LabelledBar({
    super.key,
    required this.name,
    required this.value,
    this.below,
    this.fraction,
    required this.colour,
  });
  final String name;
  final String value;
  final String? below;
  final double? fraction;
  final Color colour;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return MergeSemantics(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 7),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            NameAndValue(
              name: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(name),
                  if (below != null) Text(below!, style: text.bodySmall),
                ],
              ),
              value: value,
            ),
            if (fraction case final f?) ...[
              const SizedBox(height: 5),
              // The value says the same in words.
              ExcludeSemantics(
                child: LinearProgressIndicator(
                  value: f.isFinite ? f.clamp(0, 1).toDouble() : 0,
                  minHeight: 12,
                  color: colour,
                  backgroundColor: Palette.of(context).track,
                  borderRadius: BorderRadius.circular(6),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Where the lines behind a chart go: round numbers that hold every value.
({double low, double high, double step}) axisFor(
  Iterable<double> values, {
  required bool minutes,
  int parts = 4,
}) {
  final (low, high) = (values.reduce(min), values.reduce(max));
  // At least a small range, so that a flat line doesn't fill the chart.
  final range = max(high - low, minutes ? 30.0 : max(high.abs() * .02, .5));
  final wanted = range / parts;
  var step = 1.0;
  if (minutes && wanted > 5) {
    step = [
      10,
      15,
      30,
      60,
      120,
      180,
      240,
    ].firstWhere((s) => s >= wanted, orElse: () => 480).toDouble();
  } else {
    final power = pow(10, (log(wanted) / ln10).floor()).toDouble();
    step = [1, 2, 5, 10].firstWhere((s) => s * power >= wanted) * power;
  }
  var (from, to) = ((low / step).floor() * step, (high / step).ceil() * step);
  if (to - from < step) {
    to += step;
    if (from > 0) from -= step;
  }
  return (low: from, high: to, step: step);
}

/// One number day by day, or week by week. The line stops where there is none.
///
/// A tap picks the nearest day, and sliding sideways goes on to others. Up and
/// down is left to the page. A screen reader steps from day to day.
class TrendChart extends StatefulWidget {
  const TrendChart(this.trend, {super.key, required this.hue, this.normal});
  final Trend trend;
  final Hue hue;

  /// A band behind the line.
  final NormalRange? normal;

  @override
  State<TrendChart> createState() => _TrendChartState();
}

class _TrendChartState extends State<TrendChart> {
  /// The place of the picked point in [Trend.points].
  int? _picked;

  static double _x(TrendPoint p) => (p.from + p.to) / 2;

  String _say(TrendPoint point) {
    final Trend(:days, :metric) = widget.trend;
    final now = days.last.day.date;
    final to = formatDate(days[point.to].day.date, now: now);
    if (widget.trend.isWeekly) {
      return 'Week to $to: ${metric.format(point.value)}, from '
          '${countOf(point.count, 'day')}';
    }
    return '$to: ${metric.isYesNo ? (point.value == 1 ? 'Yes' : 'No') : metric.format(point.value)}';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final p = Palette.of(context);
    final small = theme.textTheme.bodySmall!;
    final line = p[widget.hue].deep;
    final (trend, normal) = (widget.trend, widget.normal);
    final m = trend.metric;
    final known = trend.values.nonNulls;
    final points = trend.points;
    final places = [
      for (final (i, x) in points.indexed)
        if (x != null) i,
    ];
    // A new entry elsewhere can have taken it away.
    final picked = places.contains(_picked) ? _picked : null;
    final now = trend.days.last.day.date;
    final lastX = max(1, trend.days.length - 1);

    double widthOf(String text) {
      final t = TextPainter(
        text: TextSpan(text: text, style: small),
        textDirection: TextDirection.ltr,
        textScaler: MediaQuery.textScalerOf(context),
      )..layout();
      final width = t.width;
      t.dispose();
      return width;
    }

    // Fewer lines when the numbers beside them are large.
    final parts = largeText(context) ? 2 : 4;
    final axis = switch (m) {
      _ when m.isYesNo => (low: 0.0, high: 1.0, step: 1.0),
      _ when m.isRating => (low: 1.0, high: 5.0, step: 1.0),
      ScoreTrend() => (low: 0.0, high: 100.0, step: 100 / parts),
      HealthTrend(:final metric) => axisFor(
        [...known, ?normal?.low, ?normal?.high],
        minutes: metric.unit == 'min',
        parts: parts,
      ),
      _ => axisFor(known, minutes: false, parts: parts),
    };
    // As wide as the widest number needs, at any text size.
    var side = 0.0;
    for (var v = axis.low; v <= axis.high + axis.step / 2; v += axis.step) {
      side = max(side, widthOf(m.formatAxis(v)));
    }
    side += 10;

    bool alone(int i) =>
        (i == 0 || points[i - 1] == null) &&
        (i == points.length - 1 || points[i + 1] == null);
    final dots = {
      for (final i in places)
        if (m.isYesNo ||
            trend.isWeekly ||
            points.length <= 7 ||
            i == places.last ||
            i == picked ||
            alone(i))
          _x(points[i]!),
    };
    String day(int i) => formatDate(trend.days[i].day.date, now: now);
    final at = places.indexOf(picked ?? places.last);
    String? sayNext(int by) => places.elementAtOrNull(at + by) == null
        ? null
        : _say(points[places[at + by]]!);
    void step(int by) => setState(() => _picked = places[at + by]);

    return LayoutBuilder(
      builder: (context, box) {
        final width = box.maxWidth - side;
        final marks = _marksThatFit(trend, side, width, lastX, widthOf);
        void pick(Offset touched) {
          final x = (touched.dx - side) / width * lastX;
          double off(int i) => (_x(points[i]!) - x).abs();
          setState(
            () => _picked = places.reduce((a, b) => off(b) < off(a) ? b : a),
          );
        }

        return Semantics(
          container: true,
          excludeSemantics: true,
          label:
              '${m.label} from ${day(0)} to ${day(trend.days.length - 1)}. '
              '${trend.averageText}. Lowest ${m.format(known.reduce(min))}, '
              'highest ${m.format(known.reduce(max))}.',
          value: _say(points[places[at]]!),
          increasedValue: at < places.length - 1 ? sayNext(1) : null,
          decreasedValue: at > 0 ? sayNext(-1) : null,
          onIncrease: at < places.length - 1 ? () => step(1) : null,
          onDecrease: at > 0 ? () => step(-1) : null,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Both take their room, so that a tap moves nothing.
              IndexedStack(
                index: picked == null ? 0 : 1,
                children: [
                  Text(
                    'Tap or slide to read a '
                    '${trend.isWeekly ? 'week' : 'day'}.',
                    style: small,
                  ),
                  Text(
                    _say(points[picked ?? places.last]!),
                    style: theme.textTheme.titleMedium!.copyWith(fontSize: 16),
                  ),
                ],
              ),
              // Half of the topmost number stands out above the chart.
              SizedBox(height: 4 + MediaQuery.textScalerOf(context).scale(8)),
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTapUp: (d) => pick(d.localPosition),
                onHorizontalDragStart: (d) => pick(d.localPosition),
                onHorizontalDragUpdate: (d) => pick(d.localPosition),
                child: Column(
                  children: [
                    SizedBox(
                      height: 180,
                      child: LineChart(
                        duration: Duration.zero,
                        LineChartData(
                          minX: 0,
                          maxX: lastX.toDouble(),
                          minY: axis.low,
                          maxY: axis.high,
                          borderData: FlBorderData(show: false),
                          // Its own bubble goes away with the finger.
                          lineTouchData: const LineTouchData(enabled: false),
                          gridData: FlGridData(
                            drawVerticalLine: false,
                            horizontalInterval: axis.step,
                            getDrawingHorizontalLine: (_) =>
                                FlLine(color: p.line, strokeWidth: 1),
                          ),
                          titlesData: FlTitlesData(
                            topTitles: const AxisTitles(),
                            rightTitles: const AxisTitles(),
                            bottomTitles: const AxisTitles(),
                            leftTitles: AxisTitles(
                              sideTitles: SideTitles(
                                showTitles: true,
                                reservedSize: side,
                                interval: axis.step,
                                getTitlesWidget: (v, _) => Align(
                                  alignment: Alignment.centerLeft,
                                  child: Text(m.formatAxis(v), style: small),
                                ),
                              ),
                            ),
                          ),
                          rangeAnnotations: RangeAnnotations(
                            horizontalRangeAnnotations: [
                              if (normal case final n?)
                                HorizontalRangeAnnotation(
                                  y1: n.low,
                                  y2: n.high,
                                  color: p[widget.hue].pale,
                                ),
                            ],
                          ),
                          extraLinesData: ExtraLinesData(
                            extraLinesOnTop: false,
                            horizontalLines: [
                              if (!m.isYesNo)
                                HorizontalLine(
                                  y: trend.average!,
                                  color: p.soft,
                                  strokeWidth: 1.5,
                                  dashArray: const [6, 4],
                                ),
                            ],
                            verticalLines: [
                              for (final mark in marks)
                                VerticalLine(
                                  x: mark.day.toDouble(),
                                  color: p.line,
                                  strokeWidth: 1,
                                ),
                              if (picked != null)
                                VerticalLine(
                                  x: _x(points[picked]!),
                                  color: p.soft,
                                  strokeWidth: 1.5,
                                ),
                            ],
                          ),
                          lineBarsData: [
                            LineChartBarData(
                              spots: [
                                for (final x in points)
                                  x == null
                                      ? FlSpot.nullSpot
                                      : FlSpot(_x(x), x.value),
                              ],
                              color: line,
                              // Between a yes and a no there is nothing to
                              // join.
                              barWidth: m.isYesNo ? 0 : 2.5,
                              isStrokeCapRound: true,
                              isStrokeJoinRound: true,
                              dotData: FlDotData(
                                checkToShowDot: (s, _) => dots.contains(s.x),
                                getDotPainter: (_, _, _, i) =>
                                    FlDotCirclePainter(
                                      radius: i == picked ? 7 : 4.5,
                                      color: line,
                                      strokeWidth: 2,
                                      strokeColor: p.card,
                                    ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    // And so does half of the lowest one below it.
                    SizedBox(
                      height: MediaQuery.textScalerOf(context).scale(8) - 4,
                    ),
                    Stack(
                      children: [
                        // As high as one line, and as wide as the chart.
                        SizedBox(
                          width: double.infinity,
                          child: Text('', style: small),
                        ),
                        for (final mark in marks)
                          Padding(
                            padding: EdgeInsets.only(left: mark.left),
                            child: Text(
                              mark.text,
                              style: small,
                              maxLines: 1,
                              softWrap: false,
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  /// Days to name below the chart, and how far from its left side: months when
  /// it is long, else days a week apart, or each day of a week. Only as many as
  /// have room side by side.
  static List<({int day, String text, double left, double width})>
  _marksThatFit(
    Trend trend,
    double side,
    double width,
    int lastX,
    double Function(String) widthOf,
  ) {
    final days = trend.days;
    final (isLong, isWeek) = (days.length > 60, days.length <= 7);
    final format = DateFormat(
      isLong
          ? 'MMM'
          : isWeek
          ? 'EEE'
          : 'd MMM',
    );
    ({int day, String text, double left, double width}) mark(int i) {
      final text = format.format(days[i].day.date);
      final own = widthOf(text);
      final left = side + i / lastX * width - own / 2;
      return (
        day: i,
        text: text,
        left: left.clamp(0, max(0, side + width - own)).toDouble(),
        width: own,
      );
    }

    final all = [
      for (final (i, d) in days.indexed)
        if (isLong
            ? d.day.date.day == 1
            : isWeek || (days.length - 1 - i) % 7 == 0)
          mark(i),
    ];
    for (var every = 1; ; every++) {
      final some = [
        for (final (i, x) in all.indexed)
          if ((all.length - 1 - i) % every == 0) x,
      ];
      var fits = true;
      for (var i = 1; i < some.length; i++) {
        fits &= some[i - 1].left + some[i - 1].width + 4 <= some[i].left;
      }
      if (fits) return some;
    }
  }
}

/// A line of text about a chart, with [mark] as its key.
class ChartKey extends StatelessWidget {
  const ChartKey(this.text, {super.key, this.mark, this.isMain = false});
  final String text;
  final Widget? mark;

  /// Whether the text stands out from what is around it.
  final bool isMain;

  static const _width = 20.0;

  /// The dashed line of the average.
  static Widget dashes(Color colour) => Row(
    mainAxisAlignment: MainAxisAlignment.spaceBetween,
    children: [
      for (var i = 0; i < 2; i++)
        Container(width: 8, height: 1.5, color: colour),
    ],
  );

  /// The band of what is normal for you.
  static Widget band(Color colour) => Container(
    height: 12,
    decoration: BoxDecoration(
      color: colour,
      borderRadius: BorderRadius.circular(3),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final style = isMain
        ? text.titleMedium!.copyWith(fontSize: 16)
        : text.bodySmall!;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (mark != null) ...[
          SizedBox(
            width: _width,
            // As high as the first line of the text.
            height:
                MediaQuery.textScalerOf(context).scale(style.fontSize!) *
                style.height!,
            child: Center(child: mark),
          ),
          const SizedBox(width: 8),
        ],
        Expanded(child: Text(this.text, style: style)),
      ],
    );
  }
}
