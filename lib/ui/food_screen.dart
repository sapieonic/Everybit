import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../domain/day.dart';
import '../domain/food_estimate.dart';
import '../domain/summary.dart';
import '../platform/food_ai.dart';
import '../platform/food_photo.dart';
import 'calories_screen.dart' show formatKcal;
import 'common.dart';
import 'energy_providers.dart';
import 'form_errors.dart';
import 'providers.dart';
import 'theme.dart';

/// Logs a meal with its calories. You write them yourself, or have the AI
/// estimate them from a photo or from your words, and correct what it says.
/// Nothing is sent until you tap the button for it.
class FoodScreen extends ConsumerStatefulWidget {
  const FoodScreen({super.key, this.at});

  /// Null means now.
  final Moment? at;

  @override
  ConsumerState<FoodScreen> createState() => _FoodScreenState();
}

/// One thing you ate, as it stands in the form.
class _Row {
  _Row({FoodItem? item})
    : isEstimate = item != null,
      name = TextEditingController(text: item?.name),
      portion = TextEditingController(text: item?.portion),
      kcal = TextEditingController(
        text: item == null ? '' : plainNumber(item.kcal.roundToDouble()),
      );

  /// From the AI. The next estimate takes its place.
  final bool isEstimate;
  final TextEditingController name, portion, kcal;
  final kcalFocus = FocusNode();
  String? problem;

  late final all = [name, portion, kcal];
  bool get isBlank => all.every((c) => c.text.trim().isEmpty);
  double? get amount => parseNumber(kcal.text, decimals: 0);

  void dispose() {
    for (final c in all) {
      c.dispose();
    }
    kcalFocus.dispose();
  }
}

class _FoodScreenState extends ConsumerState<FoodScreen> {
  final _words = TextEditingController();
  final _usualName = TextEditingController();
  final _usualKey = GlobalKey();
  final _itemsKey = GlobalKey();
  final _rows = <_Row>[];
  late final FoodAi? _ai = ref.read(foodAiProvider);
  FoodPhoto? _photo;
  String? _remark;
  String? _aiProblem;
  Moment? _chosen;
  bool _asUsual = false;
  bool _asking = false;
  bool _estimating = false;
  bool _busy = false;

  DateTime get _now => ref.read(nowProvider)();
  Moment get _moment => _chosen ?? Moment.fromLocal(_now);

  double get _total => _rows.fold(0, (sum, r) => sum + (r.amount ?? 0));

  bool get _changed =>
      _photo != null ||
      _words.text.trim().isNotEmpty ||
      _rows.any((r) => !r.isBlank);

  @override
  void initState() {
    super.initState();
    _chosen = widget.at;
    if (_ai == null) {
      _rows.add(_Row());
    } else {
      // Android may have closed the app while the camera was open.
      _pick((camera) => camera.lost());
    }
  }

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

  Future<void> _pick(Future<FoodPhoto?> Function(FoodCamera) how) async {
    try {
      final photo = await how(ref.read(foodCameraProvider));
      if (photo == null || !mounted) return;
      setState(() {
        _photo = photo;
        _aiProblem = null;
      });
    } on PhotoException catch (e) {
      if (!mounted) return;
      setState(
        () => _aiProblem = switch (e.problem) {
          PhotoProblem.noCamera =>
            'The camera can’t be opened. You can choose a photo instead, or '
                'describe the food.',
          PhotoProblem.unreadable =>
            'That picture can’t be read. Try another one.',
        },
      );
    }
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
          'This goes for each time you tap “Estimate calories” from now on.',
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
      if (estimate == null) return;
      if (estimate.items.isEmpty) {
        _aiProblem =
            'No food was found. Try another photo, or say what it was.';
        return;
      }
      for (final r in [..._rows]) {
        if (r.isEstimate || r.isBlank) _drop(r);
      }
      _rows.insertAll(0, [for (final i in estimate.items) _Row(item: i)]);
      _remark = estimate.remark;
      _scrollTo(_itemsKey, alignment: 0);
    });
  }

  static String? _problemWords(FoodAiProblem p) => switch (p) {
    FoodAiProblem.cancelled => null,
    FoodAiProblem.offline =>
      'The AI service can’t be reached. Check your internet connection, or '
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

  Future<void> _save() async {
    if (_busy || _estimating) return;
    final messenger = ScaffoldMessenger.of(context);
    final at = _moment;
    if (WhenField.isInFuture(at, _now)) {
      return showMessage(messenger, WhenField.notYet);
    }
    _Row? wrong;
    for (final r in _rows) {
      r.problem = r.isBlank || r.amount != null
          ? null
          : r.kcal.text.trim().isEmpty
          ? 'Enter its calories.'
          : 'Write a whole number, such as 250.';
      if (r.problem != null) wrong ??= r;
    }
    if (wrong != null) {
      setState(() {});
      wrong.kcalFocus.requestFocus();
      return;
    }
    if (_total <= 0) {
      return showMessage(messenger, 'Add what you ate, with its calories.');
    }
    final name = _usualName.text.trim();
    if (_asUsual && name.isEmpty) {
      _scrollTo(_usualKey);
      return showMessage(messenger, 'Give the usual a name.');
    }
    setState(() => _busy = true);
    final total = _total;
    final saved = await trySaving(
      messenger,
      () => ref
          .read(energyStoreProvider)
          .addFood(
            at: at,
            items: [
              for (final r in _rows)
                if (!r.isBlank)
                  FoodItem(
                    name: r.name.text.trim(),
                    portion: r.portion.text.trim(),
                    kcal: r.amount!,
                  ),
            ],
            usualName: _asUsual ? name : null,
          ),
    );
    if (!mounted) return;
    setState(() => _busy = false);
    if (saved == null) return;
    context.pop();
    showMessage(
      messenger,
      'Food, ${formatKcal(total)} added'
      '${toDay(at.day, LocalDay.ofWall(_now))}',
      undo: saved.$2,
    );
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(todayProvider);
    final text = Theme.of(context).textTheme;
    const gap = SizedBox(height: 20);
    return KeepTyped(
      fields: [_words, _usualName, for (final r in _rows) ...r.all],
      changed: () => _changed,
      busy: _busy,
      child: Scaffold(
        appBar: AppBar(title: const FittedTitle('Log food')),
        bottomNavigationBar: BottomButton(
          label: _total > 0 ? 'Save ${formatKcal(_total)}' : 'Save',
          onPressed: _busy || _estimating ? null : _save,
        ),
        body: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(sides, 4, sides, 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (_ai != null) ..._askAi(_ai, text),
              KeyedSubtree(
                key: _itemsKey,
                child: SectionTitle(
                  'What you ate',
                  detail: _rows.any((r) => r.isEstimate)
                      ? 'A rough estimate. Correct what is wrong before you '
                            'save it.'
                      : 'With the calories of the whole portion.',
                ),
              ),
              if (_remark != null && _rows.any((r) => r.isEstimate))
                Padding(
                  padding: const EdgeInsets.fromLTRB(4, 0, 4, 10),
                  child: Text(_remark!, style: text.bodySmall),
                ),
              for (final (i, r) in _rows.indexed) ...[
                _ItemCard(
                  r,
                  // So that fields with the same name can be told apart.
                  number: _rows.length == 1 ? '' : ' ${i + 1}',
                  onChanged: () => setState(() => r.problem = null),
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
                moment: _moment,
                now: _now,
                isNow: _chosen == null,
                onChanged: (wall) =>
                    setState(() => _chosen = Moment.fromPhoneWall(wall)),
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
                  decoration: const InputDecoration(
                    labelText: 'Name for the usual',
                    hintText: 'Breakfast',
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
                onTap: _estimating ? null : () => _pick(pick),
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
          'Sends only this photo and these words to ${ai.host}.',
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
      onChanged: (_) => onChanged(),
      decoration: InputDecoration(
        labelText: 'Portion$number',
        hintText: '1 bowl',
      ),
    );
    final kcal = TextField(
      controller: row.kcal,
      focusNode: row.kcalFocus,
      keyboardType: decimalPad,
      onChanged: (_) => onChanged(),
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
