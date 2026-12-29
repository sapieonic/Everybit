import 'package:material_ui/material_ui.dart';

import '../data/database.dart';
import '../domain/day.dart';
import '../domain/quick_items.dart';
import '../domain/summary.dart';
import '../domain/tracker_type.dart';
import '../domain/units.dart';
import 'common.dart';
import 'theme.dart';
import 'tracker_icon.dart';

/// One tracker's day as a block of its colour. It fills up towards a goal, and
/// its plus logs the usual amount.
class TrackerTile extends StatelessWidget {
  const TrackerTile(
    this.summary, {
    super.key,
    required this.day,
    required this.isToday,
    required this.onTap,
    this.last,
    this.usual,
    this.onUsual,
  });

  final DaySummary summary;
  final LocalDay day;
  final bool isToday;
  final VoidCallback onTap;

  /// For a reading such as your weight, the entry before today's. It shows with
  /// its date as long as today has none.
  final Entry? last;

  /// What the plus logs. There is no plus without it.
  final QuickItem? usual;
  final VoidCallback? onUsual;

  @override
  Widget build(BuildContext context) {
    final tracker = summary.tracker;
    final glyph = Glyph.ofTracker(tracker);
    final colours = Palette.of(context)[glyph.hue];
    final text = Theme.of(context).textTheme;
    final (big, small) = _value();
    final rating = tracker.type == TrackerType.rating ? summary.average : null;
    return Material(
      color: colours.block,
      borderRadius: BorderRadius.circular(24),
      clipBehavior: Clip.antiAlias,
      child: Stack(
        children: [
          if (tracker.goalKind == GoalKind.atLeast)
            Positioned.fill(
              child: FractionallySizedBox(
                alignment: Alignment.bottomCenter,
                heightFactor: (summary.total / tracker.goalValue!).clamp(0, 1),
                child: ColoredBox(color: colours.strong),
              ),
            ),
          MergeSemantics(
            child: Semantics(
              button: true,
              hint: 'Add an entry',
              child: InkWell(
                onTap: onTap,
                child: Container(
                  constraints: const BoxConstraints(minHeight: 124),
                  width: double.infinity,
                  padding: const EdgeInsets.fromLTRB(14, 13, 14, 12),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Icon(glyph.icon, size: 30, color: colours.on),
                          if (rating != null) _Dots(rating.round(), colours.on),
                        ],
                      ),
                      const SizedBox(height: 14),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            tracker.name,
                            maxLines: 3,
                            overflow: TextOverflow.ellipsis,
                            style: text.bodyLarge?.copyWith(
                              fontSize: 15,
                              letterSpacing: 0,
                              color: colours.on,
                            ),
                          ),
                          Text.rich(
                            TextSpan(
                              text: big,
                              style: text.titleLarge?.copyWith(
                                fontSize: small == null && big.length > 5
                                    ? 20
                                    : 24,
                                height: 1.2,
                                color: colours.on,
                              ),
                              children: [
                                if (small != null)
                                  TextSpan(
                                    text: ' $small',
                                    style: text.bodyLarge?.copyWith(
                                      fontSize: 15,
                                      letterSpacing: 0,
                                      color: colours.on,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          if (usual case final usual?)
            Positioned(
              top: 4,
              right: 4,
              child: IconButton(
                tooltip: 'Log ${usual.detail} of ${tracker.name}',
                onPressed: onUsual,
                icon: _Plus(colours),
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints.tightFor(
                  width: 48,
                  height: 48,
                ),
              ),
            ),
        ],
      ),
    );
  }

  /// "72.4 kg yesterday", in the two sizes of [_value].
  (String, String?)? get _before {
    final last = this.last;
    if (last == null) return null;
    final amount = formatAmount(last.number ?? 0, summary.tracker.unit);
    final (number, unit) = switch (amount.indexOf(' ')) {
      -1 => (amount, ''),
      final i => (amount.substring(0, i), '${amount.substring(i + 1)} '),
    };
    final on = switch (dayName(last.day, day)) {
      'Yesterday' => 'yesterday',
      'Today' => 'today',
      // Whole, on a line of its own when there is no room.
      final date => 'on $date'.replaceAll(' ', '\u00a0'),
    };
    return (number, '$unit$on');
  }

  (String, String?) _value() {
    if (summary.isEmpty) {
      return switch (summary.tracker.type) {
        _ when !isToday => ('Not logged', null),
        // You still weigh something on a day you didn't check.
        _ when showsLatest(summary.tracker) => _before ?? ('Tap to log', null),
        // With a goal, "0 of 2 L" says more.
        TrackerType.amount when summary.tracker.goalKind != null =>
          summary.value,
        TrackerType.amount => ('0', unitFor(0, summary.tracker.unit ?? '')),
        _ => ('Tap to log', null),
      };
    }
    final (big, small) = summary.value;
    if (summary.tracker.type == TrackerType.rating && summary.count > 1) {
      return (big, '$small on average');
    }
    if ((summary.overBy ?? 0) > 0) {
      final over = formatAmount(summary.overBy!, summary.tracker.unit);
      return (big, '$small, $over over');
    }
    return (big, summary.stillToGo == 0 ? '$small, goal met' : small);
  }
}

class _Plus extends StatelessWidget {
  const _Plus(this.colours);
  final HueColours colours;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      width: 38,
      height: 38,
      decoration: BoxDecoration(
        color: dark ? colours.on : Palette.of(context).card,
        shape: BoxShape.circle,
      ),
      child: Icon(
        Icons.add_rounded,
        size: 24,
        color: dark ? colours.block : colours.on,
      ),
    );
  }
}

/// A rating as five dots. The number is always written below them.
class _Dots extends StatelessWidget {
  const _Dots(this.full, this.colour);
  final int full;
  final Color colour;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    spacing: 4,
    children: [
      for (var i = 1; i <= 5; i++)
        Container(
          width: 13,
          height: 13,
          decoration: BoxDecoration(
            color: i <= full ? colour : null,
            shape: BoxShape.circle,
            border: Border.all(color: colour, width: 2),
          ),
        ),
    ],
  );
}
