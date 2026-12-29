import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'common.dart';
import 'dose_row.dart';
import 'medicine_providers.dart';
import 'providers.dart';

/// The doses of the last seven days that you haven't marked, each to be marked
/// right here.
class OpenDosesScreen extends ConsumerWidget {
  const OpenDosesScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final today = ref.watch(todayProvider);
    final open = ref.watch(openDosesProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('Not marked')),
      body: open == null
          ? null
          : ListView(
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
    );
  }
}
