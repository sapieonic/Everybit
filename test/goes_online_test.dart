import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Everybit says that it goes online for one thing only: to ask an AI about
/// your food. This keeps that true, by looking through all of its own code.
/// (release_test.dart looks at the permissions.)
void main() {
  const theOne = 'lib/platform/food_ai.dart';

  final dart = [
    // dart:io. HttpClientRequest and the like need an HttpClient first.
    RegExp(r'\bHttpClient\b'),
    RegExp(r'\b(Raw|Server|Secure|RawServer|RawSecure|Web)*Socket\b'),
    RegExp(r'\b(Raw(Datagram|Synchronous)Socket|InternetAddress)\b'),
    RegExp(r'\b(Secure|RawSecure)ServerSocket\b'),
    RegExp(r'\bHttpServer\b'),
    // Packages that do it, and what would only make sense with them.
    RegExp(
      '''["']package:(http|http2|http_client|dio|chopper|retrofit|grpc|'''
      '''web_socket|web_socket_channel|cronet_http|ok_http|cupertino_http|'''
      '''webview_flutter|flutter_inappwebview|cached_network_image|'''
      '''google_fonts|firebase_\\w+|sentry\\w*)/''',
    ),
    // Flutter.
    RegExp(r'\bNetworkImage\b'),
    RegExp(r'\bImage\s*\.\s*network\b'),
    RegExp(r'\bNetworkAssetBundle\b'),
  ];

  final kotlin = [
    RegExp(r'\b(java|javax)\.net\b'),
    RegExp(r'\bandroid\.net\.http\b'),
    RegExp(r'\bokhttp3?\b', caseSensitive: false),
    RegExp(r'\bio\.ktor\b'),
    RegExp(r'\b(Https?)?URLConnection\b|\bopenConnection\b|\bopenStream\b'),
    RegExp(r'\bURL\('),
    RegExp(r'\b(SSL|Server|Datagram)?Socket\b'),
    RegExp(r'\bWebView\b'),
    RegExp(r'\bDownloadManager\b'),
  ];

  /// Code without the lines that are only a comment, as those may well explain
  /// what the code doesn't do.
  String code(File file) => file
      .readAsLinesSync()
      .where((l) => !RegExp(r'^\s*(//|/?\*)').hasMatch(l))
      .join('\n');

  List<String> online(String folder, String ending, List<RegExp> signs) => [
    for (final file
        in Directory(folder)
            .listSync(recursive: true)
            .whereType<File>()
            .where((f) => f.path.endsWith(ending)))
      for (final sign in signs)
        if (sign.firstMatch(code(file)) case final found?)
          '${file.path}: ${found[0]}',
  ];

  test('only the AI for food goes online', () {
    final found = online('lib', '.dart', dart);
    // Also shows that the search finds something at all.
    expect(found, contains('$theOne: HttpClient'));
    expect(found.where((f) => !f.startsWith('$theOne:')), isEmpty);
  });

  test('the Android side never goes online itself', () {
    const main = 'android/app/src/main';
    expect(Directory('$main/kotlin').listSync(), isNotEmpty);
    expect(online(main, '.kt', kotlin), isEmpty);
    // Flutter writes a file of its own there, which only lists the plugins.
    expect(online(main, '.java', kotlin), isEmpty);
  });

  test('the search knows the usual ways', () {
    for (final line in [
      'final c = HttpClient();',
      'await Socket.connect(a, 1);',
      'RawSocket.connect(a, 1)',
      'SecureSocket.connect(a, 1)',
      'RawSecureSocket.connect(a, 1)',
      'WebSocket.connect(a)',
      'ServerSocket.bind(a, 1)',
      'RawServerSocket.bind(a, 1)',
      'SecureServerSocket.bind(a, 1)',
      'RawDatagramSocket.bind(a, 1)',
      'RawSynchronousSocket.connectSync(a, 1)',
      "InternetAddress.lookup('a.org')",
      "import 'package:http/http.dart' as http;",
      'import "package:dio/dio.dart";',
      'NetworkImage(url)',
      'Image.network(url)',
    ]) {
      expect(dart.any((s) => s.hasMatch(line)), isTrue, reason: line);
    }
    for (final line in [
      'import java.net.URL',
      'URL("https://a.org").openStream()',
      'url.openConnection() as HttpURLConnection',
      'import okhttp3.OkHttpClient',
      'val client = OkHttp()',
      'WebView(context)',
      'Socket(host, 80)',
    ]) {
      expect(kotlin.any((s) => s.hasMatch(line)), isTrue, reason: line);
    }
  });
}
