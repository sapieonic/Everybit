import 'dart:async';
import 'dart:convert';

import 'package:everybit/domain/food_estimate.dart';
import 'package:everybit/platform/food_ai.dart';
import 'package:everybit/platform/food_photo.dart';

/// One grey dot.
final dot = FoodPhoto(
  base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY'
    '42YAAAAASUVORK5CYII=',
  ),
  'image/png',
);

/// Answers what the test says, and remembers what it was sent.
class FakeFoodAi implements FoodAi {
  @override
  String host = 'food.example.com';
  final sent = <({FoodPhoto? photo, String words})>[];

  /// What comes back. Null waits until [cancel].
  FoodEstimate? answer = const FoodEstimate([
    FoodItem(name: 'Roti', portion: '2 pieces', kcal: 240),
    FoodItem(name: 'Dal', portion: '1 bowl', kcal: 180),
  ], remark: 'The ghee is a guess.');
  FoodAiProblem? problem;
  Completer<FoodEstimate>? _waiting;
  int cancelled = 0;

  @override
  Future<FoodEstimate> estimate({FoodPhoto? photo, String words = ''}) async {
    sent.add((photo: photo, words: words));
    if (problem case final p?) throw FoodAiException(p);
    return answer ?? await (_waiting = Completer()).future;
  }

  @override
  void cancel() {
    cancelled++;
    _waiting?.completeError(const FoodAiException(FoodAiProblem.cancelled));
    _waiting = null;
  }
}

class FakeFoodCamera implements FoodCamera {
  FoodPhoto? photo = dot;
  FoodPhoto? left;
  PhotoProblem? problem;

  /// Set for a camera that stays open.
  Completer<FoodPhoto?>? open;

  FoodPhoto? _give() {
    if (problem case final p?) throw PhotoException(p);
    return photo;
  }

  @override
  Future<FoodPhoto?> take() async => open?.future ?? _give();
  @override
  Future<FoodPhoto?> choose() async => _give();
  @override
  Future<FoodPhoto?> lost() async => left;
  @override
  Future<void> tidy() async {}
}
