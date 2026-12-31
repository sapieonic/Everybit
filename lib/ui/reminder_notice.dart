import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../platform/reminders.dart';
import 'common.dart';
import 'medicine_providers.dart';
import 'theme.dart';

/// Says so when the phone holds reminders back, and how to change that.
class ReminderNotice extends ConsumerWidget {
  const ReminderNotice({
    super.key,
    required this.channel,
    required this.access,
    required this.failed,
    required this.onRetry,
    required this.onChecked,
  });

  /// What the phone's settings call this kind of reminder.
  final String channel;

  /// What the phone allows, or null while that isn't known.
  final ReminderAccess? access;

  /// Whether setting the reminders failed.
  final bool failed;
  final Future<void> Function() onRetry;

  /// Asks the phone again what it allows.
  final VoidCallback onChecked;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final phone = ref.watch(remindersProvider);
    final (title, detail, button, fix) = switch (access) {
      (allowed: false, exact: _) => (
        'Your phone blocks reminders',
        'Everybit isn’t allowed to show notifications, so no reminder will '
            'come. Turn on notifications for Everybit, $channel included.',
        'Open settings',
        phone.openSettings,
      ),
      _ when failed => (
        'Reminders could not be set',
        'Some may not come. Try again, or restart your phone if this stays.',
        'Try again',
        onRetry,
      ),
      (allowed: true, exact: false) => (
        'Reminders may come late',
        'Your phone decides when to show them, sometimes more than an hour '
            'late. Allow alarms and reminders for Everybit to get them on '
            'time.',
        'Open settings',
        phone.askForExact,
      ),
      _ => (null, null, null, null),
    };
    if (title == null) return const SizedBox();
    final text = Theme.of(context).textTheme;
    final p = Palette.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: PlainCard(
        color: p.tint,
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: text.titleMedium),
            const SizedBox(height: 2),
            Text(detail!, style: text.bodySmall?.copyWith(color: p.softOnTint)),
            TextButton(
              style: TextButton.styleFrom(padding: EdgeInsets.zero),
              onPressed: () async {
                final messenger = ScaffoldMessenger.of(context);
                try {
                  await fix!();
                } catch (_) {
                  showMessage(
                    messenger,
                    'That didn’t open. Find Everybit in your phone’s settings.',
                  );
                }
                if (context.mounted) onChecked();
              },
              child: Text(button!),
            ),
          ],
        ),
      ),
    );
  }
}
