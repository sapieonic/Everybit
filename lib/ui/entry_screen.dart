import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../data/database.dart';
import '../data/repository.dart';
import '../domain/day.dart';
import '../domain/summary.dart';
import '../domain/tracker_type.dart';
import 'common.dart';
import 'day_line.dart';
import 'providers.dart';
import 'tracker_icon.dart';

/// Adds an entry to a tracker, or edits one.
class EntryScreen extends ConsumerStatefulWidget {
  const EntryScreen.add({super.key, required this.trackerId, this.at})
    : entryId = null;
  const EntryScreen.edit({super.key, required String this.entryId})
    : trackerId = null,
      at = null;

  final String? trackerId;
  final String? entryId;
  final Moment? at;

  @override
  ConsumerState<EntryScreen> createState() => _EntryScreenState();
}

class _EntryScreenState extends ConsumerState<EntryScreen> {
  final _value = TextEditingController();
  final _note = TextEditingController();
  final _tags = TextEditingController();
  final _usualName = TextEditingController();
  final _usualNameKey = GlobalKey();
  Tracker? _tracker;
  Entry? _old;
  double? _choice; // Yes/no or rating.
  Moment? _chosen; // Null means "now".
  List<String> _known = const [];
  bool _saveUsual = false;
  bool _busy = false;
  bool _missing = false;

  /// What was here before you changed anything.
  Object? _start;
  Object get _state =>
      (_value.text, _note.text, _tags.text, _choice, _chosen, _saveUsual);

  DateTime get _now => ref.read(nowProvider)();
  Moment get _moment => _chosen ?? Moment.fromLocal(_now);

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final repo = ref.read(repositoryProvider);
    final old = widget.entryId == null
        ? null
        : await repo.entry(widget.entryId!);
    final id = old?.trackerId ?? widget.trackerId;
    final tracker = (await repo.trackers()).where((t) => t.id == id);
    final known = await repo.knownTags();
    if (!mounted) return;
    if (tracker.isEmpty) return setState(() => _missing = true);
    setState(() => _fill(tracker.single, old, known));
    _start = _state;
  }

  void _fill(Tracker t, Entry? old, List<String> known) {
    _tracker = t;
    _known = known;
    _old = old;
    if (old != null) {
      _chosen = momentOf(old);
      _note.text = old.note ?? '';
      _tags.text = old.tags.join(', ');
      switch (t.type) {
        case TrackerType.amount:
          _value.text = plainNumber(old.number!);
        case TrackerType.words:
          _value.text = old.words!;
        case TrackerType.yesNo || TrackerType.rating:
          _choice = old.number;
      }
      return;
    }
    _chosen = widget.at;
    final day = ref.read(shownDayProvider);
    if (_chosen == null && day != ref.read(todayProvider)) {
      final now = _now;
      _chosen = Moment.fromPhoneWall(day.wallAt(now.hour, now.minute));
    }
    if (t.type == TrackerType.amount && t.usualAmount != null) {
      _value.text = plainNumber(t.usualAmount!);
      _value.selection = TextSelection(
        baseOffset: 0,
        extentOffset: _value.text.length,
      );
    }
    if (t.type == TrackerType.yesNo) _choice = 1;
  }

  @override
  void dispose() {
    for (final c in [_value, _note, _tags, _usualName]) {
      c.dispose();
    }
    super.dispose();
  }

  List<String> get _tagList => _tags.text.split(',');

  Future<void> _save() async {
    final t = _tracker!, old = _old;
    final messenger = ScaffoldMessenger.of(context);
    final at = _moment;
    if (WhenField.isInFuture(at, _now)) {
      return showMessage(messenger, WhenField.notYet);
    }
    final typed = _value.text;
    final number = switch (t.type) {
      TrackerType.words => null,
      TrackerType.amount => parseNumber(
        typed,
        was: old == null ? t.usualAmount : old.number,
      ),
      _ => _choice,
    };
    final words = t.type == TrackerType.words ? typed : null;
    if (t.type == TrackerType.amount && number == null) {
      return showMessage(
        messenger,
        'Enter an amount with up to two decimals, such as 1500 or 1.5.',
      );
    }
    setState(() => _busy = true);
    final repo = ref.read(repositoryProvider);
    final undo = await trySaving(messenger, () async {
      checkValue(t.type, number, words);
      Future<Undoable> change() async {
        if (old != null) {
          return repo.editEntry(
            old,
            t,
            at: at,
            number: number,
            words: words,
            note: _note.text,
            tags: _tagList,
          );
        }
        final (_, undo) = await repo.addEntry(
          t,
          at: at,
          number: number,
          words: words,
          note: _note.text,
          tags: _tagList,
        );
        return undo;
      }

      if (!_saveUsual) return change();
      final name = _usualName.text.trim();
      return repo.withUsual(
        change,
        () => repo.addUsual(
          t,
          label: name.isEmpty ? shorten(formatValue(t, number, words)) : name,
          number: number,
          words: words,
          tags: _tagList,
        ),
      );
    });
    if (!mounted) return;
    setState(() => _busy = false);
    if (undo == null) return;
    context.pop();
    showMessage(
      messenger,
      '${t.name}, ${shorten(formatValue(t, number, words))} '
      '${old == null ? 'added' : 'saved'}'
      '${toDay(at.day, LocalDay.ofWall(_now))}',
      undo: undo,
    );
  }

  /// For its unit, its goal and so on. What you typed here stays, unless the
  /// tracker asks for something else afterwards.
  Future<void> _editTracker() async {
    final before = _tracker!;
    await context.push('/tracker/${before.id}');
    final all = await ref.read(repositoryProvider).trackers();
    if (!mounted) return;
    final now = all.where((t) => t.id == before.id).firstOrNull;
    if (now == null) return setState(() => _missing = true);
    final untouched = _state == _start;
    setState(() {
      _tracker = now;
      if (now.type != before.type ||
          now.unit != before.unit ||
          untouched && now.usualAmount != before.usualAmount) {
        final chosen = _chosen;
        _value.clear();
        _choice = null;
        _fill(now, null, _known);
        _chosen = chosen;
      }
    });
    if (untouched) _start = _state;
  }

  Future<void> _delete() async {
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _busy = true);
    final undo = await trySaving(
      messenger,
      () => ref.read(repositoryProvider).deleteEntry(_old!),
    );
    if (!mounted) return;
    setState(() => _busy = false);
    if (undo == null) return;
    context.pop();
    showMessage(messenger, 'Entry deleted', undo: undo);
  }

  @override
  Widget build(BuildContext context) {
    final t = _tracker;
    if (t == null) {
      return Scaffold(
        appBar: AppBar(),
        body: _missing
            ? const Center(child: Text('This entry is no longer here.'))
            : null,
      );
    }
    final text = Theme.of(context).textTheme;
    const gap = SizedBox(height: 20);
    return KeepTyped(
      fields: [_value, _note, _tags],
      changed: () => _state != _start,
      busy: _busy,
      child: Scaffold(
        appBar: AppBar(
          title: Row(
            children: [
              TrackerIcon(t, size: 40),
              const SizedBox(width: 12),
              Flexible(child: Text(t.name)),
            ],
          ),
          actions: [
            if (_old == null)
              IconButton(
                tooltip: 'Edit tracker',
                icon: const Icon(Icons.edit_outlined),
                onPressed: _busy ? null : _editTracker,
              ),
            if (_old != null)
              IconButton(
                tooltip: 'Delete entry',
                icon: const Icon(Icons.delete_outline),
                onPressed: _busy ? null : _delete,
              ),
          ],
        ),
        bottomNavigationBar: BottomButton(
          label: 'Save',
          onPressed: _busy ? null : _save,
        ),
        body: ListView(
          padding: const EdgeInsets.fromLTRB(sides, 12, sides, 20),
          children: [
            _valueField(t),
            gap,
            WhenField(
              moment: _moment,
              now: _now,
              isNow: _chosen == null,
              onChanged: (wall) => setState(
                () => _chosen = _old == null
                    ? Moment.fromPhoneWall(wall)
                    : Moment.fromWall(wall, momentOf(_old!).offset),
              ),
            ),
            gap,
            TextField(
              controller: _note,
              textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(labelText: 'Note'),
            ),
            // An entry keeps its tags when its tracker gets another type.
            if (t.type == TrackerType.words ||
                (_old?.tags.isNotEmpty ?? false)) ...[
              gap,
              TextField(
                controller: _tags,
                decoration: const InputDecoration(
                  labelText: 'Tags',
                  hintText: 'outside food, travel',
                  helperText: 'Separate tags with commas',
                  helperMaxLines: 2,
                ),
              ),
              if (_known.isNotEmpty) ...[
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final tag in _known)
                      ActionChip(
                        label: Text(tag),
                        onPressed: () => _addTag(tag),
                      ),
                  ],
                ),
              ],
            ],
            gap,
            PlainCard(
              padding: EdgeInsets.zero,
              child: SwitchListTile(
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 4,
                ),
                title: const Text('Keep as a usual'),
                subtitle: Text(
                  'Log it with one tap from Add',
                  style: text.bodySmall,
                ),
                value: _saveUsual,
                onChanged: _keepAsUsual,
              ),
            ),
            if (_saveUsual) ...[
              const SizedBox(height: 14),
              TextField(
                key: _usualNameKey,
                controller: _usualName,
                textCapitalization: TextCapitalization.sentences,
                decoration: const InputDecoration(
                  labelText: 'Name for the usual',
                  hintText: 'Breakfast',
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  void _keepAsUsual(bool keep) {
    setState(() => _saveUsual = keep);
    if (!keep) return;
    // The name comes last, where Save and the keyboard would hide it.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final name = _usualNameKey.currentContext;
      if (name != null) {
        Scrollable.ensureVisible(
          name,
          alignment: 1,
          duration: const Duration(milliseconds: 200),
        );
      }
    });
  }

  void _addTag(String tag) {
    final now = [
      for (final t in _tagList)
        if (t.trim().isNotEmpty) t.trim(),
    ];
    if (!now.contains(tag)) _tags.text = [...now, tag].join(', ');
  }

  Widget _valueField(Tracker t) => switch (t.type) {
    TrackerType.amount => TextField(
      controller: _value,
      autofocus: _old == null,
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      inputFormatters: [FilteringTextInputFormatter.allow(RegExp('[0-9.,]'))],
      textInputAction: TextInputAction.done,
      onSubmitted: (_) => _save(),
      style: Theme.of(context).textTheme.headlineSmall,
      decoration: InputDecoration(labelText: 'Amount', suffixText: t.unit),
    ),
    TrackerType.words => TextField(
      controller: _value,
      autofocus: _old == null,
      minLines: 2,
      maxLines: 5,
      textCapitalization: TextCapitalization.sentences,
      decoration: const InputDecoration(labelText: 'What was it?'),
    ),
    TrackerType.yesNo => _choices({1: 'Yes', 0: 'No'}),
    TrackerType.rating => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _choices({for (var i = 1; i <= 5; i++) i: '$i'}),
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 6, 4, 0),
          child: Text(
            '1 is low, 5 is high',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ),
      ],
    ),
  };

  Widget _choices(Map<int, String> options) => Wrap(
    spacing: 8,
    runSpacing: 8,
    children: [
      for (final MapEntry(:key, :value) in options.entries)
        ChoiceChip(
          label: Text(value),
          selected: _choice == key,
          onSelected: (_) => setState(() => _choice = key.toDouble()),
        ),
    ],
  );
}
