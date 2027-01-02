import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../data/database.dart';
import '../domain/day.dart';
import '../domain/energy.dart';
import '../domain/food_estimate.dart';
import '../domain/summary.dart';
import '../platform/food_ai.dart';
import '../platform/food_photo.dart';
import 'calories_screen.dart' show formatKcal;
import 'common.dart';
import 'energy_providers.dart';
import 'day_line.dart';
import 'form_draft.dart';
import 'form_errors.dart';
import 'providers.dart';
import 'theme.dart';

/// Logs a meal with its calories, or changes one. You write them yourself, or
/// have the AI estimate them from a photo or from your words, and correct what
/// it says. Nothing is sent before you have agreed to that.
class FoodScreen extends ConsumerStatefulWidget {
  const FoodScreen.add({super.key, this.at}) : entryId = null;
  const FoodScreen.edit({super.key, required String this.entryId}) : at = null;

  /// Null means now.
  final Moment? at;
  final String? entryId;

  @override
  ConsumerState<FoodScreen> createState() => _FoodScreenState();
}

/// One thing you ate, as it stands in the form.
class _Row {
  _Row({this.was, this.isEstimate = false, this.photo})
    : name = TextEditingController(text: was?.name),
      portion = TextEditingController(text: was?.portion),
      kcal = TextEditingController(
        text: was?.kcal == null ? '' : plainNumber(was!.kcal!),
      );

  /// As it was filled in. Null for one you add yourself.
  final FoodItem? was;

  /// From the AI, and from which photo. Null for your words.
  final bool isEstimate;
  final FoodPhoto? photo;

  /// Whether you have changed anything, or it is yours altogether.
  bool isCorrected = false;
  bool _ownKcal = false;

  final TextEditingController name, portion, kcal;
  final kcalFocus = FocusNode();
  String? problem;

  late final all = [name, portion, kcal];
  bool get isBlank => all.every((c) => c.text.trim().isEmpty);
  double? get amount => parseNumber(kcal.text, was: was?.kcal, decimals: 0);

  /// Three pieces have half as much again as two. Not once you have given the
  /// calories yourself.
  void followPortion() {
    final (base, was) = (this.was?.kcal, this.was?.portion);
    if (_ownKcal || base == null || was == null) return;
    final ratio = portionRatio(was, portion.text);
    if (ratio == null) return;
    kcal.text = plainNumber(ratio == 1 ? base : (base * ratio).roundToDouble());
  }

  Map<String, Object?> toJson() => {
    'name': name.text,
    'portion': portion.text,
    'kcal': kcal.text,
    'estimate': isEstimate,
    'corrected': isCorrected,
    if (was case final w?) 'was': [w.name, w.portion, w.kcal],
    'own_kcal': _ownKcal,
  };

  factory _Row.fromJson(Map<String, Object?> json) {
    final row = _Row(
      was: switch (json['was']) {
        [final String name, final String portion, final num? kcal] => FoodItem(
          name: name,
          portion: portion,
          kcal: kcal?.toDouble(),
        ),
        _ => null,
      },
      isEstimate: json['estimate']! as bool,
    );
    row.name.text = json['name']! as String;
    row.portion.text = json['portion']! as String;
    row.kcal.text = json['kcal']! as String;
    row.isCorrected = json['corrected']! as bool;
    row._ownKcal = json['own_kcal']! as bool;
    return row;
  }

  void dispose() {
    for (final c in all) {
      c.dispose();
    }
    kcalFocus.dispose();
  }
}

class _FoodScreenState extends ConsumerState<FoodScreen> with KeepsDraft {
  final _words = TextEditingController();
  final _usualName = TextEditingController();
  final _usualKey = GlobalKey();
  final _itemsKey = GlobalKey();
  final _whenKey = GlobalKey();
  final _rows = <_Row>[];
  // To change a meal, you only need what is in it.
  late final FoodAi? _ai = widget.entryId == null
      ? ref.read(foodAiProvider)
      : null;
  Entry? _old;
  FoodPhoto? _photo;
  String? _remark;
  String? _aiProblem;
  String? _usualProblem;
  Moment? _chosen;
  bool _asUsual = false;
  bool _picking = false;
  bool _asking = false;
  bool _estimating = false;
  bool _busy = false;
  bool _missing = false;
  bool _restored = false;

  /// What the form began with. Null while it loads.
  String? _start;

  DateTime get _now => ref.read(nowProvider)();
  Moment get _moment => _chosen ?? Moment.fromLocal(_now);

  double get _total => _rows.fold(0, (sum, r) => sum + (r.amount ?? 0));

  Map<String, Object?> get _fields => {
    'words': _words.text,
    'rows': [
      for (final r in _rows)
        if (!r.isBlank) r.toJson(),
    ],
    'remark': _remark,
    'at': _chosen?.utc.millisecondsSinceEpoch,
    'offset': _chosen?.offset.inMinutes,
    'as_usual': _asUsual,
    'usual_name': _usualName.text,
  };

  bool get _changed =>
      _start != null && (_photo != null || jsonEncode(_fields) != _start);

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final id = widget.entryId;
    final old = id == null
        ? null
        : await ref.read(repositoryProvider).entry(id);
    final draft = await takeDraft();
    if (!mounted) return;
    if (id != null && old == null) return setState(() => _missing = true);
    setState(() {
      _old = old;
      _fresh();
      _start = jsonEncode(_fields);
      if (draft != null) _restore(draft);
    });
    if (_ai == null) return;
    // Android may have closed the app while the camera was open. Without a form
    // that waits for it, a photo is from another meal.
    final photo = ref.read(foodCameraProvider).lost();
    if (draft?['camera'] == true) {
      await _pick(() => photo);
    } else {
      await photo.then((_) {}, onError: (_) {});
    }
  }

  /// Fills in what the form begins with.
  void _fresh() {
    _clearRows();
    _words.clear();
    _usualName.clear();
    _photo = _remark = _aiProblem = _usualProblem = null;
    _asUsual = false;
    final old = _old;
    _chosen = old == null ? widget.at : momentOf(old);
    if (old != null) {
      for (final item in itemsOf(old.note, old.number)) {
        _rows.add(_Row(was: item));
      }
    } else if (_ai == null) {
      _rows.add(_Row());
    }
  }

  void _clearRows() {
    for (final r in [..._rows]) {
      _drop(r);
    }
  }

  @override
  String get draftPath =>
      widget.entryId == null ? '/food' : '/meal/${widget.entryId}';

  @override
  String get draftTitle => 'Food';

  @override
  Map<String, Object?>? get draft {
    if (_start == null || _busy || !(_changed || _picking)) return null;
    // "Now" is the time you were logging, not the time you come back.
    final at = _moment;
    return {
      ..._fields,
      'at': at.utc.millisecondsSinceEpoch,
      'offset': at.offset.inMinutes,
      // The photo itself is never kept.
      'camera': _picking,
    };
  }

  void _restore(Map<String, Object?> draft) {
    _clearRows();
    _words.text = draft['words']! as String;
    for (final r in draft['rows']! as List) {
      _rows.add(_Row.fromJson((r as Map).cast()));
    }
    if (_rows.isEmpty && _ai == null) _rows.add(_Row());
    _remark = draft['remark'] as String?;
    _chosen = Moment(
      DateTime.fromMillisecondsSinceEpoch(draft['at']! as int, isUtc: true),
      Duration(minutes: draft['offset']! as int),
    );
    _asUsual = draft['as_usual']! as bool;
    _usualName.text = draft['usual_name']! as String;
    _restored = true;
  }

  void _startOver() => setState(() {
    _restored = false;
    _fresh();
  });

  @override
  void dispose() {
    if (_estimating) _ai?.cancel();
    _words.dispose();
    _usualName.dispose();
    for (final r in _rows) {
      r.dispose();
    }
    super.dispose();
  }

  /// Whether there is a photo now.
  Future<bool> _pick(Future<FoodPhoto?> Function() how) async {
    if (_picking) return false;
    _picking = true;
    try {
      final photo = await how();
      if (photo == null || !mounted) return false;
      setState(() {
        _photo = photo;
        _aiProblem = null;
      });
      return true;
    } on PhotoException catch (e) {
      if (!mounted) return false;
      setState(
        () => _aiProblem = switch (e.problem) {
          PhotoProblem.noCamera =>
            'The camera can’t be opened. You can choose a photo instead, or '
                'describe the food.',
          PhotoProblem.unreadable =>
            'That picture can’t be read. Try another one.',
        },
      );
      return false;
    } finally {
      _picking = false;
    }
  }

  /// A photo goes to the AI as soon as there is one.
  Future<void> _pickAndEstimate(Future<FoodPhoto?> Function() how) async {
    if (await _pick(how) && mounted) await _estimate();
  }

  /// Asks once for each service, before anything goes there.
  Future<bool> _agreed(String host) async {
    final store = ref.read(energyStoreProvider);
    if (await store.agreedHost() == host) return true;
    if (!mounted) return false;
    final yes = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: const Text('Send this over the internet?'),
        content: Text(
          'For an estimate, Everybit sends your photo and the words you wrote '
          'here to $host. Nothing else goes along: none of your other entries, '
          'and not where or when the photo was taken.\n\n'
          'Everybit doesn’t keep the photo. What the service does with it is '
          'up to its own rules.\n\n'
          'From now on, this happens as soon as you take or choose a photo '
          'here, and each time you tap “Estimate calories”.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Agree and send'),
          ),
        ],
      ),
    );
    if (yes != true) return false;
    // If it can't be kept, the next time asks again.
    await store.setAgreedHost(host).onError((_, _) {});
    return true;
  }

  Future<void> _estimate() async {
    final ai = _ai!;
    if (_asking || _estimating) return;
    if (_photo == null && _words.text.trim().isEmpty) {
      setState(() => _aiProblem = 'Add a photo or a few words first.');
      return;
    }
    FocusScope.of(context).unfocus();
    _asking = true;
    final agreed = await _agreed(ai.host).whenComplete(() => _asking = false);
    if (!agreed || !mounted) return;
    setState(() {
      _estimating = true;
      _aiProblem = null;
    });
    String? problem;
    FoodEstimate? estimate;
    try {
      estimate = await ai.estimate(photo: _photo, words: _words.text.trim());
    } on FoodAiException catch (e) {
      problem = _problemWords(e.problem);
    } catch (_) {
      problem = _problemWords(FoodAiProblem.failed);
    }
    if (!mounted) return;
    setState(() {
      _estimating = false;
      _aiProblem = problem;
      if (estimate != null && estimate.items.isEmpty) {
        _aiProblem =
            'No food was found. Try another photo, or say what it was.';
      }
    });
    if (estimate != null && estimate.items.isNotEmpty) {
      await _fillIn(estimate, _photo);
    }
  }

  /// Puts [estimate] in the form. It takes the place of the one before, unless
  /// that would lose a correction or another plate: then you choose.
  Future<void> _fillIn(FoodEstimate estimate, FoodPhoto? photo) async {
    final before = [
      for (final r in _rows)
        if (r.isEstimate) r,
    ];
    var replace = true;
    if (before.any((r) => r.isCorrected || !identical(r.photo, photo))) {
      _asking = true;
      replace = await _askToReplace().whenComplete(() => _asking = false);
      if (!mounted) return;
    }
    setState(() {
      for (final r in [..._rows]) {
        if (r.isBlank || replace && before.contains(r)) _drop(r);
      }
      final rows = [
        for (final item in estimate.items)
          _Row(was: item, isEstimate: true, photo: photo),
      ];
      replace ? _rows.insertAll(0, rows) : _rows.addAll(rows);
      _remark = estimate.remark;
    });
    _scrollTo(_itemsKey, alignment: 0);
  }

  Future<bool> _askToReplace() async =>
      await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          scrollable: true,
          title: const Text('Keep the first estimate too?'),
          content: const Text(
            'Keep both if this is more food. Replace the first one if this is '
            'the same food again. What you corrected in it then goes too.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Replace it'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Keep both'),
            ),
          ],
        ),
      ) ??
      false;

  static String? _problemWords(FoodAiProblem p) => switch (p) {
    FoodAiProblem.cancelled => null,
    FoodAiProblem.offline =>
      'The AI service can’t be reached. Check your internet connection, or '
          'enter the calories yourself.',
    FoodAiProblem.slow =>
      'The AI service took too long. Try again, or enter the calories '
          'yourself.',
    FoodAiProblem.declined =>
      'The AI service won’t look at this photo or these words. Try others, or '
          'enter the calories yourself.',
    FoodAiProblem.setup =>
      'The AI service refused the request. The key, the model or the address '
          'that Everybit was built with may be wrong.',
    FoodAiProblem.busy =>
      'The AI service is busy, or its credit has run out. Try again later, or '
          'enter the calories yourself.',
    FoodAiProblem.unreadable =>
      'The answer made no sense. Try again, perhaps with a few words about '
          'the food.',
    FoodAiProblem.failed => 'That didn’t work. Please try again.',
  };

  void _scrollTo(GlobalKey key, {double alignment = 1}) =>
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final there = key.currentContext;
        if (there == null || !there.mounted) return;
        Scrollable.ensureVisible(
          there,
          alignment: alignment,
          duration: scrollTime(context),
        );
      });

  /// Takes a row out. Its fields are on the screen until the next frame.
  void _drop(_Row r) {
    _rows.remove(r);
    WidgetsBinding.instance.addPostFrameCallback((_) => r.dispose());
  }

  void _addRow() {
    final r = _Row();
    setState(() => _rows.add(r));
  }

  /// The form's rows as what is saved. Words that were meant for the AI are not
  /// lost when you fill in the calories yourself.
  List<FoodItem> get _items {
    final rows = [
      for (final r in _rows)
        if (!r.isBlank) r,
    ];
    final words = _words.text.trim();
    return [
      for (final r in rows)
        FoodItem(
          name: rows.length == 1 && r.name.text.trim().isEmpty
              ? words
              : r.name.text.trim(),
          portion: r.portion.text.trim(),
          kcal: r.amount,
        ),
    ];
  }

  /// Far above any meal on a plate.
  static const _most = 10000;

  Future<void> _save() async {
    if (_busy || _estimating || _asking) return;
    final messenger = ScaffoldMessenger.of(context);
    final at = _moment;
    if (WhenField.isInFuture(at, _now)) {
      _scrollTo(_whenKey);
      return showMessage(messenger, WhenField.notYet);
    }
    _Row? wrong;
    for (final r in _rows) {
      r.problem = switch (r.amount) {
        _ when r.isBlank => null,
        null when r.kcal.text.trim().isEmpty => 'Enter its calories.',
        null => 'Write a whole number, such as 250.',
        final v when v > _most && v != r.was?.kcal =>
          'The most for one food is 10,000 kcal.',
        _ => null,
      };
      if (r.problem != null) wrong ??= r;
    }
    if (wrong != null) {
      setState(() {});
      wrong.kcalFocus.requestFocus();
      return;
    }
    if (_total <= 0) {
      return showMessage(
        messenger,
        _rows.every((r) => r.isBlank)
            ? 'Add what you ate, with its calories.'
            : 'That comes to 0 kcal, so there is nothing to save.',
      );
    }
    final name = _usualName.text.trim();
    if (_asUsual && name.isEmpty) {
      setState(() => _usualProblem = 'Give the usual a name.');
      return _scrollTo(_usualKey);
    }
    setState(() => _busy = true);
    final (total, old, items) = (_total, _old, _items);
    final usual = _asUsual ? name : null;
    final store = ref.read(energyStoreProvider);
    final undo = await trySaving(
      messenger,
      () async => old == null
          ? (await store.addFood(at: at, items: items, usualName: usual)).$2
          : await store.editFood(old, at: at, items: items, usualName: usual),
    );
    if (!mounted) return;
    setState(() => _busy = false);
    if (undo == null) return;
    context.pop();
    showMessage(
      messenger,
      'Food, ${formatKcal(total)} ${old == null ? 'added' : 'saved'}'
      '${toDay(at.day, LocalDay.ofWall(_now))}',
      undo: undo,
    );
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
    ref.watch(todayProvider);
    if (_start == null) {
      return Scaffold(
        appBar: AppBar(),
        body: _missing
            ? const Center(child: Text('This entry is no longer here.'))
            : null,
      );
    }
    final trouble = _ai == null && _old == null
        ? ref.watch(foodAiTroubleProvider)
        : null;
    final isEstimate = _rows.any((r) => r.isEstimate);
    final text = Theme.of(context).textTheme;
    const gap = SizedBox(height: 20);
    return KeepTyped(
      fields: [_words, _usualName, for (final r in _rows) ...r.all],
      changed: () => _changed,
      busy: _busy,
      child: Scaffold(
        appBar: AppBar(
          title: FittedTitle(_old == null ? 'Log food' : 'Food'),
          actions: [
            if (_old != null)
              IconButton(
                tooltip: 'Delete entry',
                icon: const Icon(Icons.delete_outline),
                onPressed: _busy ? null : _delete,
              ),
          ],
        ),
        bottomNavigationBar: BottomButton(
          label: _total > 0 ? 'Save ${formatKcal(_total)}' : 'Save',
          onPressed: _busy || _estimating ? null : _save,
        ),
        body: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(sides, 4, sides, 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (_restored) DraftNotice(onStartOver: _startOver),
              if (_ai != null) ..._askAi(_ai, text),
              if (trouble != null) Text(trouble, style: text.bodySmall),
              KeyedSubtree(
                key: _itemsKey,
                child: SectionTitle(
                  'What you ate',
                  isNews: isEstimate,
                  detail: isEstimate
                      ? 'A rough estimate. Correct what is wrong before you '
                            'save it.'
                      : 'With the calories of the whole portion.',
                ),
              ),
              if (_remark != null && isEstimate)
                Padding(
                  padding: const EdgeInsets.fromLTRB(4, 0, 4, 10),
                  child: Text(_remark!, style: text.bodySmall),
                ),
              for (final (i, r) in _rows.indexed) ...[
                _ItemCard(
                  r,
                  // So that fields with the same name can be told apart.
                  number: _rows.length == 1 ? '' : ' ${i + 1}',
                  onChanged: () => setState(() {
                    r.problem = null;
                    r.isCorrected = true;
                  }),
                  onRemove: () => setState(() => _drop(r)),
                  key: ObjectKey(r),
                ),
                const SizedBox(height: TileGrid.gap),
              ],
              OutlinedButton.icon(
                onPressed: _addRow,
                icon: const Icon(Icons.add_rounded),
                label: Text(
                  _rows.isEmpty ? 'Enter it yourself' : 'Add another',
                ),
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
                  value: _asUsual,
                  onChanged: (on) {
                    setState(() => _asUsual = on);
                    if (on) _scrollTo(_usualKey);
                  },
                ),
              ),
              if (_asUsual) ...[
                const SizedBox(height: 14),
                TextField(
                  key: _usualKey,
                  controller: _usualName,
                  textCapitalization: TextCapitalization.sentences,
                  onChanged: (_) => setState(() => _usualProblem = null),
                  decoration: InputDecoration(
                    labelText: 'Name for the usual',
                    hintText: 'Breakfast',
                    errorText: _usualProblem,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  List<Widget> _askAi(FoodAi ai, TextTheme text) {
    final photo = _photo;
    const gap = SizedBox(height: 12);
    return [
      if (photo == null)
        TileGrid(
          tiles: [
            for (final (icon, name, pick) in [
              (
                Icons.photo_camera_outlined,
                'Take a photo',
                (FoodCamera c) => c.take(),
              ),
              (
                Icons.photo_library_outlined,
                'Choose a photo',
                (FoodCamera c) => c.choose(),
              ),
            ])
              Tile(
                title: name,
                leading: Icon(icon),
                onTap: _estimating
                    ? null
                    : () => _pickAndEstimate(
                        () => pick(ref.read(foodCameraProvider)),
                      ),
              ),
          ],
        )
      else
        Stack(
          alignment: Alignment.topRight,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(24),
              child: Image.memory(
                photo.bytes,
                height: 200,
                width: double.infinity,
                fit: BoxFit.cover,
                semanticLabel: 'Your photo of the food',
                errorBuilder: (_, _, _) => const SizedBox(height: 200),
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(8),
              child: IconButton.filled(
                tooltip: 'Remove the photo',
                icon: const Icon(Icons.close_rounded),
                onPressed: _estimating
                    ? null
                    : () => setState(() => _photo = null),
              ),
            ),
          ],
        ),
      const SizedBox(height: 14),
      TextField(
        controller: _words,
        enabled: !_estimating,
        minLines: 1,
        maxLines: 4,
        maxLength: 500,
        buildCounter: (
          _, {
          required currentLength,
          required isFocused,
          maxLength,
        }) => null,
        textCapitalization: TextCapitalization.sentences,
        onChanged: (_) => setState(() => _aiProblem = null),
        decoration: InputDecoration(
          labelText: photo == null ? 'Or describe it' : 'In words',
          hintText: photo == null
              ? '2 rotis and a bowl of dal'
              : 'Cooked in ghee, ate half',
          helperText: 'How much there was helps most',
          helperMaxLines: 2,
        ),
      ),
      gap,
      if (_estimating)
        PlainCard(
          color: Palette.of(context).tint,
          child: Row(
            children: [
              const SizedBox.square(
                dimension: 24,
                child: CircularProgressIndicator(strokeWidth: 3),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Semantics(
                  liveRegion: true,
                  child: const Text('Estimating…'),
                ),
              ),
              TextButton(onPressed: ai.cancel, child: const Text('Stop')),
            ],
          ),
        )
      else
        FilledButton.tonalIcon(
          onPressed: _estimate,
          icon: const Icon(Icons.auto_awesome_rounded),
          label: const Text('Estimate calories'),
        ),
      ErrorLine(_aiProblem),
      Padding(
        padding: const EdgeInsets.fromLTRB(4, 8, 4, 0),
        child: Text(
          photo == null
              ? 'A photo goes to ${ai.host} at once, with the words that are '
                    'here. Words alone go when you tap “Estimate calories”.'
              : 'Sends only this photo and these words to ${ai.host}.',
          style: text.bodySmall,
        ),
      ),
    ];
  }
}

class _ItemCard extends StatelessWidget {
  const _ItemCard(
    this.row, {
    super.key,
    required this.number,
    required this.onChanged,
    required this.onRemove,
  });
  final _Row row;
  final String number;
  final VoidCallback onChanged;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final portion = TextField(
      controller: row.portion,
      onChanged: (_) {
        row.followPortion();
        onChanged();
      },
      decoration: InputDecoration(
        labelText: 'Portion$number',
        hintText: '1 bowl',
      ),
    );
    final kcal = TextField(
      controller: row.kcal,
      focusNode: row.kcalFocus,
      keyboardType: decimalPad,
      onChanged: (_) {
        row._ownKcal = true;
        onChanged();
      },
      decoration: InputDecoration(
        labelText: 'Calories$number',
        suffixText: 'kcal',
        errorText: row.problem,
        errorMaxLines: 4,
      ),
    );
    const gap = SizedBox(height: 12, width: 10);
    return PlainCard(
      child: Column(
        children: [
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: row.name,
                  textCapitalization: TextCapitalization.sentences,
                  onChanged: (_) => onChanged(),
                  decoration: InputDecoration(
                    labelText: 'Food$number',
                    hintText: 'Dal',
                  ),
                ),
              ),
              IconButton(
                tooltip: 'Remove food$number',
                icon: const Icon(Icons.close_rounded),
                onPressed: onRemove,
              ),
            ],
          ),
          gap,
          if (oneColumn(context)) ...[
            portion,
            gap,
            kcal,
          ] else
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: portion),
                gap,
                Expanded(child: kcal),
              ],
            ),
        ],
      ),
    );
  }
}
