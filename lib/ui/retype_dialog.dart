import 'package:drift/drift.dart' show Value;
import 'package:material_ui/material_ui.dart';

import '../data/database.dart';
import '../domain/quick_items.dart';
import '../domain/retype.dart';
import '../domain/summary.dart';
import '../domain/tracker_type.dart';
import '../domain/units.dart';
import 'common.dart';

/// What happens to the values a tracker already has. [factor] is what to multiply
/// amounts by, and 1 keeps the numbers. With [startNew], they stay with the old
/// tracker, and a new one takes its place.
typedef ValueChange = ({double factor, bool startNew});
const ValueChange _keep = (factor: 1, startNew: false);

/// Asks about those values when a tracker gets another type or unit. Returns
/// null to leave everything as it is.
Future<ValueChange?> askAboutValues(
  BuildContext context, {
  required Tracker old,
  required TrackerType type,
  required String? unit,
  required List<Entry> entries,
  required List<Usual> usuals,
}) async {
  if (entries.isEmpty && usuals.isEmpty) {
    // Only the usual amount and the goal are left, and the form shows those.
    return type == TrackerType.amount && type == old.type
        ? (factor: knownFactor(old.unit, unit) ?? 1, startNew: false)
        : _keep;
  }
  final next = old.copyWith(type: type, unit: Value(unit));
  if (type != old.type) {
    return showDialog<ValueChange>(
      context: context,
      builder: (_) => _TypeDialog(old, next, entries, usuals),
    );
  }
  // Giving "1" a unit, or spelling it another way, changes no meaning.
  // A "1" that was saved as the unit by mistake said nothing either.
  final before = old.unit ?? '';
  if (before.isEmpty || isOnlyNumber(before) || sameUnit(before, unit)) {
    return _keep;
  }
  final example = entries.firstOrNull?.number ?? usuals.first.number!;
  // "250 ml" turned into "250" could be anything afterwards.
  if ((unit ?? '').isEmpty) {
    return showDialog<ValueChange>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: Text('Remove the unit?'),
        content: Text(
          'You already have ${_howMany(entries, usuals)}. '
          '${formatAmount(example, old.unit)} becomes ${plainNumber(example)}, '
          'without saying of what.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, _keep),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
  }
  return showDialog<ValueChange>(
    context: context,
    builder: (_) => _UnitDialog(old, next, entries, usuals, example),
  );
}

String _howMany(List<Entry> entries, List<Usual> usuals) => [
  if (entries.isNotEmpty) counted(entries.length, 'entry', 'entries'),
  if (usuals.isNotEmpty) counted(usuals.length, 'usual', 'usuals'),
].join(' and ');

/// What no other type has room for: "Its goal (at most 3 cups) and its usual
/// amount (1 cup) go." Null when there is neither.
String? _leftBehind(Tracker old) {
  if (old.type != TrackerType.amount) return null;
  final parts = [
    if (old.goalKind case final kind?)
      'goal (${kind.label.toLowerCase()} '
          '${formatAmount(old.goalValue!, old.unit)})',
    if (old.usualAmount case final usual?)
      'usual amount (${formatAmount(usual, old.unit)})',
  ];
  return parts.isEmpty
      ? null
      : 'Its ${parts.join(' and its ')} ${parts.length == 1 ? 'goes' : 'go'}.';
}

class _TypeDialog extends StatelessWidget {
  const _TypeDialog(this.old, this.next, this.entries, this.usuals);
  final Tracker old;
  final Tracker next;
  final List<Entry> entries;
  final List<Usual> usuals;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final to = next.type.label.toLowerCase();
    final leftBehind = _leftBehind(old);
    final stuck = <String>[];
    final examples = <String, String>{};
    for (final e in entries) {
      final before = shortValue(old, e.number, e.words);
      final v = carryOver(old, next, (
        number: e.number,
        words: e.words,
        note: null,
      ));
      if (v == null) {
        stuck.add(before);
      } else if (examples.length < 3) {
        final after = shortValue(next, v.number, v.words);
        examples[before] = v.note == null
            ? after
            : '$after, with the note “${shorten(v.note!)}”';
      }
    }
    if (stuck.isNotEmpty) {
      return AlertDialog(
        scrollable: true,
        title: Text('Start a new ${next.name}?'),
        content: Text(
          '${counted(stuck.length, 'entry', 'entries')} can’t be changed to '
          '$to, such as “${stuck.first}”.\n\n'
          'So the ${old.name} you have now is deleted, and a new one takes its '
          'place. What you logged stays in your history as it is.'
          '${leftBehind == null ? '' : ' $leftBehind'}',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () =>
                Navigator.pop(context, (factor: 1.0, startNew: true)),
            child: const Text('Start new'),
          ),
        ],
      );
    }
    final gone = <String>[], cut = <String>[];
    for (final u in usuals) {
      final v = carryOver(old, next, (
        number: u.number,
        words: u.words,
        note: null,
      ));
      if (v == null) {
        gone.add(u.label);
      } else if (v.note != null) {
        cut.add(u.label);
      }
    }
    return AlertDialog(
      scrollable: true,
      title: Text('Change this to $to?'),
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (entries.isNotEmpty) ...[
            Text(
              'Nothing you logged is lost. '
              '${counted(entries.length, 'entry changes', 'entries change')} '
              'like this:',
            ),
            const SizedBox(height: 12),
            for (final MapEntry(:key, :value) in examples.entries)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(
                  '“$key” becomes $value',
                  style: text.titleMedium?.copyWith(fontSize: 16),
                ),
              ),
          ],
          if (gone.isNotEmpty)
            Text(
              '${gone.length == 1 ? 'This usual doesn’t' : 'These usuals don’t'}'
              ' fit any more and will go: ${gone.join(', ')}.',
            ),
          // A usual has no note where the rest could go.
          if (cut.isNotEmpty)
            Text(
              '${cut.length == 1 ? 'This usual keeps' : 'These usuals keep'}'
              ' only the new value, and the rest of ${cut.length == 1 ? 'it' : 'them'}'
              ' goes: ${cut.join(', ')}.',
            ),
          if (gone.isEmpty && cut.isEmpty && entries.isEmpty)
            Text(
              'The ${usuals.length == 1 ? 'usual changes' : 'usuals change'} '
              'along with it.',
            ),
          if (leftBehind != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(leftBehind),
            ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, _keep),
          child: const Text('Change'),
        ),
      ],
    );
  }
}

class _UnitDialog extends StatefulWidget {
  const _UnitDialog(
    this.old,
    this.next,
    this.entries,
    this.usuals,
    this.example,
  );
  final Tracker old;
  final Tracker next;
  final List<Entry> entries;
  final List<Usual> usuals;

  /// One of their amounts, to show what happens.
  final double example;

  @override
  State<_UnitDialog> createState() => _UnitDialogState();
}

class _UnitDialogState extends State<_UnitDialog> {
  final _many = TextEditingController();
  late final _known = knownFactor(widget.old.unit, widget.next.unit);

  // "1 cup is 150 ml" reads better than "1 ml is 0.0067 cup".
  late final _askNew = isSmallUnit(widget.old.unit);
  late bool _convert = _known != null;
  bool _wrong = false;

  @override
  void dispose() {
    _many.dispose();
    super.dispose();
  }

  double? get _factor {
    if (!_convert) return 1;
    if (_known != null) return _known;
    // 1 lb is 0.4536 kg, and two decimals would change every amount.
    final many = parseNumber(_many.text, decimals: 9);
    if (many == null || many == 0) return null;
    return _askNew ? 1 / many : many;
  }

  /// What an amount becomes, or null when that can't be saved.
  double? _moved(double? amount, double factor) => carryOver(
    widget.old,
    widget.next,
    (number: amount, words: null, note: null),
    factor: factor,
  )?.number;

  /// "250 ml becomes 1 cup".
  String? _shown(double factor) {
    final after = _moved(widget.example, factor);
    return after == null
        ? null
        : '${formatAmount(widget.example, widget.old.unit)} becomes '
              '${formatAmount(after, widget.next.unit)}';
  }

  void _done() {
    final factor = _factor;
    final values = [
      for (final e in widget.entries) e.number,
      for (final u in widget.usuals) u.number,
    ];
    if (factor == null || values.any((n) => _moved(n, factor) == null)) {
      return setState(() => _wrong = true);
    }
    Navigator.pop(context, (factor: factor, startNew: false));
  }

  @override
  Widget build(BuildContext context) {
    final (from, to) = (widget.old.unit!, widget.next.unit!);
    final (one, other) = _askNew ? (to, from) : (from, to);
    final factor = _convert ? _factor : null;
    return AlertDialog(
      scrollable: true,
      title: Text('From ${unitFor(2, from)} to ${unitFor(2, to)}'),
      content: RadioGroup<bool>(
        groupValue: _convert,
        onChanged: (v) => setState(() => _convert = v!),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              'You already have ${_howMany(widget.entries, widget.usuals)}. '
              'What should happen to the numbers?',
            ),
            const SizedBox(height: 8),
            RadioListTile(
              contentPadding: EdgeInsets.zero,
              value: false,
              title: const Text('Keep the numbers'),
              subtitle: Text('${_shown(1)}. Only the unit was wrong.'),
            ),
            RadioListTile(
              contentPadding: EdgeInsets.zero,
              value: true,
              title: const Text('Convert them'),
              subtitle: Text(switch (factor == null ? null : _shown(factor)) {
                final s? => s,
                null => 'Turn the amounts into ${unitFor(2, to)}',
              }),
            ),
            if (_wrong && _known != null)
              Semantics(
                liveRegion: true,
                child: const Text(
                  'Some amounts are too large or too small for that.',
                ),
              ),
            if (_convert && _known == null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: TextField(
                  controller: _many,
                  autofocus: true,
                  keyboardType: decimalPad,
                  onChanged: (_) => setState(() => _wrong = false),
                  onSubmitted: (_) => _done(),
                  decoration: InputDecoration(
                    // "250 ml" has a number of its own.
                    labelText:
                        '${splitUnit(one) == null ? '1 $one' : one} is how '
                        'many $other?',
                    suffixText: other,
                    errorText: _wrong ? 'Enter a number such as 150' : null,
                  ),
                ),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(onPressed: _done, child: const Text('Save')),
      ],
    );
  }
}
