/// A question about your numbers, with the only facts an answer may use.
class ExplainTopic {
  const ExplainTopic({required this.question, required this.facts});
  final String question;
  final List<({String label, String value})> facts;
}
