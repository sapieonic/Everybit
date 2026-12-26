import 'dart:convert';

import 'package:intl/intl.dart';

import 'day.dart';

/// Explain, in short: the app writes every sentence itself, from the numbers.
/// The AI on the phone never writes anything that is shown or kept. It may
/// only point at topics from a list, when your words alone don't settle it.

/// How the last days compare with those before them.
enum Change {
  /// One side has too few days.
  tooEarly,

  /// Within your usual ups and downs.
  same,
  up,
  down,
}

typedef ExplainFact = ({String label, String value});

/// One finished sentence, or a few that belong together. It says by itself
/// which days it is about, so it stays true wherever it stands.
class Statement {
  const Statement({
    required this.subject,
    required this.period,
    required this.text,
    this.name = '',
    this.change,
    this.isMissing = false,
    this.dates = const [],
  });

  /// What it is about, such as `health:steps` or `tracker:` and an ID.
  final String subject;

  /// Such as `week`, or a date.
  final String period;
  String get id => '$subject/$period';

  final String text;

  /// What was compared, in a few words for a list.
  final String name;

  /// Null when nothing is compared.
  final Change? change;

  /// Says only that nothing was recorded.
  final bool isMissing;

  /// The dates behind words such as "last night".
  final List<ExplainFact> dates;
}

/// A question, and the sentences that answer it.
class ExplainTopic {
  ExplainTopic({
    required this.question,
    required this.statements,
    List<ExplainFact> facts = const [],
  }) : facts = [
         ...{for (final s in statements) ...s.dates, ...facts},
       ];

  final String question;
  final List<Statement> statements;

  /// Which days were looked at, and how.
  final List<ExplainFact> facts;

  /// The sentences as they are kept, one on each line.
  String get text => statements.map((s) => s.text).join('\n');
}

/// Kept with every answer, because "last night" means nothing a week later.
/// Answers from before the app wrote them itself don't have it.
const askedOn = 'Asked on';

/// Kept with an answer when the AI on the phone chose what it is about.
const ExplainFact chosenByAi = (label: 'Topic', value: 'Chosen by the AI');

/// Facts as text, for keeping next to the answer they belong to.
String encodeFacts(List<ExplainFact> facts) => jsonEncode([
  for (final f in facts) [f.label, f.value],
]);

/// Reads [encodeFacts]. Any other text is kept as one fact, never lost.
List<ExplainFact> decodeFacts(String text) {
  try {
    return [
      for (final f in jsonDecode(text) as List)
        (label: (f as List)[0] as String, value: f[1] as String),
    ];
  } catch (_) {
    return [(label: 'Facts', value: text)];
  }
}

/// "Friday 25 December", with the year when it isn't the year of [today].
String fullDate(LocalDay day, LocalDay today) => DateFormat(
  day.date.year == today.date.year ? 'EEEE d MMMM' : 'EEEE d MMMM y',
).format(day.date);
