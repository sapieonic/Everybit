import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../domain/energy.dart';
import '../domain/summary.dart';
import 'common.dart';
import 'energy_providers.dart';
import 'insight_providers.dart';
import 'providers.dart';

/// Your height and so on, for an estimate of what you burn.
class BodyScreen extends ConsumerStatefulWidget {
  const BodyScreen({super.key});

  @override
  ConsumerState<BodyScreen> createState() => _BodyScreenState();
}

enum _Field { height, weight, year }

class _BodyScreenState extends ConsumerState<BodyScreen> {
  final _texts = {for (final f in _Field.values) f: TextEditingController()};
  final _focus = {for (final f in _Field.values) f: FocusNode()};
  final _wrong = <_Field, String>{};
  Sex _sex = Sex.unsaid;

  /// What was saved before. Null while loading.
  BodyFacts? _old;
  bool _busy = false;

  String _text(_Field f) => _texts[f]!.text.trim();

  static Map<_Field, String> _written(BodyFacts b) => {
    _Field.height: b.heightCm == null ? '' : plainNumber(b.heightCm!),
    _Field.weight: b.weightKg == null ? '' : plainNumber(b.weightKg!),
    _Field.year: '${b.birthYear ?? ''}',
  };

  bool get _changed {
    final old = _old;
    if (old == null) return false;
    return _sex != old.sex ||
        _written(old).entries.any((e) => _text(e.key) != e.value);
  }

  void _fill(BodyFacts b) {
    _old = b;
    _sex = b.sex;
    _written(b).forEach((f, text) => _texts[f]!.text = text);
  }

  @override
  void dispose() {
    for (final c in _texts.values) {
      c.dispose();
    }
    for (final f in _focus.values) {
      f.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    if (_busy) return;
    _wrong.clear();
    // Empty is fine: then there is no estimate.
    double? read(_Field f, double lowest, double highest, String problem) {
      if (_text(f).isEmpty) return null;
      final v = parseNumber(_text(f), decimals: f == _Field.year ? 0 : 1);
      if (v == null || v < lowest || v > highest) _wrong[f] = problem;
      return v;
    }

    final year = ref.read(todayProvider).date.year;
    final facts = BodyFacts(
      heightCm: read(
        _Field.height,
        BodyFacts.lowestHeight,
        BodyFacts.highestHeight,
        'Enter your height in centimetres, such as 170.',
      ),
      weightKg: read(
        _Field.weight,
        BodyFacts.lowestWeight,
        BodyFacts.highestWeight,
        'Enter your weight in kilograms, such as 70.',
      ),
      birthYear: read(
        _Field.year,
        year - BodyFacts.highestAge.toDouble(),
        year - BodyFacts.lowestAge.toDouble(),
        'Enter the year you were born, with four digits. The estimate is for '
        'ages from ${BodyFacts.lowestAge} to ${BodyFacts.highestAge}.',
      )?.toInt(),
      sex: _sex,
    );
    if (_wrong.isNotEmpty) {
      setState(() {});
      _focus[_wrong.keys.first]!.requestFocus();
      return;
    }
    setState(() => _busy = true);
    final saved = await savePreference(
      context,
      ref,
      BodyFacts.key,
      facts.encode(),
    );
    if (!mounted) return;
    setState(() => _busy = false);
    if (saved != null) context.pop();
  }

  @override
  Widget build(BuildContext context) {
    final saved = ref.watch(bodyFactsProvider);
    if (_old == null && saved != null) _fill(saved);
    final scales = (ref.watch(weightsProvider).value ?? const {}).isNotEmpty;
    const gap = SizedBox(height: 20);
    Widget number(_Field f, String label, String? unit, {String? help}) =>
        TextField(
          controller: _texts[f],
          focusNode: _focus[f],
          keyboardType: decimalPad,
          textInputAction: f == _Field.year
              ? TextInputAction.done
              : TextInputAction.next,
          onChanged: (_) => setState(() => _wrong.remove(f)),
          decoration: InputDecoration(
            labelText: label,
            suffixText: unit,
            helperText: help,
            helperMaxLines: 6,
            errorText: _wrong[f],
            errorMaxLines: 4,
          ),
        );
    return KeepTyped(
      fields: [..._texts.values],
      changed: () => _changed,
      busy: _busy,
      child: Scaffold(
        appBar: AppBar(title: const FittedTitle('Your body')),
        bottomNavigationBar: BottomButton(
          label: 'Save',
          onPressed: _busy || _old == null ? null : _save,
        ),
        body: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(sides, 4, sides, 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'On a day without a number from your Fitbit, Everybit works out '
                'what you burned from these, your steps and your workouts. They '
                'stay on this phone, and in your backups.',
              ),
              gap,
              number(_Field.height, 'Height', 'cm'),
              gap,
              number(
                _Field.weight,
                'Weight',
                'kg',
                help: scales
                    ? 'The weights from your scales come first, so this is '
                          'rarely needed.'
                    : null,
              ),
              gap,
              number(_Field.year, 'Year of birth', null),
              const SectionTitle(
                'Sex',
                detail:
                    'Bodies of men use a little more energy at rest. “Rather '
                    'not say” counts as halfway.',
              ),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final s in Sex.values)
                    ChoiceChip(
                      label: Text(s.label),
                      selected: _sex == s,
                      onSelected: (_) => setState(() => _sex = s),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
