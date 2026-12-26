import 'package:drift/drift.dart';

import '../domain/day.dart';
import '../domain/explain.dart';
import '../domain/week_facts.dart';
import 'database.dart';
import 'health_store.dart';
import 'repository.dart';

/// The answers from Explain, and the daily numbers it looks at.
class ExplainStore {
  ExplainStore(this.db, {DateTime Function()? now})
    : _now = now ?? DateTime.now;

  final EverybitDatabase db;
  final DateTime Function() _now;

  /// Newest first.
  Stream<List<Explanation>> watchAll() =>
      (db.select(db.explanations)..orderBy([
            (x) => OrderingTerm.desc(x.createdAt),
            (x) => OrderingTerm.desc(x.id),
          ]))
          .watch();

  /// Keeps an answer together with the facts it was made from.
  Future<Explanation> add({
    required String question,
    required String answer,
    required List<ExplainFact> facts,
  }) async {
    final x = Explanation(
      id: Repository.newId(),
      question: question,
      answer: answer,
      facts: encodeFacts(facts),
      createdAt: DateTime.fromMillisecondsSinceEpoch(
        _now().millisecondsSinceEpoch,
        isUtc: true,
      ),
    );
    await db.into(db.explanations).insert(x);
    return x;
  }

  Future<Undoable> delete(Explanation x) async {
    await (db.delete(db.explanations)..where((e) => e.id.equals(x.id))).go();
    return Undoable(() => db.into(db.explanations).insertOnConflictUpdate(x));
  }

  /// The facts for a question you typed. The one place that chooses them.
  Future<List<ExplainFact>> factsFor(String question, LocalDay today) async {
    final p = explainPeriod(today);
    return weekFacts(
      today: today,
      question: question,
      days: await HealthStore(db).days(p.from, p.to),
      trackers: await Repository(db).trackers(),
      entries: await (db.select(
        db.entries,
      )..where((e) => e.day.isBetweenValues('${p.from}', '${p.to}'))).get(),
    );
  }
}
