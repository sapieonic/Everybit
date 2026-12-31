import 'package:drift/drift.dart' show Value;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../data/database.dart';
import '../data/repository.dart';
import '../domain/day.dart';
import '../domain/quick_items.dart';
import '../domain/summary.dart';
import '../domain/tracker_type.dart';
import '../domain/typed_amount.dart';
import '../domain/units.dart';
import 'common.dart';
import 'day_line.dart';
import 'form_draft.dart';
import 'form_errors.dart';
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

  /// Null means now.
  final Moment? at;

  @override
  ConsumerState<EntryScreen> createState() => _EntryScreenState();
}

/// What the form holds. A choice goes with the type it was made for: a yes is
/// not a rating of 1.
typedef _Input = ({
  String value,
  String note,
  String tags,
  (TrackerType, double)? choice,

  /// Null means "now".
  Moment? at,
  bool asUsual,
  String usualName,
});

class _EntryScreenState extends ConsumerState<EntryScreen> with KeepsDraft {
  final _value = TextEditingController();
  final _note = TextEditingController();
  final _tags = TextEditingController();
  final _usualName = TextEditingController();
  final _errors = FormErrors();
  final _whenKey = GlobalKey();
  Tracker? _tracker;
  Entry? _old;
  (TrackerType, double)? _choice; // Yes/no or rating.
  Moment? _chosen; // Null means "now".
  List<String> _known = const [];
  bool _saveUsual = false;
  bool _busy = false;
  bool _missing = false;

  /// Whether this was filled in from a draft.
  bool _restored = false;

  /// The unit that the amount you typed was meant in. Null while the amount is
  /// the app's own.
  ({String? unit})? _typedFor;

  /// What the app filled in itself. Whatever differs from it is yours.
  _Input? _start;

  _Input get _input => (
    value: _value.text,
    note: _note.text,
    tags: _tags.text,
    choice: _choice,
    at: _chosen,
    asUsual: _saveUsual,
    usualName: _usualName.text,
  );

  bool get _changed => _input != _start;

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
    final tracker = id == null ? null : await repo.tracker(id);
    final known = await repo.knownTags();
    // The draft of a deleted tracker waits until that is back.
    final deleted = tracker?.hidden ?? true;
    final draft = widget.entryId == null && deleted ? null : await takeDraft();
    if (!mounted) return;
    if (tracker == null) return setState(() => _missing = true);
    setState(() {
      _tracker = tracker;
      _old = old;
      _known = known;
      _show(_start = _fresh(tracker, old));
      if (draft != null) _restore(draft);
    });
  }

  /// What the form starts with.
  _Input _fresh(Tracker t, Entry? old) {
    final amount = old == null ? t.usualAmount : old.number;
    return (
      value: switch (t.type) {
        TrackerType.amount when amount != null => plainNumber(amount),
        TrackerType.words => old?.words ?? '',
        _ => '',
      },
      note: old?.note ?? '',
      tags: old?.tags.join(', ') ?? '',
      choice: switch (t.type) {
        TrackerType.yesNo => (t.type, old?.number ?? 1),
        TrackerType.rating when old != null => (t.type, old.number!),
        _ => null,
      },
      at: old == null ? widget.at : momentOf(old),
      asUsual: false,
      usualName: '',
    );
  }

  void _show(_Input input) {
    for (final (field, text) in [
      (_value, input.value),
      (_note, input.note),
      (_tags, input.tags),
      (_usualName, input.usualName),
    ]) {
      if (field.text != text) field.text = text;
    }
    _choice = input.choice;
    _chosen = input.at;
    _saveUsual = input.asUsual;
    if (input.value != _start?.value) return;
    _typedFor = null;
    if (_tracker!.type == TrackerType.amount && _old == null) {
      // So that you can type over it.
      _value.selection = TextSelection(
        baseOffset: 0,
        extentOffset: _value.text.length,
      );
    }
  }

  /// Follows the tracker when it changes while this is open, by the pencil or
  /// by undoing that. What you typed stays.
  Future<void> _follow() async {
    final before = _tracker;
    if (before == null || _busy) return;
    final repo = ref.read(repositoryProvider);
    final now = await repo.tracker(before.id);
    // Its number may have been converted. An entry that has gone is noticed
    // when you save.
    final old = _old == null ? null : await repo.entry(_old!.id) ?? _old;
    if (!mounted || _busy || before != _tracker) return;
    if (now == null) return setState(() => _missing = true);
    if (now == before && old == _old && !_missing) return;
    final (was, mine, next) = (_start!, _input, _fresh(now, old));
    T keep<T>(T mine, T was, T next) => mine == was ? next : mine;
    _errors.clear();
    setState(() {
      _missing = false;
      _tracker = now;
      _old = old;
      _start = next;
      _show(
        _fitting((
          value: keep(mine.value, was.value, next.value),
          note: keep(mine.note, was.note, next.note),
          tags: keep(mine.tags, was.tags, next.tags),
          choice: keep(mine.choice, was.choice, next.choice),
          at: keep(mine.at, was.at, next.at),
          asUsual: mine.asUsual,
          usualName: mine.usualName,
        ), from: before),
      );
    });
  }

  /// Makes what was typed for the tracker [from] fit the one of now, without
  /// losing any of it.
  _Input _fitting(_Input mine, {required Tracker from}) {
    final type = _tracker!.type;
    final choosing = type == TrackerType.yesNo || type == TrackerType.rating;
    final typed = choosing ? mine.value.trim() : '';
    final unit = from.type == TrackerType.amount ? from.unit : null;
    return (
      value: choosing ? '' : mine.value,
      // There is no field for it any more.
      note: [
        if (typed.isNotEmpty) [typed, ?unit].join(' '),
        if (mine.note.isNotEmpty) mine.note,
      ].join(' · '),
      tags: mine.tags,
      choice: choosing && mine.choice?.$1 != type
          ? _start!.choice
          : mine.choice,
      at: mine.at,
      asUsual: mine.asUsual,
      usualName: mine.usualName,
    );
  }

  @override
  String get draftPath => widget.entryId == null
      ? '/log/${widget.trackerId}'
      : '/entry/${widget.entryId}';

  @override
  String get draftTitle => _tracker!.name;

  /// Only what you changed, with the type and unit it was meant for.
  @override
  Map<String, Object?>? get draft {
    final (t, was, mine) = (_tracker, _start, _input);
    if (t == null || was == null || _busy || _missing || !_changed) return null;
    // It would replace the draft that waits for this tracker.
    if (_old == null && t.hidden) return null;
    final typed = mine.value != was.value;
    // "Now" is the time you were logging, not the time you come back.
    final at = _old == null || mine.at != was.at ? _moment : null;
    return {
      'type': t.type.code,
      'unit': typed && _typedFor != null ? _typedFor!.unit : t.unit,
      if (typed) 'value': mine.value,
      if (mine.note != was.note) 'note': mine.note,
      if (mine.tags != was.tags) 'tags': mine.tags,
      if (mine.choice != was.choice) 'choice': mine.choice?.$2,
      'at': at?.utc.millisecondsSinceEpoch,
      'offset': at?.offset.inMinutes,
      'as_usual': mine.asUsual,
      'usual_name': mine.usualName,
    };
  }

  void _restore(Map<String, Object?> draft) {
    final was = _start!;
    final type = TrackerType.fromCode(draft['type']! as String);
    final unit = draft['unit'] as String?;
    final value = draft['value'] as String?;
    final choice = draft['choice'] as num?;
    _show(
      _fitting((
        value: value ?? was.value,
        note: draft['note'] as String? ?? was.note,
        tags: draft['tags'] as String? ?? was.tags,
        choice: choice == null ? was.choice : (type, choice.toDouble()),
        at: switch (draft['at']) {
          final int ms => Moment(
            DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true),
            Duration(minutes: draft['offset']! as int),
          ),
          _ => was.at,
        },
        asUsual: draft['as_usual']! as bool,
        usualName: draft['usual_name']! as String,
      ), from: _tracker!.copyWith(type: type, unit: Value(unit))),
    );
    if (value != null && type == TrackerType.amount) _typedFor = (unit: unit);
    _restored = true;
  }

  void _startOver() {
    _errors.clear();
    setState(() {
      _restored = false;
      _show(_start!);
    });
  }

  @override
  void dispose() {
    for (final c in [_value, _note, _tags, _usualName]) {
      c.dispose();
    }
    _errors.dispose();
    super.dispose();
  }

  List<String> get _tagList => _tags.text.split(',');

  Future<void> _save() async {
    // A second tap can come before the button shows it is busy, and Done on the
    // keyboard always works.
    if (_busy) return;
    final t = _tracker!, old = _old;
    final messenger = ScaffoldMessenger.of(context);
    final at = _moment;
    if (WhenField.isInFuture(at, _now)) {
      _scrollTo(_whenKey);
      return showMessage(messenger, WhenField.notYet);
    }
    final typed = _value.text;
    final number = switch (t.type) {
      TrackerType.words => null,
      TrackerType.amount => parseNumber(
        typed,
        was: old == null ? t.usualAmount : old.number,
      ),
      _ => _choice?.$2,
    };
    final words = t.type == TrackerType.words ? typed : null;
    setState(() => _busy = true);
    final repo = ref.read(repositoryProvider);
    final undo = await _errors.trySaving(messenger, () async {
      if (t.type == TrackerType.amount && number == null) {
        throw InvalidValue(amountProblem(typed), field: InputField.value);
      }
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
          label: name.isEmpty ? shortValue(t, number, words) : name,
          number: number,
          words: words,
          tags: _tagList,
        ),
      );
    });
    if (!mounted) return;
    setState(() => _busy = false);
    // The tracker may have changed in the meantime.
    if (undo == null) return _follow();
    context.pop();
    showMessage(
      messenger,
      '${t.name}, ${shortValue(t, number, words)} '
      '${old == null ? 'added' : 'saved'}'
      '${toDay(at.day, LocalDay.ofWall(_now))}',
      undo: undo,
    );
  }

  /// For its unit, its goal and so on.
  Future<void> _editTracker() async {
    await context.push('/tracker/${_tracker!.id}');
    if (mounted) await _follow();
  }

  Future<void> _delete() async {
    if (_busy) return;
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
    // Until 04:00, "now" counts towards the day before.
    ref.watch(todayProvider);
    ref.listen(trackersProvider, (_, _) => _follow());
    final t = _tracker;
    if (t == null || _missing) {
      return Scaffold(
        appBar: AppBar(),
        body: _missing
            ? const Center(child: Text('This entry is no longer here.'))
            : null,
      );
    }
    final text = Theme.of(context).textTheme;
    const gap = SizedBox(height: 20);
    final top = largeText(context) ? 72.0 : kToolbarHeight;
    return KeepTyped(
      fields: [_value, _note, _tags, _usualName],
      changed: () => _changed,
      busy: _busy,
      child: Scaffold(
        appBar: AppBar(
          toolbarHeight: top,
          title: Row(
            children: [
              // Large text needs the room.
              if (!oneColumn(context)) ...[
                TrackerIcon(t, size: 40),
                const SizedBox(width: 12),
              ],
              Flexible(child: _Name(t.name, height: top)),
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
        body: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(sides, 12, sides, 20),
          child: ListenableBuilder(
            listenable: _errors,
            builder: (context, _) => Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (_restored) DraftNotice(onStartOver: _startOver),
                KeyedSubtree(
                  key: _errors.keyOf(InputField.value),
                  child: _valueField(t),
                ),
                gap,
                WhenField(
                  key: _whenKey,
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
                // An entry keeps its tags when its tracker gets another type,
                // and so do those you typed.
                if (t.type == TrackerType.words ||
                    _start!.tags.isNotEmpty ||
                    _tags.text.isNotEmpty) ...[
                  gap,
                  TextField(
                    controller: _tags,
                    decoration: const InputDecoration(
                      labelText: 'Tags',
                      hintText: 'late, travel',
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
                    key: _errors.keyOf(InputField.usualName),
                    controller: _usualName,
                    focusNode: _errors.focusOf(InputField.usualName),
                    onChanged: (_) => _errors.clear(InputField.usualName),
                    textCapitalization: TextCapitalization.sentences,
                    decoration: InputDecoration(
                      labelText: 'Name for the usual',
                      hintText: 'Breakfast',
                      errorText: _errors[InputField.usualName],
                      errorMaxLines: 3,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _keepAsUsual(bool keep) {
    setState(() => _saveUsual = keep);
    // The name comes last, where Save and the keyboard would hide it.
    if (keep) _scrollTo(_errors.keyOf(InputField.usualName));
  }

  void _scrollTo(GlobalKey key) =>
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final there = key.currentContext;
        if (there == null || !there.mounted) return;
        Scrollable.ensureVisible(
          there,
          alignment: 1,
          duration: const Duration(milliseconds: 200),
        );
      });

  /// Adds a tag, or finishes the one you began: "out" becomes "outside food".
  void _addTag(String tag) {
    final typed = [for (final t in _tagList) t.trim()];
    final last = typed.last.toLowerCase();
    if (tag.startsWith(last) && !_known.contains(last)) typed.removeLast();
    typed.removeWhere((t) => t.isEmpty);
    if (!typed.any((t) => t.toLowerCase() == tag)) typed.add(tag);
    final text = typed.join(', ');
    _tags.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
  }

  /// Says it when the unit is no longer the one you typed the amount in.
  String? _otherUnit(Tracker t) {
    final typed = _typedFor;
    if (typed == null || sameUnit(typed.unit, t.unit)) return null;
    return switch ((typed.unit, t.unit)) {
      (null, final now) => 'You typed this before the unit was $now.',
      (final before, null) => 'You typed this when the unit was $before.',
      (final before, final now) =>
        'You typed this when the unit was $before. Now it is $now.',
    };
  }

  Widget _valueField(Tracker t) {
    final error = _errors[InputField.value];
    Widget chosen(Map<int, String> options, [String? hint]) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _choices(t.type, options),
        if (hint != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 6, 4, 0),
            child: Text(hint, style: Theme.of(context).textTheme.bodySmall),
          ),
        ErrorLine(error),
      ],
    );
    return switch (t.type) {
      TrackerType.amount => TextField(
        controller: _value,
        focusNode: _errors.focusOf(InputField.value),
        autofocus: _old == null,
        keyboardType: decimalPad,
        textInputAction: TextInputAction.done,
        onChanged: (_) {
          _errors.clear(InputField.value);
          setState(() => _typedFor = (unit: t.unit));
        },
        onSubmitted: (_) => _save(),
        style: Theme.of(context).textTheme.headlineSmall,
        decoration: InputDecoration(
          labelText: 'Amount',
          suffixText: t.unit,
          errorText: error,
          errorMaxLines: 8,
          helperText: _otherUnit(t),
          helperMaxLines: 8,
        ),
      ),
      TrackerType.words => TextField(
        controller: _value,
        focusNode: _errors.focusOf(InputField.value),
        autofocus: _old == null,
        minLines: 2,
        maxLines: 5,
        textCapitalization: TextCapitalization.sentences,
        onChanged: (_) => _errors.clear(InputField.value),
        decoration: InputDecoration(
          labelText: 'What was it?',
          errorText: error,
          errorMaxLines: 3,
        ),
      ),
      TrackerType.yesNo => chosen({1: 'Yes', 0: 'No'}),
      TrackerType.rating => chosen({
        for (var i = 1; i <= 5; i++) i: '$i',
      }, '1 is low, 5 is high'),
    };
  }

  Widget _choices(TrackerType type, Map<int, String> options) => Wrap(
    spacing: 8,
    runSpacing: 8,
    children: [
      for (final MapEntry(:key, :value) in options.entries)
        ChoiceChip(
          label: Text(value),
          selected: _choice == (type, key.toDouble()),
          onSelected: (_) {
            _errors.clear(InputField.value);
            setState(() => _choice = (type, key.toDouble()));
          },
        ),
    ],
  );
}

/// The name of the tracker at the top, whole. A long one takes several lines
/// and gets smaller letters, as names often differ only at the end.
class _Name extends StatelessWidget {
  const _Name(this.name, {required this.height});
  final String name;

  /// How high it may be. An app bar doesn't say.
  final double height;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final style = DefaultTextStyle.of(context).style;
      final painter = TextPainter(
        textDirection: Directionality.of(context),
        textScaler: MediaQuery.textScalerOf(context),
      );
      var size = style.fontSize!;
      for (; size > 11; size--) {
        painter
          ..text = TextSpan(
            text: name,
            style: style.copyWith(fontSize: size),
          )
          ..layout(maxWidth: box.maxWidth);
        if (painter.minIntrinsicWidth <= box.maxWidth &&
            painter.height <= height) {
          break;
        }
      }
      painter.dispose();
      return Text(
        name,
        softWrap: true,
        overflow: TextOverflow.clip,
        style: style.copyWith(fontSize: size),
      );
    },
  );
}
