import 'package:drift/drift.dart';

import '../domain/daily.dart';
import '../domain/day.dart';
import '../domain/dose_facts.dart';
import '../domain/explain.dart';
import '../domain/explain_link.dart';
import '../domain/explain_question.dart';
import '../domain/explain_topics.dart';
import '../domain/links.dart';
import '../domain/trends.dart';
import '../domain/week_facts.dart';
import 'database.dart';
import 'health_store.dart';
import 'medicine_store.dart';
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

  /// Sorts a question you typed, knowing what your trackers, tags and
  /// medicines are called.
  Future<QuestionKind> sort(String question) async {
    final tags =
        await (db.selectOnly(db.entries, distinct: true)
              ..addColumns([db.entries.tags])
              ..where(db.entries.tags.equals('[]').not()))
            .map((r) => r.readWithConverter(db.entries.tags)!)
            .get();
    return sortQuestion(
      question,
      names: {
        for (final t in await Repository(db).trackers())
          if (!t.hidden) t.name,
        for (final t in tags) ...t,
      },
      medicines: [
        for (final m in await MedicineStore(db, now: _now).medicines()) m.name,
      ],
    );
  }

  /// The facts for a question about your numbers. The one place that chooses
  /// them.
  Future<Found> factsFor(
    String question,
    LocalDay today, {
    ClockFormat clock = clock24,
  }) async {
    final trackers = await Repository(db).trackers();
    // As far back as Trends looks, so that both always say the same.
    final from = today.addDays(-(LinkResult.nights + NormalRange.lookBack));
    final entries = await _entries(from, today);
    final health = await HealthStore(db).days(from, today);
    final link = askedLink(
      question,
      summarizeDays(
        from: from,
        to: today,
        trackers: trackers,
        entries: entries,
        health: health,
      ),
      trackers,
      clock: clock,
    );
    if (link != null) {
      final facts = topicFromLink(link).facts;
      return link.isCompared
          ? (facts: facts, plain: null, title: '', detail: '')
          : (
              // The others only repeat why there is no comparison.
              facts: [
                for (final f in facts)
                  if (f.label.contains('“')) f,
              ],
              plain: PlainReason.notCompared,
              title: link.headline,
              detail: link.detail,
            );
    }
    return (
      facts: weekFacts(
        today: today,
        question: question,
        days: health,
        trackers: trackers,
        entries: entries,
      ),
      plain: null,
      title: '',
      detail: '',
    );
  }

  Future<List<Entry>> _entries(LocalDay from, LocalDay to) =>
      (db.select(db.entries)
            ..where((e) => e.day.isBetweenValues('$from', '$to'))
            ..orderBy([(e) => OrderingTerm(expression: e.at)]))
          .get();

  /// The facts for a question about doses. The AI never sees these.
  Future<Found> dosesFor(String question, LocalDay today) async {
    final store = MedicineStore(db, now: _now);
    final p = dosePeriod(question, today);
    return (
      facts: doseFacts(
        question,
        today: today,
        medicines: await store.medicines(),
        schedules: await store.schedules(),
        doses: await store.doses(p.from, p.to),
        now: Moment.fromLocal(_now()).wall,
      ),
      plain: PlainReason.doses,
      title: '',
      detail: '',
    );
  }
}
