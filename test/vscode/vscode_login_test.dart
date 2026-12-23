import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:codeview/vscode/vscode_login.dart';

/// In-process fake of code-server's login flow (verified against
/// code-server 4.136.2): `GET /` answers `302 ./login`, the login page is
/// a form, `POST /login` with the right password answers `302 ./` plus
/// `Set-Cookie: code-server-session=...`, a wrong password re-renders the
/// form with `200` and no cookie, and `GET /` with the cookie answers 200.
class FakeCodeServer {
  FakeCodeServer(this.expectedPassword);

  final String expectedPassword;
  final List<Map<String, String>> posts = [];
  HttpServer? _server;

  Uri get baseUrl =>
      Uri.parse('http://${_server!.address.host}:${_server!.port}/');

  Future<void> start({SecurityContext? context}) async {
    _server = context == null
        ? await HttpServer.bind('127.0.0.1', 0)
        : await HttpServer.bindSecure('127.0.0.1', 0, context);
    _server!.listen(_handle);
  }

  Future<void> _handle(HttpRequest request) async {
    final path = request.uri.path;
    if (request.method == 'POST' && path == '/login') {
      final body = await utf8.decoder.bind(request).join();
      posts.add(Uri.splitQueryString(body));
      if (Uri.splitQueryString(body)['password'] == expectedPassword) {
        request.response
          ..statusCode = HttpStatus.found
          ..headers.set('location', './')
          ..headers.add(
            'set-cookie',
            '$kVscodeSessionCookie=fake-session-value; Path=/; SameSite=Lax',
          );
      } else {
        request.response.statusCode = HttpStatus.ok;
      }
      await request.response.close();
      return;
    }
    if (path == '/login') {
      request.response
        ..statusCode = HttpStatus.ok
        ..write('<form class="login-form" method="post">login</form>');
      await request.response.close();
      return;
    }
    final authed =
        request.headers
            .value('cookie')
            ?.contains('$kVscodeSessionCookie=fake-session-value') ??
        false;
    if (authed) {
      request.response
        ..statusCode = HttpStatus.ok
        ..write('IDE');
    } else {
      request.response
        ..statusCode = HttpStatus.found
        ..headers.set('location', './login');
    }
    await request.response.close();
  }

  Future<void> stop() async => _server?.close(force: true);
}

class FakeSink implements VscodeCookieSink {
  Uri? url;
  String? name;
  String? value;

  @override
  Future<void> setSessionCookie({
    required Uri url,
    required String name,
    required String value,
  }) async {
    this.url = url;
    this.name = name;
    this.value = value;
  }
}

void main() {
  group('vscodeLoginUrl', () {
    test('a path without the last slash is kept', () {
      expect(
        vscodeLoginUrl(Uri.parse('http://h:8080/code')),
        Uri.parse('http://h:8080/code/login'),
      );
    });

    test('appends login to a bare server URL', () {
      expect(
        vscodeLoginUrl(Uri.parse('https://192.168.5.100:8080/')),
        Uri.parse('https://192.168.5.100:8080/login'),
      );
    });

    test('resolves under a subpath like the form does', () {
      expect(
        vscodeLoginUrl(Uri.parse('http://h:8080/sub/')),
        Uri.parse('http://h:8080/sub/login'),
      );
    });

    test('drops IDE query parameters', () {
      expect(
        vscodeLoginUrl(Uri.parse('http://h:8080/?folder=/home/u')),
        Uri.parse('http://h:8080/login'),
      );
    });

    test('keeps a URL already pointing at the form', () {
      expect(
        vscodeLoginUrl(Uri.parse('https://192.168.5.100:8080/login')),
        Uri.parse('https://192.168.5.100:8080/login'),
      );
    });
  });

  group('against a fake code-server', () {
    late FakeCodeServer server;

    setUp(() async {
      server = FakeCodeServer('Test-pass-12');
      await server.start();
    });

    tearDown(() async => server.stop());

    test('correct password returns the session cookie', () async {
      final cookie = await loginVscode(
        serverUrl: server.baseUrl,
        password: 'Test-pass-12',
      );
      expect(cookie, isNotNull);
      expect(cookie!.name, kVscodeSessionCookie);
      expect(cookie.value, 'fake-session-value');
    });

    test('form fields match what code-server expects', () async {
      await loginVscode(serverUrl: server.baseUrl, password: 'Test-pass-12');
      expect(server.posts, hasLength(1));
      expect(server.posts.single['base'], '.');
      expect(server.posts.single['href'], '${server.baseUrl}login');
      expect(server.posts.single['password'], 'Test-pass-12');
    });

    test('wrong password yields no cookie (no retry loop fuel)', () async {
      final cookie = await loginVscode(
        serverUrl: server.baseUrl,
        password: 'WRONG',
      );
      expect(cookie, isNull);
    });

    test('ensureVscodeSession stores the cookie on success', () async {
      final sink = FakeSink();
      final ok = await ensureVscodeSession(
        serverUrl: server.baseUrl,
        password: 'Test-pass-12',
        sink: sink,
      );
      expect(ok, isTrue);
      expect(sink.name, kVscodeSessionCookie);
      expect(sink.value, 'fake-session-value');
      expect(sink.url, server.baseUrl);
    });

    test('ensureVscodeSession leaves the jar alone on failure', () async {
      final sink = FakeSink();
      final ok = await ensureVscodeSession(
        serverUrl: server.baseUrl,
        password: 'WRONG',
        sink: sink,
      );
      expect(ok, isFalse);
      expect(sink.value, isNull);
    });

    test('unreachable host fails closed, never throws', () async {
      final sink = FakeSink();
      final ok = await ensureVscodeSession(
        serverUrl: Uri.parse('http://127.0.0.1:1/'),
        password: 'Test-pass-12',
        sink: sink,
      );
      expect(ok, isFalse);
      expect(sink.value, isNull);
    });
  });

  group('self-signed HTTPS (LAN servers)', () {
    late Directory certDir;
    late FakeCodeServer server;

    setUpAll(() async {
      certDir = await Directory.systemTemp.createTemp('vscode-cert');
      final result = await Process.run('openssl', [
        'req',
        '-x509',
        '-newkey',
        'rsa:2048',
        '-nodes',
        '-keyout',
        '${certDir.path}/key.pem',
        '-out',
        '${certDir.path}/cert.pem',
        '-days',
        '2',
        '-subj',
        '/CN=127.0.0.1',
        '-addext',
        'subjectAltName=IP:127.0.0.1',
      ]);
      if (result.exitCode != 0) {
        fail('openssl unavailable: ${result.stderr}');
      }
      final context = SecurityContext()
        ..useCertificateChain('${certDir.path}/cert.pem')
        ..usePrivateKey('${certDir.path}/key.pem');
      server = FakeCodeServer('Test-pass-12');
      await server.start(context: context);
    });

    tearDownAll(() async {
      await server.stop();
      await certDir.delete(recursive: true);
    });

    test('login accepts the self-signed certificate', () async {
      final base = server.baseUrl.replace(scheme: 'https');
      final cookie = await loginVscode(
        serverUrl: base,
        password: 'Test-pass-12',
      );
      expect(cookie, isNotNull);
      expect(cookie!.value, 'fake-session-value');
    });
  });
}
