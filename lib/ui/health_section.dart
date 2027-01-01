import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../data/health_sync.dart';
import '../domain/day.dart';
import '../domain/health.dart';
import '../domain/health_connection.dart';
import '../domain/zone.dart';
import 'common.dart';
import 'connect_screen.dart';
import 'health_providers.dart';
import 'health_words.dart';
import 'providers.dart';
import 'theme.dart';
import 'tracker_icon.dart';

/// The Fitbit part of the Data screen: how fresh each number is, what is
/// switched off, and where the data comes from.
class HealthSection extends ConsumerWidget {
  const HealthSection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final connection = ref.watch(healthConnectionProvider);
    // Nothing until it is known, or Connect would flash up at every start.
    if (!connection.hasValue) return const SizedBox.shrink();
    final c = connection.value;
    return c == null ? const _NotConnected() : _Connected(c);
  }
}

class _NotConnected extends StatelessWidget {
  const _NotConnected();

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.only(top: TileGrid.gap),
      child: PlainCard(
        color: Palette.of(context).tint,
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Semantics(
              container: true,
              header: true,
              child: Text('Have a Fitbit?', style: text.titleMedium),
            ),
            const SizedBox(height: 4),
            const Text(
              'Everybit can add your sleep, heart rate and steps. It only '
              'reads them, and they stay on this phone.',
            ),
            const SizedBox(height: 14),
            OutlinedButton(
              onPressed: () => context.open('/connect'),
              child: const Text('Connect'),
            ),
          ],
        ),
      ),
    );
  }
}

class _Connected extends ConsumerWidget {
  const _Connected(this.connection);
  final HealthConnection connection;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final text = Theme.of(context).textTheme;
    final now = ref.watch(nowProvider)();
    // Moves "Today" on when the day does.
    ref.watch(todayProvider);
    final last = ref.watch(healthLastSyncProvider).value;
    final latest = ref.watch(latestReadingsProvider);
    final sync = ref.watch(healthSyncProvider);
    final readings = latest.value ?? const {};
    final fitbit = connection.app == googleHealthApp;
    final others = {
      ...connection.seen.keys,
    }.difference({connection.app}).toList()..sort();
    final empty = latest.hasValue && readings.isEmpty && last != null;

    const gap = SizedBox(height: TileGrid.gap);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionTitle(
          fitbit ? 'From your Fitbit' : 'From ${healthAppName(connection.app)}',
          detail: 'Syncs each time you open the app.',
        ),
        RowsCard(
          rows: [
            LabelRow(
              'Last synced',
              last == null ? 'Not yet' : _when(context, last, now),
            ),
            if (sync.stage != SyncStage.idle)
              Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const LinearProgressIndicator(),
                    const SizedBox(height: 6),
                    Text(
                      sync.stage == SyncStage.readingOlder
                          ? 'Reading older days…'
                          : 'Looking for new data…',
                      style: text.bodySmall,
                    ),
                  ],
                ),
              ),
            if (sync.problem case final problem?)
              _Problem(problem, sync.failed),
            Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  FilledButton(
                    onPressed: sync.stage == SyncStage.reading
                        ? null
                        : () => ref
                              .read(healthSyncProvider.notifier)
                              .sync(force: true),
                    child: const Text('Sync now'),
                  ),
                  if (fitbit) ...[
                    const SizedBox(height: 14),
                    Text(
                      'Numbers look old? Open Google Health and pull down to '
                      'sync your Fitbit.',
                      style: text.bodySmall,
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
        gap,
        if (empty && sync.stage == SyncStage.idle && sync.problem == null)
          _NoData(connection: connection, others: others)
        else
          RowsCard(
            rows: [
              for (final kinds in kindGroups.values)
                for (final k in kinds)
                  if (connection.supported.contains(k))
                    LabelRow(
                      k.label,
                      _latest(context, k, readings[k], now),
                      leading: TrackerIcon.glyph(glyphOfKind(k), size: 34),
                    ),
              // So that nobody goes looking for a switch.
              if (fitbit)
                const LabelRow(
                  'Blood oxygen',
                  'Not shared by Google',
                  leading: TrackerIcon.glyph(
                    Glyph.blood,
                    size: 34,
                    hue: Hue.stone,
                  ),
                ),
            ],
          ),
        gap,
        PlainCard(
          padding: const EdgeInsets.fromLTRB(14, 14, 14, 6),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _Access(connection),
              if (!empty && others.isNotEmpty) _Source(connection, others),
            ],
          ),
        ),
      ],
    );
  }

  String _latest(
    BuildContext context,
    HealthKind kind,
    DateTime? at,
    DateTime now,
  ) {
    final off = !connection.granted.contains(kind);
    if (at == null) return off ? 'Off' : 'Nothing yet';
    final when = _when(context, at, now);
    if (!off) return when;
    return 'Off, last reading '
        '${when.replaceFirst(RegExp('^Today'), 'today').replaceFirst(RegExp('^Yesterday'), 'yesterday')}';
  }
}

/// "Today, 15:32". Fitbit days change at midnight, unlike your own.
String _when(BuildContext context, DateTime at, DateTime now) {
  LocalDay day(DateTime d) => Zone.dayAtOffset(d, d.toLocal().timeZoneOffset);
  return '${dayName(day(at), day(now))}, ${formatTime(context, at.toLocal())}';
}

Future<void> _openHealthConnect(BuildContext context, WidgetRef ref) async {
  final messenger = ScaffoldMessenger.of(context);
  if (!await ref.read(healthSourceProvider).openSettings()) {
    showMessage(messenger, cannotOpenHealthConnect);
  }
}

class _Problem extends StatelessWidget {
  const _Problem(this.problem, this.failed);
  final HealthProblem problem;
  final Set<HealthKind> failed;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.all(14),
    child: Semantics(
      liveRegion: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            problem == HealthProblem.failed && failed.isNotEmpty
                ? failedWords(failed)
                : problemWords(problem),
          ),
          if (problem == HealthProblem.needsInstall)
            TextButton(
              onPressed: () => context.open('/connect'),
              child: const Text('How to fix it'),
            ),
        ],
      ),
    ),
  );
}

/// What Everybit may read, said once and without asking to change it.
class _Access extends ConsumerStatefulWidget {
  const _Access(this.connection);
  final HealthConnection connection;

  @override
  ConsumerState<_Access> createState() => _AccessState();
}

class _AccessState extends ConsumerState<_Access> {
  bool _asking = false;

  Future<void> _addOlder() async {
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _asking = true);
    try {
      if (!await ref.read(healthSyncProvider.notifier).addOlder()) {
        showMessage(
          messenger,
          'Older data wasn’t allowed. If Android didn’t ask, you can allow it '
          'in Health Connect.',
        );
      }
    } catch (_) {
      showMessage(messenger, 'Health Connect didn’t answer. Please try again.');
    } finally {
      if (mounted) setState(() => _asking = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.connection;
    final text = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          c.off.isEmpty
              ? 'You choose in Health Connect what Everybit may read.'
              : 'Kinds marked Off aren’t read. What was saved before stays. '
                    'You can change this in Health Connect.',
          style: text.bodySmall,
        ),
        TextButton(
          style: TextButton.styleFrom(padding: EdgeInsets.zero),
          onPressed: () => _openHealthConnect(context, ref),
          child: const Text('Open Health Connect'),
        ),
        if (c.history == HistoryAccess.off && c.granted.isNotEmpty) ...[
          const SizedBox(height: 10),
          Text(
            'Everybit started with the last 30 days. It can add up to a '
            'year, if you allow it.',
            style: text.bodySmall,
          ),
          TextButton(
            style: TextButton.styleFrom(padding: EdgeInsets.zero),
            onPressed: _asking ? null : _addOlder,
            child: const Text('Add older data'),
          ),
        ],
      ],
    );
  }
}

/// Shown when a sync went well and still found nothing to keep.
class _NoData extends StatelessWidget {
  const _NoData({required this.connection, required this.others});
  final HealthConnection connection;
  final List<String> others;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final name = healthAppName(connection.app);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        PlainCard(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Semantics(
                container: true,
                header: true,
                child: Text('Nothing from $name yet', style: text.titleMedium),
              ),
              const SizedBox(height: 4),
              Text(
                others.isEmpty
                    ? 'Health Connect is working, but there is no data in it '
                          'for the last few days.'
                    : 'Health Connect only has data from other apps.',
              ),
              if (others.isNotEmpty) ...[
                const SizedBox(height: 14),
                OutlinedButton(
                  onPressed: () => _chooseSource(context, connection, others),
                  child: const Text(
                    'Use another app’s data',
                    textAlign: TextAlign.center,
                  ),
                ),
              ],
            ],
          ),
        ),
        if (connection.app == googleHealthApp) ...[
          const SizedBox(height: TileGrid.gap),
          const GoogleHealthSteps(),
        ],
      ],
    );
  }
}

class _Source extends StatelessWidget {
  const _Source(this.connection, this.others);
  final HealthConnection connection;
  final List<String> others;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 10),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Only data from ${healthAppName(connection.app)} is used, so that '
          'nothing counts twice.',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        TextButton(
          style: TextButton.styleFrom(padding: EdgeInsets.zero),
          onPressed: () => _chooseSource(context, connection, others),
          child: const Text('Use another app’s data'),
        ),
      ],
    ),
  );
}

Future<void> _chooseSource(
  BuildContext context,
  HealthConnection connection,
  List<String> others,
) => showDialog<void>(
  context: context,
  builder: (_) => _SourceDialog(
    current: connection.app,
    history: connection.history == HistoryAccess.on,
    apps: {connection.app, googleHealthApp, ...others}.toList(),
  ),
);

/// Picks the one app whose data is used, and stays open until that worked.
class _SourceDialog extends ConsumerStatefulWidget {
  const _SourceDialog({
    required this.current,
    required this.apps,
    required this.history,
  });
  final String current;

  /// Whether older numbers can be read again.
  final bool history;
  final List<String> apps;

  @override
  ConsumerState<_SourceDialog> createState() => _SourceDialogState();
}

class _SourceDialogState extends ConsumerState<_SourceDialog> {
  late String _app = widget.current;
  bool _busy = false;
  String? _error;
  final _errorKey = GlobalKey();

  Future<void> _use() async {
    // A second tap can come before the button shows it is busy.
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final problem = await ref.read(healthSyncProvider.notifier).switchTo(_app);
    if (!mounted) return;
    if (problem == null) return Navigator.pop(context);
    setState(() {
      _busy = false;
      _error = switchProblemWords(problem);
    });
    // Below a long list of apps it could go unseen.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_errorKey.currentContext case final at?) {
        Scrollable.ensureVisible(at, alignment: 1);
      }
    });
  }

  /// Also while it reads. When the new data is being saved it is too late, and
  /// then this closes by itself in a moment.
  void _cancel() {
    if (_busy && !ref.read(healthSyncProvider.notifier).cancelSwitch()) return;
    // Or the end of the change would close it a second time.
    _busy = false;
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_busy,
    onPopInvokedWithResult: (didPop, _) {
      if (!didPop) _cancel();
    },
    child: AlertDialog(
      title: const Text('Whose data should Everybit use?'),
      scrollable: true,
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            'Everybit reads everything again from the app you choose. That '
            'replaces the Fitbit numbers saved now. Your own entries stay.'
            '${widget.history ? '' : '\n\nNumbers from more than 30 days ago '
                      'may not come back if you change your mind.'}',
          ),
          const SizedBox(height: 8),
          RadioGroup<String>(
            groupValue: _app,
            onChanged: (app) {
              if (!_busy && app != null) setState(() => _app = app);
            },
            child: Column(
              children: [
                for (final app in widget.apps)
                  RadioListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(healthAppName(app)),
                    value: app,
                  ),
              ],
            ),
          ),
          if (_error != null) ...[
            const SizedBox(height: 12),
            Semantics(
              key: _errorKey,
              liveRegion: true,
              child: Text(
                _error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
          ],
          if (_busy) ...[
            const SizedBox(height: 16),
            const LinearProgressIndicator(),
          ],
        ],
      ),
      actions: [
        TextButton(onPressed: _cancel, child: const Text('Cancel')),
        FilledButton(
          onPressed: _busy || _app == widget.current ? null : _use,
          child: const Text('Use this app'),
        ),
      ],
    ),
  );
}
