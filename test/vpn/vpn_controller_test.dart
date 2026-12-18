import 'package:axevpn_flutter/openvpn_flutter.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:codeview/vpn/vpn_controller.dart';

class FakeOpenVpn extends OpenVPN {
  FakeOpenVpn() : super();

  final connects = <String>[];
  final certIsRequiredFlags = <bool>[];

  @override
  Future<void> initialize({
    String? providerBundleIdentifier,
    String? localizedDescription,
    String? groupIdentifier,
    Function(VpnStatus status)? lastStatus,
    Function(VPNStage stage)? lastStage,
  }) async {
    lastStage?.call(VPNStage.disconnected);
  }

  @override
  Future connect(
    String config,
    String name, {
    String? username,
    String? password,
    List<String>? bypassPackages,
    bool certIsRequired = false,
  }) async {
    connects.add(config);
    certIsRequiredFlags.add(certIsRequired);
  }

  @override
  void disconnect() {}
}

void main() {
  test('state follows the engine stages', () {
    final controller = VpnController(vpn: FakeOpenVpn());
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
    final controller = VpnController(vpn: FakeOpenVpn());
    controller.emitStage(VPNStage.error, 'ERROR: TLS handshake failed');
    expect(controller.state, VpnConnectionState.error);
    expect(controller.error, contains('TLS handshake failed'));

    // A later success clears the error.
    controller.emitStage(VPNStage.connected);
    expect(controller.state, VpnConnectionState.connected);
    expect(controller.error, isNull);
  });

  test('connect hands the config to the engine', () async {
    final vpn = FakeOpenVpn();
    final controller = VpnController(vpn: vpn);
    await controller.initialize();
    await controller.connect('client\nremote 1.2.3.4', 'codeview');
    expect(vpn.connects.single, contains('client\nremote 1.2.3.4'));
  });

  test('a config with an inline client cert requires the cert', () async {
    final vpn = FakeOpenVpn();
    final controller = VpnController(vpn: vpn);
    final config = 'client\n<ca>…</ca>\n<cert>…</cert>\n<key>…</key>\n';
    await controller.connect(config, 'codeview');
    expect(vpn.certIsRequiredFlags, [true]);
  });

  test('a config without a client cert does not require one', () async {
    final vpn = FakeOpenVpn();
    final controller = VpnController(vpn: vpn);
    await controller.connect(
      'client\nremote 1.2.3.4\nauth-user-pass',
      'codeview',
    );
    expect(vpn.certIsRequiredFlags, [false]);
  });

  test('legacy compress configs get allow-compression appended', () async {
    final vpn = FakeOpenVpn();
    final controller = VpnController(vpn: vpn);
    await controller.connect('client\ncompress\nremote 1.2.3.4', 'codeview');
    final sent = vpn.connects.single;
    expect(sent, contains('allow-compression yes'));
  });

  test('configs that already set allow-compression keep it once', () async {
    final vpn = FakeOpenVpn();
    final controller = VpnController(vpn: vpn);
    const config = 'client\ncompress\nallow-compression no\n';
    await controller.connect(config, 'codeview');
    final sent = vpn.connects.single;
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
      final controller = VpnController(vpn: FakeOpenVpn());
      expect(controller.userDisconnected, isFalse);

      controller.disconnect();
      expect(controller.userDisconnected, isTrue);

      await controller.connect('client', 'codeview');
      expect(controller.userDisconnected, isFalse);
    },
  );

  test('abortConnect surfaces the error and ignores the engine teardown', () {
    final controller = VpnController(vpn: FakeOpenVpn());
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
