import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:everybit/domain/food_estimate.dart';
import 'package:everybit/platform/food_ai.dart';
import 'package:everybit/platform/food_photo.dart';
import 'package:flutter_test/flutter_test.dart';

/// Asks a real server on this computer, so that what goes over the line is what
/// the app would send. Flutter's test binding would block that, so nothing here
/// may start it.
void main() {
  const key = 'sk-secret-1';
  final photo = FoodPhoto(Uint8List.fromList([1, 2, 3, 250]), 'image/jpeg');
  const good = '{"items":[{"name":"Roti","portion":"2 pieces","kcal":240}]}';
  String answer(Object? content) => jsonEncode({
    'id': 'x',
    'choices': [
      {
        'index': 0,
        'message': {'role': 'assistant', 'content': content},
        'finish_reason': 'stop',
      },
    ],
  });

  FoodAiSettings at(String url, {String key = key, String model = 'eye-1'}) =>
      FoodAiSettings(baseUrl: url, apiKey: key, model: model);

  /// Starts a server that handles each request with [handle].
  Future<String> serve(FutureOr<void> Function(HttpRequest) handle) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) async {
      try {
        await handle(request);
      } on Exception {
        // The app hung up, which is what some tests are about.
      }
    });
    return 'http://127.0.0.1:${server.port}/v1';
  }

  /// A server that always says [body].
  Future<String> say(String body, {int status = 200}) => serve((r) async {
    await r.drain<void>();
    r.response.statusCode = status;
    r.response.write(body);
    await r.response.close();
  });

  Matcher fails(FoodAiProblem problem) => throwsA(
    isA<FoodAiException>()
        .having((e) => e.problem, 'problem', problem)
        .having((e) => '$e', 'words', 'FoodAiException(${problem.name})'),
  );

  group('the settings', () {
    bool ready(String url, {String key = key, String model = 'eye-1'}) =>
        at(url, key: key, model: model).isReady;

    test('are ready with a safe address, a key and a model', () {
      expect(ready('https://api.openai.com/v1'), isTrue);
      expect(ready(' https://ai.example.org:8443/a/v1/ '), isTrue);
      expect(ready('https://a.org', key: ' $key ', model: ' m '), isTrue);
    });

    test('allow http only for the computer you build on', () {
      for (final host in ['localhost', '127.0.0.1', '10.0.2.2']) {
        expect(ready('http://$host:1234/v1'), isTrue);
      }
      expect(ready('http://api.openai.com/v1'), isFalse);
      expect(ready('http://localhost.example.org/v1'), isFalse);
    });

    test('are not ready when something is missing or wrong', () {
      for (final url in [
        '',
        ' ',
        'api.openai.com/v1',
        'https://',
        'https:///v1',
        'ftp://a.org', //
        'https://a.org:x/', 'https://a.org/?v=1', 'https://a.org/#v',
        'https://me:pass@a.org/v1',
      ]) {
        expect(ready(url), isFalse, reason: url);
      }
      expect(ready('https://a.org', key: ' '), isFalse);
      expect(ready('https://a.org', key: 'two words'), isFalse);
      expect(ready('https://a.org', key: 'a\nb'), isFalse);
      expect(ready('https://a.org', model: ' '), isFalse);
    });

    test('say so when they were given and can’t be used', () {
      expect(at('https://a.org/v1').trouble, isNull);
      expect(at('https://a.org/v1', key: '', model: '').trouble, isNull);
      for (final s in [
        at('http://192.168.1.5:11434/v1'),
        at('https://a.org/v1?api-version=1'),
        at('https://a.org/v1', key: ''),
        at('https://a.org/v1', model: ''),
      ]) {
        expect(s.trouble, contains('can’t be used'));
        expect(s.trouble, isNot(contains(key)));
      }
    });

    test('name who gets what you send', () {
      expect(
        OpenAiFoodAi(at('https://api.openai.com/v1')).host, //
        'api.openai.com',
      );
      expect(at('https://a.org:x/').host, '');
    });

    test('of a build without them leave the AI out', () {
      expect(FoodAiSettings.built.isReady, isFalse);
      expect(FoodAiSettings.built.host, 'api.openai.com');
    });

    test('have an example with just the names that the app reads', () {
      final example =
          jsonDecode(File('ai.example.json').readAsStringSync()) as Map;
      final code = File('lib/platform/food_ai.dart').readAsStringSync();
      expect(example.keys, [
        for (final m in RegExp(r"fromEnvironment\(\s*'(\w+)'").allMatches(code))
          m[1],
      ]);
      // No key of anyone's ends up in there.
      expect(example['AI_API_KEY'], '');
      expect(
        File('.gitignore').readAsLinesSync(),
        containsAll(['/ai*.json', '!/ai.example.json']),
      );
    });
  });

  group('a question', () {
    /// Asks, and gives back what the server got.
    Future<({HttpHeaders headers, String line, Object? body})> sent(
      Future<void> Function(OpenAiFoodAi) ask, {
      String slash = '',
    }) async {
      late HttpHeaders headers;
      late String line, body;
      final url = await serve((r) async {
        headers = r.headers;
        line = '${r.method} ${r.uri}';
        body = await utf8.decodeStream(r);
        r.response.write(answer(good));
        await r.response.close();
      });
      await ask(
        OpenAiFoodAi(at(' $url$slash ', key: ' $key ', model: ' eye-1 ')),
      );
      return (headers: headers, line: line, body: jsonDecode(body));
    }

    test('with a photo sends the photo, your words and nothing else', () async {
      final got = await sent(
        (ai) => ai.estimate(photo: photo, words: 'half a थाली'),
      );
      expect(got.line, 'POST /v1/chat/completions');
      expect(got.headers.value('authorization'), 'Bearer $key');
      expect(got.headers.contentType?.mimeType, 'application/json');
      expect(got.headers.chunkedTransferEncoding, isFalse);
      expect(got.body, {
        'model': 'eye-1',
        'messages': [
          {'role': 'system', 'content': foodPrompt},
          {
            'role': 'user',
            'content': [
              {
                'type': 'text',
                'text': foodQuestion(hasPhoto: true, words: 'half a थाली'),
              },
              {
                'type': 'image_url',
                'image_url': {'url': 'data:image/jpeg;base64,AQID+g=='},
              },
            ],
          },
        ],
      });
    });

    test('in words only is plain text', () async {
      final got = await sent((ai) => ai.estimate(words: '2 roti'), slash: '//');
      expect(got.line, 'POST /v1/chat/completions');
      expect(got.body, {
        'model': 'eye-1',
        'messages': [
          {'role': 'system', 'content': foodPrompt},
          {
            'role': 'user',
            'content': foodQuestion(hasPhoto: false, words: '2 roti'),
          },
        ],
      });
    });

    test('without a photo or words, or without a key, isn’t sent', () async {
      var asked = 0;
      final url = await serve((_) => asked++);
      await expectLater(
        OpenAiFoodAi(at(url)).estimate(words: ' '),
        fails(FoodAiProblem.failed),
      );
      await expectLater(
        OpenAiFoodAi(at(url, key: '')).estimate(words: 'dal'),
        fails(FoodAiProblem.setup),
      );
      expect(asked, 0);
    });
  });

  group('an answer', () {
    test('is read as one text or as parts', () async {
      for (final content in [
        good,
        [
          {'type': 'text', 'text': good.substring(0, 20)},
          {'type': 'other', 'text': 'x'},
          {'type': 'text', 'text': good.substring(20)},
        ],
      ]) {
        final ai = OpenAiFoodAi(at(await say(answer(content))));
        expect((await ai.estimate(photo: photo)).items, const [
          FoodItem(name: 'Roti', portion: '2 pieces', kcal: 240),
        ]);
      }
    });

    test('that isn’t one is called unreadable', () async {
      for (final body in [
        '',
        'hello',
        '[]',
        '{"choices":[]}',
        answer(null),
        answer(5),
        answer('No food here.'),
      ]) {
        await expectLater(
          OpenAiFoodAi(at(await say(body))).estimate(photo: photo),
          fails(FoodAiProblem.unreadable),
          reason: body,
        );
      }
      final url = await serve((r) async {
        r.response.add([0xFF, 0xFE, 0xFF]);
        await r.response.close();
      });
      await expectLater(
        OpenAiFoodAi(at(url)).estimate(photo: photo),
        fails(FoodAiProblem.unreadable),
      );
    });

    test('that never ends is cut off', () async {
      final url = await serve((r) async {
        final part = Uint8List(64 * 1024);
        await r.response.addStream(
          Stream.periodic(const Duration(milliseconds: 1), (_) => part),
        );
      });
      await expectLater(
        OpenAiFoodAi(at(url)).estimate(photo: photo),
        fails(FoodAiProblem.unreadable),
      );
    });

    for (final (status, problem) in [
      (400, FoodAiProblem.setup),
      (401, FoodAiProblem.setup),
      (402, FoodAiProblem.busy),
      (403, FoodAiProblem.setup),
      (404, FoodAiProblem.setup),
      (408, FoodAiProblem.busy),
      (413, FoodAiProblem.declined),
      (418, FoodAiProblem.failed),
      (422, FoodAiProblem.setup),
      (429, FoodAiProblem.busy),
      (500, FoodAiProblem.busy),
      (503, FoodAiProblem.busy),
    ]) {
      test('with status $status means ${problem.name}', () async {
        // Even if it has an answer in it.
        final url = await say(answer(good), status: status);
        await expectLater(
          OpenAiFoodAi(at(url)).estimate(photo: photo),
          fails(problem),
        );
      });
    }

    test('that is an error is told from one you can change', () async {
      for (final (status, body, problem) in [
        (400, '{"error":{"code":"content_filter"}}', FoodAiProblem.declined),
        (
          400,
          '{"error":{"code":null,"type":"invalid_image_format"}}',
          FoodAiProblem.declined,
        ),
        (
          400,
          // Only the codes count, and not what it says.
          '{"error":{"code":"model_not_found","message":"no image"}}',
          FoodAiProblem.setup,
        ),
        (200, '{"error":{"code":429}}', FoodAiProblem.busy),
        (200, '{"error":{"code":"401"}}', FoodAiProblem.setup),
        (200, '{"error":{"message":"$key"}}', FoodAiProblem.failed),
        (200, '{"error":{"code":200}}', FoodAiProblem.failed),
        (
          200,
          '{"choices":[{"message":{"content":null,"refusal":"No."}}]}',
          FoodAiProblem.declined,
        ),
        (
          200,
          '{"choices":[{"finish_reason":"content_filter","message":{}}]}',
          FoodAiProblem.declined,
        ),
      ]) {
        await expectLater(
          OpenAiFoodAi(at(await say(body, status: status)))
              .estimate(photo: photo),
          fails(problem),
          reason: body,
        );
      }
    });

    test('that sends you elsewhere isn’t followed', () async {
      var elsewhere = 0;
      final other = await serve((r) async {
        elsewhere++;
        r.response.write(answer(good));
        await r.response.close();
      });
      for (final status in [301, 302, 303, 307, 308]) {
        final url = await serve((r) async {
          await r.drain<void>();
          r.response.statusCode = status;
          r.response.headers.set('location', '$other/chat/completions');
          await r.response.close();
        });
        await expectLater(
          OpenAiFoodAi(at(url)).estimate(photo: photo),
          fails(FoodAiProblem.setup),
        );
      }
      expect(elsewhere, 0);
    });
  });

  group('no connection', () {
    test('because nobody is there', () async {
      final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final port = server.port;
      await server.close();
      await expectLater(
        OpenAiFoodAi(at('http://127.0.0.1:$port')).estimate(words: 'dal'),
        fails(FoodAiProblem.offline),
      );
    });

    test('that is safe, or one that breaks off', () async {
      final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(server.close);
      server.listen((s) {
        s.listen((_) {
          s.write('HTTP/1.1 200 OK\r\nContent-Length: 500\r\n\r\n{');
          s.flush().then((_) => s.destroy());
        }, onError: (_) {});
      });
      for (final scheme in ['http', 'https']) {
        await expectLater(
          OpenAiFoodAi(at('$scheme://127.0.0.1:${server.port}'))
              .estimate(words: 'dal'),
          fails(FoodAiProblem.offline),
          reason: scheme,
        );
      }
    });

    test('in time, neither at the start nor for all of it', () async {
      // Takes the call and never says a word, so https doesn't get started.
      final silent = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(silent.close);
      final held = silent.listen((s) => s.listen((_) {}, onError: (_) {}));
      addTearDown(held.cancel);
      const short = Duration(milliseconds: 100);
      await expectLater(
        OpenAiFoodAi(
          at('https://127.0.0.1:${silent.port}'),
          connectTimeout: short,
        ).estimate(words: 'dal'),
        fails(FoodAiProblem.offline),
      );
      await expectLater(
        OpenAiFoodAi(
          at('http://127.0.0.1:${silent.port}'),
          timeout: short,
        ).estimate(words: 'dal'),
        fails(FoodAiProblem.slow),
      );
    });
  });

  group('stopping', () {
    test('with nothing to stop does nothing to the next one', () async {
      final ai = OpenAiFoodAi(at(await say(answer(good))))..cancel();
      expect((await ai.estimate(words: '2 roti')).items, hasLength(1));
      ai
        ..cancel()
        ..cancel();
      expect((await ai.estimate(words: '2 roti')).items, hasLength(1));
    });

    test('right away sends nothing', () async {
      var asked = 0;
      final ai = OpenAiFoodAi(at(await serve((_) => asked++)));
      final estimate = ai.estimate(photo: photo);
      ai.cancel();
      await expectLater(estimate, fails(FoodAiProblem.cancelled));
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(asked, 0);
    });

    test('just as the connection is there sends nothing either', () async {
      final client = _Slow();
      await HttpOverrides.runZoned(() async {
        final ai = OpenAiFoodAi(at('https://a.org'));
        final ended = expectLater(
          ai.estimate(photo: photo),
          fails(FoodAiProblem.cancelled),
        );
        ai.cancel();
        client.connected.complete(client.request);
        await ended;
        await client.request.hungUp.future;
      }, createHttpClient: (_) => client);
    });

    test('works while connecting', () async {
      final silent = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(silent.close);
      final called = Completer<void>(), hungUp = Completer<void>();
      silent.listen((s) {
        called.complete();
        s.listen((_) {}, onDone: hungUp.complete, onError: (_) {});
      });
      final ai = OpenAiFoodAi(at('https://127.0.0.1:${silent.port}'));
      final estimate = ai.estimate(photo: photo);
      final ended = expectLater(estimate, fails(FoodAiProblem.cancelled));
      await called.future;
      ai.cancel();
      await ended;
      await hungUp.future.timeout(const Duration(seconds: 5));
    });

    test('works while the AI thinks, and halfway its answer', () async {
      for (final halfway in [false, true]) {
        final busy = Completer<void>(), never = Completer<void>();
        final url = await serve((r) async {
          await r.drain<void>();
          if (halfway) {
            r.response.write('{"choices":');
            await r.response.flush();
          }
          busy.complete();
          await never.future;
        });
        final ai = OpenAiFoodAi(at(url));
        final ended = expectLater(
          ai.estimate(photo: photo),
          fails(FoodAiProblem.cancelled),
        );
        await busy.future;
        await Future<void>.delayed(const Duration(milliseconds: 50));
        ai.cancel();
        await ended;
      }
    });

    test('happens to a question when the next one comes', () async {
      var asked = 0;
      final url = await serve((r) async {
        await r.drain<void>();
        if (asked++ == 0) return; // Never answers the first.
        r.response.write(answer(good));
        await r.response.close();
      });
      final ai = OpenAiFoodAi(at(url));
      final first = expectLater(
        ai.estimate(words: 'dal'),
        fails(FoodAiProblem.cancelled),
      );
      while (asked == 0) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      expect((await ai.estimate(words: '2 roti')).items, hasLength(1));
      await first;
    });
  });

  test('anything unforeseen is a failure that says nothing of it', () async {
    await HttpOverrides.runZoned(
      () => expectLater(
        OpenAiFoodAi(at('https://a.org')).estimate(words: 'dal'),
        fails(FoodAiProblem.failed),
      ),
      createHttpClient: (_) => _Broken(),
    );
  });
}

class _Broken implements HttpClient {
  @override
  Duration? connectionTimeout;
  @override
  void close({bool force = false}) {}
  @override
  Future<HttpClientRequest> postUrl(Uri url) =>
      throw StateError('Something with the key in it');
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Connects when the test says so.
class _Slow extends _Broken {
  final connected = Completer<HttpClientRequest>();
  final request = _Request();
  @override
  Future<HttpClientRequest> postUrl(Uri url) => connected.future;
}

/// Can only hang up. Anything else, such as sending, fails.
class _Request implements HttpClientRequest {
  final hungUp = Completer<void>();
  @override
  void abort([Object? exception, StackTrace? stackTrace]) => hungUp.complete();
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
