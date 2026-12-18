import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:codeview/goproxy/goproxy_client.dart';
import 'package:codeview/goproxy/goproxy_connect.dart';

Future<(HttpServer, int)> _fakeGoProxy({bool mustChange = false}) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  server.listen((request) async {
    final raw = await utf8.decoder.bind(request).join();
    final body = raw.isEmpty ? null : jsonDecode(raw);
    Object? reply;
    var status = 200;
    switch ('${request.method} ${request.uri.path}') {
      case 'POST /api/auth/login':
        final login = body as Map;
        if (login['username'] != 'admin' || login['password'] != 'right') {
          status = 401;
          reply = {
            'error': {'type': 'AuthError', 'message': 'Invalid credentials.'},
          };
        } else {
          reply = {
            'ok': true,
            'session': 'sess',
            'expiresIn': 86400,
            'mustChangePassword': ?(mustChange ? true : null),
          };
        }
      case 'POST /api/tokens':
        expect(request.headers.value('authorization'), 'Bearer sess');
        status = 201;
        reply = {'id': 't1', 'name': (body as Map)['name'], 'token': 'gpx_1'};
      default:
        status = 404;
        reply = {'error': 'not found'};
    }
    request.response
      ..statusCode = status
      ..headers.contentType = ContentType.json
      ..write(jsonEncode(reply));
    await request.response.close();
  });
  return (server, server.port);
}

void main() {
  test(
    'connect: login once, mint codeview\'s device token, keep only it',
    () async {
      final (server, port) = await _fakeGoProxy();
      addTearDown(() => server.close(force: true));

      final result = await connectGoProxy(
        address: 'http://127.0.0.1:$port',
        username: 'admin',
        password: 'right',
        deviceName: 'codeview on Fold',
      );
      expect(result.connection.adminUrl, 'http://127.0.0.1:$port');
      expect(result.connection.proxyUrl, 'http://127.0.0.1:4880');
      expect(result.connection.deviceToken, 'gpx_1');
      expect(result.connection.deviceTokenId, 't1');
      // The web session stays in memory for the import steps right after.
      expect(result.sessionToken, 'sess');
    },
  );

  test('a wrong password is reported, nothing is created', () async {
    final (server, port) = await _fakeGoProxy();
    addTearDown(() => server.close(force: true));
    await expectLater(
      connectGoProxy(
        address: 'http://127.0.0.1:$port',
        username: 'admin',
        password: 'nope',
        deviceName: 'x',
      ),
      throwsA(
        isA<GoProxyException>().having(
          (e) => e.message,
          'message',
          contains('Invalid credentials'),
        ),
      ),
    );
  });

  test('a password that must be changed first stops with a hint', () async {
    final (server, port) = await _fakeGoProxy(mustChange: true);
    addTearDown(() => server.close(force: true));
    await expectLater(
      connectGoProxy(
        address: 'http://127.0.0.1:$port',
        username: 'admin',
        password: 'right',
        deviceName: 'x',
      ),
      throwsA(
        isA<GoProxyException>().having(
          (e) => e.message,
          'message',
          contains('change'),
        ),
      ),
    );
  });

  test('an invalid address never calls anything', () async {
    await expectLater(
      connectGoProxy(
        address: 'ftp://x',
        username: 'admin',
        password: 'p',
        deviceName: 'x',
      ),
      throwsA(isA<GoProxyException>()),
    );
  });
}
