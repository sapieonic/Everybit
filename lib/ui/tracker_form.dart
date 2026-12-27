import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../data/database.dart';
import '../data/repository.dart';
import '../domain/retype.dart';
import '../domain/summary.dart';
import '../domain/tracker_type.dart';
import 'common.dart';
import 'icon_picker.dart';
import 'providers.dart';
import 'retype_dialog.dart';
import 'theme.dart';
import 'tracker_icon.dart';
import 'tracker_ideas.dart';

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

  /// Null means the one that suits the name.
  Glyph? _icon;
  bool _iconPicked = false;
  bool _busy = false;
  late bool _ready = widget.trackerId == null;
  Tracker? _old;

  /// Names in use, so that the ideas offer something new.
  Set<String> _names = const {};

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
      _icon = Glyph.values.where((g) => g.code == t.icon).firstOrNull;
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

  Glyph get _suggested => Glyph.forName(_name.text) ?? Glyph.ofType(_type);

  TrackerDraft _draft() {
    final isAmount = _type == TrackerType.amount;
    final unit = _unit.text.trim();
    return TrackerDraft(
      name: _name.text,
      type: _type,
      unit: isAmount && unit.isNotEmpty ? unit : null,
      usualAmount: isAmount ? _number(_usual, 'usual amount') : null,
      goalKind: isAmount ? _goalKind : null,
      goalValue: isAmount && _goalKind != null
          ? _number(_goal, 'daily goal')
          : null,
      showOnToday: _show,
      // An icon this version doesn't know stays, unless you pick another.
      icon: _icon?.code ?? (_iconPicked ? null : _old?.icon),
    );
  }

  Future<void> _save() async {
    final messenger = ScaffoldMessenger.of(context);
    final repo = ref.read(repositoryProvider);
    final old = _old;
    setState(() => _busy = true);
    final result = await trySaving(messenger, () async {
      final draft = _draft();
      if (old == null) {
        await repo.createTracker(draft);
        return (saved: true, undo: null);
      }
      final factor = await _askAbout(old, draft);
      if (factor == null) return (saved: false, undo: null);
      final undo = await repo.updateTracker(
        old,
        _converted(old, draft, factor),
        factor: factor,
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

  Future<double?> _askAbout(Tracker old, TrackerDraft draft) async {
    if (draft.type == old.type && draft.unit == old.unit) return 1;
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

  /// The usual amount and the goal are converted as well, unless you have just
  /// typed new ones.
  static TrackerDraft _converted(Tracker old, TrackerDraft d, double factor) {
    double? follow(double? typed, double? before) =>
        typed == null || typed != before ? typed : convert(typed, factor);
    return TrackerDraft(
      name: d.name,
      type: d.type,
      unit: d.unit,
      usualAmount: follow(d.usualAmount, old.usualAmount),
      goalKind: d.goalKind,
      goalValue: follow(d.goalValue, old.goalValue),
      showOnToday: d.showOnToday,
      icon: d.icon,
    );
  }

  Future<void> _pickIcon() async {
    final choice = await pickIcon(
      context,
      picked: _icon,
      suggested: _suggested,
    );
    if (choice == null || !mounted) return;
    setState(() {
      _icon = choice.picked;
      _iconPicked = true;
    });
  }

  void _use(Idea idea) => setState(() {
    _name.text = idea.name;
    _type = idea.type;
    _unit.text = idea.unit ?? '';
    _usual.text = _plain(idea.usual);
    FocusScope.of(context).unfocus();
  });

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final amount = _type == TrackerType.amount;
    final usuals = _usualsOf(ref.watch(usualsProvider).value);
    _names = {
      for (final t in ref.watch(trackersProvider).value ?? const <Tracker>[])
        if (!t.hidden) t.name.toLowerCase(),
    };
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
                  Row(
                    children: [
                      ListenableBuilder(
                        listenable: _name,
                        builder: (_, _) => _IconButton(
                          _icon ?? _suggested,
                          onPressed: _pickIcon,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: TextField(
                          controller: _name,
                          autofocus: _old == null,
                          textCapitalization: TextCapitalization.sentences,
                          textInputAction: TextInputAction.next,
                          decoration: const InputDecoration(
                            labelText: 'Name',
                            hintText: 'Tea',
                          ),
                        ),
                      ),
                    ],
                  ),
                  if (_old == null)
                    ListenableBuilder(
                      listenable: _name,
                      builder: (_, _) => _name.text.isEmpty
                          ? _Ideas(taken: _names, onTap: _use)
                          : const SizedBox(),
                    ),
                  gap,
                  Text('What do you record?', style: text.titleMedium),
                  const SizedBox(height: 8),
                  for (final t in TrackerType.values)
                    _TypeTile(
                      t,
                      selected: _type == t,
                      onTap: () => setState(() => _type = t),
                    ),
                  if (amount) ...[
                    gap,
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _unit,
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
                    const SizedBox(height: 8),
                    ListenableBuilder(
                      listenable: _unit,
                      builder: (_, _) => Wrap(
                        spacing: 8,
                        children: [
                          for (final u in commonUnits)
                            ChoiceChip(
                              label: Text(u),
                              selected: _unit.text.trim() == u,
                              onSelected: (_) => _unit.text = u,
                            ),
                        ],
                      ),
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
          TrackerIcon.glyph(glyph, size: 56),
          Positioned(
            right: -4,
            bottom: -4,
            child: CircleAvatar(
              radius: 11,
              backgroundColor: colors.primary,
              child: Icon(Icons.edit, size: 13, color: colors.onPrimary),
            ),
          ),
        ],
      ),
    );
  }
}

/// Ready-made trackers. One tap fills in the form.
class _Ideas extends StatelessWidget {
  const _Ideas({required this.taken, required this.onTap});
  final Set<String> taken;
  final ValueChanged<Idea> onTap;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      const SizedBox(height: 20),
      Text('Or start with one of these', style: _title(context)),
      const SizedBox(height: 8),
      Wrap(
        spacing: 8,
        children: [
          for (final i in trackerIdeas)
            if (!taken.contains(i.name.toLowerCase()))
              ActionChip(
                avatar: Icon(
                  Glyph.of(name: i.name, type: i.type).icon,
                  color: Theme.of(context).colorScheme.primary,
                ),
                label: Text(i.name),
                onPressed: () => onTap(i),
              ),
        ],
      ),
    ],
  );

  static TextStyle? _title(BuildContext context) =>
      Theme.of(context).textTheme.titleMedium;
}

/// One kind of tracker, with an example of what it is good for.
class _TypeTile extends StatelessWidget {
  const _TypeTile(this.type, {required this.selected, required this.onTap});
  final TrackerType type;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: MergeSemantics(
        child: Semantics(
          inMutuallyExclusiveGroup: true,
          child: ListTile(
            selected: selected,
            onTap: onTap,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
              side: BorderSide(
                color: selected ? colors.primary : Palette.of(context).line,
                width: selected ? 2 : 1,
              ),
            ),
            leading: TrackerIcon.glyph(Glyph.ofType(type)),
            title: Text(type.label),
            subtitle: Text(
              type.example,
              style: Theme.of(context).textTheme.bodySmall,
            ),
            trailing: selected
                ? Icon(Icons.check_circle, color: colors.primary)
                : null,
          ),
        ),
      ),
    );
  }
}
