import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../data/database.dart';
import '../data/repository.dart';
import '../domain/quick_items.dart';
import '../domain/summary.dart';
import '../domain/tracker_type.dart';
import 'common.dart';
import 'providers.dart';

/// Makes a tracker, or edits one when [trackerId] is given.
class TrackerForm extends ConsumerStatefulWidget {
  const TrackerForm({super.key, this.trackerId});
  final String? trackerId;

  @override
  ConsumerState<TrackerForm> createState() => _TrackerFormState();
}

class _TrackerFormState extends ConsumerState<TrackerForm> {
  final _name = TextEditingController();
  final _unit = TextEditingController();
  final _usual = TextEditingController();
  final _goal = TextEditingController();
  TrackerType _type = TrackerType.amount;
  GoalKind? _goalKind;
  bool _show = true;
  bool _locked = false;
  bool _busy = false;
  late bool _ready = widget.trackerId == null;
  Tracker? _old;

  /// What was here before you changed anything.
  late Object _start;
  Object get _state => (
    _name.text,
    _unit.text,
    _usual.text,
    _goal.text,
    _type,
    _goalKind,
    _show,
  );

  @override
  void initState() {
    super.initState();
    _start = _state;
    if (widget.trackerId != null) _load();
  }

  Future<void> _load() async {
    final repo = ref.read(repositoryProvider);
    final found = (await repo.trackers()).where(
      (t) => t.id == widget.trackerId,
    );
    final locked = await repo.hasEntries(widget.trackerId!);
    if (!mounted) return;
    if (found.isEmpty) return context.pop();
    setState(() {
      final t = _old = found.single;
      _name.text = t.name;
      _unit.text = t.unit ?? '';
      _usual.text = _plain(t.usualAmount);
      _goal.text = _plain(t.goalValue);
      _type = t.type;
      _goalKind = t.goalKind;
      _show = t.showOnToday;
      _locked = locked;
      _ready = true;
    });
    _start = _state;
  }

  static String _plain(double? v) => v == null
      ? ''
      : v == v.roundToDouble()
      ? v.toStringAsFixed(0)
      : '$v';

  @override
  void dispose() {
    for (final c in [_name, _unit, _usual, _goal]) {
      c.dispose();
    }
    super.dispose();
  }

  double? _number(TextEditingController c, String what) {
    if (c.text.trim().isEmpty) return null;
    return parseNumber(c.text) ??
        (throw InvalidValue(
          'Check the $what. Use a number with up to two decimals, such as 1500 or 1.5.',
        ));
  }

  Future<void> _save() async {
    final messenger = ScaffoldMessenger.of(context);
    if (!await _mayRemoveUsuals() || !mounted) return;
    setState(() => _busy = true);
    final saved = await trySaving(messenger, () async {
      final repo = ref.read(repositoryProvider);
      final isAmount = _type == TrackerType.amount;
      final draft = TrackerDraft(
        name: _name.text,
        type: _type,
        unit: _unit.text,
        usualAmount: isAmount ? _number(_usual, 'usual amount') : null,
        goalKind: _goalKind,
        goalValue: isAmount && _goalKind != null
            ? _number(_goal, 'daily goal')
            : null,
        showOnToday: _show,
      );
      if (_old == null) {
        await repo.createTracker(draft);
      } else {
        await repo.updateTracker(_old!, draft);
      }
      return true;
    });
    if (!mounted) return;
    setState(() => _busy = false);
    if (saved == null) return;
    context.pop();
    showMessage(
      messenger,
      _old == null
          ? '${_name.text.trim()} is ready to use'
          : '${_name.text.trim()} saved',
    );
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final amount = _type == TrackerType.amount;
    final usuals = _usualsOf(ref.watch(usualsProvider).value);
    const gap = SizedBox(height: 20);
    final numbers = [FilteringTextInputFormatter.allow(RegExp('[0-9.,]'))];
    const pad = TextInputType.numberWithOptions(decimal: true);
    return KeepTyped(
      fields: [_name, _unit, _usual, _goal],
      changed: () => _state != _start,
      busy: _busy,
      child: Scaffold(
        appBar: AppBar(
          automaticallyImplyLeading: false,
          title: Text(
            widget.trackerId == null ? 'New tracker' : 'Edit tracker',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.maybePop(context),
              child: const Text('Cancel'),
            ),
            const SizedBox(width: 8),
          ],
        ),
        bottomNavigationBar: !_ready
            ? null
            : BottomButton(
                label: 'Save tracker',
                onPressed: _busy ? null : _save,
              ),
        body: !_ready
            ? null
            : ListView(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
                children: [
                  TextField(
                    controller: _name,
                    autofocus: _old == null,
                    textCapitalization: TextCapitalization.sentences,
                    textInputAction: TextInputAction.next,
                    decoration: const InputDecoration(
                      labelText: 'Name',
                      hintText: 'Tea',
                    ),
                  ),
                  gap,
                  Text('What do you record?', style: text.bodySmall),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    children: [
                      for (final t in TrackerType.values)
                        ChoiceChip(
                          label: Text(t.label),
                          selected: _type == t,
                          onSelected: _locked
                              ? null
                              : (_) => setState(() => _type = t),
                        ),
                    ],
                  ),
                  if (_locked)
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Text(
                        'The type and unit are fixed now that there are '
                        'entries. To change them, hide this tracker and '
                        'start a new one.',
                        style: text.bodySmall,
                      ),
                    ),
                  if (amount) ...[
                    gap,
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _unit,
                            enabled: !_locked,
                            decoration: const InputDecoration(
                              labelText: 'Unit',
                              hintText: 'cup',
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: TextField(
                            controller: _usual,
                            keyboardType: pad,
                            inputFormatters: numbers,
                            decoration: const InputDecoration(
                              labelText: 'Usual amount',
                              hintText: '1',
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'With a usual amount, you can log it with one tap '
                      'from Add.',
                      style: text.bodySmall,
                    ),
                    gap,
                    Text('Daily goal, if you want one', style: text.bodySmall),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 8,
                      children: [
                        for (final g in [null, ...GoalKind.values])
                          ChoiceChip(
                            label: Text(g?.label ?? 'None'),
                            selected: _goalKind == g,
                            onSelected: (_) => setState(() => _goalKind = g),
                          ),
                      ],
                    ),
                    if (_goalKind != null) ...[
                      const SizedBox(height: 12),
                      ValueListenableBuilder(
                        valueListenable: _unit,
                        builder: (_, unit, _) => TextField(
                          controller: _goal,
                          keyboardType: pad,
                          inputFormatters: numbers,
                          decoration: InputDecoration(
                            labelText: '${_goalKind!.label}, each day',
                            suffixText: unit.text,
                          ),
                        ),
                      ),
                    ],
                  ],
                  const SizedBox(height: 12),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Show on Today'),
                    value: _show,
                    onChanged: (v) => setState(() => _show = v),
                  ),
                  if (usuals.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    Text('Usuals', style: text.titleMedium),
                    for (final u in usuals)
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(u.label),
                        subtitle: Text(
                          formatValue(_old!, u.number, u.words),
                          style: text.bodySmall,
                        ),
                        trailing: IconButton(
                          tooltip: 'Remove ${u.label}',
                          icon: const Icon(Icons.close),
                          onPressed: () => _removeUsual(u),
                        ),
                      ),
                  ],
                ],
              ),
      ),
    );
  }

  List<Usual> _usualsOf(List<Usual>? all) => [
    for (final u in all ?? const <Usual>[])
      if (u.trackerId == _old?.id) u,
  ];

  /// Asks before saving a type or unit that the usuals don't fit.
  Future<bool> _mayRemoveUsuals() async {
    final old = _old;
    final usuals = _usualsOf(ref.read(usualsProvider).value);
    if (old == null || usuals.isEmpty) return true;
    if (usualsStillFit(old, _type, _unit.text)) return true;
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(
          usuals.length == 1
              ? 'Remove its usual?'
              : 'Remove its ${usuals.length} usuals?',
        ),
        scrollable: true,
        content: Text(
          '${usuals.map((u) => u.label).join(', ')}\n\n'
          '${usuals.length == 1 ? 'It doesn’t fit' : 'They don’t fit'} the new '
          '${_type == old.type ? 'unit' : 'type'}. You can’t undo this.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    return sure == true;
  }

  Future<void> _removeUsual(Usual u) async {
    final messenger = ScaffoldMessenger.of(context);
    final undo = await trySaving(
      messenger,
      () => ref.read(repositoryProvider).deleteUsual(u),
    );
    if (undo != null) {
      showMessage(messenger, '${u.label} removed from usuals', undo: undo);
    }
  }
}
