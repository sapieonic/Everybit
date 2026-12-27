import 'package:drift/drift.dart' show Value;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../data/database.dart';
import '../domain/quick_items.dart' show shorten;
import '../domain/retype.dart';
import '../domain/summary.dart';
import '../domain/tracker_type.dart';

/// Asks what should happen to the values a tracker already has when it gets
/// another type or unit. Returns what to multiply amounts by, where 1 keeps
/// the numbers, or null to leave everything as it is.
Future<double?> askAboutValues(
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
        ? knownFactor(old.unit, unit) ?? 1
        : 1;
  }
  final next = old.copyWith(type: type, unit: Value(unit));
  if (type != old.type) {
    return showDialog<double>(
      context: context,
      builder: (_) => _TypeDialog(old, next, entries, usuals),
    );
  }
  // Giving "1" a unit, or spelling it another way, changes no meaning.
  if ((old.unit ?? '').isEmpty || sameUnit(old.unit, unit)) return 1;
  // "250 ml" turned into "250" could be anything afterwards.
  if ((unit ?? '').isEmpty) {
    final one = entries.firstOrNull?.number ?? usuals.first.number!;
    return showDialog<double>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Remove the unit?'),
        content: Text(
          'You already have ${_howMany(entries, usuals)}. '
          '${formatAmount(one, old.unit)} becomes ${plainNumber(one)}, without '
          'saying of what.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, 1.0),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
  }
  return showDialog<double>(
    context: context,
    builder: (_) => _UnitDialog(old, next, entries, usuals),
  );
}

String _count(int n, String one, String many) => n == 1 ? '1 $one' : '$n $many';

String _howMany(List<Entry> entries, List<Usual> usuals) => [
  if (entries.isNotEmpty) _count(entries.length, 'entry', 'entries'),
  if (usuals.isNotEmpty) _count(usuals.length, 'usual', 'usuals'),
].join(' and ');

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
    final stuck = <String>[];
    final examples = <String, String>{};
    for (final e in entries) {
      final before = shorten(formatValue(old, e.number, e.words));
      final v = carryOver(old, next.type, (
        number: e.number,
        words: e.words,
        note: null,
      ), unit: next.unit);
      if (v == null) {
        stuck.add(before);
      } else if (examples.length < 3) {
        final after = shorten(formatValue(next, v.number, v.words));
        examples[before] = v.note == null
            ? after
            : '$after, with the note “${shorten(v.note!)}”';
      }
    }
    if (stuck.isNotEmpty) {
      return AlertDialog(
        scrollable: true,
        title: Text('Can’t change this to $to'),
        content: Text(
          '${_count(stuck.length, 'entry', 'entries')} can’t be said that '
          'way, such as “${stuck.first}”.\n\n'
          'Change or delete ${stuck.length == 1 ? 'it' : 'them'} first, or '
          'hide this tracker and start a new one.',
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('OK'),
          ),
        ],
      );
    }
    final gone = <String>[], cut = <String>[];
    for (final u in usuals) {
      final v = carryOver(old, next.type, (
        number: u.number,
        words: u.words,
        note: null,
      ), unit: next.unit);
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
              '${_count(entries.length, 'entry changes', 'entries change')} '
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
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, 1.0),
          child: const Text('Change'),
        ),
      ],
    );
  }
}

class _UnitDialog extends StatefulWidget {
  const _UnitDialog(this.old, this.next, this.entries, this.usuals);
  final Tracker old;
  final Tracker next;
  final List<Entry> entries;
  final List<Usual> usuals;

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

  late final double _example =
      widget.entries.firstOrNull?.number ??
      widget.usuals.firstOrNull?.number ??
      1;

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

  /// "250 ml becomes 1 cup", or null when the result can't be saved.
  String? _shown(double factor) {
    final before = formatAmount(_example, widget.old.unit);
    final v = carryOver(widget.old, TrackerType.amount, (
      number: _example,
      words: null,
      note: null,
    ), factor: factor);
    return v == null
        ? null
        : '$before becomes ${formatAmount(v.number!, widget.next.unit)}';
  }

  void _done() {
    final factor = _factor;
    final values = [
      for (final e in widget.entries) e.number,
      for (final u in widget.usuals) u.number,
    ];
    final fits =
        factor != null &&
        values.every(
          (n) =>
              carryOver(widget.old, TrackerType.amount, (
                number: n,
                words: null,
                note: null,
              ), factor: factor) !=
              null,
        );
    if (!fits) return setState(() => _wrong = true);
    Navigator.pop(context, factor);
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
              const Text('Some amounts are too large or too small for that.'),
            if (_convert && _known == null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: TextField(
                  controller: _many,
                  autofocus: true,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  inputFormatters: [
                    FilteringTextInputFormatter.allow(RegExp('[0-9.,]')),
                  ],
                  onChanged: (_) => setState(() => _wrong = false),
                  onSubmitted: (_) => _done(),
                  decoration: InputDecoration(
                    labelText: '1 $one is how many $other?',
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
