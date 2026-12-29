import 'package:drift/drift.dart';

import '../domain/daily.dart';
import '../domain/day.dart';
import '../domain/dose_facts.dart';
import '../domain/explain.dart';
import '../domain/explain_reply.dart';
import '../domain/explain_topics.dart';
import '../domain/health.dart';
import '../domain/links.dart';
import '../domain/score.dart';
import '../domain/sleep.dart';
import '../domain/trends.dart';
import 'database.dart';
import 'health_store.dart';
import 'medicine_store.dart';
import 'repository.dart';

/// The answers from Explain, and what it reads to give them.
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

  /// Keeps an answer, with the day it was given and the days it looked at.
  /// The same answer on the same day is kept once.
  Future<Explanation> add(
    ExplainTopic topic,
    LocalDay today, {
    bool byAi = false,
  }) async {
    final facts = encodeFacts([
      (label: askedOn, value: fullDate(today, today)),
      if (byAi) chosenByAi,
      ...topic.facts,
    ]);
    final same =
        await (db.select(db.explanations)
              ..where(
                (e) =>
                    e.question.equals(topic.question) &
                    e.answer.equals(topic.text) &
                    e.facts.equals(facts),
              )
              ..limit(1))
            .getSingleOrNull();
    if (same != null) return same;
    final x = Explanation(
      id: Repository.newId(),
      question: topic.question,
      answer: topic.text,
      facts: facts,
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

  /// Everything a typed question may need.
  Future<ExplainData> read(LocalDay today) async {
    // As far back as Trends looks, so that both always say the same.
    final from = today.addDays(-(LinkResult.nights + NormalRange.lookBack));
    final trackers = await Repository(db).trackers();
    final tags =
        await (db.selectOnly(db.entries, distinct: true)
              ..addColumns([db.entries.tags])
              ..where(db.entries.tags.equals('[]').not()))
            .map((r) => r.readWithConverter(db.entries.tags)!)
            .get();
    final store = HealthStore(db);
    // All of it, for months and for when something was last.
    final entries =
        await (db.select(db.entries)
              ..where((e) => e.day.isSmallerOrEqualValue('$today'))
              ..orderBy([(e) => OrderingTerm(expression: e.at)]))
            .get();
    final health = await store.days(LocalDay(1900, 1, 1), today);
    final first = [
      from,
      for (final e in entries) e.day,
      ...health.keys,
    ].reduce((a, b) => a.compareTo(b) < 0 ? a : b);
    final all = summarizeDays(
      from: first,
      to: today,
      trackers: trackers,
      entries: entries,
      health: health,
    );
    final before = from.daysSince(first);
    final rules = await (db.select(
      db.preferences,
    )..where((p) => p.key.equals(ScoreRules.key))).getSingleOrNull();
    return ExplainData(
      days: all.sublist(before),
      earlier: all.sublist(0, before),
      trackers: trackers,
      tags: {for (final t in tags) ...t},
      medicines: [
        for (final m in await MedicineStore(db, now: _now).medicines()) m.name,
      ],
      lastSync: (await store.lastSync())?.toLocal(),
      score: rules == null ? null : ScoreRules.decode(rules.value),
    );
  }

  /// The naps that [asked] is about.
  Future<ExplainTopic> naps(
    String question,
    AboutNaps asked,
    LocalDay today, {
    ClockFormat clock = clock24,
  }) async {
    final (:from, :to) = asked.days;
    final records =
        await (db.select(db.healthRecords)..where(
              (r) =>
                  r.kind.equalsValue(HealthKind.sleep) &
                  r.day.isBetweenValues('$from', '$to'),
            ))
            .get();
    return topicFromNaps(
      question,
      asked.when,
      {
        for (var d = from; d.compareTo(to) <= 0; d = d.addDays(1))
          d: DaySleep.of([
            for (final r in records)
              if (r.day == d) r,
          ]).naps,
      },
      today: today,
      onlyLast: asked.isLast,
      hasSleep: asked.hasSleep,
      notes: asked.notes,
      clock: clock,
    );
  }

  /// Counts of the doses you marked, or when you last took one. The AI never sees these.
  Future<List<ExplainFact>> doses(
    String question,
    LocalDay today, {
    int firstWeekday = DateTime.sunday % 7,
    ClockFormat clock = clock24,
  }) async {
    final store = MedicineStore(db, now: _now);
    if (asksLastDose(question, today)) {
      final all = await store.medicines();
      return lastDoseFacts(
        question,
        today: today,
        medicines: all,
        taken: {for (final m in all) m.id: await store.lastTaken(m.id)},
        clock: clock,
      );
    }
    final p = dosePeriod(question, today, firstWeekday: firstWeekday);
    return doseFacts(
      question,
      today: today,
      medicines: await store.medicines(),
      schedules: await store.schedules(),
      doses: await store.doses(p.from, p.to),
      now: Moment.fromLocal(_now()).wall,
      firstWeekday: firstWeekday,
    );
  }
}
