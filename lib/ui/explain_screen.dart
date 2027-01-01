import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../data/database.dart';
import '../domain/explain.dart';
import '../domain/explain_app.dart';
import '../domain/explain_question.dart';
import '../domain/explain_reply.dart';
import '../platform/phone_ai.dart';
import 'common.dart';
import 'explain_providers.dart';
import 'providers.dart';
import 'theme.dart';

/// Says what the numbers show, in sentences the app writes itself.
///
/// Opened with a [topic] after a tap on Explain, it shows that at once.
/// Without one, it waits for a question.
class ExplainScreen extends ConsumerStatefulWidget {
  const ExplainScreen({super.key, this.topic});
  final ExplainTopic? topic;

  @override
  ConsumerState<ExplainScreen> createState() => _ExplainScreenState();
}

class _ExplainScreenState extends ConsumerState<ExplainScreen> {
  static const _suggestions = [
    'What changed this week?',
    'Did I sleep differently this week?',
    'What does heart rate variability mean?',
  ];
  static const _fewAnswers = 5;

  final _question = TextEditingController();
  final _scroll = ScrollController();
  bool _allAnswers = false;

  @override
  void initState() {
    super.initState();
    final topic = widget.topic;
    if (topic != null) {
      // Not during a build.
      Future.microtask(() {
        if (mounted) ref.read(explainProvider.notifier).explain(topic);
      });
    }
  }

  @override
  void dispose() {
    _question.dispose();
    _scroll.dispose();
    super.dispose();
  }

  /// Shows the top of the screen, as every tap changes what is there.
  void _show(void Function(Explain) action) {
    FocusScope.of(context).unfocus();
    action(ref.read(explainProvider.notifier));
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  /// Your question stays in its field until your data could be read.
  Future<void> _ask(String question) async {
    final q = question.trim();
    if (q.isEmpty) {
      return showMessage(
        ScaffoldMessenger.of(context),
        'Write a question first.',
      );
    }
    if (_question.text != question) _question.text = q;
    final twentyFour = MediaQuery.alwaysUse24HourFormatOf(context);
    String clock(int m) =>
        DateFormat(twentyFour ? 'HH:mm' : 'h:mm a')
            .format(DateTime.utc(2000, 1, 1, 0, m));
    final first = MaterialLocalizations.of(context).firstDayOfWeekIndex;
    late final Future<bool> read;
    _show((e) => read = e.askTyped(q, clock: clock, firstWeekday: first));
    if (await read && mounted && _question.text.trim() == q) _question.clear();
  }

  Future<void> _delete(Explanation x) async {
    final messenger = ScaffoldMessenger.of(context);
    final undo = await trySaving(
      messenger,
      () => ref.read(explainStoreProvider).delete(x),
    );
    if (undo == null || !mounted) return;
    final now = ref.read(explainProvider);
    if (_savedIn(now)?.id == x.id) {
      ref.read(explainProvider.notifier).clear();
    }
    showMessage(messenger, 'Answer deleted', undo: undo);
  }

  static Explanation? _savedIn(ExplainState s) => switch (s) {
    ExplainReplied(:final saved) => saved,
    ExplainOpened(:final saved) => saved,
    _ => null,
  };

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(explainProvider);
    final earlier = [
      for (final x
          in ref.watch(explanationsProvider).value ?? const <Explanation>[])
        if (x.id != _savedIn(state)?.id) x,
    ];
    final text = Theme.of(context).textTheme;
    final idle = state is ExplainIdle;
    return Scaffold(
      appBar: AppBar(title: const Text('Explain')),
      body: SafeArea(
        child: ListView(
          controller: _scroll,
          padding: const EdgeInsets.fromLTRB(sides, 4, sides, 24),
          children: [
            if (!idle) ..._result(context, state),
            SectionTitle(
              idle ? 'Ask something' : 'Ask something else',
              detail: idle
                  ? 'Ask about your daily numbers, or what a word means. '
                        'Everybit writes the answers itself, from what you '
                        'logged and what your Fitbit measured.'
                  : null,
            ),
            TextField(
              controller: _question,
              minLines: 1,
              maxLines: 3,
              maxLength: 200,
              textCapitalization: TextCapitalization.sentences,
              textInputAction: TextInputAction.send,
              onSubmitted: _ask,
              decoration: InputDecoration(
                labelText: 'Question',
                counterText: '',
                suffixIcon: IconButton(
                  tooltip: 'Ask',
                  icon: const Icon(Icons.send_outlined),
                  onPressed: () => _ask(_question.text),
                ),
              ),
            ),
            const SizedBox(height: 12),
            for (final s in _suggestions)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Tile(title: s, onTap: () => _ask(s)),
              ),
            const Padding(
              padding: EdgeInsets.fromLTRB(4, 6, 4, 0),
              child: _AboutAi(),
            ),
            if (earlier.isNotEmpty) ...[
              const SectionTitle('Earlier answers'),
              RowsCard(
                rows: [
                  for (final x
                      in _allAnswers ? earlier : earlier.take(_fewAnswers))
                    ListTile(
                      key: ValueKey(x.id),
                      contentPadding: const EdgeInsets.fromLTRB(14, 4, 4, 4),
                      title: Text(x.question),
                      subtitle: Text(
                        formatDate(
                          x.createdAt.toLocal(),
                          now: ref.read(nowProvider)(),
                        ),
                        style: text.bodySmall,
                      ),
                      trailing: IconButton(
                        tooltip: 'Delete this answer',
                        // Or all of them would sound the same.
                        icon: Icon(
                          Icons.delete_outline,
                          semanticLabel: x.question,
                        ),
                        onPressed: () => _delete(x),
                      ),
                      onTap: () => _show((e) => e.open(x)),
                    ),
                ],
              ),
              if (!_allAnswers && earlier.length > _fewAnswers)
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: TextButton(
                    onPressed: () => setState(() => _allAnswers = true),
                    child: Text('Show all ${earlier.length}'),
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }

  List<Widget> _result(BuildContext context, ExplainState state) {
    final text = Theme.of(context).textTheme;
    final (question, facts) = switch (state) {
      ExplainIdle() => ('', const <ExplainFact>[]),
      ExplainUnread(:final question) => (question, const <ExplainFact>[]),
      ExplainReplied(:final question, reply: Said(:final topic)) => (
        question,
        topic.facts,
      ),
      ExplainReplied(:final question) => (question, const <ExplainFact>[]),
      ExplainDoses(:final question, :final facts) => (question, facts),
      ExplainOpened(:final saved) => (
        saved.question,
        [
          for (final f in decodeFacts(saved.facts))
            if (f != chosenByAi) f, // Said above them.
        ],
      ),
      ExplainChoose(:final question) => (question, const <ExplainFact>[]),
    };
    final showsHelp = switch (state) {
      ExplainReplied(reply: Pointed(kind: QuestionKind.emergency)) => false,
      ExplainReplied(:final isTyped) => isTyped,
      _ => true,
    };
    return [
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              state is ExplainReplied && !state.isTyped
                  ? 'Explained'
                  : 'You asked',
              style: text.bodySmall,
            ),
            const SizedBox(height: 4),
            Semantics(
              container: true,
              header: true,
              child: Text(question, style: text.headlineSmall),
            ),
          ],
        ),
      ),
      const SizedBox(height: 14),
      // Read aloud when it changes.
      Semantics(
        liveRegion: true,
        container: true,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: _outcome(context, state),
        ),
      ),
      if (showsHelp) ...[
        const SizedBox(height: 12),
        const Padding(
          padding: EdgeInsets.symmetric(horizontal: 4),
          child: _Line(
            Icons.emergency_outlined,
            'In an emergency, don’t wait for an app. Call your local emergency '
            'number.',
          ),
        ),
      ],
      if (facts.isNotEmpty) ...[
        SectionTitle(
          state is ExplainDoses ? 'The numbers' : 'What it looked at',
        ),
        RowsCard(rows: [for (final f in facts) _FactRow(f)]),
      ],
    ];
  }

  List<Widget> _outcome(
    BuildContext context,
    ExplainState state,
  ) => switch (state) {
    ExplainIdle() => const [],
    ExplainUnread(:final question) => [
      _Answer([
        const Text(
          'Your saved data could not be read just now, so there is no '
          'answer. Nothing was changed. Your question is still in the field '
          'below.',
        ),
        _action('Try again', () => _ask(question)),
      ]),
    ],
    ExplainReplied(:final reply) => _reply(context, reply),
    ExplainDoses(:final facts) => [
      _Answer([
        Text(
          facts.isEmpty
              ? 'There are no medicines in Everybit yet.'
              : 'Here is what you marked. A dose that is not marked may '
                    'still have been taken.',
        ),
        _action('Open Medicines', () => context.open('/medicines')),
      ]),
    ],
    ExplainOpened(:final saved) => [
      _Answer([
        ..._sentences(context, saved.answer),
        if (decodeFacts(saved.facts).contains(chosenByAi)) _byAi,
        if (decodeFacts(saved.facts).any((f) => f.label == askedOn))
          const _Line(
            Icons.history,
            'As it was on that day. This isn’t medical advice.',
          )
        else
          const _Line(
            Icons.info_outline,
            'The AI on your phone wrote this for an earlier version of '
            'Everybit. It can be wrong, and isn’t medical advice.',
          ),
      ]),
    ],
    ExplainChoose() => _choose(context, state),
  };

  List<Widget> _sentences(BuildContext context, String answer) => [
    for (final s in answer.split('\n'))
      Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Text(
          s,
          style: Theme.of(context).textTheme.bodyLarge?.copyWith(height: 1.5),
        ),
      ),
  ];

  List<Widget> _reply(BuildContext context, Reply reply) {
    final text = Theme.of(context).textTheme;
    switch (reply) {
      case Pointed(kind: QuestionKind.emergency):
        return const [
          _Notice(
            icon: Icons.emergency_outlined,
            title: 'Get help now',
            text:
                'If you or someone else may be in danger, call your local '
                'emergency number now, or go to the nearest hospital. If you '
                'think of harming yourself, tell someone near you and call a '
                'crisis line or the emergency number. This app can’t help '
                'with an emergency.',
          ),
        ];
      case Pointed(kind: QuestionKind.offTopic):
        return const [
          _Notice(
            icon: Icons.help_outline,
            title: 'Explain can only talk about what you track',
            text:
                'Ask about your sleep, steps, heart rate or one of your own '
                'trackers. You can also ask what a word such as REM sleep '
                'means. It describes your numbers and gives no advice.',
          ),
        ];
      case AboutApp(:final help):
        return [
          _Answer([
            Text(help.title, style: text.titleMedium),
            const SizedBox(height: 6),
            Text(help.text, style: text.bodyLarge?.copyWith(height: 1.5)),
            if (help.place case final place?) _open(context, place),
          ]),
        ];
      // Doses and naps are counted by the provider and never get here.
      case Pointed() || AboutDoses() || AboutNaps():
        return const [
          _Notice(
            icon: Icons.medical_services_outlined,
            title: 'This is a question for a doctor',
            text:
                'Everybit can’t tell whether you are ill or healthy, and never '
                'gives advice about medicine. Please ask a doctor or '
                'pharmacist. Your numbers here may help them.',
          ),
        ];
      case Meant(:final meaning):
        return [
          _Answer([
            Text(meaning.term, style: text.titleMedium),
            const SizedBox(height: 6),
            Text(meaning.text, style: text.bodyLarge?.copyWith(height: 1.5)),
            const SizedBox(height: 14),
            const _Line(
              Icons.menu_book_outlined,
              'What it means in general, not about your numbers',
            ),
          ]),
        ];
      case NotCovered(isBedtime: true):
        return [
          _Answer([
            const Text(
              'Explain can’t say at what time you go to bed or wake up. Sleep '
              'shows it for each night.',
            ),
            _action(
              'Open Sleep',
              () => context.open('/sleep/${ref.read(todayProvider)}'),
            ),
          ]),
        ];
      case NotCovered(:final why, :final isInTrends):
        const trends = ' Trends shows every day of the last 90.';
        final also = isInTrends ? trends : '';
        return [
          _Answer([
            Text(switch (why) {
              Uncovered.time =>
                'Explain has nothing about that time. It knows any one day or '
                    'night of the last 90 days, this week and last week, every '
                    'month, and the last 14, 28 or 90 days.$also',
              Uncovered.search =>
                'Explain can’t look for the highest, lowest or best day, a time '
                    'of day, or days above or below a number.$also',
              Uncovered.doses =>
                'Explain can’t count doses for that time. It can for today, '
                    'yesterday, a week, a month, and the last 7 or 28 days.',
              Uncovered.oxygen =>
                'Google doesn’t share blood oxygen, so Everybit has none. '
                    'Google Health may show it.',
              Uncovered.score =>
                'Explain can only tell your score for one day, such as today '
                    'or yesterday.',
            }),
            if (why == Uncovered.doses)
              _action('Open Medicines', () => context.open('/medicines'))
            else if (isInTrends)
              _action('Open Trends', () => context.go('/trends')),
          ]),
        ];
      case NothingYet():
        return const [
          _Answer([
            Text(
              'Nothing is recorded in the last four weeks to answer this '
              'with. Log a few days first, then ask again.',
            ),
          ]),
        ];
      case Said(:final topic, :final caveat, chosenByAi: final byAi):
        final any = topic.statements.isNotEmpty;
        final below = any ? ' Here is what was recorded.' : '';
        final cannot = caveat == Caveat.judgement ? null : caveat;
        return [
          if (caveat == Caveat.judgement) ...[
            _Notice(
              icon: Icons.medical_services_outlined,
              title: 'Everybit can’t judge that',
              text:
                  'Whether something is good, normal or enough for you is a '
                  'question for a doctor.$below',
            ),
            if (any) const SizedBox(height: TileGrid.gap),
          ],
          if (any || cannot != null)
            _Answer([
              if (cannot != null) ...[
                Text(switch (cannot) {
                  Caveat.cause => 'Everybit can’t say why.$below',
                  Caveat.place =>
                    'Everybit doesn’t know where you were, so it can’t say '
                        'that.$below',
                  _ =>
                    'Explain can’t compare that. It only compares something '
                        'you logged in the last 90 days with your sleep and '
                        'heart numbers of the night after.$below',
                }),
                if (any) const SizedBox(height: 14),
              ],
              if (any) ...[
                ..._sentences(context, topic.text),
                if (byAi) _byAi,
                const _Line(
                  Icons.info_outline,
                  'Written by Everybit from daily numbers. This isn’t medical '
                  'advice.',
                ),
              ],
            ]),
        ];
      case Unclear():
        return const []; // Shown as ExplainChoose.
    }
  }

  static const _byAi = _Line(
    Icons.phone_android,
    'The AI on this phone chose the topic, and may have misunderstood you. '
    'Everybit wrote the sentences.',
  );

  Widget _action(String label, VoidCallback act) => Padding(
    padding: const EdgeInsets.only(top: 14),
    child: OutlinedButton(onPressed: act, child: Text(label)),
  );

  Widget _open(BuildContext context, AppPlace place) {
    // A tab takes the place of this screen, and other screens open on top.
    void go(String tab) => context.go(tab);
    void push(String page) => context.open(page);
    return switch (place) {
      AppPlace.today => _action('Open Today', () => go('/today')),
      AppPlace.add => _action('Open Add', () => push('/add')),
      AppPlace.trackers => _action('Open Trackers', () => go('/trackers')),
      AppPlace.medicines => _action('Open Medicines', () => push('/medicines')),
      AppPlace.score => _action('Open your score', () => push('/score')),
      AppPlace.data => _action('Open Data', () => go('/data')),
      AppPlace.calories => _action('Open Calories', () => push('/calories')),
    };
  }

  /// The topics to tap, and above them what the AI on the phone is doing.
  List<Widget> _choose(BuildContext context, ExplainChoose state) {
    final problem = state.problem, progress = state.progress;
    void ask() => _show((e) => e.askAi());
    return [
      _Answer(switch (state.ai) {
        Helper.none => [
          Text(
            '${_problem(problem)}Everybit can’t tell which number you mean. '
            'Choose one below.',
          ),
          if (problem != null &&
              problem != PhoneAiProblem.unsupported &&
              problem != PhoneAiProblem.unsafe &&
              problem != PhoneAiProblem.tooLong)
            _action('Ask the AI again', ask),
        ],
        Helper.unsure => const [
          Text(
            'The AI on this phone didn’t find a topic. Everybit can’t tell '
            'which number you mean either. Choose one below.',
          ),
        ],
        Helper.working => [
          const Row(
            children: [
              SizedBox.square(
                dimension: 22,
                child: CircularProgressIndicator(strokeWidth: 3),
              ),
              SizedBox(width: 12),
              Expanded(
                child: Text(
                  'The AI on this phone is looking for the right topic…',
                ),
              ),
            ],
          ),
          _action('Stop', () => _show((e) => e.cancel())),
        ],
        Helper.needsDownload => [
          if (problem != null) ...[
            Text(
              problem == PhoneAiProblem.noSpace
                  ? 'There isn’t enough free space on this phone. Free some '
                        'up, then try again.'
                  : 'The download didn’t finish. Check your connection, then '
                        'try again.',
            ),
            const SizedBox(height: 10),
          ],
          const Text(
            'Everybit can’t tell which number you mean. Choose one below, or '
            'let this phone’s AI choose. It has to be downloaded first. '
            'Android’s own AI service does that, not Everybit. It can be '
            'large, so Wi-Fi is best.',
          ),
          _action('Download', () => _show((e) => e.download())),
        ],
        Helper.downloading when progress == null => [
          const Text(
            'Android is already downloading its AI. This can take a while. You '
            'can also choose a topic below.',
          ),
          _action('Check again', ask),
        ],
        Helper.downloading => [
          _Progress(progress!),
          const SizedBox(height: 10),
          const Text(
            'Android is downloading its AI. This can take a while. You can '
            'also choose a topic below.',
          ),
        ],
        Helper.ready => [
          const Text('The AI on this phone is ready.'),
          _action('Let it choose the topic', ask),
        ],
      }),
      const SectionTitle('Choose a topic'),
      for (final s in state.unclear.topics)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: SizedBox(
            width: double.infinity,
            child: Tile(title: s.name, onTap: () => _show((e) => e.choose(s))),
          ),
        ),
    ];
  }

  static String _problem(PhoneAiProblem? why) => switch (why) {
    null || PhoneAiProblem.unsupported || PhoneAiProblem.cancelled => '',
    PhoneAiProblem.needsUpdate =>
      'The AI on this phone needs a newer version of Android or its AI '
          'service. ',
    PhoneAiProblem.busy => 'The AI on this phone is busy. ',
    PhoneAiProblem.quota =>
      'Android limits how much an app may use its AI, and Everybit has '
          'reached that limit for now. ',
    PhoneAiProblem.background =>
      'Android only lets the AI work while Everybit is on the screen. ',
    PhoneAiProblem.noSpace =>
      'There isn’t enough free space on this phone for its AI. ',
    PhoneAiProblem.tooLong ||
    PhoneAiProblem.unsafe ||
    PhoneAiProblem.cutOff ||
    PhoneAiProblem.failed => 'The AI on this phone gave no answer. ',
  };
}

/// An answer in words, on a card.
class _Answer extends StatelessWidget {
  const _Answer(this.children);
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: double.infinity,
    child: PlainCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: children,
      ),
    ),
  );
}

/// One fact, with its value below its name so that both fit a narrow screen.
class _FactRow extends StatelessWidget {
  const _FactRow(this.fact);
  final ExplainFact fact;

  @override
  Widget build(BuildContext context) => MergeSemantics(
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(fact.label, style: Theme.of(context).textTheme.bodySmall),
          const SizedBox(height: 2),
          Text(fact.value),
        ],
      ),
    ),
  );
}

class _Line extends StatelessWidget {
  const _Line(this.icon, this.text);
  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 6),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 18, color: Palette.of(context).soft),
        const SizedBox(width: 8),
        Expanded(
          child: Text(text, style: Theme.of(context).textTheme.bodySmall),
        ),
      ],
    ),
  );
}

class _Notice extends StatelessWidget {
  const _Notice({required this.icon, required this.title, required this.text});
  final IconData icon;
  final String title;
  final String text;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: double.infinity,
    child: PlainCard(
      color: Palette.of(context).tint,
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: Theme.of(context).colorScheme.primary),
          const SizedBox(height: 8),
          Text(title, style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 6),
          Text(text),
        ],
      ),
    ),
  );
}

/// How far the download is. The size only shows when Android gives it.
class _Progress extends StatelessWidget {
  const _Progress(this.progress);
  final DownloadProgress progress;

  static String _size(int bytes) => bytes >= 1000000000
      ? '${(bytes / 1000000000).toStringAsFixed(1)} GB'
      : '${(bytes / 1000000).round()} MB';

  @override
  Widget build(BuildContext context) {
    final (:done, :total) = progress;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        LinearProgressIndicator(
          value: total == null ? null : (done / total).clamp(0, 1).toDouble(),
          minHeight: 8,
          borderRadius: BorderRadius.circular(4),
          semanticsLabel: 'Download',
        ),
        const SizedBox(height: 8),
        Text(
          total == null
              ? done == 0
                    ? 'Starting the download'
                    : '${_size(done)} downloaded'
              : '${_size(done)} of ${_size(total)}',
        ),
      ],
    );
  }
}

/// What the AI on the phone is asked, in short, and in full after a tap. Says
/// exactly what the code does (`mayAskAi`, `topicPrompt`), no more.
class _AboutAi extends StatefulWidget {
  const _AboutAi();

  @override
  State<_AboutAi> createState() => _AboutAiState();
}

class _AboutAiState extends State<_AboutAi> {
  bool _full = false;

  static const _short =
      'Everybit writes every answer itself. If it can’t tell which number you '
      'mean, it can ask the AI on this phone, if there is one, to pick the '
      'topic.';
  static const _more =
      'The AI gets your question and a list of names such as Steps and Water, '
      'and can only choose from that list. It isn’t asked when Everybit finds '
      'a word from the name of a medicine, a tag or a tracker of your own in '
      'the question, also with one typing slip, or a word it knows about '
      'medicine or illness.';

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      _Line(Icons.phone_android_rounded, _full ? '$_short\n\n$_more' : _short),
      if (!_full)
        Padding(
          padding: const EdgeInsets.only(left: 14),
          child: TextButton(
            onPressed: () => setState(() => _full = true),
            child: const Text('What the AI gets'),
          ),
        ),
    ],
  );
}
