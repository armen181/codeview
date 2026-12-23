import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:codeview/models/server.dart';
import 'package:codeview/utils/server_check.dart';

/// "Check address" in the server form, against a server on this machine.
void main() {
  late HttpServer server;
  late void Function(HttpRequest request) handle;

  setUp(() async {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((r) {
      handle(r);
      r.response.close();
    });
  });
  tearDown(() => server.close(force: true));

  Future<ServerCheck> check({String? password}) => checkServer(
    Uri.parse('http://127.0.0.1:${server.port}'),
    password: password,
  );

  void basicAuth(HttpRequest r, String password) {
    final wanted = 'Basic ${base64Encode(utf8.encode('opencode:$password'))}';
    if (r.headers.value('authorization') == wanted) return;
    r.response.statusCode = 401;
    r.response.headers.set('www-authenticate', 'Basic realm="Secure Area"');
  }

  test(
    'opencode asks for a password: recognized, and the password is tried',
    () async {
      handle = (r) => basicAuth(r, 'right');
      expect(await check(), (
        type: ServerType.opencode,
        state: ServerCheckState.needsPassword,
      ));
      expect(
        (await check(password: 'wrong')).state,
        ServerCheckState.wrongPassword,
      );
      expect((await check(password: 'right')).state, ServerCheckState.ok);
    },
  );

  test('DSH answers 401 without a Basic login', () async {
    handle = (r) => r.response.statusCode = 401;
    expect(await check(), (type: ServerType.dsh, state: ServerCheckState.ok));
  });

  test('code-server leads to its login page', () async {
    handle = (r) {
      r.response.statusCode = 302;
      r.response.headers.set('location', './login?folder=x');
    };
    expect(await check(), (
      type: ServerType.vscode,
      state: ServerCheckState.ok,
    ));
  });

  test('another page: it answers, its type is not known', () async {
    handle = (r) => r.response.write('hello');
    expect(await check(), (type: null, state: ServerCheckState.ok));
    handle = (r) => r.response.statusCode = 502;
    expect((await check()).state, ServerCheckState.failing);
  });

  test('nothing there', () async {
    handle = (_) {};
    final port = server.port;
    await server.close(force: true);
    expect(await checkServer(Uri.parse('http://127.0.0.1:$port')), (
      type: null,
      state: ServerCheckState.noAnswer,
    ));
  });

  test(
    'the password goes to nobody but a server that asks for it that way',
    () async {
      final seen = <String?>[];
      handle = (r) {
        seen.add(r.headers.value('authorization'));
        r.response.statusCode = 401;
      };
      await check(password: 'pw-test');
      expect(seen, [null]);
    },
  );
}
