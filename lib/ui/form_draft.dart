import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../data/database.dart';
import '../data/draft_store.dart';
import '../data/repository.dart';
import 'common.dart';
import 'providers.dart';
import 'theme.dart';

/// For a form whose text should survive Android closing the app.
///
/// Leaving the app is the last moment there is, so that is when the form is
/// kept. When you come back and it is still open, the draft goes again. So a
/// form you save, or leave on purpose, never has one.
///
/// The form calls [takeDraft] once it has loaded, fills itself in, and shows a
/// [DraftNotice].
mixin KeepsDraft<W extends ConsumerStatefulWidget> on ConsumerState<W> {
  /// Where the app shows this form.
  String get draftPath;

  /// What it is for, as in "Unfinished: Meals".
  String get draftTitle;

  /// What to keep, or null while there is nothing worth keeping, or it is
  /// being saved.
  Map<String, Object?>? get draft;

  late final AppLifecycleListener _life;

  /// Whether this form was kept when you left the app. If not, a draft with its
  /// path is one it didn't fill in, and not its own to remove.
  bool _kept = false;

  @override
  void initState() {
    super.initState();
    final store = ref.read(draftStoreProvider);
    _life = AppLifecycleListener(
      onHide: () {
        // Saved or left a moment ago, it is only still sliding away.
        if (!(ModalRoute.of(context)?.isActive ?? true)) return;
        final fields = draft;
        if (fields == null) return;
        _kept = true;
        store.keep((
          path: draftPath,
          title: draftTitle,
          fields: fields,
        )).ignore();
      },
      onShow: () {
        if (_kept) store.drop(draftPath).ignore();
        _kept = false;
      },
    );
  }

  @override
  void dispose() {
    _life.dispose();
    super.dispose();
  }

  /// What was kept of this form, or null.
  Future<Map<String, Object?>?> takeDraft() async {
    try {
      return (await ref.read(draftStoreProvider).take(draftPath))?.fields;
    } catch (_) {
      // Without it, the form still works.
      return null;
    }
  }
}

/// At the top of a form that was filled in from a draft.
class DraftNotice extends StatelessWidget {
  const DraftNotice({super.key, required this.onStartOver});
  final VoidCallback onStartOver;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 20),
    child: PlainCard(
      color: Palette.of(context).tint,
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Everybit closed before you saved this. It is as you left it.',
          ),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(
              onPressed: onStartOver,
              child: const Text('Start over'),
            ),
          ),
        ],
      ),
    ),
  );
}

final _draftsProvider = StreamProvider<List<FormDraft>>(
  (ref) => ref.watch(draftStoreProvider).watch(),
);

/// Offers forms that were never saved, on Today. Not one to log with a tracker
/// that you deleted, until that is back.
class UnfinishedForms extends ConsumerWidget {
  const UnfinishedForms({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final drafts = ref.watch(_draftsProvider).value ?? const [];
    final offered = {
      for (final t in ref.watch(trackersProvider).value ?? const <Tracker>[])
        if (!t.hidden) t.id,
    };
    bool canOpen(FormDraft d) => switch (Uri.parse(d.path).pathSegments) {
      ['log', final tracker] => offered.contains(tracker),
      _ => true,
    };
    return Column(
      children: [
        for (final d in drafts.where(canOpen))
          Padding(
            padding: const EdgeInsets.only(top: TileGrid.gap),
            child: Tile(
              title: 'Unfinished: ${d.title}',
              detail: 'The app closed before you saved it. Tap to carry on',
              leading: const Icon(Icons.edit_note_rounded),
              trailing: IconButton(
                tooltip: 'Throw away',
                // Or two of them would sound the same.
                icon: Icon(Icons.close_rounded, semanticLabel: d.title),
                onPressed: () => _throwAway(context, ref, d),
              ),
              onTap: () => context.push(d.path),
            ),
          ),
      ],
    );
  }

  Future<void> _throwAway(
    BuildContext context,
    WidgetRef ref,
    FormDraft draft,
  ) async {
    final messenger = ScaffoldMessenger.of(context);
    final store = ref.read(draftStoreProvider);
    final undo = await trySaving(messenger, () async {
      await store.drop(draft.path);
      return Undoable(() => store.keep(draft));
    });
    if (undo != null) {
      showMessage(messenger, '${draft.title} thrown away', undo: undo);
    }
  }
}
