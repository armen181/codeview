import 'dart:async';

import 'package:axevpn_flutter/openvpn_flutter.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:codeview/vpn/vpn_controller.dart';

import '../support/fake_vpn_engine.dart';

void main() {
  test('state follows the engine stages', () {
    final controller = VpnController(vpn: FakeVpnEngine());
    expect(controller.state, VpnConnectionState.disconnected);

    controller.emitStage(VPNStage.connecting);
    expect(controller.state, VpnConnectionState.connecting);

    controller.emitStage(VPNStage.connected);
    expect(controller.state, VpnConnectionState.connected);
    expect(controller.isConnected, isTrue);

    controller.emitStage(VPNStage.disconnecting);
    expect(controller.state, VpnConnectionState.disconnecting);

    controller.emitStage(VPNStage.disconnected);
    expect(controller.state, VpnConnectionState.disconnected);
    expect(controller.isConnected, isFalse);
  });

  test('error and denied stages surface as the error state', () {
    final controller = VpnController(vpn: FakeVpnEngine());
    controller.emitStage(VPNStage.error, 'ERROR: TLS handshake failed');
    expect(controller.state, VpnConnectionState.error);
    expect(controller.error, contains('TLS handshake failed'));

    // A later success clears the error.
    controller.emitStage(VPNStage.connected);
    expect(controller.state, VpnConnectionState.connected);
    expect(controller.error, isNull);
  });

  test('connect hands the config to the engine', () async {
    final vpn = FakeVpnEngine();
    final controller = VpnController(vpn: vpn);
    await controller.initialize();
    await controller.connect('client\nremote 1.2.3.4', 'codeview');
    expect(vpn.configs.single, contains('client\nremote 1.2.3.4'));
  });

  test('a config with an inline client cert requires the cert', () async {
    final vpn = FakeVpnEngine();
    final controller = VpnController(vpn: vpn);
    final config = 'client\n<ca>…</ca>\n<cert>…</cert>\n<key>…</key>\n';
    await controller.connect(config, 'codeview');
    expect(vpn.certIsRequiredFlags, [true]);
  });

  test('a config without a client cert does not require one', () async {
    final vpn = FakeVpnEngine();
    final controller = VpnController(vpn: vpn);
    await controller.connect(
      'client\nremote 1.2.3.4\nauth-user-pass',
      'codeview',
    );
    expect(vpn.certIsRequiredFlags, [false]);
  });

  test('legacy compress configs get allow-compression appended', () async {
    final vpn = FakeVpnEngine();
    final controller = VpnController(vpn: vpn);
    await controller.connect('client\ncompress\nremote 1.2.3.4', 'codeview');
    final sent = vpn.configs.single;
    expect(sent, contains('allow-compression yes'));
  });

  test('configs that already set allow-compression keep it once', () async {
    final vpn = FakeVpnEngine();
    final controller = VpnController(vpn: vpn);
    const config = 'client\ncompress\nallow-compression no\n';
    await controller.connect(config, 'codeview');
    final sent = vpn.configs.single;
    expect('allow-compression no'.allMatches(sent).length, 1);
    expect(sent, contains('tmp-dir '));
  });

  test('configs without compression are only given a tmp-dir', () {
    final sanitized = sanitizeVpnConfig('client\nremote 1.2.3.4\n');
    expect(sanitized, contains('tmp-dir '));
    expect(sanitized, isNot(contains('allow-compression')));
  });

  test('an existing tmp-dir directive is not duplicated', () {
    final sanitized = sanitizeVpnConfig(
      'client\ntmp-dir /custom/path\nremote 1.2.3.4\n',
    );
    expect('tmp-dir'.allMatches(sanitized).length, 1);
  });

  test('a failing connect surfaces an error state', () async {
    final vpn = _ThrowingVpn();
    final controller = VpnController(vpn: vpn);
    await controller.connect('bad', 'codeview');
    expect(controller.state, VpnConnectionState.error);
    expect(controller.error, isNotNull);
  });

  test(
    'disconnect marks the teardown as user-initiated; connect clears it',
    () async {
      final controller = VpnController(vpn: FakeVpnEngine());
      expect(controller.userDisconnected, isFalse);

      controller.disconnect();
      expect(controller.userDisconnected, isTrue);

      await controller.connect('client', 'codeview');
      expect(controller.userDisconnected, isFalse);
    },
  );

  test('abortConnect surfaces the error and ignores the engine teardown', () {
    final controller = VpnController(vpn: FakeVpnEngine());
    controller.emitStage(VPNStage.connecting);

    controller.abortConnect(reason: 'Connection timed out.');
    expect(controller.state, VpnConnectionState.error);
    expect(controller.error, contains('timed out'));

    // The engine's late 'disconnected' acknowledgement must not overwrite
    // the error state (and its reason) right away.
    controller.emitStage(VPNStage.disconnected);
    expect(controller.state, VpnConnectionState.error);
    expect(controller.error, contains('timed out'));
  });

  // ---- sessions: what the engine really sends --------------------------

  group('sessions', () {
    const gap = Duration(milliseconds: 1500);

    /// The stages the engine sends for a session that comes up.
    void sessionUp(VpnController c) {
      c.emitStage(VPNStage.vpn_generate_config, 'vpn_generate_config');
      c.emitStage(VPNStage.authenticating, 'authenticating');
      c.emitStage(VPNStage.connected, 'connected');
    }

    test("the previous session's late 'disconnected' does not end the new "
        'attempt', () async {
      final c = VpnController(vpn: FakeVpnEngine());
      await c.connect('client', 'codeview');
      c.emitStage(VPNStage.unknown, 'noprocess');
      c.emitStage(VPNStage.disconnected, 'disconnected');
      expect(c.state, VpnConnectionState.connecting);

      sessionUp(c);
      expect(c.state, VpnConnectionState.connected);
    });

    test("a session that started and ended is a real 'disconnected'", () async {
      final c = VpnController(vpn: FakeVpnEngine());
      await c.connect('client', 'codeview');
      c.emitStage(VPNStage.vpn_generate_config, 'vpn_generate_config');
      c.emitStage(VPNStage.unknown, 'noprocess');
      c.emitStage(VPNStage.disconnected, 'disconnected');
      expect(c.state, VpnConnectionState.disconnected);
    });

    testWidgets('a connect over a live session stops it first and waits', (
      tester,
    ) async {
      final vpn = FakeVpnEngine();
      final c = VpnController(vpn: vpn, redialGap: gap);
      c.connect('client', 'codeview');
      await tester.pump();
      sessionUp(c);
      expect(vpn.calls, ['connect']);

      c.connect('client', 'codeview');
      await tester.pump();
      expect(vpn.calls, ['connect', 'disconnect']);
      expect(c.state, VpnConnectionState.connecting);
      await tester.pump(gap);
      expect(vpn.calls, ['connect', 'disconnect', 'connect']);
    });

    testWidgets(
      'a connect after a session that ended by itself goes out at once',
      (tester) async {
        final vpn = FakeVpnEngine();
        final c = VpnController(vpn: vpn, redialGap: gap);
        c.connect('client', 'codeview');
        await tester.pump();
        sessionUp(c);
        c.emitStage(VPNStage.disconnected, 'disconnected');

        c.connect('client', 'codeview');
        await tester.pump();
        expect(vpn.calls, ['connect', 'connect']);
      },
    );

    testWidgets('switched off while waiting to dial: nothing is dialed', (
      tester,
    ) async {
      final vpn = FakeVpnEngine();
      final c = VpnController(vpn: vpn, redialGap: gap);
      c.connect('client', 'codeview');
      await tester.pump();
      sessionUp(c);
      c.connect('client', 'codeview');
      await tester.pump();

      c.disconnect();
      await tester.pump(const Duration(seconds: 10));
      expect(vpn.calls.where((call) => call == 'connect').length, 1);
      expect(c.state, VpnConnectionState.disconnected);
    });

    testWidgets('two connects while waiting to dial are one dial', (
      tester,
    ) async {
      final vpn = FakeVpnEngine();
      final c = VpnController(vpn: vpn, redialGap: gap);
      c.connect('client', 'codeview');
      await tester.pump();
      sessionUp(c);
      c.connect('second', 'codeview');
      await tester.pump();
      c.connect('third', 'codeview');
      await tester.pump(const Duration(seconds: 10));
      expect(vpn.configs.length, 2);
      expect(vpn.configs.last, startsWith('third'));
    });

    test('a refused password is an error that stays, and says so', () async {
      final vpn = FakeVpnEngine();
      final c = VpnController(vpn: vpn);
      await c.connect('client', 'codeview');
      c.emitStage(VPNStage.vpn_generate_config, 'vpn_generate_config');
      c.emitStage(VPNStage.authenticating, 'authenticating');
      c.emitStage(VPNStage.unknown, 'auth_failed');
      expect(c.state, VpnConnectionState.error);
      expect(c.failure, VpnFailure.credentials);
      expect(c.error, contains('user name or password'));

      // The engine ends its process: the reason stays on the screen.
      c.emitStage(VPNStage.unknown, 'noprocess');
      c.emitStage(VPNStage.disconnected, 'disconnected');
      expect(c.state, VpnConnectionState.error);
      expect(c.error, contains('user name or password'));

      await c.connect('client', 'codeview');
      expect(c.failure, isNull);
      expect(c.error, isNull);
    });

    test('a login refused after the tunnel was up is a drop like any other: '
        'the password was right', () async {
      final c = VpnController(vpn: FakeVpnEngine());
      await c.connect('client', 'codeview');
      sessionUp(c);
      c.emitStage(VPNStage.unknown, 'reconnect');
      c.emitStage(VPNStage.unknown, 'auth_failed');
      expect(c.state, VpnConnectionState.error);
      expect(c.failure, isNull);

      // Refused on a fresh connect: now it is the password.
      await c.connect('client', 'codeview');
      c.engineRefusesLogin();
      expect(c.failure, VpnFailure.credentials);
    });

    testWidgets('an engine that does not say how it is does not block the '
        'start', (tester) async {
      final c = VpnController(vpn: _SilentVpn());
      var ready = false;
      c.initialize().then((_) => ready = true);
      await tester.pump(const Duration(seconds: 3));
      expect(ready, isTrue);
      expect(c.state, VpnConnectionState.disconnected);
    });

    test("Android's permission question: waiting, then refused", () async {
      final vpn = FakeVpnEngine()..connectResult = false;
      final c = VpnController(vpn: vpn);
      await c.connect('client', 'codeview');
      expect(c.waitingForPermission, isTrue);
      expect(c.state, VpnConnectionState.connecting);

      c.permissionDenied();
      expect(c.waitingForPermission, isFalse);
      expect(c.state, VpnConnectionState.error);
      expect(c.failure, VpnFailure.permission);
    });

    test("Android's permission question: allowed", () async {
      final vpn = FakeVpnEngine()..connectResult = false;
      final c = VpnController(vpn: vpn);
      await c.connect('client', 'codeview');
      sessionUp(c);
      expect(c.waitingForPermission, isFalse);
      expect(c.state, VpnConnectionState.connected);
    });

    testWidgets('disposed while waiting to dial: no error, no dial', (
      tester,
    ) async {
      final vpn = FakeVpnEngine();
      final c = VpnController(vpn: vpn, redialGap: gap);
      c.connect('client', 'codeview');
      await tester.pump();
      sessionUp(c);
      c.connect('client', 'codeview');
      c.dispose();
      await tester.pump(const Duration(seconds: 10));
      expect(vpn.configs.length, 1);
    });
  });

  group('a break the engine mends by itself', () {
    late Set<String> interface;
    late VpnController c;
    late List<(VpnConnectionState, bool)> seen;

    Future<void> up() async {
      interface = {'10.8.0.6'};
      c = VpnController(
        vpn: FakeVpnEngine(),
        readTunnel: () async => interface,
      );
      await c.connect('client', 'x');
      c.engineConnected();
      await pumpEventQueue();
      expect(c.tunnelUp, isTrue);
      seen = [];
      c.addListener(() => seen.add((c.state, c.tunnelUp)));
    }

    test(
      'the tunnel stays up through it, and it says "reconnecting"',
      () async {
        await up();
        c.engineLosesConnection();
        await pumpEventQueue();
        expect(c.state, VpnConnectionState.connecting);
        expect(c.reconnecting, isTrue);
        c.engineReconnects();
        await pumpEventQueue();
        expect(c.state, VpnConnectionState.connected);
        expect(c.reconnecting, isFalse);
        expect(seen, [
          (VpnConnectionState.connecting, true),
          (VpnConnectionState.connected, true),
        ]);
      },
    );

    test('the engine closed the tunnel: it is down, as before', () async {
      await up();
      interface = {};
      c.engineLosesConnection();
      await pumpEventQueue();
      expect(c.tunnelUp, isFalse);
      expect(c.reconnecting, isFalse);
      interface = {'10.8.0.6'};
      c.engineReconnects();
      await pumpEventQueue();
      expect(c.isConnected, isTrue);
      expect(seen.last, (VpnConnectionState.connected, true));
    });

    test(
      'another tunnel after it: the old one is reported down first',
      () async {
        await up();
        c.engineLosesConnection();
        await pumpEventQueue();
        interface = {'10.8.0.10'};
        c.engineReconnects();
        await pumpEventQueue();
        expect(seen, [
          (VpnConnectionState.connecting, true),
          (VpnConnectionState.connecting, false),
          (VpnConnectionState.connected, true),
        ]);
        // The new one is what the next break is compared with.
        c.engineLosesConnection();
        await pumpEventQueue();
        expect(c.tunnelUp, isTrue);
      },
    );

    test(
      'it breaks again while the tunnel is looked at: not connected',
      () async {
        await up();
        c.engineLosesConnection();
        await pumpEventQueue();
        c.engineReconnects();
        c.engineLosesConnection();
        await pumpEventQueue();
        expect(c.state, VpnConnectionState.connecting);
        expect(c.tunnelUp, isTrue);
      },
    );

    for (final (what, end) in <(String, void Function(VpnController))>[
      ('the engine gives up', (c) => c.engineEnds()),
      ('its process ends', (c) => c.emitStage(VPNStage.unknown, 'noprocess')),
      ('it is switched off', (c) => c.disconnect()),
      ('it takes too long', (c) => c.abortConnect()),
      (
        'the login is refused',
        (c) => c.emitStage(VPNStage.unknown, 'auth_failed'),
      ),
      ('it fails', (c) => c.emitStage(VPNStage.error, 'error')),
      ('it is dialed anew', (c) => c.connect('client', 'x')),
    ]) {
      test('$what: the tunnel is down', () async {
        await up();
        c.engineLosesConnection();
        await pumpEventQueue();
        end(c);
        expect(c.tunnelUp, isFalse);
        expect(c.reconnecting, isFalse);
        expect(seen.last.$2, isFalse, reason: 'and the app is told');
        await pumpEventQueue();
        expect(c.tunnelUp, isFalse);
      });
    }
  });

  test('the plugin asks for the traffic every second: answered without '
      'waking Android', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final asked = <String>[];
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.allMessagesHandler = (channel, _, _) async {
      asked.add(channel);
      return null;
    };
    addTearDown(() => messenger.allMessagesHandler = null);
    final c = VpnController();
    asked.clear();
    expect((await c.engine.status()).byteIn, '0');
    expect(asked, isEmpty);
  });

  test('online: what Android says, else a look at the interfaces', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    const app = MethodChannel('codeview/app');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    addTearDown(() => messenger.setMockMethodCallHandler(app, null));
    for (final says in [true, false]) {
      messenger.setMockMethodCallHandler(
        app,
        (call) async => call.method == 'online' ? says : null,
      );
      expect(await phoneIsOnline(), says);
    }
    messenger.setMockMethodCallHandler(app, null);
    expect(await phoneIsOnline(), isA<bool>());
  });

  test('the engine is asked to keep the tunnel through a break', () {
    expect(
      sanitizeVpnConfig('client\n# persist-tun\n;persist-tun'),
      contains('\npersist-tun\n'),
    );
    final own = sanitizeVpnConfig('client\n  persist-tun\ndev tun');
    expect('persist-tun'.allMatches(own), hasLength(1));
  });
}

class _SilentVpn extends FakeVpnEngine {
  @override
  Future<VPNStage> stage() => Completer<VPNStage>().future;
}

class _ThrowingVpn extends OpenVPN {
  _ThrowingVpn() : super();

  @override
  Future connect(
    String config,
    String name, {
    String? username,
    String? password,
    List<String>? bypassPackages,
    bool certIsRequired = false,
  }) async {
    throw ArgumentError('prepare failed');
  }
}
