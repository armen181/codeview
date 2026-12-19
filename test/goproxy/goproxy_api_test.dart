import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:codeview/goproxy/goproxy_client.dart';

typedef _Reply = (int, Object?);

/// Records `METHOD path body` and answers from [routes] (first match on
/// "METHOD path"); unknown routes get 404.
Future<(HttpServer, String, List<String>)> _serve(
  Map<String, _Reply Function(Map? body)> routes,
) async {
  final log = <String>[];
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  server.listen((request) async {
    final raw = await utf8.decoder.bind(request).join();
    final body = raw.isEmpty ? null : jsonDecode(raw) as Map;
    final key = '${request.method} ${request.uri}';
    log.add(body == null ? key : '$key ${jsonEncode(body)}');
    final handler = routes[key];
    final (status, reply) =
        handler?.call(body) ?? (404, {'error': 'not found'});
    request.response
      ..statusCode = status
      ..headers.contentType = ContentType.json
      ..write(reply == null ? '' : jsonEncode(reply));
    await request.response.close();
  });
  return (server, 'http://127.0.0.1:${server.port}', log);
}

void main() {
  test(
    'routing pause / resume, clear errors, session pause and resume',
    () async {
      final (server, url, log) = await _serve({
        'POST /api/actions/pause': (_) => (200, {'ok': true, 'paused': true}),
        'POST /api/actions/resume': (_) => (200, {'ok': true, 'paused': false}),
        'POST /api/actions/clear-errors': (_) => (200, {'until': 'x'}),
        'PUT /api/sessions/s%201': (_) => (200, {'id': 's 1'}),
        'POST /api/sessions/s%201/resume': (_) => (200, {'ok': true}),
      });
      addTearDown(() => server.close(force: true));
      final api = GoProxyClient(adminUrl: url, token: 'gpx_1');

      expect(await api.setRoutingPaused(true), isTrue);
      expect(await api.setRoutingPaused(false), isFalse);
      await api.clearErrors();
      await api.setSessionPaused('s 1', true);
      await api.resumeSession('s 1');
      expect(log, [
        'POST /api/actions/pause',
        'POST /api/actions/resume',
        'POST /api/actions/clear-errors {}',
        'PUT /api/sessions/s%201 {"pausePeak":true}',
        'POST /api/sessions/s%201/resume',
      ]);
    },
  );

  group('DSH login link of a Remote PC', () {
    test('dshLogin posts to the PC\'s dsh/login and returns the url', () async {
      final (server, url, log) = await _serve({
        'POST /api/machines/m%201/dsh/login': (_) =>
            (200, {'url': 'http://192.0.2.5:3080/?token=t'}),
      });
      addTearDown(() => server.close(force: true));
      final api = GoProxyClient(adminUrl: url, token: 'sess');
      expect(await api.dshLogin('m 1'), 'http://192.0.2.5:3080/?token=t');
      expect(log, ['POST /api/machines/m%201/dsh/login {}']);
    });

    test('the admin password goes in the body when given', () async {
      final (server, url, log) = await _serve({
        'POST /api/machines/m1/dsh/login': (_) =>
            (200, {'url': 'http://192.0.2.5:3080/?token=t'}),
      });
      addTearDown(() => server.close(force: true));
      final api = GoProxyClient(adminUrl: url, token: 'sess');
      await api.dshLogin('m1', password: 'pw');
      expect(log, ['POST /api/machines/m1/dsh/login {"password":"pw"}']);
    });

    test('409 (DSH not running) is a GoProxyException', () async {
      final (server, url, _) = await _serve({
        'POST /api/machines/m1/dsh/login': (_) =>
            (409, {'error': 'DSH is not running'}),
      });
      addTearDown(() => server.close(force: true));
      final api = GoProxyClient(adminUrl: url, token: 'sess');
      await expectLater(
        api.dshLogin('m1'),
        throwsA(isA<GoProxyException>().having((e) => e.status, 'status', 409)),
      );
    });
  });

  group('web UI password of a Remote PC', () {
    test('a fresh web login needs no password in the body', () async {
      final (server, url, log) = await _serve({
        'POST /api/machines/m1/webui/password': (body) =>
            (200, {'password': 'Abc123xyz'}),
      });
      addTearDown(() => server.close(force: true));
      final api = GoProxyClient(adminUrl: url, token: 'sess');
      expect(await api.webUiPassword('m1', adminPassword: 'pw'), 'Abc123xyz');
      expect(log, ['POST /api/machines/m1/webui/password {}']);
    });

    test(
      '"password required" is retried once with the admin password',
      () async {
        final (server, url, log) = await _serve({
          'POST /api/machines/m1/webui/password': (body) =>
              body?['password'] == 'pw'
              ? (200, {'password': 'Abc123xyz'})
              : (401, {'error': 'password required'}),
        });
        addTearDown(() => server.close(force: true));
        final api = GoProxyClient(adminUrl: url, token: 'sess');
        expect(await api.webUiPassword('m1', adminPassword: 'pw'), 'Abc123xyz');
        expect(log, [
          'POST /api/machines/m1/webui/password {}',
          'POST /api/machines/m1/webui/password {"password":"pw"}',
        ]);
      },
    );

    test('a PC without a web UI password is null, not an error', () async {
      final (server, url, _) = await _serve({
        'POST /api/machines/m1/webui/password': (_) =>
            (404, {'error': 'no web UI password is set on this PC'}),
      });
      addTearDown(() => server.close(force: true));
      final api = GoProxyClient(adminUrl: url, token: 'sess');
      expect(await api.webUiPassword('m1'), isNull);
    });
  });

  group('the API user codeview uses for AI editing', () {
    test('created when missing; its one-time token is returned', () async {
      final (server, url, log) = await _serve({
        'GET /api/users': (_) => (200, {'users': <Object>[]}),
        'POST /api/users': (body) =>
            (201, {'id': 'u7', 'name': body!['name'], 'token': 'tok_new'}),
      });
      addTearDown(() => server.close(force: true));
      final api = GoProxyClient(adminUrl: url, token: 'gpx_1');
      expect(await api.ensureApiUserToken('codeview'), 'tok_new');
      expect(log.last, 'POST /api/users {"name":"codeview"}');
    });

    test('an existing one gets a fresh token (no duplicate users)', () async {
      final (server, url, log) = await _serve({
        'GET /api/users': (_) => (
          200,
          {
            'users': [
              {'id': 'u1', 'name': 'someone'},
              {'id': 'u7', 'name': 'codeview'},
            ],
          },
        ),
        'POST /api/users/u7/regenerate-token': (_) =>
            (200, {'id': 'u7', 'name': 'codeview', 'token': 'tok_regen'}),
      });
      addTearDown(() => server.close(force: true));
      final api = GoProxyClient(adminUrl: url, token: 'gpx_1');
      expect(await api.ensureApiUserToken('codeview'), 'tok_regen');
      expect(log.where((l) => l.startsWith('POST /api/users ')), isEmpty);
    });
  });

  test('a disabled codeview user is enabled again (GoProxy rejects the '
      'tokens of disabled users as "Invalid API key")', () async {
    final (server, url, log) = await _serve({
      'GET /api/users': (_) => (
        200,
        {
          'users': [
            {'id': 'u7', 'name': 'codeview', 'enabled': false},
          ],
        },
      ),
      'PATCH /api/users/u7': (_) => (200, {'id': 'u7', 'enabled': true}),
      'POST /api/users/u7/regenerate-token': (_) =>
          (200, {'id': 'u7', 'name': 'codeview', 'token': 'tok_regen'}),
    });
    addTearDown(() => server.close(force: true));
    final api = GoProxyClient(adminUrl: url, token: 'gpx_1');
    expect(await api.ensureApiUserToken('codeview'), 'tok_regen');
    expect(log, [
      'GET /api/users',
      'PATCH /api/users/u7 {"enabled":true}',
      'POST /api/users/u7/regenerate-token',
    ]);
  });

  test('models of the proxy listener, read with the API user token', () async {
    final (server, url, log) = await _serve({
      'GET /v1/models': (_) => (
        200,
        {
          'object': 'list',
          'data': [
            {'id': 'deepseek-v4.1-flash', 'object': 'model'},
            {'id': 'commandcode/kimi-k3', 'object': 'model'},
          ],
        },
      ),
    });
    addTearDown(() => server.close(force: true));
    final ids = await GoProxyClient(adminUrl: url, token: 'tok').proxyModels();
    expect(ids, ['deepseek-v4.1-flash', 'commandcode/kimi-k3']);
  });
}
