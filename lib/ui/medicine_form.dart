import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../data/database.dart';
import '../data/medicine_store.dart';
import '../domain/day.dart';
import '../domain/doses.dart';
import '../domain/medicine.dart';
import 'common.dart';
import 'medicine_providers.dart';
import 'medicines_screen.dart';
import 'providers.dart';

/// Adds a medicine, or edits one when [medicineId] is given.
class MedicineForm extends ConsumerStatefulWidget {
  const MedicineForm({super.key, this.medicineId});
  final String? medicineId;

  @override
  ConsumerState<MedicineForm> createState() => _MedicineFormState();
}

class _MedicineFormState extends ConsumerState<MedicineForm> {
  final _name = TextEditingController();
  final _dose = TextEditingController();
  List<ClockTime> _times = const [];
  Set<int> _weekdays = MedicineDraft.everyDay;
  bool _remind = true;
  bool _busy = false;
  late bool _ready = widget.medicineId == null;
  Medicine? _old;

  /// What was here before you changed anything.
  late Object _start;
  Object get _state => (
    _name.text,
    _dose.text,
    _times.join(' '),
    (_weekdays.toList()..sort()).join(' '),
    _remind,
  );

  @override
  void initState() {
    super.initState();
    _start = _state;
    if (widget.medicineId != null) _load();
  }

  Future<void> _load() async {
    final store = ref.read(medicineStoreProvider);
    final found = (await store.medicines()).where(
      (m) => m.id == widget.medicineId,
    );
    final rules = (await store.schedules()).where(
      (s) => s.medicineId == widget.medicineId,
    );
    if (!mounted) return;
    if (found.isEmpty) return context.pop();
    setState(() {
      final m = _old = found.single;
      final rule = currentSchedule(rules);
      _name.text = m.name;
      _dose.text = m.dose;
      _remind = m.remind;
      _times = [...?rule?.times]..sort(compareInDay);
      _weekdays = rule?.weekdays ?? MedicineDraft.everyDay;
      _ready = true;
    });
    _start = _state;
  }

  @override
  void dispose() {
    _name.dispose();
    _dose.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final messenger = ScaffoldMessenger.of(context);
    final store = ref.read(medicineStoreProvider);
    final draft = MedicineDraft(
      name: _name.text,
      dose: _dose.text,
      times: _times,
      weekdays: _weekdays,
      remind: _remind,
    );
    final old = _old;
    final phone = ref.read(remindersProvider);
    setState(() => _busy = true);
    LocalDay? from;
    final undo = await trySaving(messenger, () async {
      if (old == null) return (await store.create(draft)).$2;
      final (first, undo) = await store.update(old, draft);
      from = first;
      return undo;
    });
    if (undo != null && _remind && !(old?.remind ?? false)) {
      // Only now is it clear what the permission is for.
      await askToShowReminders(phone);
      if (mounted) ref.invalidate(reminderAccessProvider);
    }
    if (!mounted) return;
    setState(() => _busy = false);
    if (undo == null) return;
    context.pop();
    final name = shorten(_name.text);
    showMessage(
      messenger,
      old == null
          ? '$name added'
          : from != null && from != ref.read(todayProvider)
          ? '$name saved. Today’s doses stay as they are, and the change '
                'starts tomorrow.'
          // Also for one that is due already, but not marked.
          : from != null && draft.dose.trim() != old.dose
          ? '$name saved. The new dose counts for all of today.'
          : '$name saved',
      undo: undo,
    );
  }

  Future<void> _stopOrStart() async {
    final messenger = ScaffoldMessenger.of(context);
    if (_state != _start) {
      return showMessage(messenger, 'Save or cancel your changes first.');
    }
    final m = _old!, store = ref.read(medicineStoreProvider);
    setState(() => _busy = true);
    LocalDay? from;
    final undo = await trySaving(messenger, () async {
      if (!m.stopped) return store.stop(m);
      final (first, undo) = await store.restart(m);
      from = first;
      return undo;
    });
    if (!mounted) return;
    setState(() => _busy = false);
    if (undo == null) return;
    context.pop();
    showMessage(
      messenger,
      from != null && from != ref.read(todayProvider)
          ? '${shorten(m.name)} started again, from tomorrow. Today’s doses '
                'stay as they are.'
          : m.stopped
          ? '${shorten(m.name)} started again'
          : '${shorten(m.name)} stopped. Its history is kept.',
      undo: undo,
    );
  }

  Future<void> _pickTime(ClockTime? old) async {
    final messenger = ScaffoldMessenger.of(context);
    final now = ref.read(nowProvider)();
    final picked = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(
        hour: old?.hour ?? now.hour,
        minute: old?.minute ?? 0,
      ),
    );
    if (picked == null || !mounted) return;
    final time = ClockTime(picked.hour, picked.minute);
    if (time == old) return;
    if (_times.contains(time)) {
      return showMessage(messenger, 'That time is already there.');
    }
    setState(() {
      _times = [
        for (final t in _times)
          if (t != old) t,
        time,
      ]..sort(compareInDay);
    });
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final colors = Theme.of(context).colorScheme;
    final stopped = _old?.stopped ?? false;
    const gap = SizedBox(height: 20);
    final late = _times.where((t) => t.hour < dayStartHour);
    return KeepTyped(
      fields: [_name, _dose],
      changed: () => _state != _start,
      busy: _busy,
      child: Scaffold(
        appBar: AppBar(
          automaticallyImplyLeading: false,
          title: Text(
            widget.medicineId == null ? 'New medicine' : 'Edit medicine',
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
                label: 'Save medicine',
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
                      hintText: 'Vitamin D',
                    ),
                  ),
                  gap,
                  TextField(
                    controller: _dose,
                    decoration: InputDecoration(
                      labelText: 'How much each time',
                      hintText: '1 tablet',
                      helperText: _old == null
                          ? null
                          : 'Earlier days keep the dose they had.',
                      helperMaxLines: 3,
                    ),
                  ),
                  gap,
                  Text('Times', style: text.bodySmall),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    children: [
                      for (final t in _times)
                        InputChip(
                          label: Text(formatClock(context, t)),
                          onPressed: () => _pickTime(t),
                          deleteButtonTooltipMessage:
                              'Remove ${formatClock(context, t)}',
                          onDeleted: () => setState(
                            () => _times = [
                              for (final x in _times)
                                if (x != t) x,
                            ],
                          ),
                        ),
                      ActionChip(
                        avatar: const Icon(Icons.add, size: 18),
                        label: const Text('Add a time'),
                        onPressed: () => _pickTime(null),
                      ),
                    ],
                  ),
                  if (late.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Text(
                        '${formatClock(context, late.first)} counts towards '
                        'the evening before. A Friday dose comes in the night '
                        'from Friday to Saturday.',
                        style: text.bodySmall,
                      ),
                    ),
                  gap,
                  Text('Days', style: text.bodySmall),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    children: [
                      for (var d = 1; d <= 7; d++)
                        FilterChip(
                          label: Text(shortDays[d - 1]),
                          selected: _weekdays.contains(d),
                          // A tick as well, so that colour is not the only
                          // sign.
                          showCheckmark: true,
                          checkmarkColor: colors.onPrimary,
                          labelStyle: _weekdays.contains(d)
                              ? text.labelLarge?.copyWith(
                                  color: colors.onPrimary,
                                )
                              : null,
                          onSelected: (on) => setState(
                            () => _weekdays = {
                              for (final x in _weekdays)
                                if (x != d) x,
                              if (on) d,
                            },
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Remind me'),
                    subtitle: Text(
                      'With Taken and Skip on the reminder. Your phone keeps '
                      'the name off a locked screen if it is set to hide '
                      'sensitive notifications there.',
                      style: text.bodySmall,
                    ),
                    value: _remind,
                    onChanged: (v) => setState(() => _remind = v),
                  ),
                  if (_old != null) ...[
                    const SizedBox(height: 20),
                    OutlinedButton(
                      onPressed: _busy ? null : _stopOrStart,
                      child: Text(
                        stopped ? 'Start again' : 'Stop this medicine',
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      stopped
                          ? 'It comes back with the times above.'
                          : 'No more doses or reminders. Its history is kept, '
                                'and you can start it again.',
                      style: text.bodySmall,
                    ),
                  ],
                ],
              ),
      ),
    );
  }
}
