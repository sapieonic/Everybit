import 'package:everybit/data/database.dart';
import 'package:everybit/domain/day.dart';
import 'package:everybit/domain/energy.dart';
import 'package:everybit/domain/food_estimate.dart';
import 'package:everybit/domain/health.dart';
import 'package:everybit/domain/tracker_type.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers.dart';

/// A Friday in January, with the days around it.
final today = LocalDay(2026, 1, 9);
final yesterday = today.addDays(-1);

/// Lying still, 30 years old and 170 cm tall with 70 kg, this body needs
/// 700 + 1062.5 − 150 = 1612.5, and for a man 5 more: 1617.5 kcal.
const facts = BodyFacts(
  heightCm: 170,
  birthYear: 1996,
  weightKg: 70,
  sex: Sex.male,
);
const atRest = 1617.5;

/// The same with a day of sitting.
const sitting = atRest * 1.2; // 1941

Entry food(LocalDay day, double? kcal, {String tracker = 'food'}) => Entry(
  id: '$day $kcal',
  trackerId: tracker,
  at: day.date,
  offsetMinutes: 0,
  day: day,
  number: kcal,
  tags: const [],
  createdAt: day.date,
  updatedAt: day.date,
);

/// A workout in India, by the clock there.
HealthRecord workout(
  String? type,
  DateTime from,
  Duration length, {
  HealthKind kind = HealthKind.exercise,
}) {
  final start = from.subtract(india);
  return HealthRecord(
    id: '$type $from',
    kind: kind,
    startAt: start,
    endAt: start.add(length),
    offsetMinutes: india.inMinutes,
    day: LocalDay(from.year, from.month, from.day),
    detail: type == null ? null : ExerciseDetail(type: type).encode(),
  );
}

/// What was burned on [day] alone.
Burn? burn({
  LocalDay? day,
  DateTime? now,
  Map<DayMetric, double> health = const {},
  List<HealthRecord> workouts = const [],
  Map<LocalDay, double> weights = const {},
  BodyFacts body = facts,
}) {
  final d = day ?? yesterday;
  return energyDays(
    from: d,
    to: d,
    today: today,
    now: now ?? DateTime(2026, 1, 9, 12),
    foodTrackerId: null,
    entries: const [],
    health: {d: health},
    workouts: workouts,
    weights: weights,
    facts: body,
  ).single.burned;
}

const hour = Duration(hours: 1);
Matcher about(double v) => closeTo(v, 1e-6);

void main() {
  group('burned, by the Fitbit', () {
    test('is its total, with nothing added', () {
      final b = burn(
        health: {DayMetric.calories: 2300, DayMetric.steps: 12000},
        workouts: [workout('BIKING', DateTime.utc(2026, 1, 8, 18), hour)],
      )!;
      expect((b.kcal, b.source), (2300, BurnSource.fitbit));
    });

    test('is not used for a day that it can’t have measured whole', () {
      BurnSource of(double kcal) =>
          burn(health: {DayMetric.calories: kcal})!.source;
      expect(of(.9 * atRest), BurnSource.fitbit);
      expect(of(.9 * atRest - .01), BurnSource.estimate);
    });

    test('is doubted less without facts about the body', () {
      double? of(double kcal) => burn(
        health: {DayMetric.calories: kcal},
        body: const BodyFacts(),
      )?.kcal;
      expect(of(800), 800);
      expect(of(799), isNull);
    });

    test('can be low for today, by the hours so far less 4', () {
      BurnSource of(double kcal, DateTime now) => burn(
        day: today,
        now: now,
        health: {DayMetric.calories: kcal},
      )!.source;
      final noon = DateTime(2026, 1, 9, 12);
      const least = .9 * atRest / 3; // Of 08:00.
      expect(of(least + .01, noon), BurnSource.fitbit);
      expect(of(least - .01, noon), BurnSource.estimate);
      // Nothing can be too low this early.
      expect(of(1, DateTime(2026, 1, 9, 4)), BurnSource.fitbit);
    });

    test('makes way for the estimate when it is no number above 0', () {
      for (final odd in [0.0, -5.0, double.nan, double.infinity]) {
        final b = burn(health: {DayMetric.calories: odd})!;
        expect(b.source, BurnSource.estimate);
        expect(b.kcal, about(sitting));
      }
    });
  });

  group('burned, as an estimate', () {
    test('of a day of sitting', () {
      final b = burn()!;
      expect(b.source, BurnSource.estimate);
      expect(b.kcal, about(1941));
    });

    test('differs between the sexes, and lies halfway without one', () {
      double of(Sex sex) => burn(
        body: BodyFacts(heightCm: 170, birthYear: 1996, weightKg: 70, sex: sex),
      )!.kcal;
      expect(of(Sex.female), about((1612.5 - 161) * 1.2));
      expect(of(Sex.unsaid), about((1612.5 - 78) * 1.2));
      expect(of(Sex.unsaid), about((of(Sex.male) + of(Sex.female)) / 2));
    });

    test('goes by the age of then', () {
      // A year younger, so 5 kcal more at rest.
      expect(
        burn(day: LocalDay(2025, 12, 31))!.kcal,
        about((atRest + 5) * 1.2),
      );
    });

    test('adds the steps', () {
      // 10,000 steps of 0.7038 m are 7.038 km, at 35 kcal each.
      expect(
        burn(health: {DayMetric.steps: 10000})!.kcal,
        about(sitting + 246.33),
      );
    });

    test('goes by the steps before the distance', () {
      expect(
        burn(health: {DayMetric.steps: 10000, DayMetric.distance: 30000})!.kcal,
        about(sitting + 246.33),
      );
    });

    test('goes by the distance without steps, unless it can be cycling', () {
      final health = {DayMetric.distance: 4000.0};
      expect(burn(health: health)!.kcal, about(sitting + 140));
      final at = DateTime.utc(2026, 1, 8, 18);
      expect(
        burn(health: health, workouts: [workout('WALKING', at, hour)])!.kcal,
        about(sitting + 140),
      );
      // A run without steps is its distance, and what running adds.
      expect(
        burn(health: health, workouts: [workout('RUNNING', at, hour)])!.kcal,
        about(sitting + 140 + 4 * 70),
      );
      // (7 − 1) × 70 kg × 1 hour.
      expect(
        burn(health: health, workouts: [workout('BIKING', at, hour)])!.kcal,
        about(sitting + 420),
      );
    });

    test('adds workouts that the steps don’t show', () {
      double extra(String? type) =>
          burn(workouts: [workout(type, DateTime.utc(2026, 1, 8, 7), hour)])!
              .kcal -
          sitting;
      for (final (type, met) in [
        ('HIGH_INTENSITY_INTERVAL_TRAINING', 8),
        ('TENNIS', 5),
        ('RUNNING', 5),
        ('SWIMMING_POOL', 6),
        ('ROWING_MACHINE', 7),
        ('HIKING', 3),
        ('SNOWSHOEING', 3),
        ('STAIR_CLIMBING', 6),
        ('STRENGTH_TRAINING', 4),
        ('OTHER', 4),
        ('SOMETHING_NEW', 4),
        (null, 4),
        ('YOGA', 3),
        ('GUIDED_BREATHING', 1),
      ]) {
        expect(extra(type), about((met - 1) * 70), reason: '$type');
      }
      for (final type in ['WALKING', 'WALKING_TREADMILL', 'GOLF']) {
        expect(extra(type), about(0), reason: type);
      }
    });

    test('counts workouts at the same time once, as the hardest', () {
      // Yoga 18:00 to 20:00 and cycling 19:00 to 21:00: an hour of yoga at 2
      // and two of cycling at 6.
      final b = burn(
        workouts: [
          workout('YOGA', DateTime.utc(2026, 1, 8, 18), hour * 2),
          workout('BIKING', DateTime.utc(2026, 1, 8, 19), hour * 2),
          // From another app.
          workout('BIKING', DateTime.utc(2026, 1, 8, 19, 30), hour),
        ],
      )!;
      expect(b.kcal, about(sitting + 14 * 70));
      // With a break, that break doesn't count.
      final two = burn(
        workouts: [
          workout('YOGA', DateTime.utc(2026, 1, 8, 9), hour),
          workout('YOGA', DateTime.utc(2026, 1, 8, 18), hour),
        ],
      )!;
      expect(two.kcal, about(sitting + 4 * 70));
    });

    test('cuts a workout at midnight', () {
      // From 23:30 to 01:00.
      final late = workout(
        'BIKING',
        DateTime.utc(2026, 1, 7, 23, 30),
        const Duration(minutes: 90),
      );
      double on(LocalDay day) => burn(day: day, workouts: [late])!.kcal;
      expect(on(LocalDay(2026, 1, 7)), about(sitting + .5 * 420));
      expect(on(LocalDay(2026, 1, 8)), about(sitting + 1 * 420));
      expect(on(LocalDay(2026, 1, 6)), about(sitting));
    });

    test('leaves out what is no workout, or has no length', () {
      final at = DateTime.utc(2026, 1, 8, 9);
      expect(
        burn(
          workouts: [
            workout('BIKING', at, Duration.zero),
            workout('BIKING', at, -hour),
            workout(null, at, hour, kind: HealthKind.steps),
          ],
        )!.kcal,
        about(sitting),
      );
    });

    test('of today grows with the clock', () {
      final noon = burn(
        day: today,
        now: DateTime(2026, 1, 9, 12),
        health: {DayMetric.steps: 10000},
        workouts: [workout('BIKING', DateTime.utc(2026, 1, 9, 7), hour)],
      )!;
      expect(noon.kcal, about(sitting / 2 + 246.33 + 420));
      // The first minute of the app's day is four hours into that of the clock.
      expect(
        burn(day: today, now: DateTime(2026, 1, 9, 4))!.kcal,
        about(sitting / 6),
      );
    });

    test('at 01:30 is of the whole day before', () {
      // By the clock it is the 10th, and by the app still the 9th.
      final night = DateTime(2026, 1, 10, 1, 30);
      expect(burn(day: today, now: night)!.kcal, about(sitting));
      expect(
        burn(day: today.addDays(1), now: night)!.kcal,
        about(sitting / 16),
      );
    });

    test('isn’t there for a day that hasn’t begun', () {
      expect(burn(day: today.addDays(1)), isNull);
    });
  });

  group('the weight', () {
    double kgUsed(Map<LocalDay, double> weights, {BodyFacts body = facts}) =>
        // Solved for the kilograms.
        (burn(weights: weights, body: body)!.kcal / 1.2 - 917.5) / 10;

    test('is the last one from the scales', () {
      expect(
        kgUsed({
          yesterday.addDays(-400): 90,
          today: 60,
          yesterday.addDays(-3): 80,
        }),
        about(80),
      );
      expect(kgUsed({yesterday: 75, yesterday.addDays(-1): 80}), about(75));
    });

    test('is the first one later when there was none before', () {
      expect(kgUsed({today.addDays(1): 65, today: 60}), about(60));
    });

    test('is what you typed without scales, or with nonsense from them', () {
      expect(kgUsed({}), about(70));
      expect(kgUsed({yesterday: double.nan, today: 0, yesterday: -4}), 70);
    });

    test('is what you typed once the scales have been silent for long', () {
      expect(kgUsed({yesterday.addDays(-180): 80}), about(80));
      expect(kgUsed({yesterday.addDays(-181): 80}), about(70));
      const untold = BodyFacts(heightCm: 170, birthYear: 1996, sex: Sex.male);
      expect(kgUsed({yesterday.addDays(-181): 80}, body: untold), about(80));
    });

    test('follows the days', () {
      final days = energyDays(
        from: today.addDays(-3),
        to: today.addDays(-1),
        today: today,
        now: DateTime(2026, 1, 9, 12),
        foodTrackerId: null,
        entries: const [],
        health: const {},
        workouts: const [],
        weights: {today.addDays(-2): 80, today.addDays(-1): 75},
        facts: facts,
      );
      expect(
        [for (final d in days) (d.burned!.kcal / 1.2 - 917.5) / 10],
        [about(80), about(80), about(75)],
      );
    });
  });

  test('without a fact that it needs, there is no estimate', () {
    final scales = {yesterday: 70.0};
    for (final (body, missing) in [
      (const BodyFacts(), {BodyFact.height, BodyFact.birthYear}),
      (const BodyFacts(heightCm: 170), {BodyFact.birthYear}),
      (const BodyFacts(birthYear: 1996), {BodyFact.height}),
      // Too young that day, and not born yet.
      (const BodyFacts(heightCm: 170, birthYear: 2014), {BodyFact.birthYear}),
      (const BodyFacts(heightCm: 170, birthYear: 2030), {BodyFact.birthYear}),
      (
        const BodyFacts(heightCm: double.nan, birthYear: 1996),
        {BodyFact.height},
      ),
    ]) {
      expect(body.missing(yesterday, hasScales: true), missing);
      expect(body.missing(yesterday, hasScales: false), {
        ...missing,
        BodyFact.weight,
      });
      expect(burn(body: body, weights: scales), isNull);
    }
    const noWeight = BodyFacts(heightCm: 170, birthYear: 1996);
    expect(noWeight.missing(yesterday, hasScales: true), isEmpty);
    expect(burn(body: noWeight), isNull);
    expect(burn(body: noWeight, weights: scales), isNotNull);
    expect(facts.missing(yesterday, hasScales: false), isEmpty);
  });

  test('the age has to be one that the sums are made for', () {
    expect(BodyFacts.isBirthYear(2013, today), isTrue);
    expect(BodyFacts.isBirthYear(2014, today), isFalse);
    expect(BodyFacts.isBirthYear(1916, today), isTrue);
    expect(BodyFacts.isBirthYear(1915, today), isFalse);
  });

  test('no input makes a number that is none, or below 0', () {
    const odd = [
      double.nan,
      double.infinity,
      double.negativeInfinity,
      double.maxFinite,
      -1.0,
      0.0,
    ];
    for (final x in odd) {
      for (final day in [yesterday, today]) {
        final b = burn(
          day: day,
          now: DateTime(2026, 1, 9),
          health: {for (final m in DayMetric.values) m: x},
          weights: {yesterday: x},
          workouts: [workout('BIKING', DateTime.utc(2026, 1, 8, 9), hour)],
        );
        if (b == null) continue;
        expect(b.kcal.isFinite && b.kcal >= 0, isTrue, reason: '$x $day');
      }
      expect(
        burn(health: {DayMetric.steps: x})?.kcal ?? 0,
        allOf(greaterThanOrEqualTo(0), lessThan(double.infinity)),
      );
    }
    // The smallest body there can be still needs something.
    expect(
      burn(
        body: const BodyFacts(
          heightCm: BodyFacts.lowestHeight,
          weightKg: BodyFacts.lowestWeight,
          birthYear: 1916,
          sex: Sex.female,
        ),
      )!.kcal,
      greaterThan(0),
    );
  });

  group('a day', () {
    List<EnergyDay> days({
      String? tracker = 'food',
      Map<LocalDay, Map<DayMetric, double>>? health,
    }) => energyDays(
      from: today.addDays(-3),
      to: today,
      today: today,
      now: DateTime(2026, 1, 9, 12),
      foodTrackerId: tracker,
      entries: [
        food(today.addDays(-3), 1500),
        food(today.addDays(-3), 300.5),
        food(today.addDays(-3), 999, tracker: 'water'),
        food(today.addDays(-2), null),
        food(today.addDays(-2), double.nan),
        food(yesterday, 2500),
        food(today, 700),
      ],
      health:
          health ??
          {
            for (var i = 0; i < 4; i++)
              today.addDays(-i): {DayMetric.calories: 2000.0 + i},
          },
      workouts: const [],
      weights: const {},
      facts: const BodyFacts(),
    );

    test('adds up its food, and has none rather than 0', () {
      expect(
        [for (final d in days()) '${d.day}'],
        [
          '2026-01-06', '2026-01-07', '2026-01-08', '2026-01-09', //
        ],
      );
      expect([for (final d in days()) d.eaten], [1800.5, null, 2500, 700]);
      expect([for (final d in days()) d.isOver], [true, true, true, false]);
    });

    test('has a difference only when it is over and both are known', () {
      expect(
        [for (final d in days()) d.difference],
        [1800.5 - 2003, null, 2500 - 2001, null],
      );
      expect([
        for (final d in days(health: {})) d.difference,
      ], everyElement(isNull));
    });

    test('has no food without a tracker for it', () {
      expect([
        for (final d in days(tracker: null)) d.eaten,
      ], everyElement(isNull));
    });

    test('is left out of the average when it has no difference', () {
      final a = EnergyAverage.of(days())!;
      expect(a.days, 2);
      expect(a.eaten, (1800.5 + 2500) / 2);
      expect(a.burned, (2003 + 2001) / 2);
      expect(a.difference, a.eaten - a.burned);
      expect(EnergyAverage.of(days(health: {})), isNull);
      expect(EnergyAverage.of(const []), isNull);
    });

    test('isn’t there when the end comes before the start', () {
      expect(
        energyDays(
          from: today,
          to: yesterday,
          today: today,
          now: DateTime(2026, 1, 9, 12),
          foodTrackerId: null,
          entries: const [],
          health: const {},
          workouts: const [],
          weights: const {},
          facts: facts,
        ),
        isEmpty,
      );
    });
  });

  group('facts about the body', () {
    test('stay the same when they are saved', () {
      for (final f in [
        facts,
        const BodyFacts(),
        const BodyFacts(heightCm: 162.5, sex: Sex.female),
      ]) {
        final back = BodyFacts.decode(f.encode());
        expect(back, f);
        expect(back.hashCode, f.hashCode);
      }
      expect(facts, isNot(const BodyFacts()));
    });

    test('are empty when the text can’t be read', () {
      for (final text in [null, '', 'tall', '[1]', '7', 'null']) {
        expect(BodyFacts.decode(text), const BodyFacts());
      }
    });

    test('leave out what can’t be right, and keep the rest', () {
      expect(
        BodyFacts.decode(
          '{"height_cm":17,"birth_year":1996,"weight_kg":"70","sex":"male"}',
        ),
        const BodyFacts(birthYear: 1996, sex: Sex.male),
      );
      expect(
        BodyFacts.decode(
          '{"height_cm":170,"birth_year":96,"weight_kg":301,"sex":3}',
        ),
        const BodyFacts(heightCm: 170),
      );
      expect(
        BodyFacts.decode('{"birth_year":1996.5,"weight_kg":300}'),
        const BodyFacts(weightKg: 300),
      );
    });

    test('are not saved outside the limits', () {
      expect(
        BodyFacts.decode(
          const BodyFacts(heightCm: double.nan, weightKg: 1e9).encode(),
        ),
        const BodyFacts(),
      );
    });
  });

  test('knows kcal however it is spelled', () {
    for (final unit in ['kcal', ' Kcal ', 'Cal', 'calories', 'Kilocalories']) {
      expect(isKcal(unit), isTrue, reason: unit);
    }
    for (final unit in [null, '', 'kJ', 'g', 'kcal/h']) {
      expect(isKcal(unit), isFalse, reason: unit);
    }
  });

  test('food fits on a tracker in kcal that is in use', () {
    final t = Tracker(
      id: 't',
      name: 'Anything',
      type: TrackerType.amount,
      unit: 'kcal',
      showOnToday: false,
      hidden: false,
      sortOrder: 0,
      createdAt: today.date,
    );
    expect(canHoldFood(t), isTrue);
    expect(canHoldFood(t.copyWith(hidden: true)), isFalse);
    expect(canHoldFood(t.copyWith(type: TrackerType.words)), isFalse);
  });

  group('the note of a meal', () {
    test('says what it was and what each came to', () {
      const meal = [
        FoodItem(name: 'Roti', portion: '2 pieces', kcal: 240),
        FoodItem(name: ' Dal\n fry ', portion: '1 bowl', kcal: 1180.25),
        FoodItem(name: 'Salad', kcal: 20.1),
        FoodItem(name: 'Water', kcal: 0),
      ];
      expect(
        noteOf(meal),
        'Roti (2 pieces) 240, Dal fry (1 bowl) 1180.25, Salad 20.1, Water 0',
      );
      expect(totalOf(meal), 1440.35);
    });

    test('does without a name', () {
      expect(
        noteOf(const [
          FoodItem(name: '', portion: '1 bowl', kcal: 180),
          FoodItem(name: ' ', kcal: 90),
          FoodItem(name: '', kcal: 0),
        ]),
        '1 bowl 180, 90',
      );
      // The entry says 180 already.
      expect(
        noteOf(const [FoodItem(name: 'Dal', portion: '1 bowl', kcal: 180)]),
        'Dal (1 bowl)',
      );
      expect(noteOf(const [FoodItem(name: '', kcal: 180)]), '');
      expect(noteOf(const []), '');
    });

    test('never has a number that is none', () {
      const odd = [
        FoodItem(name: 'A', kcal: double.nan),
        FoodItem(name: 'B', kcal: -4),
      ];
      expect(noteOf(odd), 'A 0, B 0');
      expect(totalOf(odd), 0);
      expect(totalOf(const []), 0);
    });

    test('can be read back, to change the meal', () {
      const meal = [
        FoodItem(name: 'Roti', portion: '2 pieces', kcal: 240),
        FoodItem(name: 'Coke 330 ml', kcal: 139.5),
        FoodItem(name: 'Dal, rice', portion: '1 bowl', kcal: 300),
        FoodItem(name: '', kcal: 20),
      ];
      List<(String, String, double?)> read(String? note, double? total) => [
        for (final i in itemsOf(note, total)) (i.name, i.portion, i.kcal),
      ];
      expect(read(noteOf(meal), totalOf(meal)), [
        for (final i in meal) (i.name, i.portion, i.kcal),
      ]);
      expect(read('Roti (2 pieces)', 240), [('Roti', '2 pieces', 240)]);
      expect(read(null, 300), [('', '', 300)]);
      // Your own words, or a total that was changed since.
      expect(read('At 9, with 2 friends', 300), [
        ('At 9, with 2 friends', '', 300),
      ]);
      expect(read('Dosa 200, Tea 40', 900), [('Dosa 200, Tea 40', '', 900)]);
    });

    test('has a total without a computer’s rounding', () {
      expect(
        totalOf(const [
          FoodItem(name: 'a', kcal: .1),
          FoodItem(name: 'b', kcal: .2),
        ]),
        .3,
      );
    });
  });
}
