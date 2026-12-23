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
/// * The connection under the tunnel breaks often (a phone call moves the
///   phone from 4G to 3G) and the engine dials again by itself, in 3-4 s.
///   The tunnel stays meanwhile (`persist-tun`): what is sent waits in it
///   and nothing leaves by the phone's other network. [tunnelUp] says so,
///   after a look at the tunnel itself ([readTunnel]).
class VpnController extends ChangeNotifier {
  VpnController({
    OpenVPN? vpn,
    this.redialGap = const Duration(milliseconds: 1500),
    this.readTunnel = tunnelInterface,
    this.isOnline = phoneIsOnline,
  }) {
    _vpn =
        vpn ?? _Engine(onVpnStageChanged: (stage, raw) => _onStage(stage, raw));
  }

  late final OpenVPN _vpn;

  /// The time a stopped session gets to end before the next one starts.
  final Duration redialGap;

  /// The addresses of the tunnel's network interface, empty without one.
  final Future<Set<String>> Function() readTunnel;

  /// The phone has a network besides the tunnel. The engine knows, but its
  /// plugin hides it: "no connection" follows "reconnect", both are
  /// "unknown" to it, and a stage that repeats is not passed on.
  final Future<bool> Function() isOnline;

  /// [readTunnel] after the last connect.
  Set<String> _tunnel = const {};

  /// The engine lost its connection and dials again, over the same tunnel.
  bool _reconnecting = false;
  bool _toldReconnecting = false;

  /// Counts the engine's stages: an answer of [readTunnel] is out of date
  /// when another stage came meanwhile.
  int _stages = 0;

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

  /// Pages can live: the tunnel carries what they send, or keeps it while
  /// the engine is [reconnecting].
  bool get tunnelUp => isConnected || _reconnecting;
  bool get reconnecting => _reconnecting;

  /// Set while [state] is error and dialing again cannot help.
  VpnFailure? get failure => _failure;

  /// Android's "allow this VPN?" question is on the screen.
  bool get waitingForPermission => _waitingForPermission;

  void _set(VpnConnectionState state, {String? error, VpnFailure? failure}) {
    if (_disposed) return;
    // The tunnel can go while the state stays "connecting": pages must
    // hear of that too.
    if (state == _state &&
        error == _error &&
        failure == _failure &&
        _reconnecting == _toldReconnecting) {
      return;
    }
    _toldReconnecting = _reconnecting;
    _state = state;
    _error = error;
    _failure = failure;
    notifyListeners();
  }

  void _onStage(VPNStage stage, String rawStage) {
    debugPrint('[vpn] stage=$stage raw=$rawStage');
    _stages++;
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
    if (_endsTunnel(stage, rawStage)) {
      _reconnecting = false;
    } else if (isConnected && stage != VPNStage.connected) {
      _reconnecting = _tunnel.isNotEmpty;
      if (_reconnecting) _checkKeptTunnel();
    }
    // A failure stays on the screen: the engine's own end follows it.
    if (ending && _state == VpnConnectionState.error) return;
    if (!ending) _engineRunning = true;
    switch (stage) {
      case VPNStage.connected:
        _wasUp = true;
        _onTunnelUp();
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

  /// The stages after which there is no tunnel. The plugin knows none for
  /// the end of the engine's process ("unknown").
  static bool _endsTunnel(VPNStage stage, String rawStage) =>
      const {
        VPNStage.disconnected,
        VPNStage.disconnecting,
        VPNStage.exiting,
        VPNStage.error,
        VPNStage.denied,
      }.contains(stage) ||
      const {'noprocess', 'exiting'}.contains(rawStage.toLowerCase());

  /// Connected. After a break only over the same tunnel: connections made
  /// over another one are dead, so that one is reported down first.
  Future<void> _onTunnelUp() async {
    final stage = _stages;
    if (!_reconnecting) {
      _set(VpnConnectionState.connected);
      final now = await _readTunnel();
      if (stage == _stages) _tunnel = now;
      return;
    }
    final now = await _readTunnel();
    if (_disposed || stage != _stages || !_reconnecting) return;
    _reconnecting = false;
    final same = setEquals(now, _tunnel);
    debugPrint('[vpn] connected again, same tunnel: $same');
    _tunnel = now;
    if (!same) _set(VpnConnectionState.connecting);
    _set(VpnConnectionState.connected);
  }

  /// The break has begun: an engine that closed its tunnel has done so by
  /// now, and then the pages must not go on.
  Future<void> _checkKeptTunnel() async {
    final attempt = _attempt;
    final now = await _readTunnel();
    if (_disposed || attempt != _attempt || !_reconnecting) return;
    if (setEquals(now, _tunnel)) return;
    debugPrint('[vpn] the tunnel went with the connection');
    _reconnecting = false;
    _set(VpnConnectionState.connecting);
  }

  Future<Set<String>> _readTunnel() async {
    try {
      return await readTunnel();
    } catch (_) {
      return const {}; // not known: handled as gone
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
    _reconnecting = false;
    _tunnel = const {};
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
    _reconnecting = false;
    _tunnel = const {};
    _stages++;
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

/// The addresses of the tunnel's interface. Not its name: after a break the
/// engine opens a second interface with the same address before it closes
/// the first (tun0, tun1); Android moves the network over, and a page's
/// connections are made anew at once (seen on Android 13).
Future<Set<String>> tunnelInterface() async => {
  for (final i in await NetworkInterface.list())
    if (i.name.startsWith('tun'))
      for (final a in i.addresses) a.address,
};

/// The engine's plugin asks for the traffic once a second for as long as the
/// VPN is up. Nothing here shows it, so Android is not woken for it.
class _Engine extends OpenVPN {
  _Engine({super.onVpnStageChanged});

  @override
  Future<VpnStatus> status() async => VpnStatus.empty();
}

/// Whether the phone has a network besides the tunnel that works now.
/// Android knows (MainActivity.isOnline): a call can suspend mobile data,
/// which keeps its interface and address. Without its answer, an interface
/// with an address counts.
Future<bool> phoneIsOnline() async {
  try {
    const app = MethodChannel('codeview/app');
    final online = await app.invokeMethod<bool>('online');
    if (online != null) return online;
  } on PlatformException {
    // Below.
  } on MissingPluginException {
    // Below.
  }
  return (await NetworkInterface.list()).any(
    (i) => !i.name.startsWith('tun') && i.addresses.isNotEmpty,
  );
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
///
/// `persist-tun` keeps the tunnel open while the engine dials again after a
/// break ([VpnController.tunnelUp]).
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
  if (!RegExp(r'^\s*persist-tun\b', multiLine: true).hasMatch(lower)) {
    buffer.write('\npersist-tun\n');
  }
  return buffer.toString();
}
