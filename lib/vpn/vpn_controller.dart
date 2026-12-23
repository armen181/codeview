import 'dart:io';

import 'package:axevpn_flutter/openvpn_flutter.dart';
import 'package:flutter/foundation.dart';

/// Connection state of the in-app OpenVPN client.
enum VpnConnectionState {
  disconnected,
  connecting,
  connected,
  disconnecting,
  error,
}

/// Why a connect failed, when dialing again cannot help: the user has to do
/// something first.
enum VpnFailure {
  /// The server refused the user name or password.
  credentials,

  /// Android's "allow this VPN?" question was answered with no.
  permission,
}

/// Drives the OpenVPN connection (via the axevpn_flutter plugin) and
/// exposes its state. Auto-connect is orchestrated by the home screen:
/// this controller only connects when told to.
///
/// The engine runs one session at a time and reports the end of a session
/// LATE — after the next one was asked for. Its "disconnected" carries no
/// name, so this class keeps track of whose it is:
///
/// * After [connect], "disconnected" is the previous session's until the
///   new one has shown a stage of its own. Taken for a drop, it made the
///   app dial again and so cut the attempt that was running, five times in
///   a row.
/// * A connect over a live session stops that one first and waits
///   [redialGap]: the old session's thread, when it ends, stops whatever
///   session the engine has by then.
class VpnController extends ChangeNotifier {
  VpnController({
    OpenVPN? vpn,
    this.redialGap = const Duration(milliseconds: 1500),
  }) {
    _vpn =
        vpn ?? OpenVPN(onVpnStageChanged: (stage, raw) => _onStage(stage, raw));
  }

  late final OpenVPN _vpn;

  /// The time a stopped session gets to end before the next one starts.
  final Duration redialGap;

  VpnConnectionState _state = VpnConnectionState.disconnected;
  String? _error;
  VpnFailure? _failure;
  bool _initialized = false;
  bool _disposed = false;

  /// True when the LAST disconnect was requested by the user (drawer
  /// toggle, settings button). Auto-reconnect logic must not fight a
  /// deliberate disconnect — it only re-dials engine- or network-caused
  /// drops. Cleared on every connect.
  bool _userDisconnected = false;

  /// Counts connects and disconnects: a connect that waited (for the old
  /// session, for the engine) goes on only when it is still the last one.
  int _attempt = 0;

  /// [connect] was called and the engine has shown no stage of the new
  /// session yet.
  bool _dialing = false;

  /// The engine has a session (starting, up, or going down by itself).
  bool _engineRunning = false;
  DateTime _engineStoppedAt = DateTime.fromMillisecondsSinceEpoch(0);

  /// The tunnel was up since the last [connect]: the login is right.
  bool _wasUp = false;

  bool _waitingForPermission = false;

  VpnConnectionState get state => _state;
  String? get error => _error;
  bool get isConnected => _state == VpnConnectionState.connected;
  bool get userDisconnected => _userDisconnected;

  /// Set while [state] is error and dialing again cannot help.
  VpnFailure? get failure => _failure;

  /// Android's "allow this VPN?" question is on the screen.
  bool get waitingForPermission => _waitingForPermission;

  void _set(VpnConnectionState state, {String? error, VpnFailure? failure}) {
    if (_disposed) return;
    if (state == _state && error == _error && failure == _failure) return;
    _state = state;
    _error = error;
    _failure = failure;
    notifyListeners();
  }

  void _onStage(VPNStage stage, String rawStage) {
    debugPrint('[vpn] stage=$stage raw=$rawStage');
    // The plugin knows no stage for a refused login ("unknown"): without
    // this it looked like "connecting", then like a drop, and was dialed
    // again and again with the same wrong password.
    if (rawStage.toLowerCase() == 'auth_failed') {
      _stopEngine();
      _set(
        VpnConnectionState.error,
        error: 'The VPN server refused the user name or password.',
        // After the tunnel was up it is the server's session that ended,
        // not the password that is wrong: a new connect helps.
        failure: _wasUp ? null : VpnFailure.credentials,
      );
      return;
    }
    // Nothing of a session: its end, or "noprocess"/"exiting" before it.
    final ending =
        stage == VPNStage.disconnected ||
        stage == VPNStage.unknown ||
        stage == VPNStage.exiting;
    if (_dialing) {
      if (ending) return; // the previous session's
      _dialing = false;
      _waitingForPermission = false;
    }
    if (stage == VPNStage.disconnected) _engineRunning = false;
    // A failure stays on the screen: the engine's own end follows it.
    if (ending && _state == VpnConnectionState.error) return;
    if (!ending) _engineRunning = true;
    switch (stage) {
      case VPNStage.connected:
        _wasUp = true;
        _set(VpnConnectionState.connected);
      case VPNStage.disconnected:
        _set(VpnConnectionState.disconnected);
      case VPNStage.disconnecting:
        _set(VpnConnectionState.disconnecting);
      // The engine reports failures (TLS/auth/config) via the error and
      // denied stages — map them to the error state instead of hanging
      // on 'connecting' forever.
      case VPNStage.error || VPNStage.denied:
        _set(
          VpnConnectionState.error,
          error: rawStage.isEmpty
              ? 'Connection failed.'
              : 'Connection failed ($rawStage)',
        );
      default:
        _set(VpnConnectionState.connecting);
    }
  }

  /// Initializes the engine (safe to call once at startup) and takes over
  /// its state: a tunnel can be up already (the VPN service goes on when
  /// the app's screen was closed).
  Future<void> initialize() async {
    if (_initialized) return;
    _initialized = true;
    try {
      await _vpn.initialize(lastStage: (stage) => _onStage(stage, ''));
      // Without an answer the app must still be able to connect.
      final now = await _vpn.stage().timeout(const Duration(seconds: 2));
      _onStage(now, '');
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
    if (_engineRunning) _stopEngine();
    final attempt = ++_attempt;
    _userDisconnected = false;
    _waitingForPermission = false;
    _dialing = true;
    _wasUp = false;
    _set(VpnConnectionState.connecting);
    final wait = redialGap - DateTime.now().difference(_engineStoppedAt);
    if (wait > Duration.zero) {
      await Future<void>.delayed(wait);
      if (_disposed || attempt != _attempt) return;
    }
    _engineRunning = true;
    try {
      final started = await _vpn.connect(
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
      // false: Android asks the user first, the engine starts after a yes.
      if (started == false && attempt == _attempt && _dialing) {
        _waitingForPermission = true;
        if (!_disposed) notifyListeners();
      }
    } catch (e) {
      if (attempt != _attempt) return;
      _dialing = false;
      _engineRunning = false;
      _set(VpnConnectionState.error, error: '$e');
    }
  }

  /// Android's "allow this VPN?" question was answered with no (the plugin
  /// does not report it; MainActivity does).
  void permissionDenied() {
    if (!_dialing) return;
    _attempt++;
    _dialing = false;
    _waitingForPermission = false;
    _engineRunning = false;
    _set(
      VpnConnectionState.error,
      error: 'Android was not allowed to start the VPN.',
      failure: VpnFailure.permission,
    );
  }

  /// User-requested teardown. Auto-reconnect stays off until the next
  /// connect.
  void disconnect() {
    _userDisconnected = true;
    final wasConnected = _state == VpnConnectionState.connected;
    _stopEngine();
    // A live tunnel's end is reported by the engine. Without one there may
    // be nothing to report (the plugin drops a repeated stage).
    if (!wasConnected) _set(VpnConnectionState.disconnected);
  }

  /// Forces the error state and tears the engine down — the app-level
  /// CONNECT TIMEOUT for engines that hang in 'connecting'.
  void abortConnect({String reason = 'Connection timed out.'}) {
    _stopEngine();
    _set(VpnConnectionState.error, error: reason);
  }

  /// Ends the engine's session, and with it any connect still waiting.
  void _stopEngine() {
    _attempt++;
    _dialing = false;
    _waitingForPermission = false;
    _engineRunning = false;
    _engineStoppedAt = DateTime.now();
    _vpn.disconnect();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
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
