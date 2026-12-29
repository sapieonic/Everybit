import 'package:everybit/domain/quick_items.dart';
import 'package:everybit/domain/typed_amount.dart';
import 'package:everybit/data/repository.dart';
import 'package:everybit/domain/tracker_type.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers.dart';

void main() {
  test('why something typed is not an amount', () {
    for (final (typed, why) in [
      ('120/80', 'Only one number'),
      ('120 / 80', 'Only one number'),
      ('10–12', 'Only one number'),
      ('1 or 2', 'Only one number'),
      ('-5', 'above zero'),
      ('1.234', 'two decimals'),
      ('1,500', 'two decimals'),
      ('', 'two decimals'),
      ('1 500', 'Write only the number'),
      ('72 kg', 'Write only the number'),
      ('a lot', 'Write only the number'),
    ]) {
      expect(amountProblem(typed), contains(why), reason: typed);
    }
  });

  test('a usual makes no second button for what the tracker already '
      'logs', () async {
    final repo = memoryRepo();
    addTearDown(repo.db.close);
    final w = await repo.createTracker(water);
    final out = await repo.createTracker(
      const TrackerDraft(name: 'Ate out', type: TrackerType.yesNo),
    );
    Future<List<String>> buttons() async => [
      for (final q in quickItems(await repo.trackers(), await repo.usuals()))
        '${q.title}: ${q.detail}',
    ];
    final before = await buttons();
    await repo.addUsual(w, label: '250 ml', number: 250);
    await repo.addUsual(out, label: 'Yes', number: 1);
    expect(await buttons(), before);
    // Another amount, a name of its own and tags are all worth one.
    await repo.addUsual(w, label: '500 ml', number: 500);
    await repo.addUsual(w, label: 'My glass', number: 250);
    await repo.addUsual(w, label: '250 ml', number: 250, tags: ['cold']);
    await repo.addUsual(out, label: 'No', number: 0);
    expect(await buttons(), hasLength(before.length + 4));
  });
}
