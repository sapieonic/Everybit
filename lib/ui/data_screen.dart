import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../backup/backup_codec.dart';
import '../backup/backup_service.dart';
import 'common.dart';
import 'health_section.dart';
import 'medicine_providers.dart';
import 'providers.dart';

String _count(int n, String one, String many) =>
    '${NumberFormat('#,##0', 'en').format(n)} ${n == 1 ? one : many}';

class DataScreen extends ConsumerStatefulWidget {
  const DataScreen({super.key});

  @override
  ConsumerState<DataScreen> createState() => _DataScreenState();
}

class _DataScreenState extends ConsumerState<DataScreen> {
  bool _busy = false;

  Future<void> _run(Future<void> Function() job) async {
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

  Future<void> _backUp() => _run(() async {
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
    if (file == null) return;
    final name =
        'everybit-${DateFormat('yyyy-MM-dd-HHmm').format(at)}.everybit';
    if (!await ref.read(backupFilesProvider).save(name, file)) return;
    await ref.read(repositoryProvider).setLastBackup(at);
    showMessage(messenger, 'Backup saved');
  });

  Future<void> _restore() => _run(() async {
    final messenger = ScaffoldMessenger.of(context);
    final service = ref.read(backupServiceProvider);
    final phone = ref.read(remindersProvider);
    final file = await ref.read(backupFilesProvider).pick();
    if (file == null || !mounted) return;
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
    if (backup == null || !mounted) return;
    final now = await ref.read(repositoryProvider).counts();
    // An older backup may have no medicines, and then yours would go.
    final mine = (await ref.read(medicineStoreProvider).medicines()).length;
    final medicines = mine == 0 && backup.medicines.isEmpty
        ? ''
        : 'Medicines are replaced too: $mine now, '
              '${backup.medicines.length} in the backup. ';
    if (!mounted) return;
    final made = backup.madeAt.toLocal();
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Replace what’s in the app?'),
        content: Text(
          'The backup from ${formatDate(made)}, '
          '${formatTime(context, made)} has '
          '${_count(backup.trackers.length, 'tracker', 'trackers')} and '
          '${_count(backup.entries.length, 'entry', 'entries')}.\n\n'
          'It replaces the '
          '${_count(now.trackers, 'tracker', 'trackers')} and '
          '${_count(now.entries, 'entry', 'entries')} in the app now. '
          '$medicines'
          'Your usuals, score rules and saved answers are replaced too. '
          'You can’t undo this.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Replace'),
          ),
        ],
      ),
    );
    if (sure != true) return;
    // An Undo left on screen would refer to data that is about to go.
    messenger.removeCurrentSnackBar();
    await service.restore(backup);
    showMessage(
      messenger,
      'Restored ${_count(backup.entries.length, 'entry', 'entries')}'
      '${backup.medicines.isEmpty ? '' : ' and ${_count(backup.medicines.length, 'medicine', 'medicines')}'}',
    );
    if (backup.medicines.any((m) => m.remind && !m.stopped)) {
      await askToShowReminders(phone);
      if (mounted) ref.invalidate(reminderAccessProvider);
    }
  });

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final last = ref.watch(lastBackupProvider).value?.toLocal();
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
                  : '${formatDate(last)}, ${formatTime(context, last)}',
            ),
            Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  FilledButton(
                    onPressed: _busy ? null : _backUp,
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
      if (mounted) Navigator.pop(context, result);
    } on BackupProblem catch (e) {
      _fail(e.message);
    } catch (_) {
      _fail('That didn’t work. Nothing was changed.');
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
    decoration: InputDecoration(labelText: label, suffixIcon: suffix),
  );
}
