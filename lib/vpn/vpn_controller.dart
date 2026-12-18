import 'dart:io';

import 'package:axevpn_flutter/openvpn_flutter.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Connection state of the in-app OpenVPN client.
enum VpnConnectionState {
  disconnected,
  connecting,
  connected,
  disconnecting,
  error,
}

/// Drives the OpenVPN connection (via the openvpn_flutter plugin) and
/// exposes its state. Auto-connect is orchestrated by the home screen:
/// this controller only connects when told to.
class VpnController extends ChangeNotifier {
  VpnController({OpenVPN? vpn}) {
    _vpn =
        vpn ?? OpenVPN(onVpnStageChanged: (stage, raw) => _onStage(stage, raw));
  }

  late final OpenVPN _vpn;
  VpnConnectionState _state = VpnConnectionState.disconnected;
  String? _error;
  bool _initialized = false;

  /// True when the LAST disconnect was requested by the user (drawer
  /// toggle, settings button). Auto-reconnect logic must not fight a
  /// deliberate disconnect — it only re-dials engine- or network-caused
  /// drops. Cleared on every connect.
  bool _userDisconnected = false;

  /// Engine stages arriving in this window are ignored for the
  /// disconnected state: after [abortConnect] the engine acknowledges the
  /// teardown asynchronously, which would otherwise flip the error state
  /// back to 'disconnected' and hide the reason.
  DateTime _ignoreEngineStagesUntil = DateTime.fromMillisecondsSinceEpoch(0);

  VpnConnectionState get state => _state;
  String? get error => _error;
  bool get isConnected => _state == VpnConnectionState.connected;
  bool get userDisconnected => _userDisconnected;

  void _onStage(VPNStage stage, String rawStage) {
    final next = switch (stage) {
      VPNStage.connected => VpnConnectionState.connected,
      VPNStage.disconnected => VpnConnectionState.disconnected,
      VPNStage.disconnecting => VpnConnectionState.disconnecting,
      // The engine reports failures (TLS/auth/config) via the error and
      // denied stages — map them to the error state instead of hanging
      // on 'connecting' forever.
      VPNStage.error || VPNStage.denied => VpnConnectionState.error,
      _ => VpnConnectionState.connecting,
    };
    debugPrint('[vpn] stage=$stage raw=$rawStage');
    if (next == VpnConnectionState.disconnected &&
        DateTime.now().isBefore(_ignoreEngineStagesUntil)) {
      return;
    }
    if (next == VpnConnectionState.error) {
      _error = rawStage.isEmpty
          ? 'Connection failed.'
          : 'Connection failed ($rawStage)';
    }
    if (next != _state) {
      _state = next;
      if (next != VpnConnectionState.error) _error = null;
      notifyListeners();
    }
  }

  /// Initializes the engine (safe to call once at startup).
  Future<void> initialize() async {
    if (_initialized) return;
    _initialized = true;
    try {
      await _vpn.initialize(lastStage: (stage) => _onStage(stage, ''));
    } catch (_) {
      // Initialization can fail when the OS refuses the VPN (e.g. the
      // user denied the permission) — the state stays disconnected.
    }
  }

  /// Connects with the given .ovpn [config] content.
  Future<void> connect(
    String config,
    String name, {
    String? username,
    String? password,
  }) async {
    _userDisconnected = false;
    _error = null;
    _state = VpnConnectionState.connecting;
    notifyListeners();
    try {
      await _vpn.connect(
        sanitizeVpnConfig(config),
        name,
        username: username,
        password: password,
        // Configs that embed a client certificate (<cert>/<key>) MUST set
        // this: the plugin otherwise appends 'client-cert-not-required'
        // to the config, the client presents no certificate, and the
        // server rejects the handshake.
        certIsRequired: config.contains('<cert>'),
      );
    } catch (e) {
      _error = '$e';
      _state = VpnConnectionState.error;
      notifyListeners();
    }
  }

  /// User-requested teardown. Auto-reconnect stays off until the next
  /// connect.
  void disconnect() {
    _userDisconnected = true;
    _vpn.disconnect();
  }

  /// Forces the error state and tears the engine down — the app-level
  /// CONNECT TIMEOUT for engines that hang in 'connecting'. Subsequent
  /// 'disconnected' acknowledgements from the engine are ignored briefly
  /// so the error (and its message) stays visible.
  void abortConnect({String reason = 'Connection timed out.'}) {
    _ignoreEngineStagesUntil = DateTime.now().add(const Duration(seconds: 2));
    _error = reason;
    _state = VpnConnectionState.error;
    notifyListeners();
    _vpn.disconnect();
  }

  @visibleForTesting
  void emitStage(VPNStage stage, [String rawStage = '']) =>
      _onStage(stage, rawStage);

  @visibleForTesting
  OpenVPN get engine => _vpn;
}

/// The engine's OpenVPN 2.5+ disables compression by default: a profile
/// with `compress`/`comp-lzo` but no `allow-compression` exits at startup
/// ("Cannot set compress ... allow-compression is set to 'no'").
/// Legacy profiles keep working by enabling compression explicitly.
///
/// Android has no `/tmp`, so the engine's default `--tmp-dir` fails with
/// an options error ("Temporary directory (--tmp-dir) fails with '/tmp'")
/// — point it at the app cache dir instead (on Android,
/// [Directory.systemTemp] IS the app's cache dir).
String sanitizeVpnConfig(String config) {
  final lower = config.toLowerCase();
  final buffer = StringBuffer(config);
  if (!lower.contains('allow-compression') &&
      (lower.contains('compress') || lower.contains('comp-lzo'))) {
    buffer.write('\nallow-compression yes\n');
  }
  if (!lower.contains('tmp-dir')) {
    buffer.write('\ntmp-dir ${Directory.systemTemp.path}\n');
  }
  return buffer.toString();
}

/// A picked .ovpn profile (the raw config text + a display name).
class VpnProfilePick {
  const VpnProfilePick({required this.ok, this.config = '', this.name = ''});

  final bool ok;
  final String config;
  final String name;
}

/// Reads an .ovpn profile through the native system file picker.
Future<VpnProfilePick> pickVpnProfile() async {
  const channel = MethodChannel('codeview/vpn');
  try {
    final data = await channel.invokeMethod<Map<Object?, Object?>>(
      'pickProfile',
    );
    if (data == null || data['ok'] != true) {
      return const VpnProfilePick(ok: false);
    }
    return VpnProfilePick(
      ok: true,
      config: data['config'] as String? ?? '',
      name: data['name'] as String? ?? 'profile.ovpn',
    );
  } on PlatformException {
    return const VpnProfilePick(ok: false);
  } catch (_) {
    return const VpnProfilePick(ok: false);
  }
}
