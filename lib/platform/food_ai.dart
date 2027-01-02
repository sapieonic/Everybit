import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show kReleaseMode;

import '../domain/food_estimate.dart';
import 'food_photo.dart';

/// Why there is no estimate.
enum FoodAiProblem {
  /// No way online.
  offline,

  /// No answer in time.
  slow,

  /// The service does not accept the key, or the model or address is wrong.
  setup,

  /// It won't look at this photo or these words.
  declined,

  /// Too many questions, no credit left, or trouble on their side.
  busy,

  /// An answer that can't be read as a list of food.
  unreadable,
  cancelled,
  failed,
}

class FoodAiException implements Exception {
  const FoodAiException(this.problem);
  final FoodAiProblem problem;
  @override
  String toString() => 'FoodAiException(${problem.name})';
}

/// Which service estimates food, as given when the app was built.
class FoodAiSettings {
  const FoodAiSettings({
    required this.baseUrl,
    required this.apiKey,
    required this.model,
  });

  /// From `--dart-define-from-file=ai.json`. See README.md.
  static const built = FoodAiSettings(
    baseUrl: String.fromEnvironment(
      'AI_BASE_URL',
      defaultValue: 'https://api.openai.com/v1',
    ),
    apiKey: String.fromEnvironment('AI_API_KEY'),
    model: String.fromEnvironment('AI_MODEL'),
  );

  final String baseUrl;
  final String apiKey;
  final String model;

  /// Whether everything is there, and the address is a safe one (https).
  /// Without it the app shows nothing of the AI.
  bool get isReady {
    final url = Uri.tryParse(baseUrl.trim());
    return url != null &&
        url.host.isNotEmpty &&
        (url.isScheme('https') ||
            !kReleaseMode &&
                url.isScheme('http') &&
                _thisComputer.contains(url.host)) &&
        // The path gets a part added, which would end up in the wrong place.
        !url.hasQuery &&
        !url.hasFragment &&
        url.userInfo.isEmpty &&
        // Anything else can't be sent as a key.
        RegExp(r'^[\x21-\x7E]+$').hasMatch(apiKey.trim()) &&
        model.trim().isNotEmpty;
  }

  /// For who builds the app: why there is no AI in it, although settings were
  /// given. Null when it is there, or was never meant to be.
  String? get trouble =>
      isReady || apiKey.trim().isEmpty && model.trim().isEmpty
      ? null
      : 'Everybit was built with settings for an AI service, but they can’t '
            'be used. It needs an address that starts with https and has no '
            '“?” in it, a key, and a model.';

  /// Without https only for a service on the computer you build on, and never in
  /// a release. The last one is that computer, as the Android emulator sees it.
  /// On a phone it could be anyone's.
  static const _thisComputer = {'localhost', '127.0.0.1', '10.0.2.2'};

  /// Who gets what you send, such as "api.openai.com".
  String get host => Uri.tryParse(baseUrl.trim())?.host ?? '';

  /// Where to ask. Only makes sense when [isReady].
  Uri get _chat => Uri.parse(
    '${baseUrl.trim().replaceFirst(RegExp(r'/+$'), '')}/chat/completions',
  );
}

/// Estimates calories. This is the only thing in Everybit that goes online, and
/// only when you ask. Every method throws a [FoodAiException].
abstract interface class FoodAi {
  /// Who gets what you send, such as "api.openai.com".
  String get host;

  /// Needs a [photo], [words], or both.
  Future<FoodEstimate> estimate({FoodPhoto? photo, String words = ''});

  /// Stops [estimate], which then throws [FoodAiProblem.cancelled].
  void cancel();
}

/// Any service that understands OpenAI's chat completions.
class OpenAiFoodAi implements FoodAi {
  OpenAiFoodAi(
    this.settings, {
    this.connectTimeout = const Duration(seconds: 15),
    this.timeout = const Duration(seconds: 90),
  });

  final FoodAiSettings settings;
  final Duration connectTimeout;

  /// For all of it. Some services think for a minute about a photo.
  final Duration timeout;

  /// Far above any list of food.
  static const _tooBig = 1024 * 1024;

  /// Fails to stop what is running. Null when nothing is.
  Completer<Never>? _running;

  @override
  String get host => settings.host;

  @override
  void cancel() {
    _running?.completeError(const FoodAiException(FoodAiProblem.cancelled));
    _running = null;
  }

  @override
  Future<FoodEstimate> estimate({FoodPhoto? photo, String words = ''}) async {
    if (!settings.isReady) throw const FoodAiException(FoodAiProblem.setup);
    if (photo == null && words.trim().isEmpty) {
      throw const FoodAiException(FoodAiProblem.failed);
    }
    // One at a time: a new question makes the one before it pointless.
    cancel();
    final stop = _running = Completer<Never>();
    final client = HttpClient()..connectionTimeout = connectTimeout;
    try {
      // Whatever ends first counts. Stopping or running out of time then
      // doesn't have to wait until the connection notices.
      return await Future.any([
        _ask(client, _body(photo, words), () => identical(_running, stop)),
        stop.future,
      ]).timeout(timeout);
    } on FoodAiException {
      rethrow;
    } on TimeoutException {
      throw const FoodAiException(FoodAiProblem.slow);
    } on SocketException {
      throw const FoodAiException(FoodAiProblem.offline);
    } on TlsException {
      // No safe connection, as on a Wi-Fi that wants you to sign in first.
      throw const FoodAiException(FoodAiProblem.offline);
    } on HttpException {
      // The connection broke off halfway.
      throw const FoodAiException(FoodAiProblem.offline);
    } catch (_) {
      // What went wrong could quote the key or the photo, so it stops here.
      throw const FoodAiException(FoodAiProblem.failed);
    } finally {
      if (identical(_running, stop)) _running = null;
      client.close(force: true);
    }
  }

  /// Only the model and the messages. Services that follow OpenAI's form don't
  /// agree on the rest: some refuse `temperature`, `max_tokens` or
  /// `response_format`, or know them by another name. The prompt asks for JSON,
  /// and [readEstimate] copes with text around it.
  List<int> _body(FoodPhoto? photo, String words) {
    final question = foodQuestion(hasPhoto: photo != null, words: words);
    return utf8.encode(
      jsonEncode({
        'model': settings.model.trim(),
        'messages': [
          {'role': 'system', 'content': foodPrompt},
          {
            'role': 'user',
            // Plain text without a photo, as an AI that can't see may not know
            // the other form.
            'content': photo == null
                ? question
                : [
                    {'type': 'text', 'text': question},
                    {
                      'type': 'image_url',
                      'image_url': {
                        'url':
                            'data:${photo.mime};base64,'
                            '${base64Encode(photo.bytes)}',
                      },
                    },
                  ],
          },
        ],
      }),
    );
  }

  Future<FoodEstimate> _ask(
    HttpClient client,
    List<int> body,
    bool Function() stillWanted,
  ) async {
    final request = await client.postUrl(settings._chat);
    if (!stillWanted()) {
      // Stopped while connecting. Nothing of yours has been sent yet.
      request.abort();
      throw const FoodAiException(FoodAiProblem.cancelled);
    }
    request
      // The key and the photo are for this address and no other.
      ..followRedirects = false
      ..headers.contentType = ContentType.json
      ..headers.set(
        HttpHeaders.authorizationHeader,
        'Bearer ${settings.apiKey.trim()}',
      )
      ..contentLength = body.length
      ..add(body);
    final response = await request.close();
    final bytes = BytesBuilder(copy: false);
    await for (final part in response) {
      bytes.add(part);
      if (bytes.length > _tooBig) {
        throw const FoodAiException(FoodAiProblem.unreadable);
      }
    }
    Object? answer;
    try {
      answer = jsonDecode(utf8.decode(bytes.takeBytes()));
    } on FormatException {
      // No JSON. An error page can be that, and the status says enough.
    }
    final problem = _problem(response.statusCode, answer);
    if (problem != null) throw FoodAiException(problem);
    try {
      return readEstimate(_reply(answer));
    } on FormatException {
      throw const FoodAiException(FoodAiProblem.unreadable);
    }
  }

  /// Null when there is an answer to read. Only the codes are looked at, as the
  /// words of an error can quote what you sent.
  static FoodAiProblem? _problem(int status, Object? answer) {
    final error = switch (answer) {
      {'error': final Map error} => error,
      _ => const {},
    };
    final codes = '${error['code']} ${error['type']}'.toLowerCase();
    // Some services put the error in an answer that looks fine.
    if (status >= 200 && status < 300) {
      if (error.isNotEmpty) {
        final code = int.tryParse('${error['code']}');
        return code != null && code >= 300
            ? _problem(code, answer)
            : FoodAiProblem.failed;
      }
      return switch (answer) {
        {'choices': [{'finish_reason': 'content_filter'}, ...]} ||
        {
          'choices': [{'message': {'refusal': String(isEmpty: false)}}, ...],
        } => FoodAiProblem.declined,
        _ => null,
      };
    }
    if (status == 413 ||
        status == 415 ||
        status < 500 && RegExp('content|image|media').hasMatch(codes)) {
      return FoodAiProblem.declined;
    }
    return switch (status) {
      >= 300 && < 400 || 400 || 401 || 403 || 404 || 422 => FoodAiProblem.setup,
      402 || 408 || 429 || >= 500 => FoodAiProblem.busy,
      _ => FoodAiProblem.failed,
    };
  }

  /// What the AI wrote: one text, or from some services a list of parts.
  static String _reply(Object? answer) => switch (answer) {
    {'choices': [{'message': {'content': final String text}}, ...]} => text,
    {'choices': [{'message': {'content': final List parts}}, ...]} => [
      for (final part in parts)
        if (part case {'type': 'text', 'text': final String text}) text,
    ].join(),
    _ => throw const FormatException('No answer'),
  };
}
