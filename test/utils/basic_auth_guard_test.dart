import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:codeview/utils/basic_auth_guard.dart';

void main() {
  group('BasicAuthGuard', () {
    late DateTime now;
    late List<String> checked;
    late BasicAuthCheck answer;

    BasicAuthGuard guard() => BasicAuthGuard(
      serverHost: 'pc.lan',
      now: () => now,
      check: (username, password) async {
        checked.add('$username:$password');
        return answer;
      },
    );

    Future<bool> challenge(
      BasicAuthGuard g, {
      String host = 'pc.lan',
      String password = 'pw',
    }) => g.shouldSubmit(host: host, username: 'opencode', password: password);

    setUp(() {
      now = DateTime(2026, 12, 19, 10);
      checked = [];
      answer = BasicAuthCheck.accepted;
    });

    test('an IPv6 server is the same host with and without brackets', () {
      final g = BasicAuthGuard(
        serverHost: 'fd00::5',
        check: (_, _) async => BasicAuthCheck.accepted,
      );
      return () async {
        expect(await challenge(g, host: '[fd00::5]'), isTrue);
        expect(await challenge(g, host: '[fd00::6]'), isFalse);
      }();
    });

    test('answers re-challenges hours apart without ever asking', () async {
      // The plugin's counter grew by one per challenge for the page's whole
      // life (and across all servers), so the third re-challenge of a long
      // session used to open the password dialog. Spread out, they are
      // all submitted, and the server is never asked separately.
      final g = guard();
      for (var i = 0; i < 10; i++) {
        expect(await challenge(g), isTrue);
        now = now.add(const Duration(hours: 1));
      }
      expect(checked, isEmpty);
    });

    test('a burst of challenges checks the password once, then submits', () {
      return () async {
        final g = guard();
        final results = await Future.wait([
          for (var i = 0; i < 6; i++) challenge(g),
        ]);
        expect(results, everyElement(isTrue));
        expect(checked, ['opencode:pw']);
      }();
    });

    test(
      'a password the server rejects opens the dialog, not a loop',
      () async {
        answer = BasicAuthCheck.rejected;
        final g = guard();
        expect(await challenge(g), isTrue);
        expect(await challenge(g), isTrue);
        expect(await challenge(g), isFalse);
        expect(checked, ['opencode:pw']);
        // Known wrong: never auto-submitted again, no more checks.
        now = now.add(const Duration(minutes: 5));
        expect(await challenge(g), isFalse);
        expect(checked, hasLength(1));
      },
    );

    test('a new password (typed in the dialog) is tried again', () async {
      answer = BasicAuthCheck.rejected;
      final g = guard();
      for (var i = 0; i < 3; i++) {
        await challenge(g);
      }
      answer = BasicAuthCheck.accepted;
      expect(await challenge(g, password: 'new'), isTrue);
    });

    test('an unanswered check asks the user instead of guessing', () async {
      answer = BasicAuthCheck.unknown;
      final g = guard();
      await challenge(g);
      await challenge(g);
      expect(await challenge(g), isFalse);
    });

    test('never sends the stored password to another host', () async {
      final g = guard();
      expect(await challenge(g, host: 'evil.example.com'), isFalse);
      expect(await challenge(g, host: 'PC.LAN'), isTrue);
      expect(checked, isEmpty);
    });

    test('a challenge loop the check cannot explain still stops', () async {
      final g = guard();
      var submitted = 0;
      for (var i = 0; i < 100; i++) {
        if (!await challenge(g)) break;
        submitted++;
      }
      expect(submitted, lessThan(100));
      expect(submitted, greaterThan(2));
    });
  });

  group('checkBasicAuth (direct request to the server)', () {
    late HttpServer server;
    late Uri url;

    setUp(() async {
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      url = Uri.parse('http://127.0.0.1:${server.port}/');
      final good = 'Basic ${base64Encode(utf8.encode('opencode:right'))}';
      server.listen((request) {
        final auth = request.headers.value(HttpHeaders.authorizationHeader);
        request.response.statusCode = auth == good
            ? HttpStatus.ok
            : HttpStatus.unauthorized;
        request.response.close();
      });
    });

    tearDown(() => server.close(force: true));

    test('right password is accepted, wrong one rejected', () async {
      expect(
        await checkBasicAuth(url, 'opencode', 'right'),
        BasicAuthCheck.accepted,
      );
      expect(
        await checkBasicAuth(url, 'opencode', 'wrong'),
        BasicAuthCheck.rejected,
      );
    });

    test('an unreachable server is unknown, not rejected', () async {
      final port = server.port;
      await server.close(force: true);
      expect(
        await checkBasicAuth(
          Uri.parse('http://127.0.0.1:$port/'),
          'opencode',
          'right',
        ),
        BasicAuthCheck.unknown,
      );
    });
  });
}
