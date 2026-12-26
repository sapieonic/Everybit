import 'package:flutter/services.dart';

/// Whether this phone can put numbers into words.
enum PhoneAiStatus { available, downloadable, downloading, unsupported }

/// Why there is no answer.
enum PhoneAiProblem {
  /// This phone has no AI that apps can use.
  unsupported,

  /// Android, or its AI service, is too old.
  needsUpdate,

  /// Busy with something else, or saving battery. Worth trying again soon.
  busy,

  /// This app used up its share for now, often for the day.
  quota,

  /// Android only allows it while the app is on screen.
  background,
  tooLong,

  /// The phone's own safety rules stopped the question or the answer.
  unsafe,

  /// The answer ran past its length and ends in the middle.
  cutOff,
  noSpace,
  cancelled,
  failed,
}

class PhoneAiException implements Exception {
  const PhoneAiException(this.problem);
  final PhoneAiProblem problem;
  @override
  String toString() => 'PhoneAiException(${problem.name})';
}

/// How far a download is, in bytes. [total] is null until the phone says.
typedef DownloadProgress = ({int done, int? total});

/// The AI that is part of the phone. Nothing given to it leaves the phone.
///
/// The rest of the app sees only this, so an iPhone version, or another AI,
/// needs no change elsewhere. Every method throws a [PhoneAiException].
abstract interface class PhoneAi {
  Future<PhoneAiStatus> status();

  /// Asks the phone to download its AI. Ends when it is ready to use.
  Stream<DownloadProgress> download();

  /// Give another [attempt] number to get other words for the same prompt.
  Future<String> generate(String prompt, {int attempt = 0});

  /// Stops [generate], which then throws [PhoneAiProblem.cancelled].
  Future<void> cancel();
}

/// Gemini Nano, through android/app/src/main/kotlin/…/PhoneAi.kt.
class GeminiNano implements PhoneAi {
  static const _calls = MethodChannel('everybit/phone_ai');
  static const _downloads = EventChannel('everybit/phone_ai/download');

  /// In tokens, about three quarters of a word each. Four short sentences
  /// need far less.
  static const _maxOutputTokens = 256;

  @override
  Future<PhoneAiStatus> status() async {
    final name = await _guard(() => _calls.invokeMethod<String>('status'));
    return PhoneAiStatus.values.asNameMap()[name] ??
        (throw const PhoneAiException(PhoneAiProblem.failed));
  }

  @override
  Stream<DownloadProgress> download() async* {
    var done = 0;
    int? total;
    try {
      await for (final event in _downloads.receiveBroadcastStream()) {
        final e = event as Map;
        done = e['done'] as int? ?? done;
        final size = e['total'] as int? ?? 0;
        if (size > 0) total = size;
        yield (done: done, total: total);
      }
    } on PlatformException catch (e) {
      throw _problem(e);
    } on MissingPluginException {
      throw const PhoneAiException(PhoneAiProblem.unsupported);
    }
  }

  @override
  Future<String> generate(String prompt, {int attempt = 0}) => _guard(
    () => _calls.invokeMethod<String>('generate', {
      'prompt': prompt,
      'maxOutputTokens': _maxOutputTokens,
      'seed': attempt + 1,
    }),
  );

  @override
  Future<void> cancel() async {
    try {
      await _calls.invokeMethod<void>('cancel');
    } on MissingPluginException {
      // Nothing is running then.
    }
  }

  static Future<String> _guard(Future<String?> Function() call) async {
    try {
      return await call() ??
          (throw const PhoneAiException(PhoneAiProblem.failed));
    } on PlatformException catch (e) {
      throw _problem(e);
    } on MissingPluginException {
      // Not an Android phone.
      throw const PhoneAiException(PhoneAiProblem.unsupported);
    }
  }

  static PhoneAiException _problem(PlatformException e) => PhoneAiException(
    PhoneAiProblem.values.asNameMap()[e.code] ?? PhoneAiProblem.failed,
  );
}
