import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:codeview/goproxy/goproxy_client.dart';

import 'fake_goproxy.dart';

/// A fake GoProxy: [handler] returns (status, body) for a request.
typedef _Handler =
    (int, Object?) Function(
      String method,
      String path,
      Map? body,
      HttpHeaders headers,
    );

Future<(HttpServer, String)> _serve(_Handler handler) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  server.listen((request) async {
    final raw = await utf8.decoder.bind(request).join();
    final body = raw.isEmpty ? null : jsonDecode(raw) as Map;
    final (status, reply) = handler(
      request.method,
      request.uri.toString(),
      body,
      request.headers,
    );
    request.response
      ..statusCode = status
      ..headers.contentType = ContentType.json
      ..write(reply == null ? '' : jsonEncode(reply));
    await request.response.close();
  });
  return (server, 'http://127.0.0.1:${server.port}');
}

void main() {
  test('login sends username + password and returns the session', () async {
    Map? sent;
    final (server, url) = await _serve((method, path, body, headers) {
      sent = body;
      expect('$method $path', 'POST /api/auth/login');
      // GoProxy's real answer (admin/session.go loginOK).
      return (200, {'ok': true, 'session': 'sess_1', 'expiresIn': 86400});
    });
    addTearDown(() => server.close(force: true));

    final login = await GoProxyClient(adminUrl: url).login('admin', 'pw');
    expect(sent, {'username': 'admin', 'password': 'pw'});
    expect(login.token, 'sess_1');
    expect(login.mustChangePassword, isFalse);
  });

  test(
    'a token is sent as Bearer; device tokens are minted and revoked',
    () async {
      final auth = <String?>[];
      final (server, url) = await _serve((method, path, body, headers) {
        auth.add(headers.value('authorization'));
        if (method == 'POST' && path == '/api/tokens') {
          expect(body, {'name': 'codeview on Fold'});
          return (
            201,
            {'id': 't9', 'name': 'codeview on Fold', 'token': 'gpx_new'},
          );
        }
        if (method == 'DELETE' && path == '/api/tokens/t9') return (204, null);
        return (404, {'error': 'unknown'});
      });
      addTearDown(() => server.close(force: true));

      final client = GoProxyClient(adminUrl: url, token: 'sess_1');
      final minted = await client.createDeviceToken('codeview on Fold');
      expect(minted.id, 't9');
      expect(minted.token, 'gpx_new');
      await client.revokeDeviceToken('t9');
      expect(auth, ['Bearer sess_1', 'Bearer sess_1']);
    },
  );

  test(
    'errors carry the status and the server message (both shapes)',
    () async {
      final (server, url) = await _serve((method, path, body, headers) {
        if (path == '/api/state') {
          return (
            401,
            {
              'error': {'message': 'Invalid admin token.'},
            },
          );
        }
        return (403, {'error': 'web login required'});
      });
      addTearDown(() => server.close(force: true));
      final client = GoProxyClient(adminUrl: url, token: 'gpx_x');

      await expectLater(
        client.getJson('/api/state'),
        throwsA(
          isA<GoProxyException>()
              .having((e) => e.status, 'status', 401)
              .having((e) => e.isUnauthorized, 'isUnauthorized', isTrue)
              .having((e) => e.message, 'message', 'Invalid admin token.'),
        ),
      );
      await expectLater(
        client.getJson('/api/machines/m1/webui/password'),
        throwsA(
          isA<GoProxyException>().having(
            (e) => e.needsWebLogin,
            'needsWebLogin',
            isTrue,
          ),
        ),
      );
    },
  );

  test('GoProxy gets the time it takes to talk to a PC', () async {
    final fake = FakeGoProxy();
    fake.answers.addAll({
      'POST /api/machines': (_) => {'machine': {}},
      'POST /api/machines/m1/check': (_) => {'status': {}},
      'POST /api/machines/m1/install-key': (_) => {'machine': {}},
      'POST /api/machines/m1/dsh/login': (_) => {'url': 'http://192.0.2.10/'},
      'POST /api/machines/m1/dsh/open': (_) => {'url': 'http://192.0.2.10/'},
      'DELETE /api/machines/m1': (_) => null,
    });
    await fake.addMachine(name: 'n', host: 'h', port: 22, user: 'u');
    await fake.checkMachine('m1');
    await fake.installKey('m1', 'pw');
    await fake.dshLogin('m1');
    await fake.dshOpen('m1');
    await fake.deleteMachine('m1', removeKey: true);
    expect(fake.limits, hasLength(6));
    for (final MapEntry(key: route, value: limit) in fake.limits.entries) {
      // 10 s to connect and 30 s for the key.
      expect(limit, greaterThan(const Duration(seconds: 40)), reason: route);
    }
    await fake.deleteMachine('m1');
    expect(fake.limits['DELETE /api/machines/m1'], isNull);
  });

  test('an unreachable GoProxy is a GoProxyException, not a crash', () async {
    final client = GoProxyClient(adminUrl: 'http://127.0.0.1:1');
    await expectLater(
      client.getJson('/api/state'),
      throwsA(isA<GoProxyException>().having((e) => e.status, 'status', 0)),
    );
  });

  test('the token never appears in an error message', () async {
    final (server, url) = await _serve(
      (method, path, body, headers) =>
          (500, {'error': 'boom for ${headers.value('authorization')}'}),
    );
    addTearDown(() => server.close(force: true));
    try {
      await GoProxyClient(adminUrl: url, token: 'gpx_secret').getJson('/x');
      fail('expected an error');
    } on GoProxyException catch (e) {
      expect(e.toString(), isNot(contains('gpx_secret')));
    }
  });

  test('a refused login says what was wrong, not "Invalid token."', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    var status = 401;
    server.listen((request) async {
      await utf8.decoder.bind(request).join();
      request.response
        ..statusCode = status
        ..write(
          jsonEncode({
            'error': {'type': 'AuthError', 'message': 'Invalid token.'},
          }),
        );
      await request.response.close();
    });
    final client = GoProxyClient(
      adminUrl: 'http://127.0.0.1:${server.port}',
      token: '',
    );
    Future<GoProxyException> refused() async {
      try {
        await client.login('admin', 'typo');
      } on GoProxyException catch (e) {
        return e;
      }
      fail('no error');
    }

    final wrong = await refused();
    expect(wrong.message, 'Wrong user name or password.');
    expect(wrong.status, 401);
    status = 429;
    expect((await refused()).message, isNot(contains('Wrong')));
  });
}
