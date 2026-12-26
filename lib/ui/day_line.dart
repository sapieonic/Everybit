import 'package:material_ui/material_ui.dart';

import '../data/database.dart';
import '../domain/day.dart';
import '../domain/summary.dart';
import 'common.dart';
import 'theme.dart';

/// A dot for each entry, on one line per tracker, from 04:00 to 04:00.
class DayLine extends StatelessWidget {
  const DayLine({super.key, required this.summaries});
  final List<DaySummary> summaries;

  static const _rowHeight = 24.0;
  static const _nameWidth = 84.0;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final colours = [
      p.violet,
      Theme.of(context).colorScheme.primary,
      p.apricot,
    ];
    final rows = summaries.where((s) => !s.isEmpty).toList();
    if (rows.isEmpty) return const SizedBox();
    final small = Theme.of(context).textTheme.bodySmall;
    return Semantics(
      label:
          'Times logged. ${rows.map((s) => '${s.tracker.name}: '
              '${s.entries.map((e) => formatTime(context, wallOf(e))).join(', ')}').join('. ')}',
      excludeSemantics: true,
      child: Column(
        children: [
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
                      [for (final e in s.entries) _fraction(e)],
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

  static double _fraction(Entry e) {
    final w = wallOf(e);
    return ((w.hour - dayStartHour) % 24 + w.minute / 60) / 24;
  }
}

Moment momentOf(Entry e) => Moment(e.at, Duration(minutes: e.offsetMinutes));
DateTime wallOf(Entry e) => momentOf(e).wall;

class _Dots extends CustomPainter {
  _Dots(this.at, this.dot, this.line);
  final List<double> at;
  final Color dot;
  final Color line;

  @override
  void paint(Canvas canvas, Size size) {
    const r = 5.5;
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
      canvas.drawCircle(Offset(r + f * (size.width - 2 * r), y), r, paint);
    }
  }

  @override
  bool shouldRepaint(_Dots old) =>
      old.dot != dot || old.line != line || old.at.toString() != at.toString();
}
