import 'package:axevpn_flutter/openvpn_flutter.dart';

import 'package:codeview/vpn/vpn_controller.dart';

/// The VPN engine as the app sees it, with nothing behind it: calls are
/// recorded, and the helpers below send the stages the real engine sends.
class FakeVpnEngine extends OpenVPN {
  FakeVpnEngine({this.stageAtStart = VPNStage.disconnected}) : super();

  /// What the engine reports when the app starts (connected: the VPN
  /// service went on while the app's screen was closed).
  final VPNStage stageAtStart;

  /// 'connect' and 'disconnect', in order.
  final calls = <String>[];

  /// The plugin's answer to connect: false = Android asks for permission.
  Object? connectResult = true;

  /// The profile and the certificate flag of every connect.
  final configs = <String>[];
  final certIsRequiredFlags = <bool>[];

  /// The login of the last connect.
  String? lastUsername;
  String? lastPassword;

  int get connects => calls.where((c) => c == 'connect').length;
  int get disconnects => calls.where((c) => c == 'disconnect').length;

  @override
  Future<void> initialize({
    String? providerBundleIdentifier,
    String? localizedDescription,
    String? groupIdentifier,
    Function(VpnStatus status)? lastStatus,
    Function(VPNStage stage)? lastStage,
  }) async {}

  @override
  Future<VPNStage> stage() async => stageAtStart;

  @override
  Future connect(
    String config,
    String name, {
    String? username,
    String? password,
    List<String>? bypassPackages,
    bool certIsRequired = false,
  }) async {
    calls.add('connect');
    configs.add(config);
    certIsRequiredFlags.add(certIsRequired);
    lastUsername = username;
    lastPassword = password;
    return connectResult;
  }

  @override
  void disconnect() => calls.add('disconnect');
}

/// The engine's stages, as recorded from axevpn_flutter 3.0.3.
extension EngineStages on VpnController {
  FakeVpnEngine get fake => engine as FakeVpnEngine;

  /// A new session has started and is dialing.
  void engineDials() {
    emitStage(VPNStage.vpn_generate_config, 'vpn_generate_config');
    emitStage(VPNStage.connecting, 'connecting');
  }

  void engineConnected() {
    engineDials();
    emitStage(VPNStage.authenticating, 'authenticating');
    emitStage(VPNStage.connected, 'connected');
  }

  /// The connection under the tunnel breaks (the phone changes from 4G to
  /// 3G for a call): the engine dials again by itself, 3 s later.
  void engineLosesConnection() => emitStage(VPNStage.unknown, 'reconnect');

  void engineReconnects() {
    emitStage(VPNStage.tcp_connect, 'tcp_connect');
    emitStage(VPNStage.wait_connection, 'wait_connection');
    emitStage(VPNStage.authenticating, 'authenticating');
    emitStage(VPNStage.assign_ip, 'assign_ip');
    emitStage(VPNStage.unknown, 'add_routes');
    emitStage(VPNStage.connected, 'connected');
  }

  /// The engine's process ends, then its service.
  void engineEnds() {
    emitStage(VPNStage.unknown, 'noprocess');
    emitStage(VPNStage.disconnected, 'disconnected');
  }

  void engineRefusesLogin() {
    engineDials();
    emitStage(VPNStage.authenticating, 'authenticating');
    emitStage(VPNStage.unknown, 'auth_failed');
    engineEnds();
  }
}
