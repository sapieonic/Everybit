import 'package:material_ui/material_ui.dart';

import '../domain/tracker_type.dart';
import 'common.dart';

/// What is wrong in a form, shown at the field it is about.
///
/// It stays there until you change that field or save again, unlike a message
/// at the bottom, which goes by itself and can cover the very field it means.
///
/// A form gives each field its [keyOf] and shows `errors[field]`, as
/// `errorText` or in an [ErrorLine]. Its fields must all be built, so they
/// belong in a `SingleChildScrollView`, not in a `ListView`.
class FormErrors extends ChangeNotifier {
  InputField? _field;
  String? _message;
  final _keys = <InputField, GlobalKey>{};
  final _focus = <InputField, FocusNode>{};

  /// For the widget to scroll to.
  GlobalKey keyOf(InputField field) => _keys[field] ??= GlobalKey();

  /// For a text field, so that the cursor is there when something is wrong.
  FocusNode focusOf(InputField field) => _focus[field] ??= FocusNode();

  /// What is wrong with [field], or null.
  String? operator [](InputField field) => field == _field ? _message : null;

  /// As [trySaving], but what is wrong with a field is shown there.
  Future<T?> trySaving<T extends Object>(
    ScaffoldMessengerState messenger,
    Future<T> Function() change,
  ) async {
    clear();
    try {
      return await change();
    } on InvalidValue catch (e) {
      final field = e.field;
      if (field == null || _keys[field]?.currentContext == null) {
        showMessage(messenger, e.message);
      } else {
        show(field, e.message);
      }
    } catch (_) {
      showMessage(messenger, 'That could not be saved. Please try again.');
    }
    return null;
  }

  void show(InputField field, String message) {
    _field = field;
    _message = message;
    notifyListeners();
    reveal(field);
  }

  /// Call this when [field] changes. Without a field, everything is cleared.
  void clear([InputField? field]) {
    if (_field == null || field != null && field != _field) return;
    _field = null;
    _message = null;
    notifyListeners();
  }

  /// Scrolls to [field] once it is on the screen, and puts the cursor in it.
  void reveal(InputField field) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final context = _keys[field]?.currentContext;
      if (context == null || !context.mounted) return;
      _focus[field]?.requestFocus();
      Scrollable.ensureVisible(
        context,
        alignment: .3,
        duration: scrollTime(context),
      );
    });
  }

  @override
  void dispose() {
    for (final f in _focus.values) {
      f.dispose();
    }
    super.dispose();
  }
}

/// How long a page takes to scroll to a field. It jumps there for whoever asked
/// their phone for less motion, which Flutter leaves to the app for scrolling.
Duration scrollTime(BuildContext context) =>
    MediaQuery.disableAnimationsOf(context)
    ? Duration.zero
    : const Duration(milliseconds: 200);

/// What is wrong with a part of a form that has no text field of its own.
class ErrorLine extends StatelessWidget {
  const ErrorLine(this.message, {super.key});
  final String? message;

  @override
  Widget build(BuildContext context) {
    final message = this.message;
    if (message == null) return const SizedBox.shrink();
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 6, 4, 0),
      child: Semantics(
        liveRegion: true,
        child: Text(
          message,
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.error,
          ),
        ),
      ),
    );
  }
}
