import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../data/database.dart';
import '../domain/daily.dart';
import '../domain/day.dart';
import '../domain/explain_topics.dart';
import '../domain/health.dart';
import '../domain/links.dart';
import '../domain/metrics.dart';
import '../domain/summary.dart';
import 'charts.dart';
import 'common.dart';
import 'explain_button.dart';
import 'health_words.dart';
import 'insight_providers.dart';
import 'theme.dart';
import 'tracker_icon.dart';

/// A choice from a list that can be long, as a card on the page.
class Picker<T extends Object> extends StatelessWidget {
  const Picker({
    super.key,
    required this.label,
    required this.value,
    required this.options,
    this.glyphs = const {},
    required this.onChanged,
  });
  final String label;
  final T? value;
  final Map<T, String> options;

  /// An icon for each of the [options], or none at all.
  final Map<T, Glyph> glyphs;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final text = Theme.of(context).textTheme;
    const border = UnderlineInputBorder(
      borderRadius: BorderRadius.all(Radius.circular(20)),
      borderSide: BorderSide.none,
    );
    Text name(String s) =>
        Text(s, maxLines: 2, overflow: TextOverflow.ellipsis);
    return Semantics(
      // Or a screen reader takes the text around it for part of the button.
      container: true,
      child: DropdownButtonFormField<T>(
        // The field keeps its own value, so another one needs another field.
        key: ValueKey((label, value)),
        initialValue: value,
        isExpanded: true,
        isDense: false, // Or a second line of the value is cut off.
        itemHeight: null, // Grows with large text.
        dropdownColor: p.card,
        borderRadius: BorderRadius.circular(20),
        icon: const Icon(Icons.expand_more_rounded),
        iconEnabledColor: Theme.of(context).colorScheme.onSurface,
        style: text.titleMedium,
        decoration: InputDecoration(
          labelText: label,
          labelStyle: text.bodyLarge?.copyWith(color: p.soft),
          floatingLabelStyle: text.bodyMedium?.copyWith(color: p.soft),
          border: border,
          enabledBorder: border,
          focusedBorder: border,
          contentPadding: const EdgeInsets.fromLTRB(16, 10, 6, 10),
          prefixIcon: switch (glyphs[value]) {
            null => null,
            final glyph => Padding(
              padding: const EdgeInsets.fromLTRB(10, 9, 12, 9),
              child: TrackerIcon.glyph(glyph, size: 42),
            ),
          },
        ),
        selectedItemBuilder: (_) => [
          for (final s in options.values)
            Align(alignment: AlignmentDirectional.centerStart, child: name(s)),
        ],
        items: [
          for (final MapEntry(:key, value: option) in options.entries)
            DropdownMenuItem(
              value: key,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Row(
                  children: [
                    if (glyphs[key] case final glyph?) ...[
                      TrackerIcon.glyph(glyph, size: 34),
                      const SizedBox(width: 12),
                    ],
                    Expanded(child: name(option)),
                  ],
                ),
              ),
            ),
        ],
        onChanged: (v) {
          if (v != null && v != value) onChanged(v);
        },
      ),
    );
  }
}

/// Nights after days with a habit, next to nights after days without it.
class LinkSection extends ConsumerWidget {
  const LinkSection({
    super.key,
    required this.days,
    required this.trackers,
    required this.choice,
  });
  final List<DailySummary> days;
  final List<Tracker> trackers;
  final LinkChoice choice;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    void save(LinkChoice c) =>
        savePreference(context, ref, LinkChoice.key, c.encode());
    void setHabit(Habit h) =>
        save(LinkChoice(habit: h, outcome: choice.outcome));

    final habit = choice.habit;
    final tracker = trackers.where((t) => t.id == habit?.trackerId).firstOrNull;
    final tags = {for (final d in days) ...d.tags, ?habit?.tag}.toList()
      ..sort();
    final habits = [
      for (final t in trackers)
        if (t == tracker || days.any((d) => d.trackers.containsKey(t.id))) t,
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SectionTitle(
          'Habits and nights',
          detail:
              'Compares the nights after days with a habit to the nights after '
              'days without it.',
        ),
        if (habits.isEmpty && tags.isEmpty)
          const PlainCard(
            padding: EdgeInsets.all(16),
            child: Text('Log something first, then choose it here.'),
          )
        else ...[
          Picker<String>(
            label: 'Habit',
            value: tracker != null
                ? 't:${tracker.id}'
                : habit?.tag == null
                ? null
                : '#:${habit!.tag}',
            options: {
              for (final t in habits) 't:${t.id}': nameInHistory(t),
              for (final tag in tags) '#:$tag': 'Tagged “$tag”',
            },
            glyphs: {
              for (final t in habits) 't:${t.id}': Glyph.ofTracker(t),
              for (final tag in tags) '#:$tag': Glyph.tag,
            },
            onChanged: (id) => setHabit(
              id.startsWith('#:')
                  ? Habit.tag(id.substring(2))
                  : startingHabit(
                      trackers.firstWhere((t) => t.id == id.substring(2)),
                      choice.outcome,
                      days,
                      trackers,
                    ),
            ),
          ),
          if (tracker != null && habit != null)
            _HabitDetails(
              // A new unit has other numbers, so what the field shows is out of date.
              key: ValueKey((tracker.id, tracker.unit, habit.kind)),
              tracker: tracker,
              habit: habit,
              usualAmount: usualAmount(tracker, days),
              onChanged: setHabit,
            ),
          const SizedBox(height: 10),
          Picker<DayMetric>(
            label: 'Compare by',
            value: choice.outcome,
            options: {for (final m in linkOutcomes) m: healthLabel(m)},
            glyphs: {for (final m in linkOutcomes) m: glyphOfMetric(m)},
            onChanged: (m) => save(LinkChoice(habit: habit, outcome: m)),
          ),
          const SizedBox(height: 10),
          PlainCard(
            padding: const EdgeInsets.all(16),
            child: habit == null
                ? const Text('Choose a habit to see the comparison.')
                : _Result(
                    findLink(
                      habit,
                      choice.outcome,
                      days,
                      trackers,
                      clock: (m) => _clock(context, m),
                    ),
                    trackers: trackers,
                    narrower: () => narrowerHabits(
                      tracker!,
                      choice.outcome,
                      days,
                      trackers,
                    ),
                    onChanged: setHabit,
                  ),
          ),
        ],
      ],
    );
  }
}

/// Asks what counts: any at all, an amount, a rating or a time of day.
class _HabitDetails extends StatefulWidget {
  const _HabitDetails({
    super.key,
    required this.tracker,
    required this.habit,
    required this.usualAmount,
    required this.onChanged,
  });
  final Tracker tracker;
  final Habit habit;
  final double usualAmount;
  final ValueChanged<Habit> onChanged;

  @override
  State<_HabitDetails> createState() => _HabitDetailsState();
}

class _HabitDetailsState extends State<_HabitDetails> {
  late final _amount = TextEditingController(
    text: widget.habit.kind == HabitKind.atLeast
        ? plainNumber(widget.habit.number!)
        : '',
  );
  String? _error;

  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final (t, h) = (widget.tracker, widget.habit);
    final kinds = Habit.kindsFor(t.type);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 10),
        if (kinds.length > 1)
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final k in kinds)
                ChoiceChip(
                  label: Text(switch (k) {
                    HabitKind.atLeast => 'An amount',
                    HabitKind.after => 'After a time',
                    _ => 'Any at all',
                  }),
                  selected: h.kind == k,
                  onSelected: (_) {
                    if (h.kind == k) return;
                    widget.onChanged(switch (k) {
                      HabitKind.atLeast => Habit.atLeast(
                        t.id,
                        widget.usualAmount,
                      ),
                      HabitKind.after => Habit.after(t.id, usualHabitMinute),
                      _ => Habit.logged(t.id),
                    });
                  },
                ),
            ],
          ),
        if (h.kind == HabitKind.rated)
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final n in const [2, 3, 4, 5])
                ChoiceChip(
                  label: Text(n == 5 ? '5' : '$n or more'),
                  selected: h.number == n,
                  onSelected: (_) =>
                      widget.onChanged(Habit.rated(t.id, n.toDouble())),
                ),
            ],
          ),
        if (h.kind == HabitKind.atLeast) ...[
          // Its label stands on its border, and grows with the text.
          const SizedBox(height: 16),
          TextField(
            controller: _amount,
            keyboardType: decimalPad,
            decoration: InputDecoration(
              label: const FittedTitle('At least, over the whole day'),
              suffixText: t.unit,
              errorText: _error,
              errorMaxLines: 3,
            ),
            onChanged: (typed) {
              final n = parseNumber(typed, was: h.number);
              // As much as an entry can be.
              final ok = n != null && n > 0 && n <= 1e9;
              setState(
                () =>
                    _error = ok ? null : 'Enter an amount, such as 250 or 1.5.',
              );
              if (ok) widget.onChanged(Habit.atLeast(t.id, n));
            },
          ),
        ],
        if (h.kind == HabitKind.after) ...[
          const SizedBox(height: 4),
          ActionChip(
            avatar: const Icon(Icons.schedule, size: 18),
            label: Text('After ${_clock(context, h.number!.toInt())}'),
            tooltip: 'Change the time',
            onPressed: () async {
              final now = h.number!.toInt();
              final picked = await pickTime(
                context,
                hour: now ~/ 60,
                minute: now % 60,
              );
              if (picked == null) return;
              widget.onChanged(
                Habit.after(t.id, picked.hour * 60 + picked.minute),
              );
            },
          ),
        ],
      ],
    );
  }
}

String _clock(BuildContext context, int m) =>
    formatTime(context, DateTime.utc(2000, 1, 1, 0, m));

class _Result extends StatelessWidget {
  const _Result(
    this.r, {
    required this.trackers,
    required this.narrower,
    required this.onChanged,
  });
  final LinkResult r;
  final List<Tracker> trackers;

  /// See [narrowerHabits].
  final List<Habit> Function() narrower;
  final ValueChanged<Habit> onChanged;

  /// What to ask in place of a habit you have nearly every day.
  List<Widget> _narrower(BuildContext context) {
    final habits = narrower();
    final tracker = trackers.firstWhere((t) => t.id == r.habit.trackerId);
    final what = Habit.kindsFor(tracker.type).contains(HabitKind.atLeast)
        ? 'a time or an amount'
        : 'a time';
    return [
      const SizedBox(height: 6),
      Text(
        habits.isEmpty
            ? 'Try $what above, one that only some of your days reach.'
            : 'Try $what instead:',
      ),
      for (final h in habits) ...[
        const SizedBox(height: 10),
        SizedBox(
          width: double.infinity,
          child: OutlinedButton(
            onPressed: () => onChanged(h),
            child: Text(
              h.names(trackers, (m) => _clock(context, m)).$1,
              textAlign: TextAlign.center,
            ),
          ),
        ),
      ],
    ];
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final averages = [r.withHabit.average, r.withoutHabit.average];
    final most = averages.nonNulls.fold(0.0, (a, b) => b > a ? b : a);
    Widget side(LinkSide s) => LabelledBar(
      name: s.name,
      below: countOf(s.count, 'day'),
      value: s.average == null ? '–' : formatMetric(r.outcome, s.average!),
      fraction: s.average == null || most <= 0 ? null : s.average! / most,
      colour: Palette.of(context)[glyphOfMetric(r.outcome).hue].deep,
    );
    final dayStart = formatTime(
      context,
      DateTime.utc(2000, 1, 1, dayStartHour),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(r.headline, style: text.titleLarge),
        const SizedBox(height: 8),
        // Averages next to each other would look like an answer.
        if (r.state != LinkState.notComparable) ...[
          side(r.withHabit),
          side(r.withoutHabit),
          const SizedBox(height: 8),
        ],
        Text(r.detail),
        if (r.isNearlyAlways && r.habit.kind == HabitKind.logged)
          ..._narrower(context),
        const SizedBox(height: 6),
        if (r.isCompared) ...[
          Text(
            '${LinkResult.caution}.',
            style: text.titleMedium?.copyWith(fontSize: 16),
          ),
          const SizedBox(height: 14),
          // Without a comparison there is nothing to explain yet.
          SizedBox(
            width: double.infinity,
            child: ExplainButton(
              () => topicFromLink(r),
              about: 'Habits and nights',
            ),
          ),
        ],
        const SizedBox(height: 14),
        const Divider(),
        const SizedBox(height: 12),
        Text(
          'From the last ${LinkResult.nights} days. ${LinkResult.rule} Nights '
          'without a match and days you logged nothing are left out.\n\n'
          'A day runs from $dayStart to $dayStart. It goes with the sleep you '
          'wake up from on the next date. If you sleep by day, that may not be '
          'the first sleep after it.',
          style: text.bodySmall,
        ),
      ],
    );
  }
}
