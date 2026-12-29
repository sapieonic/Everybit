import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../data/database.dart';
import '../data/medicine_store.dart';
import '../domain/day.dart';
import '../domain/doses.dart';
import '../domain/medicine.dart';
import '../domain/tracker_type.dart' show InputField;
import 'common.dart';
import 'form_draft.dart';
import 'form_errors.dart';
import 'medicine_parts.dart';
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

class _MedicineFormState extends ConsumerState<MedicineForm> with KeepsDraft {
  final _errors = FormErrors();
  final _name = TextEditingController();
  final _dose = TextEditingController();
  List<ClockTime> _times = const [];
  bool _whenNeeded = false;
  Set<int> _weekdays = MedicineDraft.everyDay;

  /// Every other day, and the day you want to count from. Null until you choose
  /// one yourself.
  bool _everyOther = false;
  LocalDay? _countFrom;
  LocalDay? _lastDay;
  bool _remind = true;

  /// Doses of a new medicine that you took before you added it.
  Set<(LocalDay, ClockTime)> _taken = const {};
  bool _busy = false;
  late bool _ready = widget.medicineId == null;
  Medicine? _old;

  /// Stopped by you, or past its last day.
  bool _over = false;

  /// Whether today has a dose of it already, also one you took.
  bool _hasToday = false;

  /// How many of its doses you marked.
  int _marked = 0;

  /// What was here before you changed anything.
  late Object _start;
  Object get _state => (
    _name.text,
    _dose.text,
    _times.join(' '),
    _whenNeeded,
    (_weekdays.toList()..sort()).join(' '),
    _everyOther,
    _countFrom,
    _lastDay,
    _remind,
    _taken.join(' '),
  );

  /// Whether this was filled in from a draft.
  bool _restored = false;

  @override
  void initState() {
    super.initState();
    _start = _state;
    _load();
  }

  @override
  String get draftPath => widget.medicineId == null
      ? '/medicine'
      : '/medicine/${widget.medicineId}';

  @override
  String get draftTitle =>
      _name.text.trim().isEmpty ? 'New medicine' : shorten(_name.text);

  @override
  Map<String, Object?>? get draft => !_ready || _busy || _state == _start
      ? null
      : {
          'name': _name.text,
          'dose': _dose.text,
          'times': [for (final t in _times) '$t'],
          'whenNeeded': _whenNeeded,
          'weekdays': [..._weekdays],
          'everyOther': _everyOther,
          'countFrom': _countFrom?.toString(),
          'lastDay': _lastDay?.toString(),
          'remind': _remind,
          'taken': [
            for (final (day, t) in _taken) ['$day', '$t'],
          ],
        };

  Future<void> _restore() async {
    final draft = await takeDraft();
    if (draft == null || !mounted) return;
    LocalDay? day(String field) => switch (draft[field]) {
      final String d => LocalDay.parse(d),
      _ => null,
    };
    setState(() {
      _name.text = draft['name']! as String;
      _dose.text = draft['dose']! as String;
      _times = [
        for (final t in draft['times']! as List) ClockTime.parse(t as String),
      ];
      _whenNeeded = draft['whenNeeded']! as bool;
      _weekdays = {...(draft['weekdays']! as List).cast<int>()};
      _everyOther = draft['everyOther']! as bool;
      _countFrom = day('countFrom');
      _lastDay = day('lastDay');
      _remind = draft['remind']! as bool;
      _taken = {
        for (final [day as String, t as String] in draft['taken']! as List)
          (LocalDay.parse(day), ClockTime.parse(t)),
      };
      _restored = true;
    });
  }

  Future<void> _startOver() async {
    _errors.clear();
    setState(() {
      _restored = false;
      _name.clear();
      _dose.clear();
      _times = const [];
      _whenNeeded = false;
      _weekdays = MedicineDraft.everyDay;
      _everyOther = false;
      _countFrom = null;
      _lastDay = null;
      _remind = true;
      _taken = const {};
    });
    await _load();
  }

  Future<void> _load() async {
    if (widget.medicineId == null) return _restore();
    final store = ref.read(medicineStoreProvider);
    final found = (await store.medicines()).where(
      (m) => m.id == widget.medicineId,
    );
    final rules = (await store.schedules()).where(
      (s) => s.medicineId == widget.medicineId,
    );
    final marked = (await store.marked(widget.medicineId!)).all;
    if (!mounted) return;
    if (found.isEmpty) {
      // Today would go on offering what can't be opened.
      await takeDraft();
      if (!mounted) return;
      showMessage(
        ScaffoldMessenger.of(context),
        'This medicine is no longer here.',
      );
      return context.pop();
    }
    setState(() {
      final m = _old = found.single;
      final rule = currentSchedule(rules);
      _over = m.stopped || isFinished(m, rules, ref.read(todayProvider));
      _hasToday = timesOn(ref.read(todayProvider), rules).isNotEmpty;
      _marked = marked;
      _name.text = m.name;
      _dose.text = m.dose;
      _whenNeeded = rule?.whenNeeded ?? false;
      // It has none when needed. With times, you get to see the switch.
      _remind = m.remind || _whenNeeded;
      _times = [...?rule?.times]..sort(compareInDay);
      _weekdays = rule?.weekdays ?? MedicineDraft.everyDay;
      _everyOther = rule?.everyDays != null;
      _countFrom = rule?.countFrom;
      _lastDay = _over ? null : rule?.lastDay;
      _ready = true;
    });
    _start = _state;
    await _restore();
  }

  @override
  void dispose() {
    _errors.dispose();
    _name.dispose();
    _dose.dispose();
    super.dispose();
  }

  /// The clock on the wall, now.
  DateTime get _wall => Moment.fromLocal(ref.read(nowProvider)()).wall;

  /// What every other day counts from. Unless you say so, that is today, if it
  /// has a dose already or one of the times is still to come. Tomorrow would
  /// otherwise be a second day in a row.
  LocalDay _countingFrom(LocalDay today) =>
      _countFrom ??
      (_hasToday ||
              _times.isEmpty ||
              _times.any((t) => dueWall(today, t).isAfter(_wall))
          ? today
          : today.addDays(1));

  MedicineDraft _draft(LocalDay today) => MedicineDraft(
    name: _name.text,
    dose: _dose.text,
    times: _times,
    weekdays: _weekdays,
    everyOther: _everyOther ? _countingFrom(today) : null,
    whenNeeded: _whenNeeded,
    lastDay: _over ? null : _lastDay,
    remind: _remind,
    taken: {
      for (final (day, t) in _taken)
        if (day == today) t,
    },
  );

  Future<void> _save() async {
    final messenger = ScaffoldMessenger.of(context);
    final store = ref.read(medicineStoreProvider);
    final today = LocalDay.ofWall(_wall);
    final draft = _draft(today);
    final name = shorten(draft.name.trim()), dose = draft.dose.trim();
    final old = _old;
    final phone = ref.read(remindersProvider);
    setState(() => _busy = true);
    var wrong = false;
    if (old != null && dose != old.dose) {
      final had = await _errors.trySaving(messenger, () async {
        store.check(draft);
        return (
          marked: (await store.marked(old.id)).now,
          before: await store.hadDoseBefore(old.id),
        );
      });
      final answer = had == null
          ? null
          : had.marked == 0 && !had.before
          ? false
          : mounted
          ? await _askIfWrong(old.dose, dose, had.marked)
          : null;
      if (!mounted) return;
      if (answer == null) return setState(() => _busy = false);
      wrong = answer;
    }
    LocalDay? from;
    ({LocalDay day, ClockTime due})? next;
    final undo = await _errors.trySaving(messenger, () async {
      if (old == null) {
        final (made, undo) = await store.create(draft);
        next = await store.next(made.id);
        return undo;
      }
      final (first, undo) = await store.update(
        old,
        draft,
        wrongFromStart: wrong,
      );
      from = first;
      return undo;
    });
    final reminds = _remind && !_whenNeeded && !_over;
    if (undo != null && reminds && !(old?.remind ?? false)) {
      // Only now is it clear what the permission is for.
      await askToShowReminders(phone);
      if (mounted) ref.invalidate(reminderAccessProvider);
    }
    if (!mounted) return;
    setState(() => _busy = false);
    if (undo == null) return;
    final now = _wall;
    final first = next == null || next!.day == LocalDay.ofWall(now)
        ? null
        : describeDose(context, next!, now);
    final asksToday = timesOn(today, [draft.ruleFrom(today)]).isNotEmpty;
    context.pop();
    showMessage(
      messenger,
      old == null
          ? first == null
                ? '$name added'
                : draft.taken.isEmpty
                ? '$name added. It starts $first.'
                : '$name added. The next one is $first.'
          : wrong
          ? '$name saved. Earlier days now say $dose too.'
          : from != null && _over
          ? '$name saved. It counts when you start it again.'
          : from != null && from != today
          ? '$name saved. Today’s doses stay as they are, and the change '
                'starts tomorrow.'
          // Also for one that is due already, but not marked.
          : from != null && dose != old.dose && asksToday
          ? '$name saved. The new dose counts for all of today.'
          : '$name saved',
      undo: undo,
    );
  }

  /// Whether the old dose was a mistake, or what you took until now. Null when
  /// you cancel. What you marked, or mark later for an earlier day, would
  /// otherwise say the wrong thing for good.
  Future<bool?> _askIfWrong(String old, String dose, int marked) {
    final text = Theme.of(context).textTheme;
    return showDialog<bool>(
      context: context,
      builder: (context) {
        Widget option(String title, String detail, bool answer) =>
            SimpleDialogOption(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
              onPressed: () => Navigator.pop(context, answer),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: text.titleMedium),
                  Text(detail, style: text.bodySmall),
                ],
              ),
            );
        return SimpleDialog(
          title: Text('Was ${shorten(old)} wrong from the start?'),
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
              child: Text(
                marked == 0
                    ? 'Earlier days say $old. A dose you still mark there '
                          'would say so too.'
                    : 'You marked ${marked == 1 ? 'a dose' : '$marked doses'} '
                          'while it said $old.',
              ),
            ),
            option(
              'Yes, it was always $dose',
              'Earlier days are corrected too.',
              true,
            ),
            option('No, it changes now', 'Earlier days keep $old.', false),
            Align(
              alignment: AlignmentDirectional.centerEnd,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('Cancel'),
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  Future<void> _stopOrStart() async {
    final messenger = ScaffoldMessenger.of(context);
    if (_state != _start) {
      return showMessage(messenger, 'Save or cancel your changes first.');
    }
    final m = _old!, store = ref.read(medicineStoreProvider);
    final name = shorten(m.name);
    setState(() => _busy = true);
    LocalDay? from;
    ({LocalDay day, ClockTime due})? next;
    final undo = await trySaving(messenger, () async {
      if (!_over) return store.stop(m);
      final (first, undo) = await store.restart(m);
      from = first;
      next = await store.next(m.id);
      return undo;
    });
    if (!mounted) return;
    setState(() => _busy = false);
    if (undo == null) return;
    final now = _wall, today = LocalDay.ofWall(now);
    final later = next == null || next!.day == today
        ? null
        : describeDose(context, next!, now);
    context.pop();
    showMessage(
      messenger,
      !_over
          ? '$name stopped. Its history is kept.'
          : from != null && from != today
          ? '$name started again, from tomorrow. Today’s doses stay as they '
                'are.'
          : later != null
          ? '$name started again. The next one is $later.'
          : '$name started again',
      undo: undo,
    );
  }

  Future<void> _delete() async {
    final messenger = ScaffoldMessenger.of(context);
    final m = _old!;
    setState(() => _busy = true);
    final undo = await trySaving(
      messenger,
      () => ref.read(medicineStoreProvider).delete(m),
    );
    if (!mounted) return;
    setState(() => _busy = false);
    if (undo == null) return;
    context.pop();
    showMessage(messenger, '${shorten(m.name)} deleted', undo: undo);
  }

  /// Or the keyboard comes back when a clock or calendar closes, over what you
  /// go on to next.
  void _closeKeyboard() => FocusManager.instance.primaryFocus?.unfocus();

  Future<void> _pickTime(ClockTime? old) async {
    _closeKeyboard();
    final now = ref.read(nowProvider)();
    final picked = await pickTime(
      context,
      hour: old?.hour ?? now.hour,
      minute: old?.minute ?? 0,
    );
    if (picked == null || !mounted) return;
    final time = ClockTime(picked.hour, picked.minute);
    if (time == old) return;
    if (_times.contains(time)) {
      return _errors.show(InputField.times, 'That time is already there.');
    }
    _change(InputField.times, () {
      _times = [
        for (final t in _times)
          if (t != old) t,
        time,
      ]..sort(compareInDay);
    });
  }

  Future<void> _pickLastDay() async {
    _closeKeyboard();
    final today = ref.read(todayProvider);
    DateTime plain(LocalDay d) =>
        DateTime(d.date.year, d.date.month, d.date.day);
    // One that has passed since you chose it is no longer on the calendar.
    final last = _lastDay;
    final picked = await showDatePicker(
      context: context,
      initialDate: plain(
        last == null || last.compareTo(today) < 0 ? today.addDays(6) : last,
      ),
      firstDate: plain(today),
      lastDate: plain(today.addDays(3 * 366)),
      currentDate: plain(today),
      helpText: 'The last day you take it',
      initialEntryMode: DatePickerEntryMode.calendarOnly,
      builder: (_, child) => tightText(child!),
    );
    if (picked == null || !mounted) return;
    _change(
      InputField.lastDay,
      () => _lastDay = LocalDay(picked.year, picked.month, picked.day),
    );
  }

  /// Changes something, which takes away what was wrong with it.
  void _change(InputField field, VoidCallback change) {
    _errors.clear(field);
    // The last day depends on the times and days too.
    _errors.clear(InputField.lastDay);
    setState(change);
  }

  @override
  Widget build(BuildContext context) => KeepTyped(
    fields: [_name, _dose],
    changed: () => _state != _start,
    busy: _busy,
    child: Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: false,
        title: FittedTitle(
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
          : SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(sides, 12, sides, 20),
              child: ListenableBuilder(
                listenable: _errors,
                builder: (context, _) => Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (_restored) DraftNotice(onStartOver: _startOver),
                    ..._nameAndDose(),
                    ..._timesPart(context),
                    if (!_whenNeeded) ...[
                      ..._daysPart(context),
                      const SizedBox(height: 20),
                      _reminder(context),
                    ],
                    if (_old != null) ..._endPart(context),
                  ],
                ),
              ),
            ),
    ),
  );

  List<Widget> _nameAndDose() => [
    TextField(
      key: _errors.keyOf(InputField.name),
      focusNode: _errors.focusOf(InputField.name),
      onChanged: (_) => _errors.clear(InputField.name),
      controller: _name,
      autofocus: _old == null,
      textCapitalization: TextCapitalization.sentences,
      textInputAction: TextInputAction.next,
      decoration: InputDecoration(
        labelText: 'Name',
        hintText: 'Vitamin D',
        errorText: _errors[InputField.name],
        errorMaxLines: 3,
        helperText: _old == null
            ? null
            : 'A new name shows on earlier days too. For another medicine, '
                  'add a new one.',
        helperMaxLines: 5,
      ),
    ),
    const SizedBox(height: 20),
    TextField(
      key: _errors.keyOf(InputField.dose),
      focusNode: _errors.focusOf(InputField.dose),
      onChanged: (_) => _errors.clear(InputField.dose),
      controller: _dose,
      decoration: InputDecoration(
        labelText: 'Dose',
        hintText: '1 tablet',
        errorText: _errors[InputField.dose],
        errorMaxLines: 3,
        helperText: _old == null
            ? null
            : 'Earlier days keep the dose they had.',
        helperMaxLines: 3,
      ),
    ),
  ];

  List<Widget> _timesPart(BuildContext context) {
    final small = Theme.of(context).textTheme.bodySmall;
    final now = ref.watch(minuteProvider), today = LocalDay.ofWall(now);
    final late = _times.where((t) => t.hour < dayStartHour);
    // Its first dose may be behind you already.
    final passed = _old != null || _whenNeeded
        ? const <ClockTime>[]
        : ([
            for (final t in timesOn(today, [_draft(today).ruleFrom(today)]))
              if (!dueWall(today, t).isAfter(now)) t,
          ]..sort(compareInDay));
    return [
      const SectionTitle('Times'),
      Wrap(
        key: _errors.keyOf(InputField.times),
        spacing: 8,
        runSpacing: 8,
        children: [
          if (!_whenNeeded) ...[
            for (final t in _times)
              InputChip(
                label: Text(formatClock(context, t)),
                onPressed: () => _pickTime(t),
                deleteButtonTooltipMessage: 'Remove ${formatClock(context, t)}',
                onDeleted: () => _change(
                  InputField.times,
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
          _choice(
            'Only when needed',
            _whenNeeded,
            (on) => _change(InputField.times, () => _whenNeeded = on),
          ),
        ],
      ),
      ErrorLine(_errors[InputField.times]),
      if (_whenNeeded)
        _note('No reminders. You log a dose in Medicines when you take one.')
      else if (late.isNotEmpty)
        _note(
          '${formatClock(context, late.first)} counts towards the evening '
          'before. A Friday dose comes in the night from Friday to Saturday.',
        ),
      for (final t in passed)
        CheckboxListTile(
          contentPadding: EdgeInsets.zero,
          controlAffinity: ListTileControlAffinity.leading,
          title: Text(
            now.hour < dayStartHour
                ? 'I already took the ${formatClock(context, t)} dose of '
                      '${formatDate(today.date, now: now)}'
                : 'I already took the ${formatClock(context, t)} dose today',
          ),
          subtitle: _taken.contains((today, t))
              ? Text('It will be marked as taken at that time.', style: small)
              : null,
          value: _taken.contains((today, t)),
          onChanged: (on) => setState(
            () => _taken = {
              for (final x in _taken)
                if (x != (today, t)) x,
              if (on!) (today, t),
            },
          ),
        ),
    ];
  }

  List<Widget> _daysPart(BuildContext context) {
    final now = ref.watch(minuteProvider), today = LocalDay.ofWall(now);
    final fromToday = today.daysSince(_countingFrom(today)).isEven;
    final last = _lastDay;
    return [
      const SectionTitle('Days'),
      Wrap(
        key: _errors.keyOf(InputField.days),
        spacing: 8,
        runSpacing: 8,
        children: [
          for (var d = 1; d <= 7; d++)
            _choice(
              shortDays[d - 1],
              !_everyOther && _weekdays.contains(d),
              (on) => _change(InputField.days, () {
                _weekdays = {
                  if (!_everyOther)
                    for (final x in _weekdays)
                      if (x != d) x,
                  if (on) d,
                };
                _everyOther = false;
              }),
            ),
          _choice(
            'Every other day',
            _everyOther,
            (on) => _change(InputField.days, () => _everyOther = on),
          ),
        ],
      ),
      ErrorLine(_errors[InputField.days]),
      if (_everyOther) ...[
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final (label, first) in [
              ('From today', true),
              ('From tomorrow', false),
            ])
              _choice(label, fromToday == first, (_) {
                if (fromToday == first && _countFrom != null) return;
                _change(
                  InputField.days,
                  () => _countFrom = first ? today : today.addDays(1),
                );
              }),
          ],
        ),
        _note(
          'That is ${[
            for (final i in fromToday ? [0, 2, 4] : [1, 3, 5]) //
            formatDate(today.addDays(i).date, now: now),
          ].join(', ')} and so on.',
        ),
      ],
      if (!_over) ...[
        const SizedBox(height: 12),
        Wrap(
          key: _errors.keyOf(InputField.lastDay),
          children: [
            if (last == null)
              ActionChip(
                avatar: const Icon(Icons.add, size: 18),
                label: _whole('Add a last day'),
                onPressed: _pickLastDay,
              )
            else
              InputChip(
                label: _whole('Last day ${formatDate(last.date, now: now)}'),
                onPressed: _pickLastDay,
                deleteButtonTooltipMessage: 'Remove the last day',
                onDeleted: () =>
                    _change(InputField.lastDay, () => _lastDay = null),
              ),
          ],
        ),
        ErrorLine(_errors[InputField.lastDay]),
        if (last != null) _note(_courseNote(now, last)),
      ],
    ];
  }

  /// How many doses a new course has, as it is easy to be a day out.
  String _courseNote(DateTime now, LocalDay last) {
    final today = LocalDay.ofWall(now);
    if (_old != null || last.compareTo(today) < 0) {
      return 'No more doses or reminders after that day.';
    }
    final draft = _draft(today);
    final rule = draft.ruleFrom(today);
    var n = 0;
    for (var d = today; d.compareTo(last) <= 0; d = d.addDays(1)) {
      n += timesOn(d, [rule])
          .where(
            (t) =>
                dueWall(d, t).isAfter(now) ||
                d == today && draft.taken.contains(t),
          )
          .length;
    }
    return n == 0
        ? 'No more doses or reminders after that day.'
        : 'That makes ${n == 1 ? '1 dose' : '$n doses'} in all.';
  }

  Widget _reminder(BuildContext context) => PlainCard(
    padding: EdgeInsets.zero,
    child: SwitchListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
      title: const Text('Remind me'),
      subtitle: Text(
        'With Taken and Skip on the reminder. Your phone keeps the name off a '
        'locked screen if it is set to hide sensitive notifications there.',
        style: Theme.of(context).textTheme.bodySmall,
      ),
      value: _remind,
      onChanged: (v) => setState(() => _remind = v),
    ),
  );

  List<Widget> _endPart(BuildContext context) => [
    const SizedBox(height: 20),
    OutlinedButton(
      onPressed: _busy ? null : _stopOrStart,
      child: Text(_over ? 'Start again' : 'Stop this medicine'),
    ),
    _note(
      _over
          ? _whenNeeded
                ? 'You can then log doses again.'
                : 'It comes back with the times above, and no last day.'
          : _whenNeeded
          ? 'Its history is kept, and you can start it again.'
          : 'No more doses or reminders. Its history is kept, and you can '
                'start it again.',
    ),
    const SizedBox(height: 20),
    if (_marked == 0) ...[
      OutlinedButton(
        style: OutlinedButton.styleFrom(
          foregroundColor: Theme.of(context).colorScheme.error,
        ),
        onPressed: _busy ? null : _delete,
        child: const Text('Delete'),
      ),
      _note(
        'For one you added by mistake. You never marked a dose, so no record '
        'of what you took is lost.',
      ),
    ] else
      _note(
        'You marked ${_marked == 1 ? 'a dose' : '$_marked doses'} of this '
        'medicine, so it can only be stopped, not deleted. If that was a '
        'mistake, clear those marks first.',
      ),
  ];

  /// A choice with a tick as well, so that colour is not the only sign.
  Widget _choice(String label, bool on, ValueChanged<bool> onSelected) =>
      FilterChip(
        label: _whole(label),
        selected: on,
        showCheckmark: true,
        checkmarkColor: Theme.of(context).colorScheme.onPrimary,
        onSelected: onSelected,
      );

  /// A chip cuts off what doesn't fit, such as the year of a last day in large
  /// text. This makes it smaller instead.
  Widget _whole(String text) =>
      FittedBox(fit: BoxFit.scaleDown, child: Text(text));

  Widget _note(String text) => Padding(
    padding: const EdgeInsets.only(top: 6),
    child: Text(text, style: Theme.of(context).textTheme.bodySmall),
  );
}
