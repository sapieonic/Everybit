import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../domain/day.dart';
import '../domain/doses.dart';
import 'common.dart';
import 'dose_row.dart';
import 'medicine_providers.dart';
import 'providers.dart';

/// The doses of the last seven days that you haven't marked, each to be marked
/// right here.
class OpenDosesScreen extends ConsumerStatefulWidget {
  const OpenDosesScreen({super.key});

  @override
  ConsumerState<OpenDosesScreen> createState() => _OpenDosesScreenState();
}

class _OpenDosesScreenState extends ConsumerState<OpenDosesScreen> {
  /// Runs just after a dose has left the list. The next one has then moved up
  /// under your finger, and a shaky double tap must not mark that one too.
  Timer? _moved;

  @override
  void dispose() {
    _moved?.cancel();
    super.dispose();
  }

  void _holdStill() {
    _moved?.cancel();
    setState(() {
      _moved = Timer(
        const Duration(milliseconds: 500),
        () => setState(() => _moved = null),
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    int count(Map<LocalDay, List<DueDose>>? open) =>
        open?.values.expand((d) => d).length ?? 0;
    ref.listen(openDosesProvider, (before, now) {
      if (count(now) < count(before)) _holdStill();
    });
    final today = ref.watch(todayProvider);
    final open = ref.watch(openDosesProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('Not marked')),
      body: open == null
          ? null
          : IgnorePointer(
              ignoring: _moved != null,
              child: ListView(
                padding: const EdgeInsets.fromLTRB(sides, 0, sides, belowList),
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(4, 0, 4, 0),
                    child: Text(
                      open.isEmpty
                          ? 'You’ve marked every dose of the last 7 days.'
                          : 'Doses of the last 7 days that you haven’t marked as '
                                'taken or skipped.',
                    ),
                  ),
                  for (final MapEntry(key: day, value: doses)
                      in open.entries) ...[
                    SectionTitle(dayNameAndDate(day, today)),
                    RowsCard(
                      rows: [
                        for (final d in doses)
                          DoseRow(
                            key: ValueKey((d.medicine.id, d.due)),
                            d,
                            today: today,
                          ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
    );
  }
}
