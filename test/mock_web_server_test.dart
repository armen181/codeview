import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../integration_test/suite/mock_web_server.dart';

void main() {
  // flutter_test installs a mock HttpOverrides that answers every HTTP
  // request with 400 without touching the network. The server under test
  // is real (shelf_io), so the CLIENT side must bypass the mock for the
  // test to reach it.
  HttpOverrides? previous;

  setUp(() {
    previous = HttpOverrides.current;
    HttpOverrides.global = null;
  });

  tearDown(() {
    HttpOverrides.global = previous;
  });

  test('serves /page and /page2 and records every request', () async {
    final mock = await MockWebServer.start();
    addTearDown(mock.close);

    final client = HttpClient();
    addTearDown(client.close);

    final page1 = await client.getUrl(mock.baseUrl.resolve('/page'));
    final res1 = await page1.close();
    expect(res1.statusCode, 200);
    final body1 = await res1.transform(utf8.decoder).join();
    expect(body1, contains('MOCK-PAGE-1'));
    expect(body1, contains('src="/pixel.png"'));

    final page2 = await client.getUrl(mock.baseUrl.resolve('/page2'));
    final res2 = await page2.close();
    expect(res2.statusCode, 200);
    final body2 = await res2.transform(utf8.decoder).join();
    expect(body2, contains('MOCK-PAGE-2'));

    final pixel = await client.getUrl(mock.baseUrl.resolve('/pixel.png'));
    final res3 = await pixel.close();
    expect(res3.statusCode, 200);
    await res3.drain<void>();

    expect(mock.hasRequest('GET', '/page'), isTrue);
    expect(mock.hasRequest('GET', '/page2'), isTrue);
    expect(mock.hasRequest('GET', '/pixel.png'), isTrue);
    expect(mock.requestCount('GET', '/page'), 1);
    expect(mock.requestCount('GET', '/page2'), 1);

    final missing = await client.getUrl(mock.baseUrl.resolve('/nope'));
    final res4 = await missing.close();
    expect(res4.statusCode, 404);
    await res4.drain<void>();
  });
}
