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

  static String _plain(double? v) => v == null ? '' : plainNumber(v);

  @override
  void dispose() {
    for (final c in [_name, _unit, _usual, _goal]) {
      c.dispose();
    }
    super.dispose();
  }

  double? _number(TextEditingController c, String what, double? was) {
    if (c.text.trim().isEmpty) return null;
    return parseNumber(c.text, was: was) ??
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
      usualAmount: isAmount
          ? _number(_usual, 'usual amount', _old?.usualAmount)
          : null,
      goalKind: isAmount ? _goalKind : null,
      goalValue: isAmount && _goalKind != null
          ? _number(_goal, 'daily goal', _old?.goalValue)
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

  /// The one tapped last.
  Idea? _idea;

  void _use(Idea idea) => setState(() {
    _idea = idea;
    // The idea comes with its own.
    _icon = null;
    _iconPicked = true;
    _name.text = idea.name;
    _type = idea.type;
    _unit.text = idea.unit ?? '';
    _usual.text = _plain(idea.usual);
    // A goal set for the idea before means nothing for this one.
    _goalKind = null;
    _goal.clear();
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
    final unit = TextField(
      controller: _unit,
      decoration: const InputDecoration(labelText: 'Unit', hintText: 'cup'),
    );
    final usual = TextField(
      controller: _usual,
      keyboardType: pad,
      inputFormatters: numbers,
      decoration: const InputDecoration(
        labelText: 'Usual amount',
        hintText: '1',
      ),
    );
    return KeepTyped(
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
            : ListView(
                padding: const EdgeInsets.fromLTRB(sides, 8, sides, 20),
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
                      // They stay after a tap, so that you can still pick
                      // another. Once you type, they are only in the way.
                      builder: (_, _) =>
                          _name.text.isEmpty || _name.text == _idea?.name
                          ? _Ideas(taken: _names, chosen: _idea, onTap: _use)
                          : const SizedBox(),
                    ),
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
                  if (amount) ...[
                    gap,
                    // Large text needs the whole width for each.
                    if (oneColumn(context)) ...[
                      unit,
                      const SizedBox(height: 16),
                      usual,
                    ] else
                      Row(
                        children: [
                          Expanded(child: unit),
                          const SizedBox(width: 12),
                          Expanded(child: usual),
                        ],
                      ),
                    const SizedBox(height: 8),
                    ListenableBuilder(
                      listenable: _unit,
                      builder: (_, _) => Wrap(
                        spacing: 8,
                        runSpacing: 8,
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
                      'from Today or Add.',
                      style: text.bodySmall,
                    ),
                    const SectionTitle('Daily goal, if you want one'),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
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
                  if (usuals.isNotEmpty) ...[
                    const SectionTitle('Usuals'),
                    RowsCard(
                      rows: [
                        for (final u in usuals)
                          ListTile(
                            contentPadding: const EdgeInsets.only(
                              left: 14,
                              right: 4,
                            ),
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
