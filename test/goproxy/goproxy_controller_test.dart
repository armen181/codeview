import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:codeview/data/settings_store.dart';
import 'package:codeview/goproxy/goproxy_client.dart';
import 'package:codeview/goproxy/goproxy_connection.dart';
import 'package:codeview/goproxy/goproxy_controller.dart';
import 'package:codeview/goproxy/goproxy_models.dart';

class _FakeClient extends GoProxyClient {
  _FakeClient(this.answer) : super(adminUrl: 'http://gp');

  final Object answer; // a GpState or a GoProxyException
  int stateCalls = 0;
  final revoked = <String>[];

  @override
  Future<GpState> state() async {
    stateCalls++;
    final a = answer;
    if (a is GoProxyException) throw a;
    return a as GpState;
  }

  @override
  Future<void> revokeDeviceToken(String id) async => revoked.add(id);
}

const _conn = GoProxyConnection(
  adminUrl: 'http://gp:4881',
  proxyUrl: 'http://gp:4880',
  deviceToken: 'gpx_1',
  deviceTokenId: 't1',
);

GpState _state({bool paused = false}) => GpState.fromJson({
  'version': '1.0',
  'routing': {'paused': paused},
  'health5m': {'level': 'green', 'requests': 12, 'speedTps': 60},
  'accounts': [
    {'id': 'a', 'name': 'A', 'enabled': true, 'state': 'ok'},
    {'id': 'b', 'name': 'B', 'enabled': true, 'state': 'rate-limited'},
  ],
});

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('not configured: nothing to refresh, no summary', () async {
    SharedPreferences.setMockInitialValues({});
    final c = GoProxyController(store: SettingsStore());
    await c.load();
    expect(c.isConfigured, isFalse);
    await c.refresh();
    expect(c.state, isNull);
    expect(c.summary, '');
  });

  test('refresh loads the state and summarizes it for the drawer', () async {
    SharedPreferences.setMockInitialValues({});
    final store = SettingsStore();
    await store.setGoProxy(_conn);
    final client = _FakeClient(_state());
    final c = GoProxyController(store: store, clientFor: (_) => client);
    await c.load();
    await c.refresh();
    expect(c.state!.version, '1.0');
    expect(c.error, isNull);
    expect(c.summary, '1 of 2 accounts free · 12 requests in 5 min');
    expect(c.level, GpHealthLevel.green);
  });

  test('paused routing and errors win the summary', () async {
    SharedPreferences.setMockInitialValues({});
    final store = SettingsStore();
    await store.setGoProxy(_conn);
    final paused = GoProxyController(
      store: store,
      clientFor: (_) => _FakeClient(_state(paused: true)),
    );
    await paused.load();
    await paused.refresh();
    expect(paused.summary, startsWith('Routing paused'));

    final failing = GoProxyController(
      store: store,
      clientFor: (_) => _FakeClient(const GoProxyException(0, 'Cannot reach')),
    );
    await failing.load();
    await failing.refresh();
    expect(failing.error, 'Cannot reach');
    expect(failing.summary, 'Cannot reach');
    expect(failing.level, GpHealthLevel.red);
  });

  test('a revoked token says to connect again', () async {
    SharedPreferences.setMockInitialValues({});
    final store = SettingsStore();
    await store.setGoProxy(_conn);
    final c = GoProxyController(
      store: store,
      clientFor: (_) => _FakeClient(const GoProxyException(401, 'Invalid')),
    );
    await c.load();
    await c.refresh();
    expect(c.error, contains('connect again'));
  });

  test(
    'disconnect revokes codeview\'s token and forgets the connection',
    () async {
      SharedPreferences.setMockInitialValues({});
      final store = SettingsStore();
      await store.setGoProxy(_conn);
      final client = _FakeClient(_state());
      final c = GoProxyController(store: store, clientFor: (_) => client);
      await c.load();
      await c.disconnect();
      expect(client.revoked, ['t1']);
      expect(c.isConfigured, isFalse);
      expect((await store.loadGoProxy()).isConfigured, isFalse);
    },
  );

  group('web session (steps that need GoProxy\'s web login)', () {
    late SettingsStore store;
    late List<String> logins;
    late GoProxyController c;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      store = SettingsStore();
      await store.setGoProxy(_conn);
      logins = [];
      c = GoProxyController(
        store: store,
        clientFor: (_) => _FakeClient(_state()),
        login: (adminUrl, user, password) async {
          logins.add('$user:$password');
          if (password == 'bad') {
            throw const GoProxyException(401, 'Invalid credentials.');
          }
          return GoProxyLogin(
            token: 'sess${logins.length}',
            mustChangePassword: false,
          );
        },
      );
      await c.load();
    });

    test('asks once, then reuses the session in memory', () async {
      var asked = 0;
      Future<String?> ask() async {
        asked++;
        return 'pw';
      }

      final first = await c.withWeb(ask, (web, password) async => web.token);
      final second = await c.withWeb(ask, (web, password) async => web.token);
      expect(first, 'sess1');
      expect(second, 'sess1');
      expect(asked, 1);
      expect(logins, ['admin:pw']);
      // Never persisted.
      final prefs = await SharedPreferences.getInstance();
      expect(
        prefs.getKeys().map(prefs.get).whereType<String>(),
        isNot(anyOf(contains('pw'), contains('sess1'))),
      );
    });

    test('a cancelled prompt does nothing', () async {
      var ran = false;
      final result = await c.withWeb(() async => null, (web, password) async {
        ran = true;
        return 1;
      });
      expect(result, isNull);
      expect(ran, isFalse);
    });

    test(
      '"password required" asks again and re-runs with the password',
      () async {
        await c.withWeb(() async => 'pw', (web, password) async => 0);
        final seen = <String?>[];
        final result = await c.withWeb(() async => 'pw2', (
          web,
          password,
        ) async {
          seen.add(password);
          if (password == null) {
            throw const GoProxyException(401, 'password required');
          }
          return 'ok';
        });
        expect(result, 'ok');
        expect(seen, [null, 'pw2']);
        expect(logins, ['admin:pw']); // the session itself was fine
      },
    );

    test('an expired session logs in again once', () async {
      await c.withWeb(() async => 'pw', (web, password) async => 0);
      final tokens = <String>[];
      final result = await c.withWeb(() async => 'pw', (web, password) async {
        tokens.add(web.token);
        if (web.token == 'sess1') {
          throw const GoProxyException(401, 'Invalid admin token.');
        }
        return 'ok';
      });
      expect(result, 'ok');
      expect(tokens, ['sess1', 'sess2']);
    });

    test('a wrong password is reported, not looped', () async {
      await expectLater(
        c.withWeb(() async => 'bad', (web, password) async => 0),
        throwsA(isA<GoProxyException>()),
      );
      expect(logins, ['admin:bad']);
      expect(c.hasWebSession, isFalse);
    });

    test('disconnect forgets the web session', () async {
      await c.withWeb(() async => 'pw', (web, password) async => 0);
      expect(c.hasWebSession, isTrue);
      await c.disconnect();
      expect(c.hasWebSession, isFalse);
    });
  });
}
