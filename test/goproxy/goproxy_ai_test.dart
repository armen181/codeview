import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:codeview/data/settings_store.dart';
import 'package:codeview/goproxy/goproxy_ai.dart';
import 'package:codeview/goproxy/goproxy_connection.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  // The test binding fakes HttpClient (every request → 400); this test
  // talks to a real local server.
  setUp(() => HttpOverrides.global = null);

  group('pickGoProxyModel', () {
    test('keeps the current model when GoProxy serves it', () {
      expect(pickGoProxyModel(['a', 'kimi-k3'], current: 'kimi-k3'), 'kimi-k3');
    });

    test('else GoProxy\'s own default, else the first one', () {
      expect(
        pickGoProxyModel(['x', 'deepseek-v4.1-flash'], current: 'gone'),
        'deepseek-v4.1-flash',
      );
      expect(pickGoProxyModel(['x', 'y'], current: ''), 'x');
      expect(pickGoProxyModel(const [], current: 'kept'), 'kept');
    });
  });

  test('configures Settings > AI Editing to use GoProxy', () async {
    SharedPreferences.setMockInitialValues({});
    // One fake serves both listeners (admin + proxy share the test port).
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final auth = <String, String?>{};
    server.listen((request) async {
      await utf8.decoder.bind(request).join();
      final key = '${request.method} ${request.uri.path}';
      auth[key] = request.headers.value('authorization');
      final Object reply = switch (key) {
        'GET /api/users' => {'users': <Object>[]},
        'POST /api/users' => {'id': 'u1', 'name': 'codeview', 'token': 'utok'},
        'GET /v1/models' => {
          'data': [
            {'id': 'kimi-k3'},
            {'id': 'deepseek-v4.1-flash'},
          ],
        },
        _ => {'error': 'nope'},
      };
      request.response
        ..statusCode = key.startsWith('POST') ? 201 : 200
        ..headers.contentType = ContentType.json
        ..write(jsonEncode(reply));
      await request.response.close();
    });
    final base = 'http://127.0.0.1:${server.port}';
    final store = SettingsStore();
    await store.setAiProvider('openai');
    await store.setAiModel('my-model');
    await store.setAiApiKey('sk-test-mine');

    final model = await configureAiEditingFromGoProxy(
      connection: GoProxyConnection(
        adminUrl: base,
        proxyUrl: base,
        deviceToken: 'gpx_dev',
      ),
      store: store,
    );

    expect(model, 'deepseek-v4.1-flash');
    expect(auth['POST /api/users'], 'Bearer gpx_dev');
    expect(auth['GET /v1/models'], 'Bearer utok');
    expect(await store.loadAiEnabled(), isTrue);
    expect(await store.loadAiProvider(), 'goproxy');
    expect(await store.loadAiEndpoint(), base);
    expect(await store.loadAiApiKey(), 'utok');
    expect(await store.loadAiModel(), 'deepseek-v4.1-flash');
    // Going back to the provider before finds its key again.
    final before = await store.loadAiSetup('openai');
    expect(before?.apiKey, 'sk-test-mine');
    expect(before?.model, 'my-model');
  });

  test('set up again, the model list fails: the new key is kept, because '
      'GoProxy took the old one back', () async {
    SharedPreferences.setMockInitialValues({});
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) async {
      await utf8.decoder.bind(request).join();
      final key = '${request.method} ${request.uri.path}';
      request.response
        ..statusCode = key == 'GET /v1/models' ? 502 : 200
        ..headers.contentType = ContentType.json
        ..write(
          jsonEncode(switch (key) {
            'GET /api/users' => {
              'users': [
                {'id': 'u1', 'name': 'codeview', 'enabled': true},
              ],
            },
            'POST /api/users/u1/regenerate-token' => {'token': 'new-token'},
            _ => {'error': 'nope'},
          }),
        );
      await request.response.close();
    });
    final base = 'http://127.0.0.1:${server.port}';
    final store = SettingsStore();
    Future<void> setUpAgain() => configureAiEditingFromGoProxy(
      connection: GoProxyConnection(
        adminUrl: base,
        proxyUrl: base,
        deviceToken: 'gpx_dev',
      ),
      store: store,
    );
    await store.setAiProvider('goproxy');
    await store.setAiEndpoint(base);
    await store.setAiModel('kimi-k3');
    await store.setAiApiKey('old-token');
    await expectLater(setUpAgain(), throwsA(anything));
    expect(await store.loadAiApiKey(), 'new-token');
    expect(await store.loadAiModel(), 'kimi-k3');

    // Another GoProxy's key, or another provider's, is not touched.
    await store.setAiEndpoint('http://192.0.2.7:4880');
    await store.setAiApiKey('of-the-other');
    await expectLater(setUpAgain(), throwsA(anything));
    expect(await store.loadAiApiKey(), 'of-the-other');
    await store.setAiProvider('openai');
    await store.setAiEndpoint(base);
    await store.setAiApiKey('sk-test-mine');
    await expectLater(setUpAgain(), throwsA(anything));
    expect(await store.loadAiApiKey(), 'sk-test-mine');
  });
}
