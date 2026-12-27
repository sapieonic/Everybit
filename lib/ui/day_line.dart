import 'package:material_ui/material_ui.dart';

import '../data/database.dart';
import '../domain/daily.dart';
import '../domain/day.dart';
import '../domain/day_readings.dart';
import '../domain/summary.dart';
import 'common.dart';
import 'theme.dart';

/// The day on one line, from 04:00 to 04:00: what your Fitbit measured on top,
/// and below it a dot for each entry, one row per tracker.
///
/// Heart rate and steps have a row each. In one row they would need two scales,
/// and any likeness between the two shapes would be made up.
class DayLine extends StatelessWidget {
  const DayLine({super.key, required this.summaries, this.readings});
  final List<DaySummary> summaries;
  final DayReadings? readings;

  static const _rowHeight = 24.0;
  static const _nameWidth = 84.0;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final hot = Theme.of(context).colorScheme.primary;
    final colours = [p[Hue.iris].deep, hot, p[Hue.honey].deep];
    final rows = summaries.where((s) => !s.isEmpty).toList();
    final r = readings;
    final measured = r != null && !r.isEmpty;
    if (rows.isEmpty && !measured) return const SizedBox();
    final small = Theme.of(context).textTheme.bodySmall!;
    final scaler = MediaQuery.textScalerOf(context);

    Widget lane(String name, String? below, double height, CustomPainter q) =>
        Row(
          children: [
            SizedBox(
              width: _nameWidth,
              child: Padding(
                padding: const EdgeInsets.only(right: 6),
                // Every name must fit, however large the text is.
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (final line in [name, ?below])
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(line, style: small),
                      ),
                  ],
                ),
              ),
            ),
            Expanded(
              child: CustomPaint(size: Size.fromHeight(height), painter: q),
            ),
          ],
        );
    // Room above the marks for the one number written there.
    final label = scaler.scale(small.fontSize!) * 1.4;

    return Semantics(
      label: _spoken(context, rows, measured ? r : null),
      excludeSemantics: true,
      child: Column(
        children: [
          if (measured) ...[
            if (r.asleep.isNotEmpty)
              lane(
                'Asleep',
                null,
                _rowHeight,
                _Sleep(r.asleep, p[Hue.iris].deep),
              ),
            if (r.latestHeart case final latest?)
              lane(
                'Heart rate',
                '${r.lowest!.round()}–${r.highest!.round()} bpm',
                44 + label,
                _Heart(
                  r,
                  hot,
                  p[Hue.iris].deep,
                  Theme.of(context).colorScheme.surface,
                  label,
                  _text('${latest.bpm.round()} bpm', small, scaler),
                ),
              ),
            if (_busiest(r) case final h?)
              lane(
                'Steps',
                'by hour',
                32 + label,
                _Steps(
                  r,
                  h,
                  p[Hue.honey].deep,
                  p[Hue.iris].deep,
                  p.line,
                  label,
                  _text(formatNumber(_whole(r.stepsByHour[h]!)), small, scaler),
                ),
              ),
            const SizedBox(height: 4),
          ],
          for (final (i, s) in rows.indexed)
            Row(
              children: [
                SizedBox(
                  width: _nameWidth,
                  child: Text(
                    s.tracker.name,
                    style: small,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                Expanded(
                  child: CustomPaint(
                    size: const Size.fromHeight(_rowHeight),
                    painter: _Dots(
                      [for (final e in s.entries) minuteOfDay(e) / _day],
                      colours[i % colours.length],
                      p.line,
                    ),
                  ),
                ),
              ],
            ),
          const SizedBox(height: 2),
          Row(
            children: [
              const SizedBox(width: _nameWidth),
              for (final h in const [4, 10, 16, 22])
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: Text(formatHour(context, h), style: small),
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }

  static TextPainter _text(String s, TextStyle style, TextScaler scaler) =>
      TextPainter(
        text: TextSpan(text: s, style: style),
        textDirection: TextDirection.ltr,
        textScaler: scaler,
      )..layout();

  static double _whole(double v) => v.roundToDouble();

  /// The hour with the most steps, or null without any steps.
  static int? _busiest(DayReadings r) {
    int? best;
    for (final (h, s) in r.stepsByHour.indexed) {
      if (s != null && s >= 1 && (best == null || s > r.stepsByHour[best]!)) {
        best = h;
      }
    }
    return best;
  }

  static String _spoken(
    BuildContext context,
    List<DaySummary> rows,
    DayReadings? r,
  ) {
    String clock(double minute) => formatTime(
      context,
      DateTime.utc(2000, 1, 1, dayStartHour, minute.floor()),
    );
    final h = r == null ? null : _busiest(r);
    return [
      if (r != null && r.asleep.isNotEmpty)
        'Asleep ${r.asleep.map((s) => '${clock(s.from)} to ${clock(s.to)}').join(', ')}',
      if (r?.latestHeart case final latest?)
        'Heart rate from ${r!.lowest!.round()} to ${r.highest!.round()} bpm, '
            'latest ${latest.bpm.round()} at ${clock(latest.minute)}',
      if (h != null)
        'Most steps in one hour: '
            '${formatNumber(_whole(r!.stepsByHour[h]!))} from ${clock(h * 60)}',
      if (rows.isNotEmpty)
        'Times logged. ${rows.map((s) => '${s.tracker.name}: '
            '${s.entries.map((e) => formatTime(context, wallOf(e))).join(', ')}').join('. ')}',
    ].join('. ');
  }
}

Moment momentOf(Entry e) => Moment(e.at, Duration(minutes: e.offsetMinutes));
DateTime wallOf(Entry e) => momentOf(e).wall;

const _day = 24 * 60;
const _radius = 5.5;

/// Every row puts the same time at the same place.
double _x(double fraction, Size size) =>
    _radius + fraction * (size.width - 2 * _radius);

class _Dots extends CustomPainter {
  _Dots(this.at, this.dot, this.line);
  final List<double> at;
  final Color dot;
  final Color line;

  @override
  void paint(Canvas canvas, Size size) {
    final y = size.height / 2;
    canvas.drawLine(
      Offset(0, y),
      Offset(size.width, y),
      Paint()
        ..color = line
        ..strokeWidth = 1.5,
    );
    final paint = Paint()..color = dot;
    for (final f in at) {
      canvas.drawCircle(Offset(_x(f, size), y), _radius, paint);
    }
  }

  @override
  bool shouldRepaint(_Dots old) =>
      old.dot != dot || old.line != line || old.at.toString() != at.toString();
}

class _Sleep extends CustomPainter {
  _Sleep(this.asleep, this.colour);
  final List<({double from, double to})> asleep;
  final Color colour;

  @override
  void paint(Canvas canvas, Size size) {
    for (final s in asleep) {
      canvas.drawRRect(
        RRect.fromLTRBR(
          _x(s.from / _day, size),
          size.height / 2 - 5,
          _x(s.to / _day, size),
          size.height / 2 + 5,
          const Radius.circular(4),
        ),
        Paint()..color = colour,
      );
    }
  }

  @override
  bool shouldRepaint(_Sleep old) =>
      old.asleep != asleep || old.colour != colour;
}

/// Carries the time asleep on behind the rows below it, very lightly.
void _paintNight(Canvas canvas, Size size, DayReadings r, Color colour) {
  final wash = Paint()..color = colour.withValues(alpha: .12);
  for (final s in r.asleep) {
    canvas.drawRect(
      Rect.fromLTRB(
        _x(s.from / _day, size),
        0,
        _x(s.to / _day, size),
        size.height,
      ),
      wash,
    );
  }
}

/// Writes [text] centred on [x], but never past the sides.
void _paintLabel(Canvas canvas, Size size, TextPainter text, double x) {
  final most = size.width - text.width;
  text.paint(
    canvas,
    Offset(most <= 0 ? 0 : (x - text.width / 2).clamp(0, most), 0),
  );
}

class _Heart extends CustomPainter {
  _Heart(
    this.r,
    this.line,
    this.night,
    this.surface,
    this.labelHeight,
    this.label,
  );
  final DayReadings r;
  final Color line;
  final Color night;
  final Color surface;
  final double labelHeight;
  final TextPainter label;

  @override
  void paint(Canvas canvas, Size size) {
    _paintNight(canvas, size, r, night);
    final (low, high) = (r.lowest!, r.highest!);
    final (top, bottom) = (labelHeight + 5, size.height - 6);
    double y(double bpm) => high - low < 1
        ? (top + bottom) / 2
        : bottom - (bpm - low) / (high - low) * (bottom - top);
    final stroke = Paint()
      ..color = line
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2
      ..strokeJoin = StrokeJoin.round
      ..strokeCap = StrokeCap.round;
    for (final piece in r.heart) {
      final path = Path();
      for (final (i, p) in piece.indexed) {
        final (px, py) = (_x(p.minute / _day, size), y(p.bpm));
        i == 0 ? path.moveTo(px, py) : path.lineTo(px, py);
      }
      // A piece with a single point has no length, so it needs a dot.
      if (piece.length == 1) {
        final p = piece.single;
        canvas.drawCircle(
          Offset(_x(p.minute / _day, size), y(p.bpm)),
          1.5,
          Paint()..color = line,
        );
      }
      canvas.drawPath(path, stroke);
    }
    final last = r.latestHeart!;
    final at = Offset(_x(last.minute / _day, size), y(last.bpm));
    canvas.drawCircle(at, 6, Paint()..color = surface);
    canvas.drawCircle(at, 4, Paint()..color = line);
    _paintLabel(canvas, size, label, at.dx);
  }

  @override
  bool shouldRepaint(_Heart old) =>
      old.r != r || old.line != line || old.labelHeight != labelHeight;
}

class _Steps extends CustomPainter {
  _Steps(
    this.r,
    this.busiest,
    this.bar,
    this.night,
    this.axis,
    this.labelHeight,
    this.label,
  );
  final DayReadings r;
  final int busiest;
  final Color bar;
  final Color night;
  final Color axis;
  final double labelHeight;
  final TextPainter label;

  @override
  void paint(Canvas canvas, Size size) {
    _paintNight(canvas, size, r, night);
    final bottom = size.height - 1;
    final most = r.stepsByHour[busiest]!;
    final paint = Paint()..color = bar;
    for (final (h, steps) in r.stepsByHour.indexed) {
      if (steps == null || steps < 1) continue;
      final height = steps / most * (bottom - labelHeight - 2);
      canvas.drawRRect(
        RRect.fromLTRBAndCorners(
          _x(h / 24, size) + 1,
          bottom - (height < 1.5 ? 1.5 : height),
          _x((h + 1) / 24, size) - 1,
          bottom,
          topLeft: const Radius.circular(2),
          topRight: const Radius.circular(2),
        ),
        paint,
      );
    }
    canvas.drawLine(
      Offset(0, bottom),
      Offset(size.width, bottom),
      Paint()
        ..color = axis
        ..strokeWidth = 1.5,
    );
    _paintLabel(canvas, size, label, _x((busiest + .5) / 24, size));
  }

  @override
  bool shouldRepaint(_Steps old) =>
      old.r != r || old.bar != bar || old.labelHeight != labelHeight;
}
