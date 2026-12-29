import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../domain/score.dart';
import '../domain/trends.dart';
import 'common.dart';
import 'health_words.dart';
import 'insight_providers.dart';
import 'tracker_icon.dart';

/// The rules of your own score. Each change is saved at once.
class ScoreScreen extends ConsumerStatefulWidget {
  const ScoreScreen({super.key});

  @override
  ConsumerState<ScoreScreen> createState() => _ScoreScreenState();
}

class _ScoreScreenState extends ConsumerState<ScoreScreen> {
  /// What you changed here. Kept, because quick taps come before the saved
  /// copy has caught up.
  ScoreRules? _changed;

  void _set(ScoreRules rules) {
    setState(() => _changed = rules);
    savePreference(context, ref, ScoreRules.key, rules.encode());
  }

  @override
  Widget build(BuildContext context) {
    final saved = ref.watch(scoreRulesProvider);
    final rules = _changed ?? saved;
    final text = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(title: const FittedTitle('Your own score')),
      body: SafeArea(
        child: rules == null
            ? const SizedBox()
            : ListView(
                padding: const EdgeInsets.fromLTRB(sides, 4, sides, 24),
                children: [
                  PlainCard(
                    padding: EdgeInsets.zero,
                    child: SwitchListTile(
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 4,
                      ),
                      title: const Text('Show my score on Trends'),
                      value: rules.on,
                      onChanged: (on) => _set(rules.withOn(on)),
                    ),
                  ),
                  const SectionTitle(
                    'What counts',
                    detail:
                        'Each thing you choose earns points, and together '
                        'they make 100. The more it should count, the more of '
                        'the 100 it gets. If a reading is missing, the rest '
                        'is scored without it.',
                  ),
                  RowsCard(
                    rows: [
                      for (final m in ScoreMeasure.values)
                        _Rule(
                          m,
                          rules.part(m),
                          onChanged: (p) => _set(rules.withPart(m, p)),
                        ),
                    ],
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(4, 14, 4, 0),
                    child: Text(
                      'Your normal is the middle of your last four weeks. It '
                      'needs readings from ${NormalRange.minimumDays} days.'
                      '\n\n${ScoreRules.notGoogles}',
                      style: text.bodySmall,
                    ),
                  ),
                ],
              ),
      ),
    );
  }
}

class _Rule extends StatelessWidget {
  const _Rule(this.measure, this.part, {required this.onChanged});
  final ScoreMeasure measure;

  /// Null when it doesn't count.
  final ScorePart? part;
  final ValueChanged<ScorePart?> onChanged;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final p = part;
    Widget move(double by, IconData icon, String tooltip) {
      final to = p!.target + by;
      return IconButton(
        tooltip: tooltip,
        icon: Icon(icon),
        onPressed: to < measure.lowest || to > measure.highest
            ? null
            : () => onChanged(p.copyWith(target: to)),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SwitchListTile(
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 14,
            vertical: 4,
          ),
          // Large words need its room.
          secondary: oneColumn(context)
              ? null
              : TrackerIcon.glyph(glyphOfMetric(measure.metric), size: 40),
          title: Text(measure.label),
          value: p != null,
          onChanged: (on) => onChanged(on ? ScorePart.usual(measure) : null),
        ),
        if (p != null) ...[
          Row(
            children: [
              move(
                -measure.step,
                Icons.remove,
                'Lower the target for ${measure.label}',
              ),
              Expanded(
                // Said again when it changes, and never without its name.
                child: Semantics(
                  container: true,
                  liveRegion: true,
                  child: Text(
                    measure.formatTarget(p.target),
                    semanticsLabel:
                        '${measure.label}, target: '
                        '${measure.formatTarget(p.target)}',
                    textAlign: TextAlign.center,
                    style: text.titleMedium,
                  ),
                ),
              ),
              move(
                measure.step,
                Icons.add,
                'Raise the target for ${measure.label}',
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  measure.explain(p.target),
                  semanticsLabel:
                      '${measure.label}. ${measure.explain(p.target)}',
                  style: text.bodySmall,
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final (i, name) in const [
                      'Counts a little',
                      'Normally',
                      'A lot',
                    ].indexed)
                      ChoiceChip(
                        label: Text(
                          name,
                          semanticsLabel: '${measure.label}: $name',
                        ),
                        selected: p.weight == i + 1,
                        onSelected: (_) => onChanged(p.copyWith(weight: i + 1)),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}
