import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show DisplayFeatureType;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:codeview/ai/ai_bubble_controller.dart';
import 'package:codeview/ai/ai_edit_controller.dart';
import 'package:codeview/ai/ai_providers.dart';
import 'package:codeview/ai/llm_client.dart';
import 'package:codeview/ai/voice_edit_flow.dart';
import 'package:codeview/data/bookmarks_store.dart';
import 'package:codeview/data/server_store.dart';
import 'package:codeview/data/settings_store.dart';
import 'package:codeview/dsh/dsh_link.dart';
import 'package:codeview/dsh/dsh_sign_in.dart';
import 'package:codeview/goproxy/goproxy_client.dart';
import 'package:codeview/goproxy/goproxy_controller.dart';
import 'package:codeview/goproxy/goproxy_password_vault.dart';
import 'package:codeview/goproxy/goproxy_import.dart';
import 'package:codeview/goproxy/goproxy_models.dart';
import 'package:codeview/goproxy/ui/goproxy_format.dart';
import 'package:codeview/goproxy/ui/goproxy_screen.dart';
import 'package:codeview/models/bookmark.dart';
import 'package:codeview/models/server.dart';
import 'package:codeview/pages/page_profile.dart';
import 'package:codeview/platform/app_restart.dart' as app_restart;
import 'package:codeview/platform/screen_awake.dart';
import 'package:codeview/screens/server_form_sheet.dart';
import 'package:codeview/screens/settings_screen.dart';
import 'package:codeview/speech/insert_script.dart';
import 'package:codeview/speech/read_script.dart';
import 'package:codeview/speech/speech_controller.dart';
import 'package:codeview/speech/speech_service.dart';
import 'package:codeview/utils/urls.dart';
import 'package:codeview/vpn/stuck_pages.dart';
import 'package:codeview/vpn/vpn_controller.dart';
import 'package:codeview/vpn/vpn_notification.dart';
import 'package:codeview/widgets/ai_bubble.dart';
import 'package:codeview/widgets/ai_edit_popup.dart';
import 'package:codeview/widgets/debug_overlay.dart';
import 'package:codeview/widgets/server_switch_transition.dart';
import 'package:codeview/widgets/server_webview.dart';
import 'package:codeview/widgets/ptt_dock.dart';
import 'package:codeview/widgets/webview_controls.dart';

/// Test seam: lets widget tests substitute the real webview. The active
/// server's webview receives the shared [WebViewControls]; others get null.
typedef WebViewBuilder =
    Widget Function(Server server, WebViewControls? controls);

class HomeScreen extends StatefulWidget {
  const HomeScreen({
    super.key,
    required this.store,
    this.settingsStore = const SettingsStore(),
    this.bookmarksStore = const BookmarksStore(),
    this.webViewBuilder,
    this.vpnController,
    this.goProxyController,
    this.pageWaiting,
    this.serverProbe,
    this.restartApp,
  });

  final ServerStore store;
  final SettingsStore settingsStore;
  final BookmarksStore bookmarksStore;
  final WebViewBuilder? webViewBuilder;

  /// Test seam: injects a VPN controller with a controllable state.
  final VpnController? vpnController;

  /// Test seam: injects the GoProxy status controller (else built on
  /// [settingsStore]).
  final GoProxyController? goProxyController;

  /// Test seam: whether a (fake) server page still waits for its server
  /// (else [ServerWebViewState.waitingForServer]).
  final bool Function(Server server)? pageWaiting;

  /// Test seam: direct server probe (else [probeServer]).
  final ServerProbe? serverProbe;

  /// Test seam: the app restart (else [app_restart.restartApp]).
  final Future<void> Function()? restartApp;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  final _scaffoldKey = GlobalKey<ScaffoldState>();
  final _controls = WebViewControls();
  final _webViewKeys = <String, GlobalKey<ServerWebViewState>>{};
  late final AnimationController _switchController;
  List<Server> _servers = const [];
  int _activeIndex = 0;
  bool _loaded = false;
  bool _debugOverlay = false;
  bool _browserOpen = false;
  DateTime? _lastBackPress;
  bool _voiceEnabled = false;
  String _vpnConfig = '';
  bool _vpnEnabled = true;
  String _pttFeedback = 'none';
  bool _pttPreview = false;
  int _pttSoundVolume = 50;
  bool _voiceAutoFocus = false;
  bool _voiceAutoSend = false;
  List<String> _voiceLanguages = const [];
  bool _aiEnabled = false;
  String _aiProvider = kDefaultAiProviderId;
  String _aiModel = '';
  String _aiEndpoint = '';
  String _aiApiKey = '';
  double _aiTemperature = 0.2;
  AiApplyMode _aiApplyMode = AiApplyMode.smart;
  bool _aiThinking = true;
  bool _aiSecondButton = true;

  /// Settings > Display: keep the screen awake while the app is visible.
  bool _keepScreenOn = false;

  /// Servers whose page currently shows an opencode bottom sheet: the PTT
  /// dock slides out of the way while the ACTIVE server has one open.
  final Set<String> _bottomSheetServers = {};

  bool get _bottomSheetOpen => _bottomSheetServers.contains(_activeServerId);

  /// Disconnect on the VPN's (speed) notification: switches the VPN off
  /// like the drawer switch.
  final VpnNotificationActions _vpnNotification =
      const VpnNotificationActions();

  /// The last dictated editing instruction (this session) — multi-turn
  /// context for follow-up corrections ("not all, only last").
  String? _lastAiInstruction;
  int _drawerZoneTop = 0;
  int _drawerZoneHeight = 30;
  int _drawerSwipe = 10;
  int _switchZoneBottom = 0;
  int _switchZoneHeight = 15;
  double _switchCommitFraction = 0.3;
  late final SpeechController _speech;
  late final VpnController _vpn;
  bool _lastVpnConnected = false;

  // Persistent LLM clients (one per wire format): the shared HttpClient
  // keeps the TLS connection alive between dictations.
  final OpenAiCompatibleLlmClient _openAiCompatibleClient =
      OpenAiCompatibleLlmClient();
  final AnthropicLlmClient _anthropicClient = AnthropicLlmClient();

  /// The push-to-talk speech service. Kept so the AI flow can release the
  /// keyboard (service.done) before showing a text-input popup — the PTT
  /// session pins the soft input hidden until done() is called.
  final SpeechService _speechService = NativeSpeechService();

  /// GoProxy status (drawer row + GoProxy screen); see lib/goproxy/.
  late final GoProxyController _goProxy =
      widget.goProxyController ??
      GoProxyController(
        store: widget.settingsStore,
        vault: SealedGoProxyPasswordVault(store: widget.settingsStore),
      );

  /// The AI assistant bubble next to the PTT dock (thinking pill, confirm
  /// and question cards, Undo toast).
  final AiBubbleController _aiBubble = AiBubbleController();

  /// DSH login links waiting to be loaded once (server id → link): from
  /// GoProxy (`_onDshSignIn`) or the server form (a pasted link). Never
  /// persisted or logged; dropped once the webview took it.
  final _signInLinks = <String, DshLink>{};

  /// DSH's "sign in" answers → a fresh login link from GoProxy (the
  /// remembered admin password, else a prompt), or a notice.
  late final DshSignIn _dshSignIn = DshSignIn(
    goProxyReady: () => _goProxy.isConfigured,
    fetchLink: (server, machineId) => _goProxy.withWeb(
      () => askGoProxyAdminPassword(
        context,
        username: _goProxy.connection.username,
        action: 'Sign in',
      ),
      (web, password) =>
          fetchDshLink(web, server, machineId, password: password),
    ),
  );

  /// The server the running/last AI flow belongs to: the bubble closes
  /// when the user switches away, and edits only land on this server.
  String? _aiFlowServerId;

  // Server-switch gesture state (bottom zone).
  bool _switchActive = false;

  /// True between the commit swap and the overlay removal — the snapshot
  /// overlay keeps covering the screen while the live webview swap paints
  /// beneath it, so the reveal never flashes a frame.
  bool _switchHolding = false;
  double _switchDx = 0;

  /// The finger's raw progress (0..1); the commit decision uses this.
  double _switchTargetProgress = 0;

  /// Release velocity along the drag axis (px/s, + = rightward) — fast
  /// flicks commit even under the distance threshold.
  double _switchVelocity = 0;

  /// Screen width seen during the drag (velocity → progress conversion).
  double _switchScreenWidth = 0;

  /// Timestamp of the last drag move (velocity measurement).
  Duration _switchLastMoveTime = Duration.zero;

  /// Snapshots captured for the gesture in progress (by server index) —
  /// a reversed drag reuses them instead of re-capturing (no flash).
  final Map<int, Uint8List> _switchShots = {};

  /// Progress at which the CURRENT face's capture landed — until then the
  /// face is transparent (the live webview shows through, unmoved); after,
  /// it slides from this anchor, so the captured image never jumps from
  /// the static live position.
  double _switchCurrentBase = 0;

  /// Whether the switch faces must show the static "Failed to load page"
  /// state instead of a screenshot (the webview of that server failed —
  /// a raw capture would be a blank white surface).
  bool _switchCurrentFailed = false;
  bool _switchTargetFailed = false;

  /// Progress (0..1) that drives the slide; the transition overlay listens
  /// to it directly, so pointer moves never rebuild the whole screen.
  final ValueNotifier<double> _switchProgress = ValueNotifier<double>(0);

  /// The ACTIVE server's page-load progress (0..1) — drives the thin top
  /// loading bar. Only the active webview reports it; 1.0 hides the bar.
  final ValueNotifier<double> _loadProgress = ValueNotifier<double>(1.0);
  int _switchDirection = 1; // +1 next, -1 previous
  int? _switchTargetIndex;
  Uint8List? _switchCurrent;
  Uint8List? _switchTarget;

  // Server-name banner.
  String? _bannerName;
  bool _bannerVisible = false;
  Timer? _bannerTimer;

  @override
  void initState() {
    super.initState();
    _goProxy.load();
    _vpnNotification.listen(
      onDisconnect: _onVpnNotificationDisconnect,
      onPermissionDenied: () => _vpn.permissionDenied(),
    );
    WidgetsBinding.instance.addObserver(this);
    _switchController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 280),
    );
    // Write-back: when the drawer's size controls change, store the new
    // percentage on the ACTIVE server (each server keeps its own size).
    _controls.addListener(_onControlsChanged);
    _switchController.addListener(() {
      _switchProgress.value = _switchController.value;
    });
    _init();
    _loadSettings();
    _speech = SpeechController(
      service: _speechService,
      evaluate: _evaluateVoiceScript,
      pageProfile: () => _activeProfile,
      processResult: _processVoiceResult,
      onError: _showVoiceMessage,
    );
    _vpn = (widget.vpnController ?? VpnController())
      ..addListener(_onVpnChanged);
    _initVpn();
  }

  @override
  void dispose() {
    _aiBubble.dispose();
    _vpnNotification.clearHandler();
    WidgetsBinding.instance.removeObserver(this);
    _bannerTimer?.cancel();
    _vpnHintTimer?.cancel();
    _vpnLoadTimer?.cancel();
    _vpnReconnectTimer?.cancel();
    _vpnConnectTimer?.cancel();
    _stuckCheckTimer?.cancel();
    _directProbeTimer?.cancel();
    _tunnelDownFallback?.cancel();
    _switchProgress.dispose();
    _loadProgress.dispose();
    _switchController.dispose();
    _controls.removeListener(_onControlsChanged);
    _controls.dispose();
    _speech.dispose();
    _vpn.dispose();
    super.dispose();
  }

  /// True when the app is currently in portrait orientation.
  bool get _isPortrait =>
      MediaQuery.orientationOf(context) == Orientation.portrait;

  /// The active server's zoom percentage for the CURRENT orientation
  /// (each server remembers portrait and landscape sizes separately).
  int _zoomPercentFor(Server server) =>
      _isPortrait ? server.zoomPortrait : server.zoomLandscape;

  /// The screen rotated (or resized): apply the ACTIVE server's zoom for
  /// the NEW orientation. Deferred to the next frame so MediaQuery has
  /// rebuilt with the new size; the controls listener then pushes the
  /// value into the webview's textZoom live (no reload).
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) return;
    if (_stuckRestartPending) {
      _stuckRestartPending = false;
      _checkStuckPages();
    }
    _redialAfterResume();
  }

  @override
  void didChangeMetrics() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _syncControlsZoom();
    });
  }

  void _onControlsChanged() {
    if (!_loaded || _servers.isEmpty || _activeIndex >= _servers.length) {
      return;
    }
    final server = _servers[_activeIndex];
    final percent = (_controls.zoom * 100).round();
    if (percent == _zoomPercentFor(server)) return;
    setState(() {
      _servers = [
        for (final s in _servers)
          if (s.id == server.id)
            s.copyWith(
              zoomPortrait: _isPortrait ? percent : s.zoomPortrait,
              zoomLandscape: _isPortrait ? s.zoomLandscape : percent,
            )
          else
            s,
      ];
    });
    _persist();
  }

  /// Points the drawer's size controls at the active server's own
  /// percentage for the current orientation (each server remembers its
  /// portrait and landscape sizes separately).
  void _syncControlsZoom() {
    final zoom = _servers.isEmpty
        ? 1.0
        : _zoomPercentFor(_servers[_activeIndex]) / 100;
    _controls.zoom = zoom;
  }

  /// Toggles PC mode for the ACTIVE server (per-server, like the text
  /// size). The webview key includes pcMode, so the webview is recreated
  /// with the desktop user-agent.
  void _togglePcMode(bool value) {
    if (_servers.isEmpty || _activeIndex >= _servers.length) return;
    final server = _servers[_activeIndex];
    if (server.pcMode == value) return;
    setState(() {
      _servers = [
        for (final s in _servers)
          if (s.id == server.id) s.copyWith(pcMode: value) else s,
      ];
    });
    _persist();
  }

  // ---- Server-switch gesture (bottom zone) -----------------------

  Future<Uint8List?> _capture(int index) async {
    if (index < 0 || index >= _servers.length) return null;
    final server = _servers[index];
    final key = _webViewKeys['${server.id}|${server.url}|${server.pcMode}'];
    return key?.currentState?.capture();
  }

  bool _webviewFailed(int index) {
    if (index < 0 || index >= _servers.length) return false;
    final server = _servers[index];
    final key = _webViewKeys['${server.id}|${server.url}|${server.pcMode}'];
    return key?.currentState?.isFailed ?? false;
  }

  /// Captures [index] for the gesture in progress (cached per index, so a
  /// direction reversal never re-captures). [isCurrent] anchors the
  /// current face's slide at the progress where its capture lands.
  void _ensureShot(int index, {bool isCurrent = false}) {
    if (_webviewFailed(index)) {
      if (isCurrent) {
        _switchCurrent = null; // _switchCurrentFailed is already true
      } else {
        setState(() {
          _switchTarget = null;
          _switchTargetFailed = true;
        });
      }
      return;
    }
    final cached = _switchShots[index];
    if (cached != null) {
      setState(() {
        if (isCurrent) {
          _switchCurrent = cached;
          _switchCurrentBase = _switchProgress.value;
        } else {
          _switchTarget = cached;
        }
      });
      return;
    }
    _capture(index).then((shot) {
      if (!mounted || !_switchActive || shot == null) return;
      _switchShots[index] = shot;
      if (isCurrent) {
        setState(() {
          _switchCurrent = shot;
          _switchCurrentBase = _switchProgress.value;
        });
      } else if (_switchTargetIndex == index) {
        setState(() => _switchTarget = shot);
      }
    });
  }

  void _onSwitchStart(double startX, double initialDx) {
    if (_servers.length < 2 || _switchActive || _switchHolding) return;
    _switchDx = initialDx;
    _switchTargetProgress = 0;
    _switchVelocity = 0;
    _switchProgress.value = 0;
    _switchLastMoveTime = Duration.zero;
    _switchCurrentBase = 0;
    _switchShots.clear();
    _switchTargetIndex = null;
    _switchTarget = null;
    _switchCurrentFailed = _webviewFailed(_activeIndex);
    _switchTargetFailed = false;
    _switchCurrent = null;
    // The overlay shows immediately with TRANSPARENT faces — the live
    // page stays visible until its capture lands (no blank flash).
    setState(() => _switchActive = true);
    if (!_switchCurrentFailed) _ensureShot(_activeIndex, isCurrent: true);
  }

  void _onSwitchUpdate(double dx, Duration timestamp, double screenWidth) {
    if (!_switchActive) return;
    final now = timestamp;
    final dtMs = _switchLastMoveTime == Duration.zero
        ? 0.0
        : (now - _switchLastMoveTime).inMicroseconds / 1000.0;
    _switchLastMoveTime = now;
    _switchDx += dx;
    _switchScreenWidth = screenWidth;
    if (dtMs > 0 && dtMs < 100) {
      final v = (dx / dtMs) * 1000.0; // px/s, + = rightward
      _switchVelocity = _switchVelocity * 0.7 + v * 0.3;
    }
    final displacement = _switchDx; // moved - startX
    if (displacement.abs() < 12) return; // touch slop
    final direction = displacement < 0 ? 1 : -1;
    if (direction != _switchDirection || _switchTargetIndex == null) {
      _switchDirection = direction;
      final targetIndex =
          (_activeIndex + direction + _servers.length) % _servers.length;
      _switchTargetIndex = targetIndex;
      _switchTargetFailed = _webviewFailed(targetIndex);
      _switchTarget = _switchShots[targetIndex];
      if (_switchTarget == null && !_switchTargetFailed) {
        _ensureShot(targetIndex);
      }
    }
    _switchTargetProgress = (displacement.abs() / screenWidth).clamp(0.0, 1.0);
    // 1:1 finger tracking — no easing lag, no snap-back on release.
    _switchProgress.value = _switchTargetProgress;
  }

  void _onSwitchEnd() {
    if (!_switchActive) return;
    final target = _switchTargetIndex;
    if (target == null || target == _activeIndex) {
      _settleSwitch(commit: false);
      return;
    }
    final flick = _switchDirection == -1
        ? _switchVelocity <= -700
        : _switchVelocity >= 700;
    final commit =
        _switchTargetProgress >= _switchCommitFraction ||
        (flick && _switchTargetProgress >= 0.05);
    _settleSwitch(commit: commit);
  }

  void _onSwitchCancel() {
    if (!_switchActive) return;
    _settleSwitch(commit: false);
  }

  /// Runs the release/settle animation then commits or resets. The settle
  /// starts from the displayed progress with the finger's momentum: the
  /// duration scales with distance and release speed, so fast flicks land
  /// fast and slow drags ease out gently.
  void _settleSwitch({required bool commit}) {
    if (commit) HapticFeedback.selectionClick();
    final targetValue = commit ? 1.0 : 0.0;
    final distance = (targetValue - _switchProgress.value).abs();
    final width = _switchScreenWidth > 0
        ? _switchScreenWidth
        : MediaQuery.sizeOf(context).width;
    final speed = math.max(
      width > 0 ? _switchVelocity.abs() / width : 0.0,
      2.5,
    ); // screens per second
    final ms = distance <= 0
        ? 0
        : (distance / speed * 1000).clamp(90, 280).round();
    _switchController.value = _switchProgress.value;
    _switchController
        .animateTo(
          targetValue,
          duration: Duration(milliseconds: ms),
          curve: Curves.easeOutCubic,
        )
        .whenComplete(() {
          if (!mounted) return;
          final target = _switchTargetIndex;
          if (commit && target != null && target != _activeIndex) {
            _finishSwitchCommit(target);
          } else {
            setState(_resetSwitchState);
          }
        });
  }

  /// Swaps the live webview underneath the fully-covering target face,
  /// then holds the overlay for two frames (so the platform view paints)
  /// before removing it — the reveal is seamless.
  void _finishSwitchCommit(int target) {
    setState(() {
      _activeIndex = target;
      _switchHolding = true;
      _switchActive = false;
      _switchProgress.value = 1;
    });
    _syncControlsZoom();
    _syncLoadProgressFor(_activeIndex);
    _showServerBanner(_servers[_activeIndex].name);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        setState(_resetSwitchState);
      });
    });
  }

  void _resetSwitchState() {
    _switchActive = false;
    _switchHolding = false;
    _switchCurrent = null;
    _switchTarget = null;
    _switchTargetIndex = null;
    _switchTargetProgress = 0;
    _switchProgress.value = 0;
    _switchDx = 0;
    _switchVelocity = 0;
    _switchCurrentBase = 0;
    _switchCurrentFailed = false;
    _switchTargetFailed = false;
    _switchShots.clear();
  }

  /// Animated programmatic switch (drawer server taps) — reuses the
  /// gesture transition: overlay fades/slides in over the live page, then
  /// the commit hand-off swaps the webviews seamlessly.
  Future<void> _animatedSwitchTo(int index) async {
    if (index == _activeIndex || _servers.length < 2) return;
    if (index < 0 || index >= _servers.length) return;
    if (_switchActive || _switchHolding) {
      // A gesture is in flight — fall back to the hard swap.
      setState(() => _activeIndex = index);
      _syncControlsZoom();
      return;
    }
    _switchDirection = index > _activeIndex ? 1 : -1;
    _switchTargetIndex = index;
    _switchTargetProgress = 0;
    _switchVelocity = 0;
    _switchProgress.value = 0;
    _switchCurrentBase = 0;
    _switchShots.clear();
    _switchCurrentFailed = _webviewFailed(_activeIndex);
    _switchTargetFailed = _webviewFailed(index);
    setState(() {
      _switchActive = true;
      _switchCurrent = null;
      _switchTarget = null;
    });
    if (!_switchCurrentFailed) _ensureShot(_activeIndex, isCurrent: true);
    if (!_switchTargetFailed) _ensureShot(index);
    _switchController.value = 0;
    await _switchController.animateTo(
      1.0,
      duration: const Duration(milliseconds: 320),
      curve: Curves.easeInOutCubic,
    );
    if (!mounted) return;
    if (_switchTargetIndex == index) {
      _finishSwitchCommit(index);
    } else {
      setState(_resetSwitchState);
    }
  }

  // ---- Server-name banner ----------------------------------------------

  void _showServerBanner(String name) {
    _bannerTimer?.cancel();
    setState(() {
      _bannerName = name;
      _bannerVisible = true;
    });
    _bannerTimer = Timer(const Duration(seconds: 3), () {
      if (!mounted) return;
      setState(() => _bannerVisible = false);
      _bannerTimer = Timer(const Duration(milliseconds: 400), () {
        if (!mounted) return;
        setState(() => _bannerName = null);
      });
    });
  }

  void _openDrawer() => _scaffoldKey.currentState?.openDrawer();

  void _closeDrawer() => _scaffoldKey.currentState?.closeDrawer();

  Future<void> _init() async {
    List<Server> servers;
    try {
      servers = await widget.store.load();
    } catch (_) {
      // Corrupt/missing data falls back to an empty list — no crash.
      servers = const [];
    }
    if (!mounted) return;
    setState(() {
      _servers = servers;
      _activeIndex = 0;
      _loaded = true;
    });
    _syncDirectProbing();
    _syncControlsZoom();
    _syncLoadProgressFor(_activeIndex);
  }

  Future<void> _loadSettings() async {
    final store = widget.settingsStore;
    final values = await Future.wait([
      store.loadDebugOverlay(),
      store.loadVoiceEnabled(),
      store.loadVpnConfig(),
      store.loadPttFeedback(),
      store.loadPttPreview(),
      store.loadPttSoundVolume(),
      store.loadVoiceAutoFocus(),
      store.loadVoiceAutoSend(),
      store.loadVoiceLanguages(),
      store.loadAiEnabled(),
      store.loadAiProvider(),
      store.loadAiModel(),
      store.loadAiEndpoint(),
      store.loadAiApiKey(),
      store.loadAiTemperature(),
      store.loadAiApplyMode(),
      store.loadAiThinking(),
      store.loadDrawerZoneTop(),
      store.loadDrawerZoneHeight(),
      store.loadDrawerSwipe(),
      store.loadSwitchZoneBottom(),
      store.loadSwitchZoneHeight(),
      store.loadSwitchSwipe(),
      store.loadVpnEnabled(),
      store.loadVpnReloadDelay(),
      store.loadAiSecondButton(),
      store.loadKeepScreenOn(),
    ]);
    if (!mounted) return;
    setState(() {
      _debugOverlay = values[0] as bool;
      _voiceEnabled = values[1] as bool;
      _vpnConfig = values[2] as String;
      _pttFeedback = values[3] as String;
      _pttPreview = values[4] as bool;
      _pttSoundVolume = values[5] as int;
      _voiceAutoFocus = values[6] as bool;
      _voiceAutoSend = values[7] as bool;
      _voiceLanguages = values[8] as List<String>;
      _aiEnabled = values[9] as bool;
      _aiProvider = values[10] as String;
      _aiModel = values[11] as String;
      _aiEndpoint = values[12] as String;
      _aiApiKey = values[13] as String;
      _aiTemperature = values[14] as double;
      _aiApplyMode = values[15] as AiApplyMode;
      _aiThinking = values[16] as bool;
      _drawerZoneTop = values[17] as int;
      _drawerZoneHeight = values[18] as int;
      _drawerSwipe = values[19] as int;
      _switchZoneBottom = values[20] as int;
      _switchZoneHeight = values[21] as int;
      _switchCommitFraction = (values[22] as int) / 100;
      _vpnEnabled = values[23] as bool;
      _vpnReloadDelaySeconds = values[24] as int;
      _aiSecondButton = values[25] as bool;
      _keepScreenOn = values[26] as bool;
      _settingsLoaded = true;
    });
    _syncDirectProbing();
    // Re-applied on every settings load (startup + returning from
    // Settings), so a toggle takes effect right away.
    const ScreenAwake().setKeepScreenOn(_keepScreenOn);
  }

  // ---- Voice input (push-to-talk) ----------------------------------------

  /// Runs the insertion script on the ACTIVE server's webview.
  Future<bool> _evaluateVoiceScript(String script) async {
    if (_servers.isEmpty || _activeIndex >= _servers.length) return false;
    final server = _servers[_activeIndex];
    final key = _webViewKeys['${server.id}|${server.url}|${server.pcMode}'];
    return key?.currentState?.evaluate(script) ?? false;
  }

  void _showVoiceMessage(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  /// The VPN indicator only shows once a profile has been imported.
  bool get _vpnProfileConfigured => _vpnConfig.isNotEmpty;

  String get _vpnStateLabel => _vpnReconnecting
      ? 'Reconnecting…'
      : switch (_vpn.state) {
          VpnConnectionState.connected => 'Connected',
          VpnConnectionState.connecting => 'Connecting…',
          VpnConnectionState.disconnecting => 'Disconnecting…',
          VpnConnectionState.error => 'Error',
          VpnConnectionState.disconnected => 'Disconnected',
        };

  /// The active page's profile: where dictation and AI editing type, or
  /// null for pages without a chat composer (VS Code, plain pages).
  PageProfile? get _activeProfile =>
      _servers.isEmpty || _activeIndex >= _servers.length
      ? null
      : pageProfileFor(_servers[_activeIndex].type);

  String get _composerSelector =>
      _activeProfile?.composerSelector ?? kOpencodeComposerSelector;

  bool get _editorHandlesInput => _activeProfile?.editorHandlesInput ?? false;

  /// The mic button is only useful on pages with a chat composer (the
  /// element dictation types into).
  bool get _voiceButtonVisible => _voiceEnabled && _activeProfile != null;

  void _voiceStart([PttMode mode = PttMode.smart]) {
    _pressFeedback();
    _speech.start(
      autoFocus: _voiceAutoFocus,
      autoSend: _voiceAutoSend,
      languages: _voiceLanguages,
      mode: mode,
    );
  }

  void _voiceEnd() {
    _releaseFeedback();
    _speech.stop();
  }

  /// Mode of the plain mic:
  /// pure dictation when the separate AI button is shown, else smart.
  PttMode get _micMode =>
      _aiSecondButton && _aiEnabled ? PttMode.dictate : PttMode.smart;

  // ---- AI editing assistant ----------------------------------------------

  /// Entry point for a recognized dictation result. What happens depends
  /// on the session's [PttMode]:
  ///
  /// - [PttMode.dictate] (the normal mic when two buttons are shown):
  ///   plain insert, never AI.
  /// - [PttMode.aiEdit] (the AI button): treat the speech as an editing
  ///   instruction — analyzed by the LLM and applied per the apply mode
  ///   (Smart: light fixes silently with Undo, the rest via the card next
  ///   to the dock); an empty composer falls back to plain insert.
  /// - [PttMode.smart] (single-button mode): AI edit when the assistant
  ///   is enabled, plain insert otherwise.
  ///
  /// While a card is open, ANY dictation answers / refines it. The AI
  /// flow runs detached from the PTT session (the mic stays free).
  ///
  /// Returns true when the result was handled (inserted, handed to the
  /// AI flow, or a reply); false only when a plain insert failed — the
  /// caller reports it as insert-failed.
  Future<bool> _processVoiceResult(
    String text,
    bool autoFocus,
    bool autoSend,
    PttMode mode,
  ) async {
    Future<bool> insert() => _evaluateVoiceScript(
      buildInsertScript(
        text: text,
        keepFocus: autoFocus,
        autoSend: autoSend,
        composerSelector: _composerSelector,
        editorHandlesInput: _editorHandlesInput,
      ),
    );
    switch (routeDictation(
      awaitingVoice: _aiBubble.awaitingVoice,
      aiThinking: _aiBubble.isThinking,
      routeToAi: shouldRouteToAi(mode: mode, aiEnabled: _aiEnabled),
    )) {
      case DictationRoute.replyToCard:
        _aiBubble.voiceReply(text);
        return true;
      case DictationRoute.busy:
        _showVoiceMessage('The AI is still working on your last request.');
        return true;
      case DictationRoute.insert:
        return insert();
      case DictationRoute.ai:
        break;
    }
    final existing = await _readComposerText();
    if (existing == null) {
      _showVoiceMessage('Could not read the chat input.');
      return true;
    }
    // Nothing to edit — the dictation is the message itself.
    if (existing.trim().isEmpty) return insert();
    // Detached from the PTT session: the mic is free again right away, so
    // the user can hold it to answer / refine the card.
    unawaited(_runAiFlow(text, insert));
    return true;
  }

  /// One Smart-apply round for [instruction] on the active server.
  Future<void> _runAiFlow(
    String instruction,
    Future<bool> Function() insertFallback,
  ) async {
    final serverId = _activeServerId;
    _aiFlowServerId = serverId;
    // Each flow has its own token: cancelling/dismissing drops exactly
    // this flow, never the one the user starts right after.
    final flowId = _aiBubble.beginFlow();
    final flow = VoiceEditFlow(
      readComposer: _readComposerText,
      analyze: _analyzeAiEdit,
      apply: (text) => _applyAiEditOn(serverId, text),
      present: _aiBubble.present,
      settings: _currentAiSettings,
      previousInstruction: _lastAiInstruction,
      onError: _showVoiceMessage,
      onApplied: (edit) => _onAiApplied(serverId, edit),
      onNoChange: (message) =>
          _aiBubble.showToast(message, icon: Icons.info_outline_rounded),
      onThinking: (thinking) => thinking
          ? _aiBubble.startThinking(flowId)
          : _aiBubble.stopThinking(flowId),
      isCancelled: () => _aiBubble.isCancelled(flowId),
    );
    _lastAiInstruction = instruction;
    final outcome = await flow.process(instruction);
    // The composer emptied meanwhile: insert the dictation as is.
    if (outcome == VoiceEditOutcome.empty && mounted) await insertFallback();
  }

  String? get _activeServerId =>
      _servers.isEmpty || _activeIndex >= _servers.length
      ? null
      : _servers[_activeIndex].id;

  /// Applies an AI edit only while [serverId] is still the active server
  /// (the user may have switched while the AI was thinking).
  Future<bool> _applyAiEditOn(String? serverId, String text) async {
    if (!mounted || _activeServerId != serverId) return false;
    return _applyAiEdit(text);
  }

  /// "✓ Fixed 2 typos · Undo": Undo restores the exact previous text.
  void _onAiApplied(String? serverId, AiAppliedEdit edit) {
    if (!mounted) return;
    _aiBubble.showToast(
      edit.summary,
      onUndo: () async {
        // Only while the composer still holds exactly the AI's text —
        // never wipe what the user typed after the edit.
        final now = await _readComposerText();
        if (now == null || now.trim() != edit.newText.trim()) {
          _showVoiceMessage('The text changed since the edit — Undo skipped.');
          return;
        }
        if (await _applyAiEditOn(serverId, edit.previousText)) {
          _aiBubble.showToast('Undone', icon: Icons.undo_rounded);
        } else {
          _showVoiceMessage('Could not undo the AI edit.');
        }
      },
    );
  }

  /// "Edit manually" / "Type an answer" on a card: the full editor sheet.
  /// Closing the sheet without a choice keeps the card open.
  Future<void> _editAiProposalManually(AiEditPreview preview) async {
    final result = await _showAiEditPopup(preview);
    if (result is! AiEditCancel) _aiBubble.decide(result);
  }

  /// Reads the ACTIVE server's composer content (null when unavailable).
  Future<String?> _readComposerText() async {
    if (_servers.isEmpty || _activeIndex >= _servers.length) return null;
    final server = _servers[_activeIndex];
    final key = _webViewKeys['${server.id}|${server.url}|${server.pcMode}'];
    return key?.currentState?.evaluateText(
      buildReadScript(
        composerSelector: _composerSelector,
        editorHandlesInput: _editorHandlesInput,
      ),
    );
  }

  Future<AiEditOutcome> _analyzeAiEdit(
    String existing,
    String instruction, {
    String? question,
    String? answer,
    String? previousInstruction,
  }) async {
    final settings = _currentAiSettings;
    // Clients are cached: their shared HttpClient keeps the TLS connection
    // alive between dictations (see _HttpLlmClient).
    final client = settings.provider.isAnthropic
        ? _anthropicClient
        : _openAiCompatibleClient;
    final outcome = await AiEditController(client: client).analyze(
      existingText: existing,
      instruction: instruction,
      settings: settings,
      question: question,
      answer: answer,
      previousInstruction: previousInstruction,
    );
    // Diagnosability: what went into the LLM call and what came back
    // (logcat only; no key is ever logged).
    debugPrint(
      '[ai-edit] existing=${_truncateForLog(existing)} '
      'instruction=${_truncateForLog(instruction)} '
      'action=${outcome.action} conf=${outcome.confidence} '
      'result=${_truncateForLog(outcome.result)}',
    );
    return outcome;
  }

  static String _truncateForLog(String value, {int max = 120}) {
    if (value.length <= max) return value;
    return '${value.substring(0, max)}…(${value.length}ch)';
  }

  /// Replaces the composer content with the final text. Never sends the
  /// message and never grabs focus — an applied edit is for review, not
  /// for firing.
  Future<bool> _applyAiEdit(String text) => _evaluateVoiceScript(
    buildInsertScript(
      text: text,
      replace: true,
      keepFocus: false,
      composerSelector: _composerSelector,
      editorHandlesInput: _editorHandlesInput,
    ),
  );

  Future<AiEditPopupResult> _showAiEditPopup(AiEditPreview preview) async {
    if (!mounted) return const AiEditCancel();
    // The PTT session pinned the soft-input mode to hidden and hides the
    // IME; done() restores it. The popup has text fields (Edit manually,
    // type your own clarify answer), so release the keyboard BEFORE
    // showing it — otherwise the user cannot type at all on device.
    // (SpeechController also calls done() after the flow — harmless twice.)
    _speechService.done();
    return await showModalBottomSheet<AiEditPopupResult>(
          context: context,
          isScrollControlled: true,
          builder: (context) => AiEditPopup(preview: preview),
        ) ??
        const AiEditCancel();
  }

  AiSettings get _currentAiSettings => AiSettings(
    enabled: _aiEnabled,
    providerId: _aiProvider,
    model: _aiModel,
    endpoint: _aiEndpoint,
    apiKey: _aiApiKey,
    temperature: _aiTemperature,
    applyMode: _aiApplyMode,
    thinking: _aiThinking,
  );

  /// Vibrates or clicks on press/release (Settings > Voice Input).
  void _pressFeedback() {
    switch (_pttFeedback) {
      case 'vibrate':
        HapticFeedback.mediumImpact();
      case 'sound':
        _playClick();
    }
  }

  void _releaseFeedback() {
    switch (_pttFeedback) {
      case 'vibrate':
        HapticFeedback.lightImpact();
      case 'sound':
        _playClick();
    }
  }

  /// The press/release click, at the configured volume.
  void _playClick() {
    NativeSpeechService().playClick(_pttSoundVolume / 100.0);
  }

  // ---- VPN -----------------------------------------------------------------

  Future<void> _initVpn() async {
    await _vpn.initialize();
    if (!mounted) return;
    // Auto-connect on launch only when the VPN is enabled; the server
    // pages then wait (see _vpnPauseServerLoading) until the tunnel is up.
    if (!await widget.settingsStore.loadVpnEnabled()) return;
    // Up already: the VPN's service goes on when codeview's screen is
    // closed. Dialing again would only cut it.
    if (!mounted || _vpn.isConnected) return;
    _connectConfiguredVpn();
  }

  /// The ONE connect path: reads profile + credentials from the settings
  /// store and dials. Used by the launch auto-connect, the drawer toggle,
  /// the Settings connect/import buttons, and the auto-reconnect retries.
  Future<void> _connectConfiguredVpn() async {
    final store = widget.settingsStore;
    final config = await store.loadVpnConfig();
    if (!mounted || config.isEmpty) return;
    final name = await store.loadVpnName();
    final username = await store.loadVpnUsername();
    final password = await store.loadVpnPassword();
    if (!mounted) return;
    // A profile imported in Settings: from here on the pages wait for its
    // tunnel (they must not run without it, see lib/vpn/stuck_pages.dart).
    if (config != _vpnConfig) setState(() => _vpnConfig = config);
    _vpnReconnectTimer?.cancel();
    _vpnReconnectTimer = null;
    _vpnConnectTimer?.cancel();
    _vpnConnectTimer = Timer(_vpnConnectTimeout, _onVpnConnectTimeout);
    _vpn.connect(
      config,
      name,
      username: username.isEmpty ? null : username,
      password: password.isEmpty ? null : password,
    );
  }

  /// True while the connected indicator is being shown as a brief hint
  /// (3s after the tunnel comes up), before it hides.
  bool _vpnConnectedHint = false;
  Timer? _vpnHintTimer;

  /// Whether the server pages may load: false while the VPN is connecting
  /// AND for the configured delay after it connects (the tunnel's routes
  /// need a moment to settle).
  bool _vpnLoadReady = false;
  Timer? _vpnLoadTimer;
  int _vpnReloadDelaySeconds = 2;

  /// The pages have been released after a connect at least once this run.
  bool _vpnFirstLoadDone = false;

  /// A connect failed (error) since the tunnel was last up: the pages are
  /// shown through the retries instead of being held (a VPN that cannot
  /// connect must not keep them away).
  bool _vpnConnectFailed = false;

  /// Clears webview connections stuck after a connect (by a restart); see
  /// lib/vpn/stuck_pages.dart.
  late final StuckPagesCheck _stuckPages = StuckPagesCheck(
    probe: widget.serverProbe ?? probeServer,
  );
  Timer? _stuckCheckTimer;

  /// A restart found necessary while codeview was in the background: it
  /// waits for codeview to be back (Android does not let a background app
  /// start itself).
  bool _stuckRestartPending = false;

  /// How long after the pages are released the stuck check looks: a
  /// healthy page has its first answer long before.
  static const Duration _stuckCheckDelay = Duration(seconds: 8);

  /// The VPN settings (profile, switch) are loaded: until then nothing
  /// may load, as they decide whether the pages must wait for the tunnel.
  bool _settingsLoaded = false;

  /// Direct checks (server id → its PC answered) made while the tunnel is
  /// down, for [_directOnly]. Missing: not checked yet.
  final Map<String, bool> _direct = {};
  Timer? _directProbeTimer;
  bool _directProbing = false;
  static const Duration _directProbeEvery = Duration(seconds: 10);

  /// The VPN was just switched off: its tunnel is still going, and a
  /// check now would pass through it. Cleared when the engine reports it
  /// gone, or after [_tunnelDownFallbackDelay].
  bool _awaitingTunnelDown = false;
  Timer? _tunnelDownFallback;
  static const Duration _tunnelDownFallbackDelay = Duration(seconds: 3);

  /// Auto-reconnect attempts since the last successful connect.
  int _vpnReconnectAttempts = 0;
  Timer? _vpnReconnectTimer;

  /// App-level connect timeout: engines that hang in 'connecting' would
  /// otherwise block the server pages forever.
  static const Duration _vpnConnectTimeout = Duration(seconds: 45);
  Timer? _vpnConnectTimer;

  /// Backoff for auto-reconnect (seconds), one entry per attempt; the last
  /// one repeats. It never gives up: a PC or router that was off for an
  /// hour must not need the user to switch the VPN off and on.
  static const List<int> _vpnRetryDelaysSeconds = [1, 2, 5, 15, 30, 60];

  /// True while a reconnect is scheduled — shown as 'Reconnecting…'.
  bool get _vpnReconnecting => _vpnReconnectTimer != null;

  /// Disconnect tapped in the VPN notification: switch the VPN off exactly
  /// like the drawer switch (a user decision — no auto-reconnect).
  void _onVpnNotificationDisconnect() {
    if (!mounted || !_vpnEnabled) return;
    _onVpnEnabledChanged(false);
    _showSnack('VPN disconnected');
  }

  void _onVpnChanged() {
    // Pages still live as the tunnel drops send their requests over the
    // other network: they may leave stuck connections.
    _notePagesWithoutTunnel();
    if (_awaitingTunnelDown && _vpn.state == VpnConnectionState.disconnected) {
      _awaitingTunnelDown = false;
      _tunnelDownFallback?.cancel();
    }
    final connected = _vpn.state == VpnConnectionState.connected;
    if (_vpn.state == VpnConnectionState.error) _vpnConnectFailed = true;
    if (_vpn.state == VpnConnectionState.connecting) {
      // An attempt runs: a planned one would cut it.
      _vpnReconnectTimer?.cancel();
      _vpnReconnectTimer = null;
    } else {
      // The attempt is over: its timeout must not replace the reason.
      _vpnConnectTimer?.cancel();
      _vpnConnectTimer = null;
    }
    if (!connected) _stuckCheckTimer?.cancel();
    if (connected && !_lastVpnConnected) {
      _vpnConnectFailed = false;
      _vpnReconnectAttempts = 0;
      _vpnReconnectTimer?.cancel();
      _vpnReconnectTimer = null;
      _vpnConnectTimer?.cancel();
      _vpnConnectTimer = null;
      // Tunnel up: flash the status pill for 3 seconds, then hide it.
      _vpnHintTimer?.cancel();
      _vpnConnectedHint = true;
      _vpnHintTimer = Timer(const Duration(seconds: 3), () {
        if (mounted) setState(() => _vpnConnectedHint = false);
      });
      // Hold the pages for the configured delay so the network settles,
      // then reveal (and reload) the servers.
      _vpnLoadTimer?.cancel();
      setState(() => _vpnLoadReady = false);
      if (_vpnReloadDelaySeconds <= 0) {
        _releasePagesAfterConnect();
      } else {
        _vpnLoadTimer = Timer(
          Duration(seconds: _vpnReloadDelaySeconds),
          _releasePagesAfterConnect,
        );
      }
    } else if (!connected) {
      // Left the connected state (drop/interruption/failure) — the pill
      // returns and the reconnect cycle may start.
      _vpnHintTimer?.cancel();
      _vpnConnectedHint = false;
      _vpnLoadTimer?.cancel();
      _vpnLoadReady = false;
      _scheduleVpnReconnect();
    }
    _lastVpnConnected = connected;
    _syncDirectProbing();
    // The body swaps between the webviews and the VPN-waiting view.
    if (mounted) setState(() {});
  }

  /// The tunnel is up and settled: the pages are created (they were held
  /// while it connected, so they start fresh) and, when pages ran without
  /// the tunnel shortly before, checked for stuck connections.
  void _releasePagesAfterConnect() {
    if (!mounted) return;
    setState(() {
      _vpnLoadReady = true;
      _vpnFirstLoadDone = true;
    });
    _stuckCheckTimer?.cancel();
    if (_stuckPages.mayBeStuck) {
      _stuckCheckTimer = Timer(_stuckCheckDelay, _checkStuckPages);
    }
  }

  /// Pages are shown without the tunnel (the VPN is off, failed, or idle):
  /// only those whose PC answers directly are created, the others get a
  /// notice. A page that cannot reach its PC keeps retrying, and those
  /// attempts block its connections for ~2 min even after the tunnel is
  /// back (lib/vpn/stuck_pages.dart).
  bool get _directOnly =>
      _vpnProfileConfigured &&
      !_vpnPauseServerLoading &&
      !(_vpnEnabled && _vpn.state == VpnConnectionState.connected);

  /// No tunnel to pass through: a direct check now tells the truth.
  bool get _tunnelGone =>
      !_awaitingTunnelDown && _vpn.state != VpnConnectionState.connected;

  /// Starts or stops the direct checks to match [_directOnly].
  void _syncDirectProbing() {
    if (!_directOnly) _direct.clear();
    final want = _loaded && _settingsLoaded && _directOnly && _tunnelGone;
    if (!want) {
      _directProbeTimer?.cancel();
      _directProbeTimer = null;
      return;
    }
    if (_directProbeTimer != null) return;
    _probeDirect();
    _directProbeTimer = Timer.periodic(
      _directProbeEvery,
      (_) => _probeDirect(),
    );
  }

  /// Checks the PCs not known to answer (a page, once shown, stays).
  Future<void> _probeDirect() async {
    if (_directProbing || !_directOnly || !_tunnelGone) return;
    _directProbing = true;
    try {
      final probe = widget.serverProbe ?? probeServer;
      final results = await Future.wait([
        for (final server in _servers)
          if (_direct[server.id] != true)
            () async {
              final url = Uri.tryParse(server.url);
              // Not a network address: nothing to check, just show it.
              if (url == null || url.host.isEmpty) return (server.id, true);
              return (server.id, await probe(url));
            }(),
      ]);
      if (!mounted || !_directOnly || !_tunnelGone) return;
      var changed = false;
      for (final (id, answers) in results) {
        if (_direct[id] != answers) {
          _direct[id] = answers;
          changed = true;
        }
      }
      if (changed) setState(() {});
    } finally {
      _directProbing = false;
    }
  }

  /// The tunnel dropped under live pages (not switched off: then the pages
  /// go first): their requests may now be stuck, see [_checkStuckPages].
  void _notePagesWithoutTunnel() {
    if (_vpnEnabled &&
        _lastVpnConnected &&
        _vpnLoadReady &&
        _vpn.state != VpnConnectionState.connected) {
      _stuckPages.pagesRanWithoutTunnel();
    }
  }

  /// Seconds after a connect: a page that still has no answer from a PC
  /// that answers directly is stuck behind connections made without the
  /// tunnel — only a restart clears them (lib/vpn/stuck_pages.dart).
  Future<void> _checkStuckPages() async {
    _stuckCheckTimer = null;
    if (!mounted || !_vpnLoadReady) return;
    if (_vpn.state != VpnConnectionState.connected) return;
    final pages = <PageLoadStatus>[];
    for (final server in _servers) {
      final url = Uri.tryParse(server.url);
      if (url == null || url.host.isEmpty) continue;
      final state = _webViewKeys['${server.id}|${server.url}|${server.pcMode}']
          ?.currentState;
      final waiting =
          widget.pageWaiting?.call(server) ?? state?.waitingForServer ?? false;
      pages.add(PageLoadStatus(url: url, waiting: waiting));
    }
    final lastRestart = await widget.settingsStore.loadStuckRestartAt();
    final stuck = await _stuckPages.shouldRestart(
      pages,
      lastRestart: lastRestart,
    );
    if (!stuck || !mounted) return;
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    if (lifecycle != null && lifecycle != AppLifecycleState.resumed) {
      _stuckRestartPending = true;
      return;
    }
    await widget.settingsStore.setStuckRestartAt(DateTime.now());
    debugPrint('[vpn] pages stuck after the connect: restarting codeview');
    _showSnack(
      'Connections stuck after the VPN connect — restarting codeview…',
    );
    await Future<void>.delayed(const Duration(milliseconds: 1500));
    if (!mounted) return;
    await (widget.restartApp ?? app_restart.restartApp)();
  }

  /// Schedules a backoff re-dial after an engine/network-caused drop.
  /// No-ops for deliberate user disconnects, when the VPN is disabled,
  /// without a profile, or when only the user can help (a refused password
  /// or permission: dialing on would lock the login or ask again).
  void _scheduleVpnReconnect() {
    if (!_vpnEnabled || !_vpnProfileConfigured) return;
    if (_vpn.userDisconnected || _vpn.failure != null) return;
    // An attempt is already running (or tearing down) — the state change
    // when it lands will re-trigger scheduling if needed.
    if (_vpn.state == VpnConnectionState.connecting ||
        _vpn.state == VpnConnectionState.disconnecting) {
      return;
    }
    _vpnReconnectTimer?.cancel();
    final delay =
        _vpnRetryDelaysSeconds[math.min(
          _vpnReconnectAttempts,
          _vpnRetryDelaysSeconds.length - 1,
        )];
    _vpnReconnectTimer = Timer(Duration(seconds: delay), () {
      if (!mounted) return;
      _vpnReconnectTimer = null;
      _vpnReconnectAttempts++;
      _connectConfiguredVpn();
    });
    if (mounted) setState(() {});
  }

  /// Back in codeview: a VPN that dropped meanwhile is dialed now, not when
  /// its next try is due (Android often refuses to start a VPN from the
  /// background, so the tries made there may all have failed).
  void _redialAfterResume() {
    if (!_vpnEnabled || !_vpnProfileConfigured) return;
    if (_vpn.userDisconnected || _vpn.failure != null) return;
    if (_vpn.state != VpnConnectionState.disconnected &&
        _vpn.state != VpnConnectionState.error) {
      return;
    }
    _vpnReconnectAttempts = 0;
    _connectConfiguredVpn();
  }

  void _onVpnConnectTimeout() {
    if (!mounted) return;
    _vpnConnectTimer = null;
    if (_vpn.state != VpnConnectionState.connecting) return;
    // Android's "allow this VPN?" question is open: the user decides how
    // long that takes.
    if (_vpn.waitingForPermission) {
      _vpnConnectTimer = Timer(_vpnConnectTimeout, _onVpnConnectTimeout);
      return;
    }
    // Sets the error state; _onVpnChanged then starts the retry cycle.
    _vpn.abortConnect(reason: 'Connection timed out.');
  }

  /// The status pill only shows while the VPN is connecting (or during
  /// the 3s connected flash), and again when there's an interruption or
  /// an error — not as a permanent "VPN on" label.
  bool get _vpnIndicatorVisible {
    if (!_vpnProfileConfigured || !_vpnEnabled) return false;
    return switch (_vpn.state) {
      VpnConnectionState.connected => _vpnConnectedHint,
      VpnConnectionState.connecting ||
      VpnConnectionState.disconnecting ||
      VpnConnectionState.error => true,
      VpnConnectionState.disconnected => true,
    };
  }

  /// Master switch in the drawer: enabling connects now (when a profile
  /// exists), disabling disconnects and lets servers load normally.
  void _onVpnEnabledChanged(bool enabled) {
    if (enabled) _vpnConnectFailed = false;
    _vpnReconnectTimer?.cancel();
    _vpnReconnectTimer = null;
    _vpnConnectTimer?.cancel();
    _vpnConnectTimer = null;
    _vpnReconnectAttempts = 0;
    _tunnelDownFallback?.cancel();
    _direct.clear();
    // Off: the pages become direct-only with nothing checked yet, so they
    // all give way (their webviews end) in this frame — BEFORE the tunnel
    // goes, leaving nothing to retry over the other network.
    _awaitingTunnelDown = !enabled;
    setState(() => _vpnEnabled = enabled);
    widget.settingsStore.setVpnEnabled(enabled);
    if (enabled) {
      _connectConfiguredVpn();
    } else {
      _disconnectAfterPagesGone();
    }
    _syncDirectProbing();
  }

  /// Disconnects once this frame (without the pages) is out and their
  /// webviews are destroyed; the direct checks start when the tunnel is
  /// gone (the engine says so, or [_tunnelDownFallbackDelay] later).
  Future<void> _disconnectAfterPagesGone() async {
    await WidgetsBinding.instance.endOfFrame;
    await Future<void>.delayed(const Duration(milliseconds: 300));
    if (!mounted || _vpnEnabled) return; // switched back on meanwhile
    _vpn.disconnect();
    _tunnelDownFallback?.cancel();
    _tunnelDownFallback = Timer(_tunnelDownFallbackDelay, () {
      _awaitingTunnelDown = false;
      _syncDirectProbing();
      if (mounted) setState(() {});
    });
  }

  /// Whether the server pages are held back (the VPN-waiting view instead)
  /// while the VPN is switched on but its tunnel is not up and settled: at
  /// launch, after the switch is turned on, and through a reconnect after a
  /// drop. A page live without the tunnel sends its requests over the
  /// phone's other network, where a PC behind the VPN never answers, and
  /// those attempts block the page's connections for ~2 min even after the
  /// tunnel is back (lib/vpn/stuck_pages.dart). Not held when a connect
  /// failed (error, and its retries): a VPN that cannot connect must not
  /// keep the pages away.
  bool get _vpnPauseServerLoading {
    if (!_vpnEnabled || !_vpnProfileConfigured || _vpnLoadReady) return false;
    if (_vpn.state == VpnConnectionState.error || _vpnConnectFailed) {
      return false;
    }
    // Idle: nothing connecting or scheduled (after this run's first
    // connect) — show the pages.
    if (_vpn.state == VpnConnectionState.disconnected &&
        !_vpnReconnecting &&
        _vpnFirstLoadDone) {
      return false;
    }
    return true;
  }

  // ---- System back -------------------------------------------------------

  /// System-back behavior (browser-style):
  ///
  /// 1. The active webview has history -> go back inside the page.
  /// 2. Otherwise the FIRST back shows a hint; a SECOND back within two
  ///    seconds exits the app.
  ///
  /// The drawer (local history) and pushed routes (Settings) are popped by
  /// the framework before this runs, so they keep their default behavior.
  Future<void> _handleSystemBack() async {
    // An open drawer is closed by back (the PopScope below intercepts the
    // framework's own drawer handling, so it must be done here).
    final scaffold = _scaffoldKey.currentState;
    if (scaffold != null && scaffold.isDrawerOpen) {
      scaffold.closeDrawer();
      return;
    }
    if (_servers.isNotEmpty && _activeIndex < _servers.length) {
      final server = _servers[_activeIndex];
      final key = _webViewKeys['${server.id}|${server.url}|${server.pcMode}'];
      final webview = key?.currentState;
      if (webview != null && await webview.canGoBack()) {
        await webview.goBack();
        return;
      }
    }
    final now = DateTime.now();
    if (_lastBackPress != null &&
        now.difference(_lastBackPress!) < const Duration(seconds: 2)) {
      SystemNavigator.pop();
      return;
    }
    _lastBackPress = now;
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(const SnackBar(content: Text('Press back again to exit')));
  }

  // ---- Browser (temporary tabs + bookmarks) ------------------------------

  ServerWebViewState? get _activeWebView {
    if (_servers.isEmpty || _activeIndex >= _servers.length) return null;
    final server = _servers[_activeIndex];
    return _webViewKeys['${server.id}|${server.url}|${server.pcMode}']
        ?.currentState;
  }

  void _webviewBack() => _activeWebView?.goBack();

  void _webviewForward() => _activeWebView?.goForward();

  void _showSnack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  /// Opens [raw] as a temporary tab (a closeable, persistent web page).
  Future<void> _openUrl(String raw) async {
    final url = normalizeUrl(raw);
    if (url == null) {
      _showSnack('Enter a valid URL, e.g. http://192.168.1.10:8080');
      return;
    }
    setState(() {
      _servers = [
        ..._servers,
        Server(
          id: DateTime.now().microsecondsSinceEpoch.toString(),
          name: displayNameForUrl(url),
          url: url,
          type: ServerType.web,
          temporary: true,
        ),
      ];
      _activeIndex = _servers.length - 1;
    });
    _syncControlsZoom();
    await _persist();
  }

  Future<void> _closeTemporary(Server server) async {
    setState(() {
      _servers = _servers.where((s) => s.id != server.id).toList();
      if (_activeIndex >= _servers.length) {
        _activeIndex = math.max(0, _servers.length - 1);
      }
    });
    _syncControlsZoom();
    await _persist();
  }

  Future<void> _showBookmarks() async {
    final bookmarks = await widget.bookmarksStore.load();
    if (!mounted) return;
    showModalBottomSheet<void>(
      context: context,
      builder: (context) => _BookmarksSheet(
        bookmarks: bookmarks,
        currentUrl: _servers.isEmpty ? null : _servers[_activeIndex].url,
        store: widget.bookmarksStore,
        onOpen: (url) {
          Navigator.of(context).pop();
          _openUrl(url);
        },
        onBookmarkCurrent: () async {
          final server = _servers[_activeIndex];
          final updated = [
            ...bookmarks.where((b) => b.url != server.url),
            Bookmark(name: displayNameForUrl(server.url), url: server.url),
          ];
          await widget.bookmarksStore.save(updated);
          if (!context.mounted) return;
          Navigator.of(context).pop();
          _showSnack('Bookmarked ${displayNameForUrl(server.url)}');
        },
      ),
    );
  }

  /// Drawer width (Flutter's default); the header-in-the-band check needs
  /// it.
  static const double _drawerWidth = 304;

  /// The left menu, laid out so the server list gets the room:
  ///
  /// - **Header** ("Servers" + add) inside the top band the camera cutout
  ///   reserves (the app is immersive, so it is otherwise empty), unless
  ///   the camera hole sits over the title or the button: then below it.
  /// - **Servers**: one line each (name · address); Edit / Copy address /
  ///   Delete in a ⋮ menu (or a long-press); temporary tabs close with ✕.
  /// - **Page tools** for the current server (reload, PC mode, zoom).
  /// - **One strip**: VPN switch, GoProxy, Browser, Settings.
  Widget _buildDrawer(BuildContext context) {
    final mq = MediaQuery.of(context);
    final band = mq.padding.top;
    final inBand = band >= 28 && !_cutoutOverHeader(mq, band);
    return SafeArea(
      top: false,
      child: Column(
        children: [
          SizedBox(height: inBand ? 0 : band),
          SizedBox(
            height: inBand ? band : 48,
            child: Row(
              children: [
                const SizedBox(width: 20),
                Text('Servers', style: Theme.of(context).textTheme.titleMedium),
                const Spacer(),
                IconButton(
                  icon: const Icon(Icons.add),
                  tooltip: 'Add server',
                  visualDensity: VisualDensity.compact,
                  onPressed: _addServer,
                ),
                const SizedBox(width: 4),
              ],
            ),
          ),
          // The browser panel: back/forward, bookmarks and a URL field
          // (auto-focused so typing can start right away). Near the TOP so
          // the keyboard never covers it.
          if (_browserOpen) ...[
            const Divider(height: 1),
            _BrowserBar(
              autofocus: true,
              enabled: _servers.isNotEmpty,
              onBack: _webviewBack,
              onForward: _webviewForward,
              onBookmarks: _showBookmarks,
              onOpenUrl: (url) {
                _openUrl(url);
                setState(() => _browserOpen = false);
                _scaffoldKey.currentState?.closeDrawer();
              },
            ),
          ],
          const Divider(height: 1),
          Expanded(
            child: ListView.builder(
              padding: const EdgeInsets.symmetric(vertical: 4),
              itemCount: _servers.length,
              itemBuilder: (context, index) {
                final server = _servers[index];
                return _ServerRow(
                  key: Key('server-row-${server.id}'),
                  server: server,
                  selected: index == _activeIndex,
                  onTap: () {
                    Navigator.of(context).pop();
                    _animatedSwitchTo(index);
                  },
                  onClose: () => _closeTemporary(server),
                  onEdit: () => _editServer(server),
                  onDelete: () => _deleteServer(server),
                );
              },
            ),
          ),
          const Divider(height: 1),
          // Page tools for the current server: reload, PC mode, zoom.
          _WebControlsBar(
            controls: _controls,
            pcMode: _servers.isEmpty ? false : _servers[_activeIndex].pcMode,
            enabled: _servers.isNotEmpty,
            onPcModeChanged: _togglePcMode,
          ),
          _DrawerStrip(
            vpnEnabled: _vpnEnabled,
            vpnState: _vpnEnabled ? _vpnStateLabel : 'Off',
            onVpnChanged: _onVpnEnabledChanged,
            goProxy: _goProxy,
            onGoProxy: _openGoProxy,
            browserOpen: _browserOpen,
            onBrowser: () => setState(() => _browserOpen = !_browserOpen),
            onSettings: _openSettings,
          ),
        ],
      ),
    );
  }

  /// A camera cutout over the header's title or its add button (in the
  /// drawer's top band).
  static bool _cutoutOverHeader(MediaQueryData mq, double band) {
    const title = Rect.fromLTWH(0, 0, 140, 1);
    const add = Rect.fromLTWH(_drawerWidth - 56, 0, 56, 1);
    for (final f in mq.displayFeatures) {
      if (f.type != DisplayFeatureType.cutout) continue;
      final hole = f.bounds;
      if (hole.top >= band) continue;
      final span = Rect.fromLTRB(hole.left, 0, hole.right, 1);
      if (span.overlaps(title) || span.overlaps(add)) return true;
    }
    return false;
  }

  /// DSH answered "sign in" for [server]: get a login link from GoProxy.
  /// When the PC's address changed, the server follows it first (DSH's
  /// cookie is bound to host:port), so the link loads in the server's new
  /// webview. Null = a link is on its way; else the notice to show.
  Future<DshNotice?> _onDshSignIn(Server server, {required bool force}) async {
    final result = await _dshSignIn.run(server, force: force);
    if (!mounted) return null;
    switch (result) {
      case DshNotice():
        return result;
      case DshSignInLoad(:final link, :final serverUrl):
        final current = _servers.where((s) => s.id == server.id).firstOrNull;
        if (current == null) return null;
        setState(() {
          if (serverUrl != current.url) {
            _servers = [
              for (final s in _servers)
                if (s.id == server.id) s.copyWith(url: serverUrl) else s,
            ];
          }
          _signInLinks[server.id] = DshLink(link);
        });
        if (serverUrl != current.url) await _persist();
        return null;
    }
  }

  /// Drawer → GoProxy: the dashboard (Overview, Stats, Sessions, PCs).
  Future<void> _openGoProxy() async {
    _scaffoldKey.currentState?.closeDrawer();
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (routeContext) => GoProxyScreen(
          controller: _goProxy,
          onOpenPc: (machine) => _openGoProxyPc(routeContext, machine),
          onOpenDsh: (machine) => _openGoProxyDsh(routeContext, machine),
          onImportPcs: () => _importGoProxyPcsInteractive(routeContext),
          onOpenWebUi: () {
            Navigator.of(routeContext).popUntil((r) => r.isFirst);
            _openUrl(_goProxy.connection.adminUrl);
          },
          onOpenUrl: (url) {
            Navigator.of(routeContext).popUntil((r) => r.isFirst);
            _openUrl(url);
          },
        ),
      ),
    );
  }

  /// Merges GoProxy's Remote PCs into the servers (web [session] needed
  /// to read the web UI passwords) and persists the result.
  Future<PcImportPlan> _applyGoProxyImport(
    GoProxyClient session,
    String? adminPassword,
  ) async {
    final plan = await importGoProxyPcs(
      session: session,
      existing: _servers,
      adminPassword: adminPassword,
    );
    if (!mounted) return plan;
    setState(() {
      _servers = plan.servers;
      _activeIndex = _servers.isEmpty
          ? 0
          : _activeIndex.clamp(0, _servers.length - 1);
    });
    _syncControlsZoom();
    await _persist();
    return plan;
  }

  /// "Add / update all": imports with GoProxy's web session (asks the admin
  /// password only when there is none, or GoProxy wants it again; never
  /// stored). Returns a summary for a snackbar.
  Future<String?> _importGoProxyPcsInteractive(BuildContext context) async {
    try {
      final plan = await _goProxy.withWeb(
        () => askGoProxyAdminPassword(
          context,
          username: _goProxy.connection.username,
        ),
        _applyGoProxyImport,
      );
      return plan?.summary;
    } on GoProxyException catch (e) {
      return e.message;
    }
  }

  int _serverIndexForPc(GpMachine machine) {
    final byId = _servers.indexWhere(
      (s) => s.id == importedServerId(machine.id),
    );
    if (byId >= 0) return byId;
    final url = Uri.tryParse(machine.webUiUrl);
    return _servers.indexWhere((s) {
      final u = Uri.tryParse(s.url);
      return s.type == ServerType.opencode &&
          u != null &&
          url != null &&
          u.host == url.host &&
          u.port == url.port;
    });
  }

  int _serverIndexForDsh(GpMachine machine) {
    final byId = _servers.indexWhere(
      (s) => s.id == importedDshServerId(machine.id),
    );
    if (byId >= 0) return byId;
    final url = Uri.tryParse(machine.dshUrl);
    return _servers.indexWhere((s) {
      final u = Uri.tryParse(s.url);
      return s.type == ServerType.dsh &&
          u != null &&
          url != null &&
          u.host == url.host &&
          u.port == url.port;
    });
  }

  /// "Open DSH" on a Remote PC: switch to its DSH server (importing the
  /// PCs first when it is not in codeview yet, or when DSH now answers only
  /// on the PC itself and its server still has the PC's address).
  Future<void> _openGoProxyDsh(BuildContext context, GpMachine machine) async {
    bool usable(int i) =>
        i >= 0 && (machine.dshOpenable || isDshThroughGoProxy(_servers[i].url));
    var index = _serverIndexForDsh(machine);
    if (!usable(index)) {
      final summary = await _importGoProxyPcsInteractive(context);
      if (summary != null && context.mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(summary)));
      }
      index = _serverIndexForDsh(machine);
      if (!usable(index)) return;
    }
    if (!context.mounted) return;
    Navigator.of(context).popUntil((r) => r.isFirst);
    if (mounted) await _animatedSwitchTo(index);
  }

  /// "Open" on a Remote PC: switch to its server (importing it first when
  /// it is not in codeview yet).
  Future<void> _openGoProxyPc(BuildContext context, GpMachine machine) async {
    var index = _serverIndexForPc(machine);
    if (index < 0) {
      final summary = await _importGoProxyPcsInteractive(context);
      if (summary != null && context.mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(summary)));
      }
      index = _serverIndexForPc(machine);
      if (index < 0) return;
    }
    if (context.mounted) Navigator.of(context).pop();
    if (mounted) await _animatedSwitchTo(index);
  }

  Future<void> _openSettings() async {
    _scaffoldKey.currentState?.closeDrawer();
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => SettingsScreen(
          store: widget.settingsStore,
          vpnController: _vpn,
          onVpnSwitch: _onVpnEnabledChanged,
          goProxy: _goProxy,
          onGoProxyImport: _applyGoProxyImport,
          onOpenGoProxyWebUi: (url) {
            Navigator.of(context).pop();
            _openUrl(url);
          },
        ),
      ),
    );
    // Re-read in case the user changed a setting.
    await _loadSettings();
    // The VPN tab can import/remove profiles and toggle the tunnel —
    // re-run the connect bookkeeping so the runtime matches the settings.
    _reconcileVpnAfterSettings();
  }

  /// After the settings screen: a VPN that is on and has a profile must be
  /// up, on its way, or waiting for its next try.
  void _reconcileVpnAfterSettings() {
    if (!mounted) return;
    _syncDirectProbing();
    if (!_vpnReconnecting) _redialAfterResume();
  }

  Future<void> _persist() async {
    // A server added or changed while pages are direct-only gets checked.
    if (_directOnly) _probeDirect();
    try {
      await widget.store.save(_servers);
    } catch (_) {
      // v1: swallow save failures — a failing store must not crash the UI.
    }
  }

  Future<void> _addServer() async {
    final result = await showServerFormSheet(context);
    if (result == null) return;
    if (!mounted) return;
    final server = result.server;
    setState(() {
      _servers = [..._servers, server];
      _activeIndex = _servers.length - 1;
      final link = result.signInLink;
      if (link != null) _signInLinks[server.id] = DshLink(link);
    });
    _syncControlsZoom();
    await _persist();
  }

  Future<void> _editServer(Server server) async {
    final result = await showServerFormSheet(context, existing: server);
    if (result == null) return;
    if (!mounted) return;
    final updated = result.server;
    setState(() {
      _servers = [
        for (final s in _servers)
          if (s.id == server.id) updated else s,
      ];
      final link = result.signInLink;
      if (link != null) _signInLinks[server.id] = DshLink(link);
    });
    await _persist();
  }

  Future<void> _deleteServer(Server server) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete server?'),
        content: Text('Remove "${server.name}"?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    if (!mounted) return;
    setState(() {
      _servers = _servers.where((s) => s.id != server.id).toList();
      // Never -1: an empty list keeps 0, so a list filled later (an
      // import) is not read at index -1.
      if (_activeIndex >= _servers.length) {
        _activeIndex = math.max(0, _servers.length - 1);
      }
    });
    _syncControlsZoom();
    await _persist();
  }

  /// Reflects the ACTIVE server's webview load progress (0..1); called by
  /// the active webview's [ServerWebView.onLoadProgress].
  void _onLoadProgress(int progress) {
    final p = (progress / 100).clamp(0.0, 1.0);
    if (p != _loadProgress.value) _loadProgress.value = p;
  }

  /// Sets the bar's initial value when [index] becomes active: a page that
  /// already loaded keeps the bar hidden, one still loading starts it at 0
  /// (live progress events then drive it).
  void _syncLoadProgressFor(int index) {
    if (index < 0 || index >= _servers.length) {
      _loadProgress.value = 1;
      return;
    }
    final server = _servers[index];
    final state = _webViewKeys['${server.id}|${server.url}|${server.pcMode}']
        ?.currentState;
    _loadProgress.value = (state == null || state.hasLoaded) ? 1.0 : 0.0;
  }

  Widget _webViewFor(Server server, int index) {
    final key = _webViewKeys.putIfAbsent(
      '${server.id}|${server.url}|${server.pcMode}',
      GlobalKey<ServerWebViewState>.new,
    );
    if (widget.webViewBuilder != null) {
      return widget.webViewBuilder!(
        server,
        index == _activeIndex ? _controls : null,
      );
    }
    return ServerWebView(
      key: key,
      server: server,
      controls: index == _activeIndex ? _controls : null,
      // Persist a manually entered opencode/VS Code password into the
      // server config so every future session auto-submits it.
      onManualAuth: (password) {
        setState(() {
          _servers = [
            for (final s in _servers)
              if (s.id == server.id) s.copyWith(password: password) else s,
          ];
        });
        _persist();
      },
      // Links to other sites (and target=_blank windows) become
      // closeable temporary tabs inside the app.
      onOpenExternalUrl: _openUrl,
      // Load progress drives the top loading bar (active server only).
      onLoadProgress: index == _activeIndex ? _onLoadProgress : null,
      // DSH sign-in: a link from GoProxy, loaded once.
      onSignInRequired: ({required bool force}) =>
          _onDshSignIn(server, force: force),
      signInLink: _signInLinks[server.id],
      onSignInLinkUsed: () => _signInLinks.remove(server.id),
      onOpenGoProxy: _openGoProxy,
      // opencode bottom sheets push the PTT dock out of the way.
      onBottomSheetChanged: (open) {
        if (!mounted) return;
        final changed = open
            ? _bottomSheetServers.add(server.id)
            : _bottomSheetServers.remove(server.id);
        if (changed) setState(() {});
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    // The bubble belongs to the server its flow started on: switching away
    // (or leaving OpenCode) closes it; an open card resolves as cancelled
    // and a running analysis is dropped.
    if (_aiBubble.kind != AiBubbleKind.hidden &&
        (_activeServerId != _aiFlowServerId || !_voiceButtonVisible)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _aiBubble.dismiss();
      });
    }
    if (!_loaded || !_settingsLoaded) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    return PopScope(
      // Back is handled here (webview history first, then double-back to
      // exit); the drawer and pushed routes keep their default behavior.
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        _handleSystemBack();
      },
      child: Scaffold(
        key: _scaffoldKey,
        // The GoProxy row is fresh whenever the drawer opens (no polling).
        onDrawerChanged: (open) {
          if (open) _goProxy.refresh();
        },
        drawer: Drawer(child: _buildDrawer(context)),
        body: Stack(
          fit: StackFit.expand,
          children: [
            if (_servers.isEmpty)
              _EmptyState(onAdd: _addServer)
            else if (_vpnPauseServerLoading)
              // Hold the pages back until the tunnel is up: loading them
              // before the VPN connects leaves black pages that need a
              // manual reload.
              _VpnConnectingView(state: _vpn.state)
            else
              IndexedStack(
                index: _activeIndex,
                children: [
                  // Key by server id AND url: deleting a server must never
                  // re-parent another server's live webview state in place,
                  // and editing a URL recreates the webview so the new URL
                  // goes through the reliable first-load path (the platform
                  // layer can silently drop loadUrl on a live view).
                  for (var i = 0; i < _servers.length; i++)
                    KeyedSubtree(
                      key: ValueKey('${_servers[i].id}|${_servers[i].url}'),
                      child: _directOnly && _direct[_servers[i].id] != true
                          ? _ServerUnreachableView(
                              server: _servers[i],
                              checking: _direct[_servers[i].id] == null,
                              onVpnOn: _vpnEnabled
                                  ? null
                                  : () => _onVpnEnabledChanged(true),
                              onRetry: _probeDirect,
                            )
                          : _webViewFor(_servers[i], i),
                    ),
                ],
              ),
            // Thin page-load progress bar along the very top edge, driven
            // by the ACTIVE webview's progress. Hidden once loaded (fades).
            if (_servers.isNotEmpty && !_vpnPauseServerLoading)
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                child: ValueListenableBuilder<double>(
                  valueListenable: _loadProgress,
                  builder: (context, progress, _) => AnimatedOpacity(
                    opacity: progress < 1 ? 1 : 0,
                    duration: const Duration(milliseconds: 250),
                    child: LinearProgressIndicator(
                      value: progress,
                      minHeight: 2.5,
                    ),
                  ),
                ),
              ),
            // Drawer swipe strip — position and height are configurable
            // (Settings > Gestures). Rightward drag opens the drawer,
            // leftward closes it. The zone is enforced by layout (the
            // detector only receives events inside its bounds); the webview
            // platform view competes in the gesture arena normally, and the
            // Android system-back exclusion in MainActivity keeps
            // edge-starting swipes inside the app. No hamburger button.
            if (_servers.isNotEmpty)
              Positioned(
                top: MediaQuery.sizeOf(context).height * (_drawerZoneTop / 100),
                left: 0,
                right: 0,
                height:
                    MediaQuery.sizeOf(context).height *
                    (_drawerZoneHeight / 100),
                child: _DrawerSwipeDetector(
                  key: const Key('drawer-swipe-detector'),
                  threshold:
                      MediaQuery.sizeOf(context).width * (_drawerSwipe / 100),
                  onOpen: () => _openDrawer(),
                  onClose: () => _closeDrawer(),
                ),
              ),
            // Server-switch strip — position and height are configurable
            // (Settings > Gestures). Left = next server, right = previous,
            // cyclic. Only when there are at least two servers.
            if (_servers.length >= 2)
              Positioned(
                bottom:
                    MediaQuery.sizeOf(context).height *
                    (_switchZoneBottom / 100),
                left: 0,
                right: 0,
                height:
                    MediaQuery.sizeOf(context).height *
                    (_switchZoneHeight / 100),
                child: _ServerSwitchDetector(
                  key: const Key('server-switch-detector'),
                  onSwitchStart: _onSwitchStart,
                  onSwitchUpdate: _onSwitchUpdate,
                  onSwitchEnd: _onSwitchEnd,
                  onSwitchCancel: _onSwitchCancel,
                ),
              ),
            // The slide overlay while a switch is being dragged, settling,
            // or holding the commit swap. Only this subtree rebuilds on
            // every drag move (progress is a ValueNotifier) — that keeps
            // the swipe smooth.
            if (_switchActive || _switchHolding)
              Positioned.fill(
                child: ValueListenableBuilder<double>(
                  valueListenable: _switchProgress,
                  builder: (context, progress, _) => ServerSwitchTransition(
                    currentSnapshot: _switchCurrent,
                    targetSnapshot: _switchTarget,
                    currentFailed: _switchCurrentFailed,
                    targetFailed: _switchTargetFailed,
                    progress: progress,
                    direction: _switchDirection,
                    currentSlideBase: _switchCurrentBase,
                  ),
                ),
              ),
            // Server-name banner shown after a server change.
            if (_bannerName != null)
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                child: SafeArea(
                  child: Center(
                    child: _ServerNameBanner(
                      visible: _bannerVisible,
                      name: _bannerName!,
                    ),
                  ),
                ),
              ),
            // VPN status indicator, top-left: only while connecting, for
            // 3s after connect, or on an interruption/error.
            if (_vpnIndicatorVisible)
              Positioned(
                top: 0,
                left: 0,
                child: SafeArea(
                  child: Padding(
                    padding: const EdgeInsets.only(top: 8, left: 8),
                    child: _VpnIndicator(vpn: _vpn, retrying: _vpnReconnecting),
                  ),
                ),
              ),
            // Live CPU/RAM debug overlay (Settings > Debug), top-right.
            // IgnorePointer: it must never block the webview or gestures.
            if (_debugOverlay)
              Positioned(
                top: 0,
                right: 0,
                child: SafeArea(
                  child: IgnorePointer(
                    child: Padding(
                      padding: const EdgeInsets.only(top: 8, right: 8),
                      child: DebugOverlay(),
                    ),
                  ),
                ),
              ),
            // Push-to-talk dock (Settings > Voice Input), right edge,
            // above the bottom server-switch gesture zone: the bar button
            // (tap = hide/show opencode's touch bar, hold = mic), the
            // AI-edit mic when the AI assistant's second-button option is
            // on, and the mic. Press-and-hold to dictate into the OpenCode
            // composer; a hold anywhere on the dock means "microphone".
            if (_voiceButtonVisible) ...[
              // Live text preview window, left of the dock.
              if (_pttPreview)
                Positioned(
                  right: 12 + 60 + 10,
                  bottom: MediaQuery.sizeOf(context).height * 0.20,
                  child: DockAutoHide(
                    hidden: _bottomSheetOpen,
                    child: ListenableBuilder(
                      listenable: _aiBubble,
                      // The AI bubble takes this spot while it is open.
                      builder: (context, _) =>
                          _aiBubble.kind == AiBubbleKind.hidden
                          ? _PttPreview(controller: _speech)
                          : const SizedBox.shrink(),
                    ),
                  ),
                ),
              // The AI assistant bubble, born from the dock (left of it).
              Positioned(
                right: 12 + 60 + 2,
                bottom: MediaQuery.sizeOf(context).height * 0.20,
                child: DockAutoHide(
                  hidden: _bottomSheetOpen,
                  child: AiBubble(
                    controller: _aiBubble,
                    maxWidth: math.min(
                      MediaQuery.sizeOf(context).width - (12 + 60 + 2) - 12,
                      360,
                    ),
                    onEditManually: _editAiProposalManually,
                  ),
                ),
              ),
              Positioned(
                right: 12,
                bottom: MediaQuery.sizeOf(context).height * 0.20,
                // opencode bottom sheets ("More…", model picker…) push the
                // dock (and its bubbles) out of the way while open.
                child: DockAutoHide(
                  hidden: _bottomSheetOpen,
                  child: ListenableBuilder(
                    listenable: _aiBubble,
                    builder: (context, _) => PttDock(
                      aiThinking: _aiBubble.isThinking,
                      controller: _speech,
                      showAi: _aiSecondButton && _aiEnabled,
                      onMicStart: () => _voiceStart(_micMode),
                      onAiStart: () => _voiceStart(PttMode.aiEdit),
                      onPressEnd: _voiceEnd,
                      onPressCancel: _speech.cancel,
                    ),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// In place of a server page while the tunnel is down and the PC does not
/// answer directly (or is being checked): no webview, so no requests that
/// would get stuck.
class _ServerUnreachableView extends StatelessWidget {
  const _ServerUnreachableView({
    required this.server,
    required this.checking,
    required this.onRetry,
    this.onVpnOn,
  });

  final Server server;
  final bool checking;
  final VoidCallback onRetry;

  /// Null when the VPN is already switched on.
  final VoidCallback? onVpnOn;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final url = Uri.tryParse(server.url);
    final address = url == null ? server.url : '${url.host}:${url.port}';
    return ColoredBox(
      key: Key('server-unreachable-${server.id}'),
      color: theme.colorScheme.surface,
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (checking)
                const SizedBox(
                  width: 28,
                  height: 28,
                  child: CircularProgressIndicator(strokeWidth: 2.5),
                )
              else
                Icon(
                  Icons.vpn_lock_rounded,
                  size: 40,
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              const SizedBox(height: 16),
              Text(
                checking
                    ? 'Checking ${server.name}…'
                    : 'Can\'t reach ${server.name} without the VPN',
                style: theme.textTheme.titleMedium,
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 8),
              Text(
                checking
                    ? address
                    : '$address does not answer on this network. The page '
                          'opens by itself once it does.',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
                textAlign: TextAlign.center,
              ),
              if (!checking) ...[
                const SizedBox(height: 20),
                Wrap(
                  spacing: 12,
                  runSpacing: 8,
                  alignment: WrapAlignment.center,
                  children: [
                    if (onVpnOn != null)
                      FilledButton.icon(
                        onPressed: onVpnOn,
                        icon: const Icon(Icons.vpn_key_rounded),
                        label: const Text('Turn VPN on'),
                      ),
                    OutlinedButton(
                      onPressed: onRetry,
                      child: const Text('Try again'),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _VpnConnectingView extends StatelessWidget {
  const _VpnConnectingView({required this.state});

  final VpnConnectionState state;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      key: const Key('vpn-waiting-view'),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.vpn_lock, size: 48, color: theme.colorScheme.primary),
          const SizedBox(height: 16),
          Text('Waiting for VPN…', style: theme.textTheme.titleMedium),
          const SizedBox(height: 4),
          Text(
            'Server pages load once the tunnel is up.',
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState({required this.onAdd});

  final VoidCallback onAdd;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.public, size: 64, color: theme.colorScheme.outline),
          const SizedBox(height: 16),
          Text('No servers yet', style: theme.textTheme.titleLarge),
          const SizedBox(height: 8),
          Text(
            'Add an opencode, DSH or VS Code web UI to start browsing.',
            style: theme.textTheme.bodyMedium,
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 24),
          FilledButton.icon(
            onPressed: onAdd,
            icon: const Icon(Icons.add),
            label: const Text('Add server'),
          ),
        ],
      ),
    );
  }
}

/// Drawer header controls for the active webview: reload + zoom cluster.
///
/// A modern, compact bar: a tonal reload button on the left, and a pill
/// with − / percentage / + on the right. Disabled (visually and
/// functionally) when there are no servers.
class _WebControlsBar extends StatelessWidget {
  const _WebControlsBar({
    required this.controls,
    required this.enabled,
    required this.pcMode,
    required this.onPcModeChanged,
  });

  final WebViewControls controls;
  final bool enabled;
  final bool pcMode;
  final ValueChanged<bool> onPcModeChanged;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
      // Rebuild when zoom/reload/pc-mode state changes (the bar itself
      // holds no state — it renders the controls' current values).
      child: ListenableBuilder(
        listenable: controls,
        builder: (context, _) => _buildBar(context),
      ),
    );
  }

  Widget _buildBar(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final percent = (controls.zoom * 100).round();
    return Container(
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(16),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            key: const Key('reload-button'),
            tooltip: 'Reload current page',
            onPressed: enabled ? controls.reload : null,
            icon: const Icon(Icons.refresh),
            visualDensity: VisualDensity.compact,
          ),
          // PC-mode toggle: icon + switch only (no label).
          Icon(
            Icons.desktop_windows_outlined,
            size: 20,
            color: enabled
                ? scheme.onSurfaceVariant
                : scheme.onSurfaceVariant.withValues(alpha: 0.4),
          ),
          Transform.scale(
            scale: 0.85,
            child: Switch(
              key: const Key('pc-mode-switch'),
              value: pcMode,
              onChanged: enabled ? onPcModeChanged : null,
              materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
          ),
          Container(
            decoration: BoxDecoration(
              color: scheme.surface,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: scheme.outlineVariant),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  key: const Key('zoom-out'),
                  tooltip: 'Zoom out',
                  onPressed: enabled && controls.canZoomOut
                      ? controls.zoomOut
                      : null,
                  icon: const Icon(Icons.remove),
                  visualDensity: VisualDensity.compact,
                ),
                SizedBox(
                  width: 52,
                  child: Text(
                    '$percent%',
                    key: const Key('zoom-label'),
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.labelLarge?.copyWith(
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
                IconButton(
                  key: const Key('zoom-in'),
                  tooltip: 'Zoom in',
                  onPressed: enabled && controls.canZoomIn
                      ? controls.zoomIn
                      : null,
                  icon: const Icon(Icons.add),
                  visualDensity: VisualDensity.compact,
                ),
              ],
            ),
          ),
          const SizedBox(width: 4),
        ],
      ),
    );
  }
}

/// Opens the drawer when the user swipes right on the webview — anywhere
/// on the screen, not just the edge (same UX as codesync's drawer).
///
/// Implemented with a [Listener], NOT a GestureDetector: a recognizer in
/// the gesture arena would hold every pointer over the webview until the
/// arena resolves, which breaks the webview's native scrolling. A Listener
/// only observes events, so vertical scrolls reach the page untouched. A
/// rightward drag past the threshold opens the drawer; a leftward drag
/// closes it. The Android system-back gesture exclusion in MainActivity
/// keeps edge-starting swipes inside the app.
class _DrawerSwipeDetector extends StatefulWidget {
  const _DrawerSwipeDetector({
    super.key,
    required this.threshold,
    required this.onOpen,
    required this.onClose,
  });

  /// Horizontal drag distance (logical px) that counts as a swipe —
  /// configurable via Settings > Gestures.
  final double threshold;
  final VoidCallback onOpen;
  final VoidCallback onClose;

  @override
  State<_DrawerSwipeDetector> createState() => _DrawerSwipeDetectorState();
}

class _DrawerSwipeDetectorState extends State<_DrawerSwipeDetector> {
  int? _pointer;
  double _startX = 0;
  double _dx = 0;
  double _dy = 0;

  /// Direction lock: undecided until the pointer has moved enough to show
  /// intent; a VERTICAL-leaning move (page scroll) disarms this detector
  /// for the rest of the gesture, so scrolling never opens/closes the
  /// drawer. A HORIZONTAL-leaning move arms it.
  bool _decided = false;
  bool _horizontal = false;

  void _onPointerDown(PointerDownEvent event) {
    _pointer = event.pointer;
    _startX = event.position.dx;
    _dx = 0;
    _dy = 0;
    _decided = false;
    _horizontal = false;
  }

  void _onPointerMove(PointerMoveEvent event) {
    if (event.pointer != _pointer) return;
    _dx += event.delta.dx;
    _dy += event.delta.dy;
    if (!_decided) {
      if (_dx.abs() < 10 && _dy.abs() < 10) return; // wait for intent
      _decided = true;
      _horizontal = _dx.abs() >= _dy.abs();
    }
  }

  void _onPointerUp(PointerUpEvent event) {
    if (event.pointer != _pointer) return;
    _pointer = null;
    if (!_horizontal) return; // vertical scroll or a tap — never the drawer
    final threshold = widget.threshold;
    final moved = event.position.dx - _startX;
    if (_dx > threshold || moved > threshold) {
      widget.onOpen();
    } else if (_dx < -threshold || moved < -threshold) {
      widget.onClose();
    }
  }

  void _onPointerCancel(PointerCancelEvent event) {
    if (event.pointer == _pointer) _pointer = null;
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: _onPointerDown,
      onPointerMove: _onPointerMove,
      onPointerUp: _onPointerUp,
      onPointerCancel: _onPointerCancel,
      child: const SizedBox.expand(),
    );
  }
}

/// Horizontal-drag detector for the BOTTOM gesture zone: switching between
class _ServerSwitchDetector extends StatefulWidget {
  const _ServerSwitchDetector({
    super.key,
    required this.onSwitchStart,
    required this.onSwitchUpdate,
    required this.onSwitchEnd,
    required this.onSwitchCancel,
  });

  final void Function(double startX, double initialDx) onSwitchStart;
  final void Function(double dx, Duration timestamp, double screenWidth)
  onSwitchUpdate;
  final VoidCallback onSwitchEnd;
  final VoidCallback onSwitchCancel;

  @override
  State<_ServerSwitchDetector> createState() => _ServerSwitchDetectorState();
}

class _ServerSwitchDetectorState extends State<_ServerSwitchDetector> {
  int? _pointer;
  double _startX = 0;
  double _dx = 0;
  double _dy = 0;

  /// Direction lock: the switch gesture only arms when the first decisive
  /// movement is HORIZONTAL — a vertical drag in the zone is a page scroll
  /// and never triggers the overlay. The start callback is delayed until
  /// the lock engages (carrying the distance already travelled), so
  /// progress never jumps.
  bool _decided = false;
  bool _horizontal = false;

  void _onPointerDown(PointerDownEvent event) {
    _pointer = event.pointer;
    _startX = event.position.dx;
    _dx = 0;
    _dy = 0;
    _decided = false;
    _horizontal = false;
  }

  void _onPointerMove(PointerMoveEvent event) {
    if (event.pointer != _pointer) return;
    _dx += event.delta.dx;
    _dy += event.delta.dy;
    if (!_decided) {
      if (_dx.abs() < 10 && _dy.abs() < 10) return; // wait for intent
      _decided = true;
      _horizontal = _dx.abs() >= _dy.abs();
      // Arm with the distance already travelled, so progress never jumps.
      if (_horizontal) widget.onSwitchStart(_startX, _dx - event.delta.dx);
    }
    if (_horizontal) {
      widget.onSwitchUpdate(
        event.delta.dx,
        event.timeStamp,
        MediaQuery.sizeOf(context).width,
      );
    }
  }

  void _onPointerUp(PointerUpEvent event) {
    if (event.pointer != _pointer) return;
    _pointer = null;
    widget.onSwitchEnd();
  }

  void _onPointerCancel(PointerCancelEvent event) {
    if (event.pointer != _pointer) return;
    _pointer = null;
    widget.onSwitchCancel();
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: _onPointerDown,
      onPointerMove: _onPointerMove,
      onPointerUp: _onPointerUp,
      onPointerCancel: _onPointerCancel,
      child: const SizedBox.expand(),
    );
  }
}

/// Top-center pill showing the active server's name after a change;
/// fades in, holds, fades out (the home screen owns the timing).
class _ServerNameBanner extends StatelessWidget {
  const _ServerNameBanner({required this.visible, required this.name});

  final bool visible;
  final String name;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return AnimatedOpacity(
      opacity: visible ? 1.0 : 0.0,
      duration: const Duration(milliseconds: 250),
      child: Padding(
        padding: const EdgeInsets.only(top: 12),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          decoration: BoxDecoration(
            color: scheme.inverseSurface,
            borderRadius: BorderRadius.circular(20),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.25),
                blurRadius: 8,
                offset: const Offset(0, 2),
              ),
            ],
          ),
          child: Text(
            name,
            style: TextStyle(
              color: scheme.onInverseSurface,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ),
    );
  }
}

/// Browser controls in the drawer (above Settings): back/forward,
/// bookmarks and a URL field that opens temporary tabs.
class _BrowserBar extends StatefulWidget {
  const _BrowserBar({
    required this.enabled,
    this.autofocus = false,
    required this.onBack,
    required this.onForward,
    required this.onBookmarks,
    required this.onOpenUrl,
  });

  final bool enabled;
  final bool autofocus;
  final VoidCallback onBack;
  final VoidCallback onForward;
  final VoidCallback onBookmarks;
  final ValueChanged<String> onOpenUrl;

  @override
  State<_BrowserBar> createState() => _BrowserBarState();
}

class _BrowserBarState extends State<_BrowserBar> {
  final _url = TextEditingController();

  @override
  void dispose() {
    _url.dispose();
    super.dispose();
  }

  void _submit() {
    final value = _url.text;
    if (value.trim().isEmpty) return;
    widget.onOpenUrl(value);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 6, 8, 6),
      child: Container(
        decoration: BoxDecoration(
          color: scheme.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(16),
        ),
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
        child: Row(
          children: [
            IconButton(
              key: const Key('browser-back'),
              tooltip: 'Back',
              visualDensity: VisualDensity.compact,
              onPressed: widget.enabled ? widget.onBack : null,
              icon: const Icon(Icons.arrow_back),
            ),
            IconButton(
              key: const Key('browser-forward'),
              tooltip: 'Forward',
              visualDensity: VisualDensity.compact,
              onPressed: widget.enabled ? widget.onForward : null,
              icon: const Icon(Icons.arrow_forward),
            ),
            IconButton(
              key: const Key('browser-bookmarks'),
              tooltip: 'Bookmarks',
              visualDensity: VisualDensity.compact,
              onPressed: widget.enabled ? widget.onBookmarks : null,
              icon: const Icon(Icons.bookmarks_outlined),
            ),
            Expanded(
              child: TextField(
                key: const Key('browser-url-field'),
                controller: _url,
                autofocus: widget.autofocus,
                enabled: widget.enabled,
                decoration: InputDecoration(
                  hintText: 'Enter URL',
                  isDense: true,
                  border: InputBorder.none,
                ),
                keyboardType: TextInputType.url,
                textInputAction: TextInputAction.go,
                onSubmitted: (_) => _submit(),
              ),
            ),
            IconButton(
              key: const Key('browser-go'),
              tooltip: 'Open',
              visualDensity: VisualDensity.compact,
              onPressed: widget.enabled ? _submit : null,
              icon: const Icon(Icons.open_in_new),
            ),
          ],
        ),
      ),
    );
  }
}

/// Bottom sheet listing the bookmarks: tap to open as a temporary tab,
/// trash to delete, plus "Bookmark current page".
class _BookmarksSheet extends StatefulWidget {
  const _BookmarksSheet({
    required this.bookmarks,
    required this.currentUrl,
    required this.store,
    required this.onOpen,
    required this.onBookmarkCurrent,
  });

  final List<Bookmark> bookmarks;
  final String? currentUrl;
  final BookmarksStore store;
  final ValueChanged<String> onOpen;
  final VoidCallback onBookmarkCurrent;

  @override
  State<_BookmarksSheet> createState() => _BookmarksSheetState();
}

class _BookmarksSheetState extends State<_BookmarksSheet> {
  late final List<Bookmark> _bookmarks = List.of(widget.bookmarks);

  Future<void> _delete(Bookmark bookmark) async {
    setState(() => _bookmarks.removeWhere((b) => b.url == bookmark.url));
    await widget.store.save(_bookmarks);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SafeArea(
      child: SizedBox(
        height: 420,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
              child: Text('Bookmarks', style: theme.textTheme.titleMedium),
            ),
            if (widget.currentUrl != null)
              ListTile(
                key: const Key('bookmark-current'),
                leading: const Icon(Icons.star_outline),
                title: const Text('Bookmark current page'),
                subtitle: Text(widget.currentUrl!),
                onTap: widget.onBookmarkCurrent,
              ),
            const Divider(height: 1),
            Expanded(
              child: _bookmarks.isEmpty
                  ? Center(
                      child: Text(
                        'No bookmarks yet',
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: theme.colorScheme.outline,
                        ),
                      ),
                    )
                  : ListView.builder(
                      itemCount: _bookmarks.length,
                      itemBuilder: (context, index) {
                        final bookmark = _bookmarks[index];
                        return ListTile(
                          key: Key('bookmark-${bookmark.url}'),
                          leading: const Icon(Icons.bookmark_outline),
                          title: Text(bookmark.name),
                          subtitle: Text(bookmark.url),
                          onTap: () => widget.onOpen(bookmark.url),
                          trailing: IconButton(
                            icon: const Icon(Icons.delete_outline),
                            tooltip: 'Delete bookmark',
                            onPressed: () => _delete(bookmark),
                          ),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Small live-text window next to the push-to-talk button.
///
/// Shows the latest recognized text while dictating (partials stream in
/// live when the service provides them); the final text appears here
/// first and only reaches the server input after the release. Hidden
/// when there is nothing to show.
class _PttPreview extends StatelessWidget {
  const _PttPreview({required this.controller});

  final SpeechController controller;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return AnimatedBuilder(
      animation: controller,
      builder: (context, _) {
        final text = controller.previewText;
        final active =
            controller.state == VoiceInputState.listening ||
            controller.state == VoiceInputState.processing;
        final visible = text != null || active;
        // Fades in with the session and out once the final text has been
        // shown briefly (SpeechController.previewLinger).
        return AnimatedSwitcher(
          duration: const Duration(milliseconds: 250),
          child: !visible
              ? const SizedBox.shrink(key: ValueKey('ptt-preview-hidden'))
              : _previewBox(context, scheme, text, active),
        );
      },
    );
  }

  Widget _previewBox(
    BuildContext context,
    ColorScheme scheme,
    String? text,
    bool active,
  ) {
    return ConstrainedBox(
      key: const ValueKey('ptt-preview-box'),
      constraints: const BoxConstraints(maxWidth: 200),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: scheme.surfaceContainerHighest.withValues(alpha: 0.9),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: scheme.outlineVariant),
        ),
        child: Text(
          text ?? (active ? 'Listening…' : ''),
          key: const Key('ptt-preview'),
          maxLines: 3,
          overflow: TextOverflow.ellipsis,
          style: Theme.of(
            context,
          ).textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
        ),
      ),
    );
  }
}

/// Small VPN status pill (top-left of the home screen).
class _VpnIndicator extends StatelessWidget {
  const _VpnIndicator({required this.vpn, this.retrying = false});

  final VpnController vpn;

  /// True while a reconnect attempt is scheduled after a drop.
  final bool retrying;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ListenableBuilder(
      listenable: vpn,
      builder: (context, _) {
        final (label, color) = switch (vpn.state) {
          VpnConnectionState.connected => ('VPN on', Colors.green),
          VpnConnectionState.connecting ||
          VpnConnectionState.disconnecting => ('VPN…', Colors.amber),
          VpnConnectionState.error => ('VPN error', scheme.error),
          VpnConnectionState.disconnected =>
            retrying
                ? ('VPN retry…', Colors.amber)
                : ('VPN off', scheme.outline),
        };
        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          decoration: BoxDecoration(
            color: scheme.surfaceContainerHighest.withValues(alpha: 0.85),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: scheme.outlineVariant),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(shape: BoxShape.circle, color: color),
              ),
              const SizedBox(width: 6),
              Text(
                label,
                key: const Key('vpn-indicator'),
                style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// GoProxy health dot in the drawer row.
class _GoProxyDot extends StatelessWidget {
  const _GoProxyDot({required this.level});

  final GpHealthLevel level;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final color = switch (level) {
      GpHealthLevel.green => Colors.green.shade500,
      GpHealthLevel.amber => Colors.amber.shade600,
      GpHealthLevel.red => scheme.error,
      GpHealthLevel.none => scheme.outline,
    };
    return Container(
      width: 10,
      height: 10,
      decoration: BoxDecoration(
        color: color,
        shape: BoxShape.circle,
        border: Border.all(color: scheme.surface, width: 1.5),
      ),
    );
  }
}

/// One server in the drawer: icon, name · address on ONE line; the active
/// one highlighted. Edit / Copy address / Delete in the ⋮ menu (also on a
/// long-press); a temporary tab has ✕ instead.
class _ServerRow extends StatefulWidget {
  const _ServerRow({
    super.key,
    required this.server,
    required this.selected,
    required this.onTap,
    required this.onClose,
    required this.onEdit,
    required this.onDelete,
  });

  final Server server;
  final bool selected;
  final VoidCallback onTap;
  final VoidCallback onClose;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  @override
  State<_ServerRow> createState() => _ServerRowState();
}

class _ServerRowState extends State<_ServerRow> {
  final _menu = GlobalKey<PopupMenuButtonState<String>>();

  static IconData _iconFor(Server s) {
    if (s.temporary) return Icons.public;
    return switch (s.type) {
      ServerType.opencode => Icons.terminal_rounded,
      ServerType.dsh => Icons.smart_toy_outlined,
      ServerType.vscode => Icons.code_rounded,
      ServerType.web => Icons.public,
    };
  }

  /// `host[:port][/path]`: the scheme adds nothing here.
  static String _addressOf(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null || uri.host.isEmpty) return url;
    final port = uri.hasPort ? ':${uri.port}' : '';
    final path = uri.path == '/' ? '' : uri.path;
    return '${uri.host}$port$path';
  }

  void _act(String action) {
    switch (action) {
      case 'edit':
        widget.onEdit();
      case 'copy':
        Clipboard.setData(ClipboardData(text: widget.server.url));
        ScaffoldMessenger.maybeOf(context)
          ?..hideCurrentSnackBar()
          ..showSnackBar(const SnackBar(content: Text('Address copied')));
      case 'delete':
        widget.onDelete();
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final s = widget.server;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: ListTile(
        dense: true,
        visualDensity: const VisualDensity(vertical: -2),
        contentPadding: const EdgeInsets.only(left: 12),
        horizontalTitleGap: 12,
        minLeadingWidth: 20,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        selected: widget.selected,
        selectedTileColor: scheme.primaryContainer.withValues(alpha: 0.45),
        leading: Icon(_iconFor(s), size: 20),
        title: Row(
          children: [
            // The name keeps what it needs (up to a cap); the address gets
            // ALL the rest (Flexible + Expanded would split it in half).
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 130),
              child: Text(
                s.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                _addressOf(s.url),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ),
          ],
        ),
        onTap: widget.onTap,
        onLongPress: s.temporary
            ? null
            : () => _menu.currentState?.showButtonMenu(),
        trailing: s.temporary
            ? IconButton(
                key: Key('close-tab-${s.id}'),
                icon: const Icon(Icons.close),
                tooltip: 'Close tab',
                visualDensity: VisualDensity.compact,
                onPressed: widget.onClose,
              )
            : PopupMenuButton<String>(
                key: _menu,
                tooltip: 'Server options',
                icon: Icon(Icons.more_vert, key: Key('server-menu-${s.id}')),
                onSelected: _act,
                itemBuilder: (_) => const [
                  PopupMenuItem(
                    key: Key('server-edit'),
                    value: 'edit',
                    child: ListTile(
                      leading: Icon(Icons.edit_outlined),
                      title: Text('Edit'),
                    ),
                  ),
                  PopupMenuItem(
                    key: Key('server-copy'),
                    value: 'copy',
                    child: ListTile(
                      leading: Icon(Icons.copy_rounded),
                      title: Text('Copy address'),
                    ),
                  ),
                  PopupMenuItem(
                    key: Key('server-delete'),
                    value: 'delete',
                    child: ListTile(
                      leading: Icon(Icons.delete_outline),
                      title: Text('Delete'),
                    ),
                  ),
                ],
              ),
      ),
    );
  }
}

/// The drawer's bottom strip: the VPN switch (with its state), GoProxy
/// (health dot; only once connected), Browser and Settings.
class _DrawerStrip extends StatelessWidget {
  const _DrawerStrip({
    required this.vpnEnabled,
    required this.vpnState,
    required this.onVpnChanged,
    required this.goProxy,
    required this.onGoProxy,
    required this.browserOpen,
    required this.onBrowser,
    required this.onSettings,
  });

  final bool vpnEnabled;
  final String vpnState;
  final ValueChanged<bool> onVpnChanged;
  final GoProxyController goProxy;
  final VoidCallback onGoProxy;
  final bool browserOpen;
  final VoidCallback onBrowser;
  final VoidCallback onSettings;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    Widget action({
      required Key key,
      required IconData icon,
      required String label,
      required VoidCallback onTap,
      bool active = false,
      Widget? badge,
      String? tooltip,
    }) => Expanded(
      flex: 2,
      child: Tooltip(
        message: tooltip ?? label,
        child: InkWell(
          key: key,
          borderRadius: BorderRadius.circular(12),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Stack(
                  clipBehavior: Clip.none,
                  children: [
                    Icon(icon, size: 22, color: active ? scheme.primary : null),
                    if (badge != null)
                      Positioned(right: -3, bottom: -3, child: badge),
                  ],
                ),
                const SizedBox(height: 2),
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: active ? scheme.primary : null,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 0, 8, 4),
      child: Row(
        children: [
          // VPN: icon + switch (its state is the icon's tooltip).
          Row(
            key: const Key('vpn-enabled-toggle'),
            mainAxisSize: MainAxisSize.min,
            children: [
              Tooltip(
                message: 'VPN: ${vpnState.toLowerCase()}',
                child: Icon(
                  vpnEnabled ? Icons.vpn_lock : Icons.vpn_lock_outlined,
                  size: 22,
                  color: vpnEnabled ? scheme.primary : null,
                ),
              ),
              Transform.scale(
                scale: 0.8,
                child: Switch(
                  key: const Key('vpn-enabled-switch'),
                  value: vpnEnabled,
                  onChanged: onVpnChanged,
                ),
              ),
            ],
          ),
          ListenableBuilder(
            listenable: goProxy,
            builder: (context, _) => goProxy.isConfigured
                ? Expanded(
                    flex: 3,
                    child: _GoProxyUsage(goProxy: goProxy, onTap: onGoProxy),
                  )
                : const SizedBox.shrink(),
          ),
          action(
            key: const Key('browser-button'),
            icon: Icons.public,
            label: 'Browser',
            active: browserOpen,
            onTap: onBrowser,
          ),
          action(
            key: const Key('settings-button'),
            icon: Icons.settings_outlined,
            label: 'Settings',
            onTap: onSettings,
          ),
        ],
      ),
    );
  }
}

/// GoProxy in the drawer strip: the health dot and the ACTIVE account's
/// 5-hour and 7-day usage (the account GoProxy routes to now; not a sum).
/// Its name and the full summary are the tooltip; a tap opens GoProxy.
class _GoProxyUsage extends StatelessWidget {
  const _GoProxyUsage({required this.goProxy, required this.onTap});

  final GoProxyController goProxy;
  final VoidCallback onTap;

  static String _pct(double? v) => v == null ? '—' : '${v.round()}%';

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final state = goProxy.state;
    // The active account; when all are out of quota, the last used one.
    final active = state == null || state.paused ? null : state.shownAccount;
    final style = theme.textTheme.labelSmall;
    Widget line(String label, double? pct) => Text(
      '$label ${_pct(pct)}',
      maxLines: 1,
      style: style?.copyWith(
        fontWeight: FontWeight.w600,
        color: pct == null ? scheme.onSurfaceVariant : quotaColor(pct, scheme),
      ),
    );
    final status = goProxy.error != null
        ? 'offline'
        : state == null
        ? '…'
        : state.paused
        ? 'paused'
        : 'all out';
    final tip = active == null
        ? goProxy.summary
        : '${active.name} · 5h ${_pct(active.usage5h)} · '
              '7d ${_pct(active.usage7d)}\n${goProxy.summary}';
    return Tooltip(
      message: tip,
      child: InkWell(
        key: const Key('goproxy-drawer-row'),
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Stack(
                clipBehavior: Clip.none,
                children: [
                  const Icon(Icons.hub_rounded, size: 22),
                  Positioned(
                    right: -3,
                    bottom: -3,
                    child: _GoProxyDot(level: goProxy.level),
                  ),
                ],
              ),
              const SizedBox(width: 8),
              Flexible(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: active == null
                      ? [
                          Text(
                            status,
                            maxLines: 1,
                            style: style?.copyWith(
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                        ]
                      : [
                          line('5h', active.usage5h),
                          line('7d', active.usage7d),
                        ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
