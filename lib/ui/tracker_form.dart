import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../data/database.dart';
import '../data/repository.dart';
import '../domain/reading_names.dart';
import '../domain/retype.dart' show convert;
import '../domain/summary.dart';
import '../domain/tracker_type.dart';
import '../domain/typed_amount.dart';
import '../domain/units.dart';
import 'common.dart';
import 'form_errors.dart';
import 'icon_picker.dart';
import 'providers.dart';
import 'retype_dialog.dart';
import 'theme.dart';
import 'tracker_actions.dart';
import 'tracker_icon.dart';
import 'tracker_ideas.dart';
import 'usual_dialog.dart';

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

  /// Null until you choose.
  DayRule? _dayRule;

  /// Whether "250 ml" was split for you, so that the usual amount and the goal
  /// are in the new unit already.
  bool _wasSplit = false;
  final _errors = FormErrors();

  /// The code of the icon you picked, which this version may not know. Null
  /// means the one that suits the name.
  String? _icon;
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
    _icon,
    _dayRule,
  );

  @override
  void initState() {
    super.initState();
    _start = _state;
    if (widget.trackerId != null) _load();
  }

  Future<void> _load() async {
    final repo = ref.read(repositoryProvider);
    final t = await repo.tracker(widget.trackerId!);
    if (!mounted) return;
    if (t == null) return context.pop();
    setState(() {
      _old = t;
      _name.text = t.name;
      _unit.text = t.unit ?? '';
      _usual.text = _plain(t.usualAmount);
      _goal.text = _plain(t.goalValue);
      _type = t.type;
      _goalKind = t.goalKind;
      _show = t.showOnToday;
      _icon = t.icon;
      _dayRule = t.dayRule;
      _ready = true;
    });
    _start = _state;
  }

  static String _plain(double? v) => v == null ? '' : plainNumber(v);

  @override
  void dispose() {
    for (final c in [_name, _unit, _usual, _goal]) {
      c.dispose();
    }
    _errors.dispose();
    super.dispose();
  }

  double? _number(TextEditingController c, InputField field, double? was) {
    if (c.text.trim().isEmpty) return null;
    return parseNumber(c.text, was: was) ??
        (throw InvalidValue(amountProblem(c.text), field: field));
  }

  Glyph get _suggested => Glyph.forName(_name.text) ?? Glyph.ofType(_type);

  TrackerDraft _draft() {
    final isAmount = _type == TrackerType.amount;
    final unit = _unit.text.trim();
    return TrackerDraft(
      name: _name.text,
      type: _type,
      unit: isAmount && unit.isNotEmpty ? unit : null,
      usualAmount: isAmount
          ? _number(_usual, InputField.usual, _old?.usualAmount)
          : null,
      goalKind: isAmount ? _goalKind : null,
      goalValue: isAmount && _goalKind != null
          ? _number(_goal, InputField.goal, _old?.goalValue)
          : null,
      showOnToday: _show,
      icon: _icon,
      dayRule: isAmount
          ? _dayRule ?? (_rule == _suitedRule ? null : _rule)
          : null,
    );
  }

  DayRule get _suitedRule => suitedRule(name: _name.text, unit: _unit.text);

  /// How the entries of a day are taken, as the form shows it.
  DayRule get _rule {
    if (_dayRule case final chosen?) return chosen;
    // Another name for your weight must not start to add it up.
    final old = _old;
    final unit = _unit.text.trim();
    final isSame = old != null && (unit.isEmpty || unit == old.unit);
    return isSame && showsLatest(old) ? DayRule.latest : _suitedRule;
  }

  /// Whether adding up isn't plainly right, as it is for water and coffee.
  bool get _asksRule =>
      _dayRule != null ||
      _rule == DayRule.latest ||
      readingIn(_name.text) != null;

  /// What [text] is in ml when the unit is "250 ml": a "2" is 500. But a 250, or
  /// a goal of 2000, can only have been meant in ml already.
  static double? _timesUnit(String text, double amount) =>
      switch (parseNumber(text)) {
        final n? when n < amount => convert(n, amount),
        final n => n,
      };

  double _usualOf(double amount) => switch (_timesUnit(_usual.text, amount)) {
    final n? when n > 0 => n,
    _ => amount,
  };

  /// Takes the number out of a unit such as "250 ml".
  void _split(double amount, String unit) => setState(() {
    _usual.text = _plain(_usualOf(amount));
    if (_timesUnit(_goal.text, amount) case final n?) _goal.text = _plain(n);
    _unit.text = unit;
    _wasSplit = true;
    _errors.clear();
  });

  /// Two trackers for the two numbers of a blood pressure.
  Future<void> _makeBoth() async {
    // A second tap can come before the button shows it is busy.
    if (_busy) return;
    final messenger = ScaffoldMessenger.of(context);
    final name = _name.text.trim();
    setState(() => _busy = true);
    final made = await _errors.trySaving(messenger, () async {
      await ref.read(repositoryProvider).createTrackers([
        for (final half in ['upper', 'lower'])
          TrackerDraft(
            name: '$name, $half',
            type: TrackerType.amount,
            unit: 'mmHg',
            showOnToday: _show,
            icon: _icon,
          ),
      ]);
      return true;
    });
    if (!mounted) return;
    setState(() => _busy = false);
    if (made == null) return;
    context.pop();
    showMessage(messenger, '$name, upper and lower, are ready to use');
  }

  Future<void> _save() async {
    // A second tap can come before the button shows it is busy.
    if (_busy) return;
    final messenger = ScaffoldMessenger.of(context);
    final repo = ref.read(repositoryProvider);
    final old = _old;
    setState(() => _busy = true);
    final result = await _errors.trySaving(messenger, () async {
      final draft = _draft();
      if (old == null) {
        await repo.createTracker(draft);
        return (saved: true, undo: null);
      }
      await repo.checkChange(old, draft);
      final change = await _askAbout(old, draft);
      if (change == null) return (saved: false, undo: null);
      final undo = change.startNew
          ? await repo.replaceTracker(old, draft)
          : await repo.updateTracker(
              old,
              draft,
              factor: change.factor,
              isConverted: _wasSplit,
            );
      return (saved: true, undo: undo);
    });
    if (!mounted) return;
    setState(() => _busy = false);
    if (result == null || !result.saved) return;
    context.pop();
    showMessage(
      messenger,
      old == null
          ? '${_name.text.trim()} is ready to use'
          : '${_name.text.trim()} saved',
      undo: result.undo,
    );
  }

  Future<ValueChange?> _askAbout(Tracker old, TrackerDraft draft) async {
    if (draft.type == old.type && draft.unit == old.unit) {
      return (factor: 1.0, startNew: false);
    }
    final repo = ref.read(repositoryProvider);
    final entries = await repo.entriesOf(old.id);
    final usuals = _usualsOf(await repo.usuals());
    if (!mounted) return null;
    return askAboutValues(
      context,
      old: old,
      type: draft.type,
      unit: draft.unit,
      entries: entries,
      usuals: usuals,
    );
  }

  Future<void> _pickIcon() async {
    final choice = await pickIcon(
      context,
      picked: Glyph.fromCode(_icon),
      suggested: _suggested,
    );
    if (choice == null || !mounted) return;
    setState(() => _icon = choice.picked?.code);
  }

  /// The one tapped last.
  Idea? _idea;

  void _use(Idea idea) => setState(() {
    _idea = idea;
    // The idea comes with its own.
    _icon = null;
    _name.text = idea.name;
    _type = idea.type;
    _unit.text = idea.unit ?? '';
    _usual.text = _plain(idea.usual);
    // A goal set for the idea before means nothing for this one.
    _goalKind = null;
    _goal.clear();
    _dayRule = null;
    _errors.clear();
    FocusScope.of(context).unfocus();
  });

  void _chooseGoal(GoalKind? kind) {
    final opens = _goalKind == null && kind != null;
    setState(() => _goalKind = kind);
    _errors.clear(InputField.goal);
    // The field for the number opens below what is on the screen.
    if (opens) _errors.reveal(InputField.goal);
  }

  Future<void> _delete(Tracker t) async {
    // A second tap can come before the button shows it is busy.
    if (_busy) return;
    setState(() => _busy = true);
    final done = await (t.hidden ? deleteTrackerForGood : deleteTracker)(
      context,
      ref,
      t,
    );
    if (!mounted) return;
    setState(() => _busy = false);
    // Not back to where you came from, which can be the form that logs it.
    if (done) context.go('/trackers');
  }

  /// A text field that shows what is wrong with it.
  Widget _field(
    InputField field,
    TextEditingController controller,
    String label, {
    String? hint,
    String? suffix,
    bool isNumber = false,
    bool autofocus = false,
    TextInputAction? action,
    TextCapitalization capitals = TextCapitalization.none,
  }) => TextField(
    key: _errors.keyOf(field),
    focusNode: _errors.focusOf(field),
    controller: controller,
    autofocus: autofocus,
    keyboardType: isNumber ? decimalPad : null,
    textInputAction: action,
    textCapitalization: capitals,
    onChanged: (_) => _errors.clear(field),
    decoration: InputDecoration(
      labelText: label,
      hintText: hint,
      suffixText: suffix,
      errorText: _errors[field],
      errorMaxLines: 8,
    ),
  );

  @override
  Widget build(BuildContext context) => KeepTyped(
    fields: [_name, _unit, _usual, _goal],
    changed: () => _state != _start,
    busy: _busy,
    child: Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: false,
        title: FittedTitle(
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
          : SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(sides, 8, sides, 20),
              child: ListenableBuilder(
                listenable: Listenable.merge([_errors, _name, _unit]),
                builder: (context, _) => Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: _parts(context),
                ),
              ),
            ),
    ),
  );

  List<Widget> _parts(BuildContext context) {
    final text = Theme.of(context).textTheme;
    // So that the ideas offer something new.
    final names = {
      for (final t in ref.watch(trackersProvider).value ?? const <Tracker>[])
        if (!t.hidden) t.name.toLowerCase(),
    };
    final old = _old;
    return [
      Row(
        children: [
          _IconButton(
            Glyph.fromCode(_icon) ?? _suggested,
            onPressed: _pickIcon,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: _field(
              InputField.name,
              _name,
              'Name',
              hint: 'Tea',
              autofocus: old == null,
              action: TextInputAction.next,
              capitals: TextCapitalization.sentences,
            ),
          ),
        ],
      ),
      // They stay after a tap, so that you can still pick another. Once you
      // type, they are only in the way.
      if (old == null && (_name.text.isEmpty || _name.text == _idea?.name))
        _Ideas(taken: names, chosen: _idea, onTap: _use),
      const SectionTitle('What do you record?'),
      TileGrid(
        tiles: [
          for (final t in TrackerType.values)
            _TypeTile(
              t,
              selected: _type == t,
              onTap: () => setState(() => _type = t),
            ),
        ],
      ),
      if (_type == TrackerType.amount) ..._amountParts(context),
      const SizedBox(height: 12),
      PlainCard(
        padding: EdgeInsets.zero,
        radius: 20,
        child: SwitchListTile(
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 14,
            vertical: 2,
          ),
          title: const Text('Show on Today'),
          value: _show,
          onChanged: (v) => setState(() => _show = v),
        ),
      ),
      if (old != null) ...[
        ..._usualParts(context, old),
        const SizedBox(height: 28),
        OutlinedButton.icon(
          onPressed: _busy ? null : () => _delete(old),
          icon: Icon(
            old.hidden
                ? Icons.delete_forever_outlined
                : Icons.delete_outline_rounded,
          ),
          label: Text(old.hidden ? 'Delete for good' : 'Delete tracker'),
        ),
        const SizedBox(height: 6),
        Text(
          old.hidden
              ? 'Its entries go too. You are asked first.'
              : 'What you logged with it stays in your history.',
          textAlign: TextAlign.center,
          style: text.bodySmall,
        ),
      ],
    ];
  }

  List<Widget> _amountParts(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final unit = _field(InputField.unit, _unit, 'Unit', hint: 'cup');
    final usual = _field(
      InputField.usual,
      _usual,
      'Usual amount',
      hint: '1',
      isNumber: true,
    );
    final reading = readingIn(_name.text);
    final units = reading != null && reading.isClear && reading.units.isNotEmpty
        ? reading.units
        : commonUnits;
    return [
      if (_old == null && isBloodPressure(_name.text)) ...[
        const SizedBox(height: 12),
        _Offer(
          'A blood pressure is two numbers, such as 120 over 80, and a tracker '
          'holds one. You can keep each in a tracker of its own.',
          button: 'Make two trackers',
          onPressed: _busy ? null : _makeBoth,
        ),
      ],
      const SizedBox(height: 20),
      // Large text needs the whole width for each.
      if (oneColumn(context)) ...[
        unit,
        const SizedBox(height: 16),
        usual,
      ] else
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(child: unit),
            const SizedBox(width: 12),
            Expanded(child: usual),
          ],
        ),
      if (splitUnit(_unit.text) case (amount: final n?, unit: final u)) ...[
        const SizedBox(height: 10),
        _Offer(
          'Did you mean ${formatAmount(n, u)} each time?',
          button: 'Change to $u, usually ${formatNumber(_usualOf(n))}',
          onPressed: () => _split(n, u),
        ),
      ],
      const SizedBox(height: 8),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final u in units)
            ChoiceChip(
              label: Text(u),
              selected: _unit.text.trim() == u,
              onSelected: (_) {
                _unit.text = u;
                _errors.clear(InputField.unit);
              },
            ),
        ],
      ),
      const SizedBox(height: 6),
      Text(
        'With a usual amount, you can log it with one tap from Today or Add.',
        style: text.bodySmall,
      ),
      if (_asksRule) ...[
        const SectionTitle('When you log twice in one day'),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final r in DayRule.values)
              ChoiceChip(
                label: Text(r.label),
                selected: _rule == r,
                onSelected: (_) => setState(() => _dayRule = r),
              ),
          ],
        ),
        const SizedBox(height: 6),
        Text(switch (_rule) {
          DayRule.sum => 'As for glasses of water: 1 and 2 make 3.',
          DayRule.latest =>
            'As for your weight: the last one of the day is what the day '
                'shows.',
        }, style: text.bodySmall),
      ],
      const SectionTitle('Daily goal, if you want one'),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final g in [null, ...GoalKind.values])
            ChoiceChip(
              label: Text(g?.label ?? 'None'),
              selected: _goalKind == g,
              onSelected: (_) => _chooseGoal(g),
            ),
        ],
      ),
      if (_goalKind case final kind?) ...[
        const SizedBox(height: 12),
        _field(
          InputField.goal,
          _goal,
          '${kind.label}, each day',
          suffix: _unit.text,
          isNumber: true,
        ),
      ],
    ];
  }

  List<Widget> _usualParts(BuildContext context, Tracker old) {
    final style = Theme.of(context).textTheme.bodySmall;
    final usuals = _usualsOf(ref.watch(usualsProvider).value);
    return [
      const SectionTitle('Usuals', detail: 'One tap on Add logs them'),
      if (usuals.isNotEmpty) ...[
        RowsCard(
          rows: [
            for (final u in usuals)
              ListTile(
                contentPadding: const EdgeInsets.only(left: 14, right: 4),
                title: Text(u.label),
                subtitle: Text(
                  [
                    formatValue(old, u.number, u.words),
                    if (u.tags.isNotEmpty) u.tags.join(', '),
                  ].join(' · '),
                  style: style,
                ),
                onTap: () => editUsual(context, old, u),
                trailing: IconButton(
                  tooltip: 'Remove ${u.label}',
                  icon: const Icon(Icons.close),
                  onPressed: () => _removeUsual(u),
                ),
              ),
          ],
        ),
        const SizedBox(height: 10),
      ],
      OutlinedButton.icon(
        onPressed: () => editUsual(context, old),
        icon: const Icon(Icons.add_rounded),
        label: const Text('New usual'),
      ),
    ];
  }

  List<Usual> _usualsOf(List<Usual>? all) => [
    for (final u in all ?? const <Usual>[])
      if (u.trackerId == _old?.id) u,
  ];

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

/// Something the form can do for you, with one button.
class _Offer extends StatelessWidget {
  const _Offer(this.text, {required this.button, required this.onPressed});
  final String text;
  final String button;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => PlainCard(
    radius: 20,
    color: Palette.of(context).tint,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(liveRegion: true, child: Text(text)),
        const SizedBox(height: 10),
        FilledButton(
          onPressed: onPressed,
          child: Text(button, textAlign: TextAlign.center),
        ),
      ],
    ),
  );
}

/// The tracker's icon, with a small pencil to show that it can be changed.
class _IconButton extends StatelessWidget {
  const _IconButton(this.glyph, {required this.onPressed});
  final Glyph glyph;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return IconButton(
      tooltip: 'Icon: ${glyph.shows}. Change it',
      padding: EdgeInsets.zero,
      onPressed: onPressed,
      icon: Stack(
        clipBehavior: Clip.none,
        children: [
          TrackerIcon.glyph(glyph, size: 72),
          Positioned(
            right: -4,
            bottom: -4,
            child: CircleAvatar(
              radius: 13,
              backgroundColor: colors.primary,
              child: Icon(Icons.edit, size: 15, color: colors.onPrimary),
            ),
          ),
        ],
      ),
    );
  }
}

/// Ready-made trackers. One tap fills in the form.
class _Ideas extends StatelessWidget {
  const _Ideas({
    required this.taken,
    required this.chosen,
    required this.onTap,
  });
  final Set<String> taken;
  final Idea? chosen;
  final ValueChanged<Idea> onTap;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      const SectionTitle('Or start with one of these'),
      Wrap(
        children: [
          for (final i in trackerIdeas)
            if (!taken.contains(i.name.toLowerCase()))
              _chip(context, i, Glyph.of(name: i.name, type: i.type)),
        ],
      ),
    ],
  );

  Widget _chip(BuildContext context, Idea idea, Glyph glyph) {
    final colours = Palette.of(context)[glyph.hue];
    return Ringed(
      selected: idea == chosen,
      radius: 17,
      child: ChoiceChip(
        selected: idea == chosen,
        avatar: Icon(glyph.icon, color: colours.on),
        label: Text(idea.name),
        labelStyle: Theme.of(context).textTheme.bodyLarge
            ?.copyWith(fontSize: 15, color: colours.on),
        color: WidgetStatePropertyAll(colours.block),
        side: BorderSide.none,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(17)),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 14),
        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
        onSelected: (_) => onTap(idea),
      ),
    );
  }
}

/// One kind of tracker, with an example of what it is good for.
class _TypeTile extends StatelessWidget {
  const _TypeTile(this.type, {required this.selected, required this.onTap});
  final TrackerType type;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final main = Theme.of(context).colorScheme.primary;
    final p = Palette.of(context);
    final text = Theme.of(context).textTheme;
    return MergeSemantics(
      child: Semantics(
        inMutuallyExclusiveGroup: true,
        selected: selected,
        button: true,
        child: Material(
          color: selected ? p.tint : p.card,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(22),
            side: BorderSide(
              color: selected ? main : Colors.transparent,
              width: 2,
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: Container(
              constraints: const BoxConstraints(minHeight: 112),
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(Glyph.ofType(type).icon, size: 26, color: main),
                      const Spacer(),
                      if (selected)
                        Icon(Icons.check_circle_rounded, color: main),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(type.label, style: text.titleMedium),
                  Text(
                    type.example,
                    style: text.bodySmall?.copyWith(
                      color: selected ? p.softOnTint : null,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
