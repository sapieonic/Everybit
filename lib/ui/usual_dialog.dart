import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../data/database.dart';
import '../data/repository.dart';
import '../domain/quick_items.dart';
import '../domain/summary.dart';
import '../domain/tracker_type.dart';
import '../domain/typed_amount.dart';
import 'common.dart';
import 'form_errors.dart';
import 'providers.dart';

/// Changes a usual, or makes one when [usual] is null.
Future<void> editUsual(BuildContext context, Tracker tracker, [Usual? usual]) =>
    showDialog(
      context: context,
      // A tap beside it would throw away what you typed.
      barrierDismissible: false,
      builder: (_) => _UsualDialog(tracker, usual),
    );

class _UsualDialog extends ConsumerStatefulWidget {
  const _UsualDialog(this.tracker, this.old);
  final Tracker tracker;
  final Usual? old;

  @override
  ConsumerState<_UsualDialog> createState() => _UsualDialogState();
}

class _UsualDialogState extends ConsumerState<_UsualDialog> {
  Tracker get _tracker => widget.tracker;
  Usual? get _old => widget.old;
  TrackerType get _type => _tracker.type;

  late final _name = TextEditingController(text: _old?.label);
  late final _value = TextEditingController(
    text: switch (_old) {
      null => '',
      final u when _type == TrackerType.amount => plainNumber(u.number!),
      final u => u.words ?? '',
    },
  );
  late final _tags = TextEditingController(text: _old?.tags.join(', '));

  /// Yes/no or rating.
  late double? _choice = _old?.number;
  final _errors = FormErrors();
  bool _busy = false;

  @override
  void dispose() {
    for (final c in [_name, _value, _tags]) {
      c.dispose();
    }
    _errors.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    // A second tap can come before the button shows it is busy.
    if (_busy) return;
    final messenger = ScaffoldMessenger.of(context);
    final repo = ref.read(repositoryProvider);
    final (t, old) = (_tracker, _old);
    setState(() => _busy = true);
    final saved = await _errors.trySaving(messenger, () async {
      final number = switch (_type) {
        TrackerType.words => null,
        TrackerType.amount =>
          parseNumber(_value.text, was: old?.number) ??
              (throw InvalidValue(
                amountProblem(_value.text),
                field: InputField.value,
              )),
        _ => _choice,
      };
      final words = _type == TrackerType.words ? _value.text : null;
      checkValue(_type, number, words);
      final typed = _name.text.trim();
      // One without a name of its own is called after its value, now too.
      final unnamed =
          typed.isEmpty ||
          old != null && typed == old.label && isNamedAfterValue(t, old);
      final name = unnamed ? shortValue(t, number, words) : typed;
      final tags = _tags.text.split(',');
      if (old != null) {
        final undo = await repo.editUsual(
          old,
          t,
          label: name,
          number: number,
          words: words,
          tags: tags,
        );
        return (name: name, undo: undo);
      }
      final made = await repo.addUsual(
        t,
        label: name,
        number: number,
        words: words,
        tags: tags,
      );
      if (made == null) {
        throw InvalidValue(
          'You already have a usual like this.',
          field: InputField.usualName,
        );
      }
      return (name: name, undo: Undoable(() => repo.deleteUsual(made)));
    });
    if (!mounted) return;
    setState(() => _busy = false);
    if (saved == null) return;
    Navigator.pop(context);
    showMessage(
      messenger,
      '${saved.name} ${old == null ? 'added to usuals' : 'saved'}',
      undo: saved.undo,
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _errors,
    builder: (context, _) => AlertDialog(
      scrollable: true,
      title: Text(_old == null ? 'New usual' : 'Edit usual'),
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        spacing: 16,
        children: [
          // Or the label above the first field is cut off.
          const SizedBox(),
          TextField(
            key: _errors.keyOf(InputField.usualName),
            focusNode: _errors.focusOf(InputField.usualName),
            controller: _name,
            textCapitalization: TextCapitalization.sentences,
            onChanged: (_) => _errors.clear(InputField.usualName),
            decoration: InputDecoration(
              labelText: 'Name',
              helperText: _old == null ? 'Or leave it empty' : null,
              helperMaxLines: 2,
              hintText: _type == TrackerType.words ? 'Breakfast' : null,
              errorText: _errors[InputField.usualName],
              errorMaxLines: 8,
            ),
          ),
          KeyedSubtree(
            key: _errors.keyOf(InputField.value),
            child: _valueField(),
          ),
          if (_type == TrackerType.words || (_old?.tags.isNotEmpty ?? false))
            TextField(
              controller: _tags,
              decoration: const InputDecoration(
                labelText: 'Tags',
                hintText: 'late, travel',
                helperText: 'Separate tags with commas',
                helperMaxLines: 4,
              ),
            ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _busy ? null : _save,
          child: const Text('Save'),
        ),
      ],
    ),
  );

  Widget _valueField() {
    final error = _errors[InputField.value];
    if (_type == TrackerType.amount || _type == TrackerType.words) {
      final amount = _type == TrackerType.amount;
      return TextField(
        controller: _value,
        focusNode: _errors.focusOf(InputField.value),
        keyboardType: amount ? decimalPad : null,
        minLines: amount ? null : 1,
        maxLines: amount ? 1 : 4,
        textCapitalization: TextCapitalization.sentences,
        onChanged: (_) => _errors.clear(InputField.value),
        decoration: InputDecoration(
          label: FittedTitle(amount ? 'Amount' : 'What was it?'),
          suffixText: _tracker.unit,
          errorText: error,
          errorMaxLines: 8,
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final (value, label)
                in _type == TrackerType.yesNo
                    ? const [(1, 'Yes'), (0, 'No')]
                    : [for (var i = 1; i <= 5; i++) (i, '$i')])
              ChoiceChip(
                label: Text(label),
                selected: _choice == value,
                onSelected: (_) {
                  setState(() => _choice = value.toDouble());
                  _errors.clear(InputField.value);
                },
              ),
          ],
        ),
        ErrorLine(error),
      ],
    );
  }
}
