import 'summary.dart';

/// Why [typed] can't be read as an amount, in words for its field. For what
/// [parseNumber] refuses, or what comes out as nothing at all.
String amountProblem(String typed) {
  final t = typed.trim();
  if (RegExp(r'\d\s*[^\d.,\s][^\d.,]*\d').hasMatch(t)) {
    return 'Only one number fits here. For two, such as blood pressure, make '
        'two trackers.';
  }
  if (RegExp(r'^[-−–]\s*[\d.,]+$').hasMatch(t)) {
    return 'Enter an amount above zero.';
  }
  return RegExp(r'^[\d.,]*$').hasMatch(t)
      ? 'Enter an amount with up to two decimals, such as 1500 or 1.5.'
      : 'Write only the number, such as 1500 or 1.5.';
}
