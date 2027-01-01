import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../backup/backup_codec.dart';
import '../backup/backup_service.dart';
import 'common.dart';
import 'evening_providers.dart';
import 'health_section.dart';
import 'medicine_providers.dart';
import 'providers.dart';

class DataScreen extends ConsumerStatefulWidget {
  const DataScreen({super.key});

  @override
  ConsumerState<DataScreen> createState() => _DataScreenState();
}

class _DataScreenState extends ConsumerState<DataScreen> {
  bool _busy = false;

  Future<void> _run(Future<void> Function() job) async {
    // A second tap can come before the button shows it is busy.
    if (_busy) return;
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _busy = true);
    try {
      await job();
    } on BackupProblem catch (e) {
      showMessage(messenger, e.message);
    } catch (_) {
      showMessage(messenger, 'That didn’t work. Nothing was changed.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Returns whether a backup was saved.
  Future<bool> _saveBackup() async {
    final messenger = ScaffoldMessenger.of(context);
    final at = ref.read(nowProvider)();
    final service = ref.read(backupServiceProvider);
    final file = await showDialog<Uint8List>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _PasswordDialog<Uint8List>(
        title: 'Lock this backup',
        message:
            'Choose a password you will remember. Without it, nobody can '
            'open the backup, and it can’t be reset.',
        action: 'Continue',
        isNew: true,
        run: (password) => service.export(password, at: at),
      ),
    );
    if (file == null) return false;
    final name =
        'everybit-${DateFormat('yyyy-MM-dd-HHmm').format(at)}.everybit';
    try {
      if (!await ref.read(backupFilesProvider).save(name, file)) return false;
    } catch (_) {
      throw const BackupNotSaved();
    }
    await ref.read(repositoryProvider).setLastBackup(at);
    showMessage(messenger, 'Backup saved');
    return true;
  }

  Future<void> _restore() => _run(() async {
    final messenger = ScaffoldMessenger.of(context);
    final service = ref.read(backupServiceProvider);
    final phone = ref.read(remindersProvider);
    final file = await ref.read(backupFilesProvider).pick();
    if (file == null) return;
    // Before you look for a password that would not help.
    await BackupCodec.check(file);
    if (!mounted) return;
    final backup = await showDialog<BackupContents>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _PasswordDialog<BackupContents>(
        title: 'Open the backup',
        message: 'Enter the password you chose when you made it.',
        action: 'Open',
        run: (password) => service.open(file, password),
      ),
    );
    if (backup == null || !await _isSure(backup)) return;
    // An Undo left on screen would refer to data that is about to go.
    messenger.removeCurrentSnackBar();
    await service.restore(backup);
    showMessage(
      messenger,
      'Restored ${counted(backup.entries.length, 'entry', 'entries')}'
      '${backup.medicines.isEmpty ? '' : ' and ${counted(backup.medicines.length, 'medicine', 'medicines')}'}',
    );
    if (backup.reminds) {
      await askToShowReminders(phone);
      if (mounted) {
        ref.invalidate(reminderAccessProvider);
        ref.invalidate(eveningAccessProvider);
      }
    }
  });

  /// Asks before [backup] replaces what is in the app, and offers to back that
  /// up first.
  Future<bool> _isSure(BackupContents backup) async {
    final loss = await ref.read(backupServiceProvider).lossFrom(backup);
    final now = await ref.read(repositoryProvider).counts();
    // An older backup may have no medicines, and then yours would go.
    final medicines =
        (await ref.read(medicineStoreProvider).medicines()).length;
    var isSaved = false;
    while (true) {
      if (!mounted) return false;
      final answer = await showDialog<_Answer>(
        context: context,
        builder: (_) => _RestoreQuestion(
          backup: backup,
          loss: loss,
          now: (
            trackers: now.trackers,
            entries: now.entries,
            medicines: medicines,
          ),
          today: ref.read(nowProvider)(),
          isSaved: isSaved,
        ),
      );
      if (answer != _Answer.backUpFirst) return answer == _Answer.replace;
      if (!mounted) return false;
      // Without a saved backup, the same question comes again.
      if (await _saveBackup()) isSaved = true;
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final last = ref.watch(lastBackupProvider).value?.toLocal();
    final now = ref.watch(nowProvider)();
    return ListView(
      padding: const EdgeInsets.fromLTRB(sides, 16, sides, belowList),
      children: [
        const ScreenTitle('Your data'),
        RowsCard(
          rows: [
            const Padding(
              padding: EdgeInsets.all(14),
              child: Text(
                'Your entries exist only on this phone. If you lose it or '
                'remove the app, only a backup file brings them back.',
              ),
            ),
            LabelRow(
              'Your last backup',
              last == null
                  ? 'None yet'
                  : '${formatDate(last, now: now)}, ${formatTime(context, last)}',
            ),
            Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  FilledButton(
                    onPressed: _busy ? null : () => _run(_saveBackup),
                    child: const Text('Back up'),
                  ),
                  const SizedBox(height: 10),
                  OutlinedButton(
                    onPressed: _busy ? null : _restore,
                    child: const Text(
                      'Restore a backup',
                      textAlign: TextAlign.center,
                    ),
                  ),
                  const SizedBox(height: 14),
                  Text(
                    'Save the file somewhere other than this phone. It is '
                    'locked with your password, so its contents stay private.',
                    style: text.bodySmall,
                  ),
                ],
              ),
            ),
          ],
        ),
        const HealthSection(),
        const SectionTitle('Log from your home screen'),
        const PlainCard(
          child: Text(
            'Everybit has a widget that logs your usuals without opening the '
            'app. Press and hold an empty spot on your home screen, choose '
            'Widgets, then Everybit.',
          ),
        ),
      ],
    );
  }
}

enum _Answer { backUpFirst, replace }

/// Says what restoring [backup] does. What can't be undone comes first, as with
/// large text the rest may only show after scrolling.
class _RestoreQuestion extends StatelessWidget {
  const _RestoreQuestion({
    required this.backup,
    required this.loss,
    required this.now,
    required this.today,
    required this.isSaved,
  });
  final BackupContents backup;
  final BackupLoss? loss;
  final ({int trackers, int entries, int medicines}) now;
  final DateTime today;

  /// Whether you just backed up what is in the app.
  final bool isSaved;

  @override
  Widget build(BuildContext context) {
    final made = backup.madeAt.toLocal();
    final when =
        '${formatDate(made, now: today)}, ${formatTime(context, made)}';
    String counts(int trackers, int entries) =>
        '${counted(trackers, 'tracker', 'trackers')} and '
        '${counted(entries, 'entry', 'entries')}';
    // An older backup may have no medicines, and then yours would go.
    final medicines = now.medicines == 0 && backup.medicines.isEmpty
        ? ''
        : ' Medicines are replaced too: ${now.medicines} now, '
              '${backup.medicines.length} in the backup.';
    return AlertDialog(
      title: const Text('Replace it all?'),
      scrollable: true,
      content: Text(
        [
          'This replaces everything in the app and can’t be undone.',
          if (loss case final loss?)
            '${loss.onlySince ? 'What you added or changed since $when' : 'What is in the app but not in the backup'} '
                'will be lost'
                '${loss.doses ? ', marked doses included' : ''}.'
                '${isSaved ? ' It is in the backup you just saved.' : ''}',
          'The backup from $when has '
              '${counts(backup.trackers.length, backup.entries.length)}. '
              'The app now has ${counts(now.trackers, now.entries)}.'
              '$medicines',
          'Your usuals, score rules, evening reminder and saved answers are '
              'replaced too.',
        ].join('\n\n'),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        if (loss != null && !isSaved)
          TextButton(
            onPressed: () => Navigator.pop(context, _Answer.backUpFirst),
            child: const Text('Back up first'),
          ),
        FilledButton(
          onPressed: () => Navigator.pop(context, _Answer.replace),
          child: const Text('Replace'),
        ),
      ],
    );
  }
}

/// Asks for a password, runs the slow work behind it, and stays open with the
/// reason if that fails, so a typo costs only another try.
class _PasswordDialog<T> extends StatefulWidget {
  const _PasswordDialog({
    required this.title,
    required this.message,
    required this.action,
    required this.run,
    this.isNew = false,
  });

  final String title;
  final String message;
  final String action;
  final bool isNew;
  final Future<T> Function(String password) run;

  @override
  State<_PasswordDialog<T>> createState() => _PasswordDialogState<T>();
}

class _PasswordDialogState<T> extends State<_PasswordDialog<T>> {
  final _password = TextEditingController();
  final _again = TextEditingController();
  final _againFocus = FocusNode();
  bool _hide = true;
  bool _busy = false;
  String? _error;
  final _errorKey = GlobalKey();

  @override
  void dispose() {
    _password.dispose();
    _again.dispose();
    _againFocus.dispose();
    super.dispose();
  }

  /// Shows what is wrong, and scrolls to it if the keyboard covers it.
  void _fail(String message) {
    if (!mounted) return;
    setState(() => _error = message);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final at = _errorKey.currentContext;
      if (at != null) Scrollable.ensureVisible(at, alignment: 1);
    });
  }

  Future<void> _go() async {
    if (_busy) return;
    final password = _password.text;
    if (widget.isNew) {
      if (password.length < BackupCodec.minPasswordLength) {
        return _fail(
          'Use at least ${BackupCodec.minPasswordLength} characters.',
        );
      }
      if (password != _again.text) {
        return _fail('The two passwords don’t match.');
      }
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final result = await widget.run(password);
      if (!mounted) return;
      final dialog = ModalRoute.of(context)!;
      // A tap on a reminder or on the widget can have opened a screen on top.
      dialog.isCurrent
          ? Navigator.pop(context, result)
          : Navigator.removeRoute(context, dialog, result);
    } on BackupProblem catch (e) {
      _fail(e.message);
    } catch (_) {
      _fail(
        widget.isNew
            ? 'Your backup could not be made. Please try again.'
            : 'That didn’t work. Nothing was changed.',
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_busy,
    child: AlertDialog(
      title: Text(widget.title),
      scrollable: true,
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(widget.message),
          const SizedBox(height: 16),
          _field(
            _password,
            'Password',
            last: !widget.isNew,
            helper: widget.isNew
                ? 'At least ${BackupCodec.minPasswordLength} characters'
                : null,
            suffix: IconButton(
              tooltip: _hide ? 'Show password' : 'Hide password',
              icon: Icon(
                _hide
                    ? Icons.visibility_outlined
                    : Icons.visibility_off_outlined,
              ),
              onPressed: () => setState(() => _hide = !_hide),
            ),
          ),
          if (widget.isNew) ...[
            const SizedBox(height: 12),
            _field(_again, 'Password again', last: true),
          ],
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
        TextButton(
          onPressed: _busy ? null : () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(onPressed: _busy ? null : _go, child: Text(widget.action)),
      ],
    ),
  );

  Widget _field(
    TextEditingController c,
    String label, {
    required bool last,
    String? helper,
    Widget? suffix,
  }) => TextField(
    controller: c,
    obscureText: _hide,
    enabled: !_busy,
    autofocus: c == _password,
    autocorrect: false,
    enableSuggestions: false,
    textInputAction: last ? TextInputAction.done : TextInputAction.next,
    focusNode: c == _again ? _againFocus : null,
    // By name, or "next" on the keyboard would stop at the eye button.
    onSubmitted: (_) => last ? _go() : _againFocus.requestFocus(),
    onEditingComplete: () {},
    decoration: InputDecoration(
      label: FittedTitle(label),
      helperText: helper,
      helperMaxLines: 3,
      suffixIcon: suffix,
    ),
  );
}
