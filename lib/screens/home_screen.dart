import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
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
import 'package:codeview/goproxy/terminal_server.dart';
import 'package:codeview/goproxy/ui/goproxy_format.dart';
import 'package:codeview/goproxy/ui/goproxy_screen.dart';
import 'package:codeview/goproxy/ui/pc_import_sheet.dart';
import 'package:codeview/goproxy/ui/terminal_page.dart';
import 'package:codeview/models/bookmark.dart';
import 'package:codeview/models/server_match.dart';
import 'package:codeview/models/server.dart';
import 'package:codeview/pages/page_profile.dart';
import 'package:codeview/platform/app_restart.dart' as app_restart;
import 'package:codeview/platform/other_apps.dart';
import 'package:codeview/platform/notification_permission.dart';
import 'package:codeview/platform/screen_awake.dart';
import 'package:codeview/platform/server_shortcuts.dart';
import 'package:codeview/screens/server_form_sheet.dart';
import 'package:codeview/screens/settings_screen.dart';
import 'package:codeview/speech/insert_script.dart';
import 'package:codeview/speech/read_script.dart';
import 'package:codeview/speech/recent_dictations.dart';
import 'package:codeview/speech/speech_controller.dart';
import 'package:codeview/speech/speech_service.dart';
import 'package:codeview/utils/urls.dart';
import 'package:codeview/vpn/stuck_pages.dart';
import 'package:codeview/vpn/vpn_controller.dart';
import 'package:codeview/vpn/vpn_notification.dart';
import 'package:codeview/widgets/ai_bubble.dart';
import 'package:codeview/widgets/ai_edit_popup.dart';
import 'package:codeview/widgets/browser_panel.dart';
import 'package:codeview/widgets/debug_overlay.dart';
import 'package:codeview/widgets/dictation_offer.dart';
import 'package:codeview/widgets/home_gestures.dart';
import 'package:codeview/widgets/home_notices.dart';
import 'package:codeview/widgets/server_icon.dart';
import 'package:codeview/widgets/server_switch_controller.dart';
import 'package:codeview/widgets/server_switch_transition.dart';
import 'package:codeview/widgets/server_webview.dart';
import 'package:codeview/widgets/ptt_dock.dart';
import 'package:codeview/widgets/recent_dictations_sheet.dart';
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
    this.onPageCreated,
    this.onForeignLinks,
    this.speechService,
    this.pageScripts,
    this.llmClient,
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

  /// Test seam: a (fake) page of [webViewBuilder] is built; calling
  /// `openLink` is what a tap on a link to another site does.
  final void Function(Server server, ValueChanged<String> openLink)?
  onPageCreated;

  /// Test seam: gets what a tap on a link that is not a web address does.
  final void Function(ValueChanged<Uri> open)? onForeignLinks;

  /// Test seam: the speech recognizer (else the phone's).
  final SpeechService? speechService;

  /// Test seam: runs a script on a server's (fake) page and returns its
  /// answer (else [ServerWebViewState.run]).
  final Future<Object?> Function(Server server, String script)? pageScripts;

  /// Test seam: the AI (else the chosen provider).
  final LlmClient? llmClient;

  /// Test seam: the app restart (else [app_restart.restartApp]).
  final Future<void> Function()? restartApp;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen>
    with TickerProviderStateMixin, WidgetsBindingObserver {
  final _scaffoldKey = GlobalKey<ScaffoldState>();
  final _controls = WebViewControls();

  /// The pages' states: a [ServerWebViewState], or a [TerminalPageState].
  final _webViewKeys = <String, GlobalKey>{};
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

  /// The servers in the launcher (a long press on codeview's icon).
  final ServerShortcuts _shortcuts = ServerShortcuts();

  /// Chosen there before the list was loaded.
  String? _launchedWith;

  /// The last editing instruction, for a follow-up on the same text ("not
  /// all, only last"): on which server, and the text it left there.
  ({String serverId, String instruction, String text})? _lastAiEdit;

  /// The server the running dictation was started on: its text belongs
  /// there, also when another page is shown by the time it is recognized.
  String? _voiceServerId;

  /// The current press on the mic started a dictation.
  bool _pressTaken = false;
  int _drawerZoneTop = 0;
  int _drawerZoneHeight = 30;
  int _drawerSwipe = 10;
  int _switchZoneBottom = 0;
  int _switchZoneHeight = 15;
  late final SpeechController _speech;
  late final VpnController _vpn;

  /// The pages had a tunnel at the last [_onVpnChanged].
  bool _lastTunnelUp = false;
  bool _lastVpnConnected = false;

  // Persistent LLM clients (one per wire format): the shared HttpClient
  // keeps the TLS connection alive between dictations.
  final OpenAiCompatibleLlmClient _openAiCompatibleClient =
      OpenAiCompatibleLlmClient();
  final AnthropicLlmClient _anthropicClient = AnthropicLlmClient();

  /// The push-to-talk speech service. Kept so the AI flow can release the
  /// keyboard (service.done) before showing a text-input popup — the PTT
  /// session pins the soft input hidden until done() is called.
  late final SpeechService _speechService =
      widget.speechService ?? NativeSpeechService();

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

  // Server-name banner.
  String? _bannerName;
  Timer? _bannerTimer;

  /// Switching between the pages (swipe in the bottom zone, tap in the
  /// list); drawn by [ServerSwitchTransition].
  late final ServerSwitchController _switch = ServerSwitchController(
    vsync: this,
    ids: () => [for (final s in _servers) s.id],
    activeId: () => _activeServer?.id,
    onCommit: _activate,
    capture: (id) async {
      final server = _serverById(id);
      final page = _pageOf(server);
      return page != null && page.hasLoaded
          ? page.capture()
          : _terminalOf(server)?.capture();
    },
  );

  /// The ACTIVE server's page-load progress (0..1) — drives the thin top
  /// loading bar. Only the active webview reports it; 1.0 hides the bar.
  final ValueNotifier<double> _loadProgress = ValueNotifier<double>(1.0);

  /// Pages that exist (server ids). At the start only the shown one: all of
  /// them loading at once made each one slow. Its neighbours follow one by
  /// one ([_schedulePreload]), the others when they are opened.
  final Set<String> _live = {};
  Timer? _preloadTimer;

  /// Where a tab was opened from (tab id → server id): closing it and the
  /// back button lead there. Not saved.
  final Map<String, String> _openers = {};

  /// An address to open in a server's page when it is created next (a
  /// bookmark or link into a page that does not exist yet).
  final Map<String, Uri> _startUrls = {};

  /// The same for a terminal: the kept shell to go on with.
  final Map<String, String> _startShells = {};

  /// Which servers answer (server id → yes/no), asked only while the menu
  /// is open. Missing: not known.
  final Map<String, bool> _answering = {};
  Timer? _answeringTimer;

  /// The menu's list shows handles to change its order.
  bool _reordering = false;

  bool _gestureHintSeen = true;
  bool _showGestureHint = false;
  Size? _lastScreenSize;

  Server? get _activeServer =>
      _activeIndex < _servers.length ? _servers[_activeIndex] : null;

  Server? _serverById(String id) =>
      _servers.where((s) => s.id == id).firstOrNull;

  String _pageKey(Server s) =>
      '${s.id}|${_urlOf(s)}|${s.pcMode}|${_pageAge[s.id] ?? 0}';

  /// GoProxy's address now ('' = not connected to one): where the terminals
  /// of the list are, whatever it was when they came into it.
  String _goProxyUrl = '';

  String _urlOf(Server s) =>
      s.type == ServerType.terminal ? _goProxyUrl : s.url;

  String get _connectedTo =>
      _goProxy.isConfigured ? _goProxy.connection.adminUrl : '';

  void _onGoProxyChanged() {
    final url = _connectedTo;
    if (url != _goProxyUrl) setState(() => _goProxyUrl = url);
  }

  /// How often a server's page was made anew ([_newPages]).
  final _pageAge = <String, int>{};

  /// Makes the pages of [servers] anew with the next frame, also when none
  /// was drawn since they were taken away (codeview in the background).
  void _newPages(Iterable<Server> servers) {
    for (final s in servers) {
      _webViewKeys.remove(_pageKey(s));
      _pageAge[s.id] = (_pageAge[s.id] ?? 0) + 1;
    }
  }

  State? _stateOf(Server? server) =>
      server == null ? null : _webViewKeys[_pageKey(server)]?.currentState;

  ServerWebViewState? _pageOf(Server? server) => switch (_stateOf(server)) {
    final ServerWebViewState page => page,
    _ => null,
  };

  TerminalPageState? _terminalOf(Server? server) => switch (_stateOf(server)) {
    final TerminalPageState terminal => terminal,
    _ => null,
  };

  @override
  void initState() {
    super.initState();
    _switch; // created here: it cannot be in dispose, when nothing used it
    _goProxy.addListener(_onGoProxyChanged);
    _goProxyUrl = _connectedTo;
    _goProxy.load();
    _vpnNotification.listen(
      onDisconnect: _onVpnNotificationDisconnect,
      onPermissionDenied: () => _vpn.permissionDenied(),
    );
    _shortcuts.listen(_openFromLauncher);
    WidgetsBinding.instance.addObserver(this);
    // Write-back: when the drawer's size controls change, store the new
    // percentage on the ACTIVE server (each server keeps its own size).
    _controls.addListener(_onControlsChanged);
    _init();
    _loadSettings();
    _speech = SpeechController(
      service: _speechService,
      // A text the user picks goes to the page they see.
      insert: (text, {required autoFocus, required autoSend}) => _insertTextOn(
        _activeServer,
        text,
        keepFocus: autoFocus,
        autoSend: autoSend,
      ),
      processResult: _processVoiceResult,
      onError: _showVoiceMessage,
      onOffer: _offerDictation,
    )..addListener(_syncScreenAwake);
    _vpn = (widget.vpnController ?? VpnController())
      ..addListener(_onVpnChanged);
    _initVpn();
  }

  @override
  void dispose() {
    _goProxy.removeListener(_onGoProxyChanged);
    _aiBubble.dispose();
    _vpnNotification.clearHandler();
    _shortcuts.clearHandler();
    WidgetsBinding.instance.removeObserver(this);
    _bannerTimer?.cancel();
    _vpnHintTimer?.cancel();
    _vpnLoadTimer?.cancel();
    _vpnReconnectTimer?.cancel();
    _vpnConnectTimer?.cancel();
    _stuckCheckTimer?.cancel();
    _vpnMendedTimer?.cancel();
    _directProbeTimer?.cancel();
    _tunnelDownFallback?.cancel();
    _loadProgress.dispose();
    _switch.dispose();
    _preloadTimer?.cancel();
    _answeringTimer?.cancel();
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
    if (state == AppLifecycleState.paused) {
      // Nobody looks: asking the PCs would only keep the radio awake.
      _answeringTimer?.cancel();
      _directProbeTimer?.cancel();
      _directProbeTimer = null;
    }
    if (state != AppLifecycleState.resumed) return;
    if (_scaffoldKey.currentState?.isDrawerOpen ?? false) _askWhoAnswers(true);
    _syncDirectProbing();
    if (_stuckRestartPending) {
      _stuckRestartPending = false;
      _checkStuckPages();
    }
    _redialAfterResume();
  }

  @override
  void didChangeMetrics() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _syncControlsZoom();
      // Not for the keyboard, which also comes through here.
      final size = MediaQuery.sizeOf(context);
      if (_lastScreenSize != null && _lastScreenSize != size) _switch.forget();
      _lastScreenSize = size;
    });
  }

  void _onControlsChanged() {
    final server = _activeServer;
    if (!_loaded || server == null) return;
    final percent = (_controls.zoom * 100).round();
    if (percent == _zoomPercentFor(server)) return;
    final portrait = _isPortrait;
    _updateServer(
      server.id,
      (s) => portrait
          ? s.copyWith(zoomPortrait: percent)
          : s.copyWith(zoomLandscape: percent),
    );
    _persist();
  }

  /// Points the drawer's size controls at the active server's own
  /// percentage for the current orientation (each server remembers its
  /// portrait and landscape sizes separately).
  void _syncControlsZoom() {
    final server = _activeServer;
    _controls.zoom = server == null ? 1.0 : _zoomPercentFor(server) / 100;
  }

  /// Changes one server in the list (nothing when it is gone).
  void _updateServer(String id, Server Function(Server) change) =>
      _setServers([for (final s in _servers) s.id == id ? change(s) : s]);

  /// Toggles PC mode for the ACTIVE server (per-server, like the text
  /// size). The webview key includes pcMode, so the webview is recreated
  /// with the desktop user-agent.
  void _togglePcMode(bool value) {
    final server = _activeServer;
    if (server == null || server.pcMode == value) return;
    // The page is created anew: it goes on where it was.
    final at = _pageOf(server)?.currentUrl;
    if (at != null) _startUrls[server.id] = at;
    _updateServer(server.id, (s) => s.copyWith(pcMode: value));
    _persist();
  }

  // ---- Which page is shown -----------------------------------------------

  /// Slides to the page at [index] (a tap in the list, "Open" in GoProxy).
  void _goTo(int index) {
    if (index < 0 || index >= _servers.length) return;
    _switch.switchTo(
      _servers[index].id,
      // Nothing to slide while the pages wait for the VPN.
      animate:
          !_vpnPauseServerLoading && !MediaQuery.disableAnimationsOf(context),
    );
  }

  /// Makes [id] the shown page.
  void _activate(String id) {
    final index = _servers.indexWhere((s) => s.id == id);
    if (index < 0 || index == _activeIndex) return;
    setState(() => _activeIndex = index);
    _activeChanged();
  }

  /// Everything that belongs to the shown page follows it.
  void _activeChanged({bool banner = true}) {
    _syncControlsZoom();
    _syncLoadProgressFor(_activeIndex);
    final server = _activeServer;
    if (server == null) return;
    _live.add(server.id);
    widget.store.saveActiveId(server.id);
    if (banner) _showServerBanner(server.name);
    _schedulePreload();
  }

  /// Replaces the server list. The shown page stays the shown page, also
  /// when others before it come or go; [show] names another one. When it is
  /// gone itself, its neighbour is shown.
  void _setServers(List<Server> servers, {String? show, bool banner = false}) {
    final before = _activeServer?.id;
    final wanted = show ?? before;
    var index = servers.indexWhere((s) => s.id == wanted);
    if (index < 0) {
      index = math.max(0, math.min(_activeIndex, servers.length - 1));
    }
    setState(() {
      _servers = servers;
      _activeIndex = index;
    });
    _shortcuts.show(servers);
    // Forget what belonged to pages that are gone or were changed.
    final ids = {for (final s in servers) s.id};
    final keys = {for (final s in servers) _pageKey(s)};
    _webViewKeys.removeWhere((key, _) {
      if (keys.contains(key)) return false;
      _switch.forget(key.split('|').first);
      return true;
    });
    _live.removeWhere((id) => !ids.contains(id));
    _bottomSheetServers.removeWhere((id) => !ids.contains(id));
    _openers.removeWhere((id, _) => !ids.contains(id));
    _direct.removeWhere((id, _) => !ids.contains(id));
    _answering.removeWhere((id, _) => !ids.contains(id));
    _startUrls.removeWhere((id, _) => !ids.contains(id));
    _startShells.removeWhere((id, _) => !ids.contains(id));
    if (_activeServer?.id != before) {
      _activeChanged(banner: banner);
    } else {
      _syncLoadProgressFor(_activeIndex);
      _schedulePreload();
    }
  }

  // ---- Creating pages ----------------------------------------------------

  /// The page to create next: the two a swipe leads to, so that they are
  /// there at once. The others are created when they are opened: every page
  /// costs memory and keeps its connections open. A terminal always is: it
  /// takes one of GoProxy's shells and may ask for the password.
  String? _nextToPreload() {
    final shown = _activeServerId;
    final pages = [
      for (final s in _servers)
        if (s.id == shown || !s.temporary && s.type != ServerType.terminal)
          s.id,
    ];
    final at = pages.indexOf(shown ?? '');
    if (at < 0) return null;
    return [
      pages[(at + 1) % pages.length],
      pages[(at - 1) % pages.length],
    ].where((id) => !_live.contains(id)).firstOrNull;
  }

  /// The pages were taken away (they wait for the VPN, or it was switched):
  /// the shown one comes back first, the others one by one after it.
  void _onlyShownPage() => _live.retainWhere((id) => id == _activeServer?.id);

  void _syncPreload() {
    if (_vpnPauseServerLoading) {
      _onlyShownPage();
    } else if (_preloadTimer == null) {
      _schedulePreload();
    }
  }

  void _schedulePreload({Duration after = const Duration(seconds: 4)}) {
    _preloadTimer?.cancel();
    _preloadTimer = null;
    if (!_loaded || _vpnPauseServerLoading || _nextToPreload() == null) return;
    _preloadTimer = Timer(after, () {
      _preloadTimer = null;
      if (!mounted || _vpnPauseServerLoading) return;
      final next = _nextToPreload();
      if (next == null) return;
      setState(() => _live.add(next));
      _schedulePreload(after: const Duration(seconds: 2));
    });
  }

  // ---- Server-name banner ----------------------------------------------

  void _showServerBanner(String name) {
    _bannerTimer?.cancel();
    setState(() => _bannerName = name);
    _bannerTimer = Timer(const Duration(seconds: 3), () {
      if (mounted) setState(() => _bannerName = null);
    });
  }

  void _openDrawer() => _scaffoldKey.currentState?.openDrawer();

  void _closeDrawer() => _scaffoldKey.currentState?.closeDrawer();

  Future<void> _init() async {
    List<Server> servers;
    String? activeId;
    var unreadable = 0;
    try {
      final opened = _shortcuts.opened(onLate: _openFromLauncher);
      servers = await widget.store.load(onUnreadable: (n) => unreadable = n);
      activeId = await widget.store.loadActiveId();
      final chosen = await opened ?? _launchedWith;
      if (servers.any((s) => s.id == chosen)) activeId = chosen;
    } catch (_) {
      // Corrupt/missing data falls back to an empty list — no crash.
      servers = const [];
    }
    _gestureHintSeen = await widget.settingsStore.loadGestureHintSeen();
    if (!mounted) return;
    setState(() {
      _servers = servers;
      // Where codeview was left: Android may end it at any time in the
      // background, and coming back must not mean finding the page again.
      _activeIndex = math.max(0, servers.indexWhere((s) => s.id == activeId));
      _loaded = true;
      if (_activeServer case final s?) _live.add(s.id);
      // Whoever has several servers knows the swipes.
      _showGestureHint = !_gestureHintSeen && servers.length == 1;
    });
    _shortcuts.show(servers);
    _syncDirectProbing();
    _syncControlsZoom();
    _syncLoadProgressFor(_activeIndex);
    _schedulePreload();
    if (unreadable > 0) {
      _showSnack(
        'Some saved servers could not be read. A copy of the list is kept.',
      );
    }
  }

  /// A server's page is on the screen, not a message in its place.
  bool get _pageShown {
    final server = _activeServer;
    return server != null &&
        !_vpnPauseServerLoading &&
        !(_directOnly && _direct[server.id] != true);
  }

  void _gestureHintDone() {
    _gestureHintSeen = true;
    setState(() => _showGestureHint = false);
    widget.settingsStore.setGestureHintSeen();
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
      _switch.commitFraction = (values[22] as int) / 100;
      _vpnEnabled = values[23] as bool;
      _vpnReloadDelaySeconds = values[24] as int;
      _aiSecondButton = values[25] as bool;
      _keepScreenOn = values[26] as bool;
      _settingsLoaded = true;
    });
    _syncDirectProbing();
    // Re-applied on every settings load (startup + returning from
    // Settings), so a toggle takes effect right away.
    _screenAwake = null;
    _syncScreenAwake();
  }

  /// What the screen was told last; null = nothing yet.
  bool? _screenAwake;

  /// Also while a dictation is recorded: it would end when the screen goes
  /// off, and hands-free nobody touches it.
  void _syncScreenAwake() {
    final on = _keepScreenOn || _speech.state == VoiceInputState.listening;
    if (on == _screenAwake || !_settingsLoaded) return;
    _screenAwake = on;
    const ScreenAwake().setKeepScreenOn(on);
  }

  // ---- Voice input (push-to-talk) ----------------------------------------

  Future<Object?> _runOn(Server? server, String script) async => server == null
      ? null
      : widget.pageScripts != null
      ? widget.pageScripts!(server, script)
      : _pageOf(server)?.run(script);

  /// Runs an insertion script on [server]'s page; true, or an
  /// [InsertFailure] that says why not.
  Future<bool> _insertOn(Server? server, String script) async {
    final result = parseInsertResult(await _runOn(server, script));
    if (!result.ok) throw InsertFailure(result.reason);
    return true;
  }

  /// Puts [text] into [server]'s message box; into a terminal it is typed,
  /// and never sent: there Enter runs a command.
  Future<bool> _insertTextOn(
    Server? server,
    String text, {
    required bool keepFocus,
    required bool autoSend,
  }) async {
    if (server?.type == ServerType.terminal) {
      if (await _terminalOf(server)?.insertText(text) ?? false) return true;
      throw const InsertFailure('no-terminal');
    }
    return _insertOn(
      server,
      _insertScript(server, text, keepFocus: keepFocus, autoSend: autoSend),
    );
  }

  void _showVoiceMessage(String message) => _showSnack(message);

  /// A dictation that did not get into a message box: the user decides.
  void _offerDictation(DictationOffer offer) {
    if (!mounted) return;
    showDictationOffer(context, offer, onInsert: _speech.insertAsText);
  }

  /// The keys under a shown terminal, which a finger moves sideways, too: the
  /// strip for the swipe to another server lies above them.
  double get _keysHeight =>
      _pageShown &&
          _goProxyUrl.isNotEmpty &&
          _activeServer?.type == ServerType.terminal
      ? terminalKeysHeight + MediaQuery.paddingOf(context).bottom
      : 0;

  /// The VPN indicator only shows once a profile has been imported.
  bool get _vpnProfileConfigured => _vpnConfig.isNotEmpty;

  String get _vpnStateLabel => _vpnReconnecting || _vpn.reconnecting
      ? 'Reconnecting…'
      : switch (_vpn.state) {
          VpnConnectionState.connected => 'Connected',
          VpnConnectionState.connecting => 'Connecting…',
          VpnConnectionState.disconnecting => 'Disconnecting…',
          VpnConnectionState.error => 'Error',
          VpnConnectionState.disconnected => 'Disconnected',
        };

  /// The menu's "Dictated": the last texts, to insert one again.
  Future<void> _openRecentDictations() async {
    _scaffoldKey.currentState?.closeDrawer();
    await showRecentDictations(
      context,
      recent: _speech.recent,
      onInsert: _speech.insertAsText,
    );
  }

  /// A page's profile: where dictation and AI editing type, or null for
  /// pages without a chat composer (VS Code, plain pages).
  PageProfile? _profileOf(Server? server) =>
      server == null ? null : pageProfileFor(server.type);

  /// The script that puts [text] into [server]'s message box.
  String _insertScript(
    Server? server,
    String text, {
    bool replace = false,
    bool keepFocus = false,
    bool autoSend = false,
  }) {
    final profile = _profileOf(server) ?? kOpencodeProfile;
    return buildInsertScript(
      text: text,
      replace: replace,
      keepFocus: keepFocus,
      autoSend: autoSend,
      composerSelector: profile.composerSelector,
      editorHandlesInput: profile.editorHandlesInput,
    );
  }

  /// The mic button is only useful on pages that take a text: with a chat
  /// composer (the element dictation types into), and in a terminal.
  bool get _voiceButtonVisible =>
      _voiceEnabled && (_profileOf(_activeServer) != null || _keysHeight > 0);

  /// AI editing needs a message box to work on: not in a terminal.
  bool get _aiHere => _aiEnabled && _profileOf(_activeServer) != null;

  void _voiceStart([PttMode mode = PttMode.smart]) {
    // Feedback says "it listens": not while the last text is awaited.
    _pressTaken = _speech.canStart;
    if (_pressTaken) {
      _pressFeedback();
      _voiceServerId = _activeServerId;
    }
    _speech.start(
      autoFocus: _voiceAutoFocus,
      autoSend: _voiceAutoSend,
      languages: _voiceLanguages,
      mode: mode,
      preview: _pttPreview,
    );
  }

  void _voiceEnd() {
    if (_pressTaken) _releaseFeedback();
    _speech.stop();
  }

  /// Mode of the plain mic:
  /// pure dictation when the separate AI button is shown, else smart.
  PttMode get _micMode =>
      _aiSecondButton && _aiHere ? PttMode.dictate : PttMode.smart;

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
  /// The text belongs to the server the dictation was started on. When
  /// another one is shown by now, a plain text is still inserted there; an
  /// instruction for the AI is offered (its proposal needs the page).
  ///
  /// Returns true when the result was handled (inserted, handed to the
  /// AI flow, a reply, or offered); throws an [InsertFailure] when a plain
  /// insert failed — the caller then offers the text.
  Future<bool> _processVoiceResult(
    String text,
    bool autoFocus,
    bool autoSend,
    PttMode mode,
  ) async {
    final server = _serverById(_voiceServerId ?? '');
    if (server == null) throw const InsertFailure('no-server');
    Future<bool> insert() =>
        _insertTextOn(server, text, keepFocus: autoFocus, autoSend: autoSend);
    final routeToAi = shouldRouteToAi(
      mode: mode,
      aiEnabled: _aiEnabled && _profileOf(server) != null,
    );
    if (server.id != _activeServerId) {
      // An empty message box: the instruction is the message itself.
      if (routeToAi && (await _readFrom(server))?.trim() != '') {
        _speech.offer(
          text,
          'You left ${server.name} meanwhile. The text was not inserted.',
        );
        return true;
      }
      await insert();
      _showSnack('Inserted on ${server.name}.');
      return true;
    }
    switch (routeDictation(
      awaitingVoice: _aiBubble.awaitingVoice,
      aiThinking: _aiBubble.isThinking,
      routeToAi: routeToAi,
    )) {
      case DictationRoute.replyToCard:
        _aiBubble.voiceReply(
          text,
          insertAsText: () => _speech.insertAsText(text),
        );
        return true;
      case DictationRoute.busy:
        _speech.offer(text, 'The AI is still working on your last request.');
        return true;
      case DictationRoute.insert:
        return insert();
      case DictationRoute.ai:
        break;
    }
    final existing = await _readFrom(server);
    if (existing == null) {
      _speech.offer(text, 'Could not read the chat input.');
      return true;
    }
    // Nothing to edit — the dictation is the message itself.
    if (existing.trim().isEmpty) return insert();
    // Detached from the PTT session: the mic is free again right away, so
    // the user can hold it to answer / refine the card.
    unawaited(_runAiFlow(server, text, existing, insert));
    return true;
  }

  /// One Smart-apply round for [instruction] on [server], whose message box
  /// holds [existing].
  Future<void> _runAiFlow(
    Server server,
    String instruction,
    String existing,
    Future<bool> Function() insertFallback,
  ) async {
    final serverId = server.id;
    _aiFlowServerId = serverId;
    // "No, only the last one" refers to the text the last instruction left,
    // not to another message.
    final last = _lastAiEdit;
    final sameText =
        last != null &&
        last.serverId == serverId &&
        last.text.trim() == existing.trim();
    // Each flow has its own token: cancelling/dismissing drops exactly
    // this flow, never the one the user starts right after.
    final flowId = _aiBubble.beginFlow(
      insertAsText: () => _speech.insertAsText(instruction),
    );
    final flow = VoiceEditFlow(
      readComposer: () => _readFrom(server),
      analyze: _analyzeAiEdit,
      apply: (text) => _applyAiEditOn(serverId, text),
      present: _aiBubble.present,
      settings: _currentAiSettings,
      previousInstruction: sameText ? last.instruction : null,
      onFailure: (message, dictation) => _speech.offer(dictation, message),
      onApplied: (edit) {
        // Only what was taken: the AI is told to combine the next instruction
        // with this one.
        _lastAiEdit = (
          serverId: serverId,
          instruction: instruction,
          text: edit.newText,
        );
        _onAiApplied(serverId, edit);
      },
      onNoChange: (message) =>
          _aiBubble.showToast(message, icon: Icons.info_outline_rounded),
      onThinking: (thinking) => thinking
          ? _aiBubble.startThinking(flowId)
          : _aiBubble.stopThinking(flowId),
      isCancelled: () => _aiBubble.isCancelled(flowId),
    );
    final outcome = await flow.process(instruction);
    // The composer emptied meanwhile: insert the dictation as is.
    if (outcome != VoiceEditOutcome.empty || !mounted) return;
    try {
      await insertFallback();
    } on InsertFailure {
      _speech.offer(instruction, voiceErrorMessage('insert-failed'));
    }
  }

  String? get _activeServerId => _activeServer?.id;

  /// Applies an AI edit only while [serverId] is still the active server
  /// (the user may have switched while the AI was thinking).
  Future<bool> _applyAiEditOn(String? serverId, String text) async {
    final server = _activeServer;
    if (!mounted || server == null || server.id != serverId) return false;
    return _applyAiEdit(server, text);
  }

  /// "✓ Fixed 2 typos · Undo": Undo restores the exact previous text.
  void _onAiApplied(String serverId, AiAppliedEdit edit) {
    if (!mounted) return;
    _aiBubble.showToast(
      edit.summary,
      onUndo: () async {
        // Only while the composer still holds exactly the AI's text —
        // never wipe what the user typed after the edit.
        final now = await _readFrom(_serverById(serverId));
        if (now == null || now.trim() != edit.newText.trim()) {
          _showVoiceMessage('The text changed since the edit — Undo skipped.');
          return;
        }
        bool undone;
        try {
          undone = await _applyAiEditOn(serverId, edit.previousText);
        } on InsertFailure {
          undone = false;
        }
        if (undone) {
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

  /// What stands in [server]'s message box (null when unavailable).
  Future<String?> _readFrom(Server? server) async {
    final profile = _profileOf(server) ?? kOpencodeProfile;
    return parseReadResult(
      await _runOn(
        server,
        buildReadScript(
          composerSelector: profile.composerSelector,
          editorHandlesInput: profile.editorHandlesInput,
        ),
      ),
    ).text;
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
    final client =
        widget.llmClient ??
        (settings.provider.isAnthropic
            ? _anthropicClient
            : _openAiCompatibleClient);
    final outcome = await AiEditController(client: client).analyze(
      existingText: existing,
      instruction: instruction,
      settings: settings,
      question: question,
      answer: answer,
      previousInstruction: previousInstruction,
    );
    // Sizes and the decision only: what was dictated and what stands in the
    // message box is nobody's business in a log.
    if (kDebugMode) {
      debugPrint(
        '[ai-edit] existing=${existing.length}ch '
        'instruction=${instruction.length}ch action=${outcome.action.name} '
        'conf=${outcome.confidence} result=${outcome.result.length}ch',
      );
    }
    return outcome;
  }

  /// Replaces the composer content with the final text. Never sends the
  /// message and never grabs focus — an applied edit is for review, not
  /// for firing.
  Future<bool> _applyAiEdit(Server server, String text) =>
      _insertOn(server, _insertScript(server, text, replace: true));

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
    _speechService.playClick(_pttSoundVolume / 100.0);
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

  /// How long the engine may mend a break by itself ([_onVpnMendLimit]).
  static const Duration _vpnMendLimit = Duration(minutes: 2);
  Timer? _vpnConnectTimer;

  /// How long after a mended break the pages are looked at: one that was
  /// loading comes by itself then, or not ([ServerWebViewState.vpnMended]).
  static const Duration _vpnMendedDelay = Duration(seconds: 1);
  Timer? _vpnMendedTimer;

  /// That time is over, in the background: dial when codeview is back.
  bool _mendOverdue = false;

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
    // The engine mends a short break by itself, and the tunnel keeps what
    // the pages send: they stay as they are. Not yet shown, they wait.
    final up = _vpn.isConnected || (_vpn.tunnelUp && _vpnLoadReady);
    if (_vpn.state == VpnConnectionState.error) _vpnConnectFailed = true;
    if (_vpn.state == VpnConnectionState.connecting) {
      // An attempt runs: a planned one would cut it.
      _vpnReconnectTimer?.cancel();
      _vpnReconnectTimer = null;
      if (_vpn.reconnecting) {
        _vpnConnectTimer ??= Timer(_vpnMendLimit, _onVpnMendLimit);
      }
    } else {
      // The attempt is over: its timeout must not replace the reason.
      _vpnConnectTimer?.cancel();
      _vpnConnectTimer = null;
    }
    if (_vpn.isConnected) _mendOverdue = false;
    if (!up) _stuckCheckTimer?.cancel();
    if (!_vpn.isConnected) _vpnMendedTimer?.cancel();
    if (up != _lastTunnelUp) {
      if (up) _noteDirectPages();
      _newPages(_servers);
    }
    if (up && !_lastTunnelUp) {
      _vpnConnectFailed = false;
      _vpnReconnectAttempts = 0;
      _vpnReconnectTimer?.cancel();
      _vpnReconnectTimer = null;
      _vpnConnectTimer?.cancel();
      _vpnConnectTimer = null;
      _flashConnected();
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
    } else if (up) {
      if (_vpn.isConnected && !_lastVpnConnected) {
        _flashConnected();
        _vpnMendedTimer?.cancel();
        _vpnMendedTimer = Timer(_vpnMendedDelay, () {
          for (final server in _servers) {
            _pageOf(server)?.vpnMended();
            _terminalOf(server)?.vpnMended();
          }
        });
      }
    } else {
      // Left the connected state (drop/interruption/failure) — the pill
      // returns and the reconnect cycle may start.
      _vpnHintTimer?.cancel();
      _vpnConnectedHint = false;
      _vpnLoadTimer?.cancel();
      _vpnLoadReady = false;
      _scheduleVpnReconnect();
    }
    _lastTunnelUp = up;
    _lastVpnConnected = _vpn.isConnected;
    _syncDirectProbing();
    _syncPreload();
    // The body swaps between the webviews and the VPN-waiting view.
    if (mounted) setState(() {});
  }

  /// Connected: the status pill shows it for 3 seconds, then hides.
  void _flashConnected() {
    final app = WidgetsBinding.instance.lifecycleState;
    if (app == null || app == AppLifecycleState.resumed) {
      askForNotifications(widget.settingsStore);
    }
    _vpnHintTimer?.cancel();
    _vpnConnectedHint = true;
    _vpnHintTimer = Timer(const Duration(seconds: 3), () {
      if (mounted) setState(() => _vpnConnectedHint = false);
    });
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
    _syncPreload();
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
      !(_vpnEnabled && _vpn.tunnelUp);

  /// No tunnel to pass through: a direct check now tells the truth.
  bool get _tunnelGone => !_awaitingTunnelDown && !_vpn.tunnelUp;

  /// Starts or stops the direct checks to match [_directOnly].
  void _syncDirectProbing() {
    if (!_directOnly) _direct.clear();
    final want =
        _loaded &&
        _settingsLoaded &&
        _directOnly &&
        _tunnelGone &&
        WidgetsBinding.instance.lifecycleState != AppLifecycleState.paused;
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
              final url = Uri.tryParse(_urlOf(server));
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
    if (_vpnEnabled && _lastTunnelUp && _vpnLoadReady && !_vpn.tunnelUp) {
      _stuckPages.pagesRanWithoutTunnel();
    }
  }

  /// The same for pages that ran directly until now.
  void _noteDirectPages() {
    if (_servers.any((s) => _live.contains(s.id) && _direct[s.id] == true)) {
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
      final url = Uri.tryParse(_urlOf(server));
      if (url == null || url.host.isEmpty) continue;
      final waiting =
          widget.pageWaiting?.call(server) ??
          _pageOf(server)?.waitingForServer ??
          _terminalOf(server)?.waitingForServer ??
          false;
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
    if (_mendOverdue) {
      _mendOverdue = false;
      _vpnConnectTimer?.cancel();
      _onVpnMendLimit();
      return;
    }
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

  /// The engine could not mend the break so far. It goes on with the
  /// server's address it once looked up; a new session looks it up again
  /// (it changes at home connections). But the pages go with the tunnel, so
  /// not while the phone has no network, and not from the background, where
  /// Android often refuses to start a VPN: then once codeview is back.
  Future<void> _onVpnMendLimit() async {
    _vpnConnectTimer = null;
    final app = WidgetsBinding.instance.lifecycleState;
    if (app != null && app != AppLifecycleState.resumed) {
      _mendOverdue = true;
      return;
    }
    final dial = await _vpn.isOnline();
    if (!mounted || !_vpn.reconnecting || _vpnConnectTimer != null) return;
    if (dial) {
      _connectConfiguredVpn();
    } else {
      _vpnConnectTimer = Timer(_vpnMendLimit, _onVpnMendLimit);
    }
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

  /// A tap on the VPN pill: says what is wrong and does what helps.
  void _onVpnPillTap() {
    switch (_vpn.state) {
      case VpnConnectionState.connected:
        _showSnack('The VPN is connected.');
      case VpnConnectionState.connecting when _vpn.reconnecting:
        _showSnack('Connecting the VPN again…');
        _connectConfiguredVpn();
      case VpnConnectionState.connecting || VpnConnectionState.disconnecting:
        _showSnack('VPN: ${_vpnStateLabel.toLowerCase()}');
      case _ when _vpn.failure == VpnFailure.credentials:
        _showSnack(_vpn.error ?? 'The VPN refused the login.');
        _openSettings(tab: SettingsTab.vpn);
      case VpnConnectionState.error || VpnConnectionState.disconnected:
        final reason = _vpn.error;
        _showSnack(
          reason == null
              ? 'Connecting the VPN again…'
              : '$reason Connecting again…',
        );
        _vpnReconnectAttempts = 0;
        _connectConfiguredVpn();
    }
  }

  /// Master switch in the drawer: enabling connects now (when a profile
  /// exists), disabling disconnects and lets servers load normally.
  void _onVpnEnabledChanged(bool enabled) {
    if (enabled) {
      _vpnConnectFailed = false;
      _noteDirectPages();
    }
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
    setState(() {
      _vpnEnabled = enabled;
      _onlyShownPage();
    });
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
    // In the background (Disconnect in the notification) a frame comes only
    // when forced; the VPN ends also without one.
    final binding = WidgetsBinding.instance;
    if (!binding.framesEnabled) binding.scheduleForcedFrame();
    await binding.endOfFrame.timeout(
      const Duration(seconds: 1),
      onTimeout: () {},
    );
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
  /// 2. A tab without history closes and leads back to where it was opened.
  /// 3. Otherwise the FIRST back shows a hint; a SECOND back within two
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
    final webview = _pageOf(_activeServer);
    if (webview != null && await webview.canGoBack()) {
      await webview.goBack();
      return;
    }
    if (!mounted) return;
    final shown = _activeServer;
    if (shown != null && _openers.containsKey(shown.id)) {
      await _closeTab(shown);
      return;
    }
    final now = DateTime.now();
    if (_lastBackPress != null &&
        now.difference(_lastBackPress!) < const Duration(seconds: 2)) {
      SystemNavigator.pop();
      return;
    }
    _lastBackPress = now;
    _showSnack('Press back again to exit');
  }

  // ---- Browser (temporary tabs + bookmarks) ------------------------------

  void _webviewBack() => _pageOf(_activeServer)?.goBack();

  void _webviewForward() => _pageOf(_activeServer)?.goForward();

  /// Shown above everything, the open menu included (see [build]), and
  /// above the keyboard.
  void _showSnack(String message, {SnackBarAction? action}) {
    if (!mounted) return;
    final mq = MediaQuery.of(context);
    // Above the open menu's bottom buttons, which it must not cover.
    final menuOpen = _scaffoldKey.currentState?.isDrawerOpen ?? false;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          margin: EdgeInsets.fromLTRB(
            16,
            0,
            16,
            (menuOpen ? 72 : 16) + mq.viewInsets.bottom,
          ),
          content: Text(message),
          action: action,
          persist: false,
        ),
      );
  }

  /// A link that is not a web address (`mailto:`, …). Another app opens it
  /// only when the user says so: a page alone must not leave codeview.
  void _openForeignLink(Uri link) {
    final question = otherAppQuestion(link);
    if (question == null) {
      _showSnack('codeview cannot open "${link.scheme}:" links.');
      return;
    }
    _showSnack(
      question,
      action: SnackBarAction(
        label: 'Open',
        onPressed: () async {
          if (await openInOtherApp(link)) return;
          _showSnack('No app on this phone opens this link.');
        },
      ),
    );
  }

  /// A server was chosen in the launcher while codeview runs.
  void _openFromLauncher(String id) {
    if (!mounted) return;
    if (!_loaded) {
      _launchedWith = id;
      return;
    }
    // Whatever is open above the pages is in the way.
    Navigator.of(context).popUntil((route) => route.isFirst);
    _scaffoldKey.currentState?.closeDrawer();
    final index = _servers.indexWhere((s) => s.id == id);
    if (index < 0) {
      _showSnack('That server is not in codeview any more.');
      return;
    }
    _goTo(index);
  }

  /// Opens [raw] on the page of the server it belongs to, else in a tab (a
  /// closeable page that stays until it is closed). An address that is open
  /// in a tab already is shown there.
  Future<void> _openUrl(String raw) async {
    final url = normalizeUrl(raw);
    if (url == null) {
      _showSnack('Enter a valid URL, e.g. http://192.168.1.10:8080');
      return;
    }
    final uri = Uri.parse(url);
    final home = serverForUrl(_servers, uri, preferId: _activeServerId);
    if (home != null) {
      _openOnServer(home, uri);
      return;
    }
    final open = _servers.indexWhere((s) => s.temporary && s.url == url);
    if (open >= 0) {
      _goTo(open);
      return;
    }
    final tab = Server(
      id: DateTime.now().microsecondsSinceEpoch.toString(),
      name: displayNameForUrl(url),
      url: url,
      type: ServerType.web,
      temporary: true,
    );
    final from = _activeServerId;
    if (from != null) _openers[tab.id] = from;
    _setServers([..._servers, tab], show: tab.id);
    await _persist();
  }

  /// [uri] belongs to [server]: goes to its page, and there to [uri]. Just
  /// the server's address leaves a page behind it where it is.
  void _openOnServer(Server server, Uri uri) {
    if (server.type == ServerType.dsh && parseDshLoginLink('$uri') != null) {
      setState(() => _signInLinks[server.id] = DshLink(uri));
    } else if (server.id == _activeServerId || !isServerAddress(server, uri)) {
      final page = _pageOf(server);
      page == null ? _startUrls[server.id] = uri : page.open(uri);
    }
    _goTo(_servers.indexWhere((s) => s.id == server.id));
  }

  /// Closes a tab; when it was the shown page, back to where it was opened.
  Future<void> _closeTab(Server tab) async {
    final at = _servers.indexWhere((s) => s.id == tab.id);
    if (at < 0) return;
    final shown = _activeServerId == tab.id;
    final opener = _openers[tab.id];
    _setServers([
      for (final s in _servers)
        if (s.id != tab.id) s,
    ], show: shown ? opener : null);
    _showSnack(
      'Tab closed',
      action: SnackBarAction(
        label: 'Undo',
        onPressed: () {
          if (!mounted || _serverById(tab.id) != null) return;
          if (opener != null) _openers[tab.id] = opener;
          _setServers(
            [..._servers]..insert(math.min(at, _servers.length), tab),
            show: shown ? tab.id : null,
          );
          _persist();
        },
      ),
    );
    await _persist();
  }

  Future<void> _showBookmarks() async {
    var unreadable = 0;
    final bookmarks = await widget.bookmarksStore.load(
      onUnreadable: (n) => unreadable = n,
    );
    final server = _activeServer;
    final current = server == null || server.type == ServerType.terminal
        ? null
        : await _pageOf(server)?.bookmark() ??
              Bookmark(name: displayNameForUrl(server.url), url: server.url);
    if (!mounted) return;
    if (unreadable > 0) {
      _showSnack('Some bookmarks could not be read. A copy is kept.');
    }
    await showModalBottomSheet<void>(
      context: context,
      builder: (sheet) => BookmarksSheet(
        bookmarks: bookmarks,
        current: current,
        store: widget.bookmarksStore,
        onOpen: (url) {
          Navigator.of(sheet).pop();
          _openFromMenu(url);
        },
        onBookmarked: (bookmark) {
          Navigator.of(sheet).pop();
          _showSnack('Bookmarked ${bookmark.name}');
        },
      ),
    );
  }

  /// An address chosen in the menu, which has done its work then.
  void _openFromMenu(String url) {
    setState(() => _browserOpen = false);
    _closeDrawer();
    _openUrl(url);
  }

  // ---- The server list in the menu ---------------------------------------

  /// Asks the servers now and every 10 s while the menu is open.
  void _askWhoAnswers(bool menuOpen) {
    _answeringTimer?.cancel();
    _answeringTimer = null;
    if (!menuOpen) return;
    _askServers();
    _answeringTimer = Timer.periodic(
      const Duration(seconds: 10),
      (_) => _askServers(),
    );
  }

  Future<void> _askServers() async {
    // On the way to the tunnel nothing answers, which says nothing.
    if (_vpnPauseServerLoading) {
      if (_answering.isNotEmpty) setState(_answering.clear);
      return;
    }
    final probe = widget.serverProbe ?? probeServer;
    await Future.wait([
      for (final server in _servers)
        // Of a terminal GoProxy would answer, which says nothing about the PC.
        if (!server.temporary && server.type != ServerType.terminal)
          () async {
            final url = Uri.tryParse(server.url);
            if (url == null || url.host.isEmpty) return;
            final answers = await probe(url);
            if (!mounted || _answering[server.id] == answers) return;
            setState(() => _answering[server.id] = answers);
          }(),
    ]);
  }

  void _moveServer(int from, int to) {
    final servers = _savedServers;
    servers.insert(to, servers.removeAt(from));
    // Browser pages keep their places between them.
    var next = 0;
    _setServers([for (final s in _servers) s.temporary ? s : servers[next++]]);
    _persist();
  }

  List<Server> get _savedServers => [
    for (final s in _servers)
      if (!s.temporary) s,
  ];

  /// The left menu:
  ///
  /// - **Top**: the browser: its address field and the pages open in it.
  /// - **Bottom**, near the thumb: the servers under their title, from the
  ///   bottom up (the first one is the lowest), in tall rows; Edit / Copy
  ///   address / Delete in a ⋮ menu (or a long-press).
  /// - **Page tools** for the current server (reload, PC mode, zoom).
  /// - **One strip**: VPN switch, GoProxy, Browser, Settings.
  Widget _buildDrawer(BuildContext context) {
    final servers = _savedServers;
    final pages = [
      for (final s in _servers)
        if (s.temporary) s,
    ];
    return SafeArea(
      child: Column(
        children: [
          // The browser panel: back/forward, bookmarks and a URL field
          // (auto-focused so typing can start right away). Near the TOP so
          // the keyboard never covers it.
          AnimatedSize(
            duration: const Duration(milliseconds: 200),
            curve: Curves.easeOutCubic,
            alignment: Alignment.topCenter,
            child: !_browserOpen
                ? const SizedBox(width: double.infinity)
                : Column(
                    children: [
                      BrowserBar(
                        autofocus: true,
                        hasPage: _servers.isNotEmpty,
                        onBack: _webviewBack,
                        onForward: _webviewForward,
                        onBookmarks: _showBookmarks,
                        onOpenUrl: _openFromMenu,
                      ),
                      const Divider(height: 1),
                    ],
                  ),
          ),
          Expanded(
            child: LayoutBuilder(
              builder: (context, room) => Column(
                children: [
                  if (pages.isNotEmpty) ...[
                    _drawerTitle(context, 'Browser pages'),
                    ConstrainedBox(
                      constraints: BoxConstraints(
                        maxHeight: _pagesHeight(room.maxHeight, servers.length),
                      ),
                      child: ListView(
                        shrinkWrap: true,
                        padding: const EdgeInsets.only(bottom: 4),
                        children: [for (final s in pages) _drawerRow(s)],
                      ),
                    ),
                    const Divider(height: 1),
                  ],
                  Expanded(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        _drawerTitle(
                          context,
                          'Servers',
                          action: _reordering
                              ? TextButton(
                                  key: const Key('reorder-done'),
                                  onPressed: () =>
                                      setState(() => _reordering = false),
                                  child: const Text('Done'),
                                )
                              : IconButton(
                                  icon: const Icon(Icons.add),
                                  tooltip: 'Add server',
                                  onPressed: _addServer,
                                ),
                        ),
                        Flexible(
                          child: ReorderableListView.builder(
                            shrinkWrap: true,
                            reverse: true,
                            buildDefaultDragHandles: false,
                            onReorderItem: _moveServer,
                            padding: const EdgeInsets.symmetric(vertical: 4),
                            itemCount: servers.length,
                            itemBuilder: (context, index) => _drawerRow(
                              servers[index],
                              handle: !_reordering
                                  ? null
                                  : _reorderHandle(servers[index], index),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          const Divider(height: 1),
          // Page tools for the current server: reload, PC mode, zoom.
          _WebControlsBar(
            controls: _controls,
            pcMode: _activeServer?.pcMode ?? false,
            enabled: _servers.isNotEmpty,
            onPcModeChanged: _activeServer?.type == ServerType.terminal
                ? null
                : _togglePcMode,
          ),
          _DrawerStrip(
            vpnConfigured: _vpnProfileConfigured,
            onVpnAdd: () => _openSettings(tab: SettingsTab.vpn),
            vpnEnabled: _vpnEnabled,
            vpnState: _vpnEnabled ? _vpnStateLabel : 'Off',
            onVpnChanged: _onVpnEnabledChanged,
            goProxy: _goProxy,
            onGoProxy: _openGoProxy,
            browserOpen: _browserOpen,
            onBrowser: () => setState(() => _browserOpen = !_browserOpen),
            dictations: _speech.recent,
            onDictations: _voiceButtonVisible ? _openRecentDictations : null,
            onSettings: () => _openSettings(),
          ),
        ],
      ),
    );
  }

  /// What the browser pages may take of the menu's [room]: what [servers]
  /// rows leave, one page at least and about a third at most.
  static double _pagesHeight(double room, int servers) {
    const titles = 2 * 48.0;
    const serverRow = 76.0;
    const pageRow = 56.0;
    final left = room - titles - servers * serverRow - 12;
    return math.min(math.max(left, pageRow), room * 0.35);
  }

  Widget _drawerTitle(BuildContext context, String title, {Widget? action}) =>
      SizedBox(
        height: 48,
        child: Row(
          children: [
            const SizedBox(width: 20),
            Expanded(
              child: Text(
                title,
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
            ?action,
            const SizedBox(width: 8),
          ],
        ),
      );

  Widget _drawerRow(Server server, {Widget? handle}) => _ServerRow(
    key: Key('server-row-${server.id}'),
    server: server,
    selected: server.id == _activeServerId,
    answers: _answering[server.id],
    handle: handle,
    onReorder: () => setState(() => _reordering = true),
    onTap: () {
      _closeDrawer();
      _goTo(_servers.indexWhere((s) => s.id == server.id));
    },
    onClose: () => _closeTab(server),
    onCopy: () {
      Clipboard.setData(ClipboardData(text: server.url));
      _showSnack('Address copied');
    },
    onEdit: () => _editServer(server),
    onDelete: () => _deleteServer(server),
  );

  Widget _reorderHandle(Server server, int index) =>
      ReorderableDragStartListener(
        key: Key('server-handle-${server.id}'),
        index: index,
        child: Semantics(
          label: 'Move ${server.name}',
          child: const Padding(
            padding: EdgeInsets.all(12),
            child: Icon(Icons.drag_handle),
          ),
        ),
      );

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
        setState(() => _signInLinks[server.id] = DshLink(link));
        if (serverUrl != current.url) {
          _updateServer(server.id, (s) => s.copyWith(url: serverUrl));
          await _persist();
        }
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
          onImportPcs: () async =>
              (await _chooseGoProxyImport(routeContext))?.summary,
          onRefreshPc: (machine) => _refreshGoProxyPc(routeContext, machine),
          onTerminalAsServer: (machine, shell) =>
              _showTerminalAsServer(routeContext, machine, shell),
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

  /// The user chooses which of GoProxy's web UIs and terminals become servers.
  /// [session] and [password]: from a login a moment ago. Null: nothing was
  /// imported.
  Future<PcImportPlan?> _chooseGoProxyImport(
    BuildContext context, {
    GoProxyClient? session,
    String? password,
  }) => showPcImportSheet(
    context,
    machines: () => (session ?? _goProxy.api).machines(),
    existing: () => _servers,
    import: (context, chosen) {
      final sheet = ModalRoute.of(context);
      return _importFromGoProxy(
        context,
        chosen,
        session: session,
        password: password,
        wanted: () => sheet?.isActive ?? true,
      );
    },
  );

  /// Makes [chosen] servers, or updates them, and saves the list. Asks the
  /// admin password only when GoProxy's web login is needed for them and
  /// there is none (never stored here). Null: cancelled there, or not
  /// [wanted] any more when GoProxy has answered.
  Future<PcImportPlan?> _importFromGoProxy(
    BuildContext context,
    List<PcImportItem> chosen, {
    GoProxyClient? session,
    String? password,
    bool Function()? wanted,
  }) async {
    Future<PcImportPlan> run(GoProxyClient client, String? password) =>
        importFromGoProxy(
          session: client,
          chosen: chosen,
          existing: () => _servers,
          adminUrl: _goProxy.connection.adminUrl,
          adminPassword: password,
        );
    final plan = session != null
        ? await run(session, password)
        : !chosen.any((i) => i.needsWeb)
        ? await run(_goProxy.api, null)
        : await _goProxy.withWeb(
            () => askGoProxyAdminPassword(
              context,
              username: _goProxy.connection.username,
            ),
            run,
          );
    if (plan == null || !mounted || wanted?.call() == false) return null;
    _listChanged(plan.servers);
    await _persist();
    return plan;
  }

  /// "Open" on a Remote PC whose [kind] is not in codeview yet (or moved):
  /// adds just that, and says what became of it.
  Future<void> _importOne(
    BuildContext context,
    GpMachine machine,
    PcImportKind kind,
  ) async {
    String? says;
    try {
      final plan = await _importFromGoProxy(context, [
        PcImportItem(machine: machine, kind: kind),
      ]);
      says = plan?.summary;
    } on GoProxyException catch (e) {
      says = e.message;
    }
    if (says == null || !context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(says)));
  }

  /// An action on [machine] may have moved its web UIs: codeview's servers of
  /// it follow. Adds none. Null: nothing changed.
  Future<String?> _refreshGoProxyPc(
    BuildContext context,
    GpMachine machine,
  ) async {
    final here = [
      for (final i in pcImportItems([machine], _servers))
        if (i.present && i.problem.isEmpty) i,
    ];
    if (here.isEmpty) return null;
    try {
      final plan = await _importFromGoProxy(context, here);
      return plan == null || plan.updated.isEmpty && plan.skipped.isEmpty
          ? null
          : plan.summary;
    } on GoProxyException catch (e) {
      return e.message;
    }
  }

  /// "Show as server" on a terminal of [machine]: it becomes one, when it is
  /// none yet, and goes on there in the same [shell].
  void _showTerminalAsServer(
    BuildContext context,
    GpMachine machine,
    String shell,
  ) {
    final id = terminalServerId(machine.id);
    final server = _serverById(id);
    _startShells[id] = shell;
    if (server == null) {
      _listChanged([
        ..._servers,
        terminalServer(
          machineId: machine.id,
          pcName: machine.name,
          adminUrl: _goProxy.connection.adminUrl,
        ),
      ]);
      _persist();
    } else if (_terminalOf(server) != null) {
      // It has another shell open, or had this one until it was opened there.
      setState(() => _newPages([server]));
    }
    Navigator.of(context).popUntil((r) => r.isFirst);
    _goTo(_servers.indexWhere((s) => s.id == id));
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
          !isImportedServer(s) &&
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
          !isImportedServer(s) &&
          u != null &&
          url != null &&
          u.host == url.host &&
          u.port == url.port;
    });
  }

  /// "Open DSH" on a Remote PC: switch to its DSH server (importing it
  /// first when it is not in codeview yet, or when DSH now answers only
  /// on the PC itself and its server still has the PC's address).
  Future<void> _openGoProxyDsh(BuildContext context, GpMachine machine) async {
    bool usable(int i) =>
        i >= 0 && (machine.dshOpenable || isDshThroughGoProxy(_servers[i].url));
    var index = _serverIndexForDsh(machine);
    if (!usable(index)) {
      await _importOne(context, machine, PcImportKind.dsh);
      index = _serverIndexForDsh(machine);
      if (!usable(index)) return;
    }
    if (!context.mounted) return;
    Navigator.of(context).popUntil((r) => r.isFirst);
    if (mounted) _goTo(index);
  }

  /// "Open" on a Remote PC: switch to its server (importing it first when
  /// it is not in codeview yet).
  Future<void> _openGoProxyPc(BuildContext context, GpMachine machine) async {
    var index = _serverIndexForPc(machine);
    if (index < 0) {
      await _importOne(context, machine, PcImportKind.opencode);
      index = _serverIndexForPc(machine);
      if (index < 0) return;
    }
    if (!context.mounted) return;
    Navigator.of(context).popUntil((r) => r.isFirst);
    if (mounted) _goTo(index);
  }

  Future<void> _openSettings({SettingsTab? tab}) async {
    _scaffoldKey.currentState?.closeDrawer();
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => SettingsScreen(
          initialTab: tab ?? SettingsTab.voice,
          store: widget.settingsStore,
          vpnController: _vpn,
          onVpnSwitch: _onVpnEnabledChanged,
          goProxy: _goProxy,
          onGoProxyImport: _chooseGoProxyImport,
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
    final link = result.signInLink;
    if (link != null) _signInLinks[server.id] = DshLink(link);
    _listChanged([..._servers, server], show: server.id);
    await _persist();
  }

  /// Servers were added or imported. The first ones bring the swipes with
  /// them, which nothing on the screen shows.
  void _listChanged(List<Server> servers, {String? show}) {
    final first = _servers.isEmpty && servers.isNotEmpty;
    _setServers(servers, show: show);
    if (first && !_gestureHintSeen) setState(() => _showGestureHint = true);
  }

  Future<void> _editServer(Server server) async {
    final result = await showServerFormSheet(context, existing: server);
    if (result == null) return;
    if (!mounted) return;
    final link = result.signInLink;
    if (link != null) _signInLinks[server.id] = DshLink(link);
    // What a page is made with. (Its address makes a new one by itself.)
    if (result.server.type != server.type ||
        result.server.password != server.password) {
      _newPages([server]);
    }
    _updateServer(server.id, (_) => result.server);
    await _persist();
  }

  Future<void> _deleteServer(Server server) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete server?'),
        content: Text(
          server.type == ServerType.terminal
              ? 'Remove "${server.name}"? What runs in it goes on for up to '
                    '24 hours: GoProxy > PCs shows it.'
              : 'Remove "${server.name}"?',
        ),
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
    _terminalOf(server)?.endUnused();
    _setServers([
      for (final s in _servers)
        if (s.id != server.id) s,
    ]);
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
    final page = _pageOf(index < _servers.length ? _servers[index] : null);
    _loadProgress.value = page == null || page.hasLoaded ? 1.0 : 0.0;
  }

  Widget _webViewFor(Server server, int index) {
    final key = _webViewKeys.putIfAbsent(_pageKey(server), GlobalKey.new);
    if (widget.webViewBuilder != null) {
      widget.onPageCreated?.call(server, _openUrl);
      widget.onForeignLinks?.call(_openForeignLink);
      return widget.webViewBuilder!(
        server,
        index == _activeIndex ? _controls : null,
      );
    }
    if (server.type == ServerType.terminal) {
      return _goProxyUrl.isEmpty
          ? TerminalNeedsGoProxyView(
              onConnect: () => _openSettings(tab: SettingsTab.goProxy),
            )
          : TerminalPage(
              key: key,
              controller: _goProxy,
              machineId: terminalMachineIdOf(server),
              label: server.name,
              terminal: _startShells.remove(server.id) ?? '',
              inList: true,
              shown: index == _activeIndex,
              zoom: _zoomPercentFor(server),
              controls: index == _activeIndex ? _controls : null,
            );
    }
    return ServerWebView(
      key: key,
      server: server,
      controls: index == _activeIndex ? _controls : null,
      zoom: _zoomPercentFor(server),
      // Persist a manually entered opencode/VS Code password into the
      // server config so every future session auto-submits it.
      onManualAuth: (password) {
        _updateServer(server.id, (s) => s.copyWith(password: password));
        _persist();
      },
      // Links to other sites (and target=_blank windows) become
      // closeable temporary tabs inside the app.
      onOpenExternalUrl: _openUrl,
      onUnsupportedLink: _openForeignLink,
      startUrl: _startUrls.remove(server.id),
      // Its picture for the next swipe.
      onLoaded: () => _switch.photographSoon(server.id),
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
    final size = MediaQuery.sizeOf(context);
    return PopScope(
      // Back is handled here (webview history first, then double-back to
      // exit); the drawer and pushed routes keep their default behavior.
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        _handleSystemBack();
      },
      // Two scaffolds: messages are shown by the outer one, so the open menu
      // of the inner one does not hide them.
      child: Scaffold(
        resizeToAvoidBottomInset: false,
        body: Scaffold(
          key: _scaffoldKey,
          // The GoProxy row is fresh whenever the drawer opens (no polling).
          onDrawerChanged: (open) {
            if (open) _goProxy.refresh();
            _askWhoAnswers(open);
            if (!open && _reordering) setState(() => _reordering = false);
          },
          drawer: Drawer(child: _buildDrawer(context)),
          body: Listener(
            behavior: HitTestBehavior.translucent,
            onPointerDown: (_) => _switch.touchDown(),
            onPointerUp: (_) => _switch.touchUp(),
            onPointerCancel: (_) => _switch.touchUp(),
            child: Stack(
              fit: StackFit.expand,
              children: [
                if (_servers.isEmpty)
                  StartView(
                    onAdd: _addServer,
                    onGoProxy: () => _openSettings(tab: SettingsTab.goProxy),
                    onVpn: () => _openSettings(tab: SettingsTab.vpn),
                    onSettings: _openSettings,
                  )
                else if (!_vpnPauseServerLoading)
                  IndexedStack(
                    index: _activeIndex,
                    children: [
                      // Key by server id AND url (and more): deleting a server must never
                      // re-parent another server's live webview state in place,
                      // and editing a URL recreates the webview so the new URL
                      // goes through the reliable first-load path (the platform
                      // layer can silently drop loadUrl on a live view).
                      for (var i = 0; i < _servers.length; i++)
                        KeyedSubtree(
                          key: ValueKey(_pageKey(_servers[i])),
                          child: !_live.contains(_servers[i].id)
                              ? const SizedBox.expand()
                              : _directOnly && _direct[_servers[i].id] != true
                              ? ServerUnreachableView(
                                  server: _servers[i].copyWith(
                                    url: _urlOf(_servers[i]),
                                  ),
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
                // The pages are held back until the tunnel is up: loading them
                // before the VPN connects leaves black pages that need a manual
                // reload. Fades out over the pages that are being created.
                Positioned.fill(
                  child: AnimatedSwitcher(
                    duration: const Duration(milliseconds: 250),
                    child: _servers.isNotEmpty && _vpnPauseServerLoading
                        ? VpnWaitingView(
                            vpn: _vpn,
                            retrying: _vpnReconnecting,
                            onSwitchOff: () => _onVpnEnabledChanged(false),
                          )
                        : const IgnorePointer(child: SizedBox.expand()),
                  ),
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
                    top: size.height * (_drawerZoneTop / 100),
                    left: 0,
                    right: 0,
                    height: size.height * (_drawerZoneHeight / 100),
                    child: DrawerSwipeDetector(
                      key: const Key('drawer-swipe-detector'),
                      threshold: size.width * (_drawerSwipe / 100),
                      onOpen: _openDrawer,
                      onClose: _closeDrawer,
                    ),
                  ),
                // Server-switch strip — position and height are configurable
                // (Settings > Gestures). Left = next server, right = previous,
                // cyclic. Only when there are at least two servers.
                if (_servers.length >= 2)
                  Positioned(
                    bottom:
                        size.height * (_switchZoneBottom / 100) + _keysHeight,
                    left: 0,
                    right: 0,
                    height: size.height * (_switchZoneHeight / 100),
                    child: ServerSwipeDetector(
                      key: const Key('server-switch-detector'),
                      onStart: _switch.dragStart,
                      onUpdate: _switch.dragUpdate,
                      onEnd: _switch.dragEnd,
                      onCancel: _switch.dragCancel,
                    ),
                  ),
                // The next page while it is swiped in. Draws nothing otherwise.
                Positioned.fill(
                  child: ServerSwitchTransition(
                    controller: _switch,
                    nameOf: (id) => _serverById(id)?.name ?? '',
                    iconOf: (id) => switch (_serverById(id)) {
                      final s? => ServerIcon(server: s, size: 56),
                      null => const SizedBox.shrink(),
                    },
                  ),
                ),
                // Server-name banner shown after a server change.
                Positioned(
                  top: 0,
                  left: 0,
                  right: 0,
                  child: IgnorePointer(
                    child: SafeArea(
                      child: Center(child: ServerNameBanner(name: _bannerName)),
                    ),
                  ),
                ),
                if (_showGestureHint && _pageShown)
                  Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 360),
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: GestureHint(onDone: _gestureHintDone),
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
                        child: VpnPill(
                          vpn: _vpn,
                          retrying: _vpnReconnecting,
                          onTap: _onVpnPillTap,
                        ),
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
                    // Limits a tall card, also above the keyboard.
                    top: MediaQuery.paddingOf(context).top + 8,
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
                          showAi: _aiSecondButton && _aiHere,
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
        ),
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

  /// Null: the shown page has only one layout.
  final ValueChanged<bool>? onPcModeChanged;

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
          // PC-mode toggle: icon + switch only (its name is the tooltip).
          Tooltip(
            message: 'PC mode: the desktop layout',
            excludeFromSemantics: true,
            child: MergeSemantics(
              child: Semantics(
                label: 'PC mode',
                child: Row(
                  children: [
                    Icon(
                      Icons.desktop_windows_outlined,
                      size: 20,
                      color: enabled && onPcModeChanged != null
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
                  ],
                ),
              ),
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

/// One server in the drawer: icon, name and under it the address, in a row
/// that is easy to hit; the active one highlighted. Edit / Copy address / Delete in the ⋮ menu (also on a
/// long-press); a temporary tab has ✕ instead.
class _ServerRow extends StatefulWidget {
  const _ServerRow({
    super.key,
    required this.server,
    required this.selected,
    required this.onTap,
    required this.answers,
    required this.handle,
    required this.onReorder,
    required this.onClose,
    required this.onEdit,
    required this.onCopy,
    required this.onDelete,
  });

  /// Whether its PC answers; null: not known.
  final bool? answers;

  /// Shown in place of the menu while the order is changed.
  final Widget? handle;
  final VoidCallback onReorder;

  final Server server;
  final bool selected;
  final VoidCallback onTap;
  final VoidCallback onClose;
  final VoidCallback onEdit;
  final VoidCallback onCopy;
  final VoidCallback onDelete;

  @override
  State<_ServerRow> createState() => _ServerRowState();
}

class _ServerRowState extends State<_ServerRow> {
  final _menu = GlobalKey<PopupMenuButtonState<String>>();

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
        widget.onCopy();
      case 'reorder':
        widget.onReorder();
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
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      child: ListTile(
        // Two lines need both: the higher one of them counts.
        minTileHeight: s.temporary ? 52 : 72,
        minVerticalPadding: s.temporary ? 4 : 12,
        contentPadding: const EdgeInsets.only(left: 12, right: 4),
        horizontalTitleGap: 12,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        selected: widget.selected,
        selectedTileColor: scheme.primaryContainer.withValues(alpha: 0.45),
        leading: _ServerIcon(server: s, answers: widget.answers),
        title: Text(
          s.name,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.titleMedium?.copyWith(
            fontWeight: FontWeight.w600,
            color: widget.selected ? scheme.primary : null,
          ),
        ),
        subtitle: Text(
          s.type == ServerType.terminal ? 'Terminal' : _addressOf(s.url),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.bodyMedium?.copyWith(
            color: scheme.onSurfaceVariant,
          ),
        ),
        onTap: widget.onTap,
        onLongPress: s.temporary
            ? null
            : () => _menu.currentState?.showButtonMenu(),
        trailing:
            widget.handle ??
            (s.temporary
                ? IconButton(
                    key: Key('close-tab-${s.id}'),
                    icon: const Icon(Icons.close),
                    tooltip: 'Close tab',
                    onPressed: widget.onClose,
                  )
                : PopupMenuButton<String>(
                    key: _menu,
                    tooltip: 'Server options',
                    icon: Icon(
                      Icons.more_vert,
                      key: Key('server-menu-${s.id}'),
                    ),
                    onSelected: _act,
                    itemBuilder: (_) => [
                      const PopupMenuItem(
                        key: Key('server-edit'),
                        value: 'edit',
                        child: ListTile(
                          leading: Icon(Icons.edit_outlined),
                          title: Text('Edit'),
                        ),
                      ),
                      if (s.type != ServerType.terminal)
                        const PopupMenuItem(
                          key: Key('server-copy'),
                          value: 'copy',
                          child: ListTile(
                            leading: Icon(Icons.copy_rounded),
                            title: Text('Copy address'),
                          ),
                        ),
                      const PopupMenuItem(
                        key: Key('server-reorder'),
                        value: 'reorder',
                        child: ListTile(
                          leading: Icon(Icons.swap_vert),
                          title: Text('Change the order'),
                        ),
                      ),
                      const PopupMenuItem(
                        key: Key('server-delete'),
                        value: 'delete',
                        child: ListTile(
                          leading: Icon(Icons.delete_outline),
                          title: Text('Delete'),
                        ),
                      ),
                    ],
                  )),
      ),
    );
  }
}

/// A server's symbol, with a dot that says whether its PC answers.
class _ServerIcon extends StatelessWidget {
  const _ServerIcon({required this.server, required this.answers});

  final Server server;
  final bool? answers;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final icon = ServerIcon(server: server, size: server.temporary ? 32 : 40);
    final answers = this.answers;
    if (answers == null) return icon;
    return Tooltip(
      message: answers
          ? '${server.name} answers'
          : '${server.name} does not answer',
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          icon,
          Positioned(
            right: -4,
            bottom: -4,
            child: Container(
              key: Key('server-dot-${server.id}-${answers ? 'on' : 'off'}'),
              width: 14,
              height: 14,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: answers ? Colors.green.shade500 : scheme.outline,
                border: Border.all(color: scheme.surface, width: 2),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// The drawer's bottom strip: the VPN switch (with its state), GoProxy
/// (health dot; only once connected), Browser and Settings.
class _DrawerStrip extends StatelessWidget {
  const _DrawerStrip({
    required this.vpnConfigured,
    required this.onVpnAdd,
    required this.vpnEnabled,
    required this.vpnState,
    required this.onVpnChanged,
    required this.goProxy,
    required this.onGoProxy,
    required this.browserOpen,
    required this.onBrowser,
    required this.dictations,
    required this.onDictations,
    required this.onSettings,
  });

  /// A profile is imported: without one there is nothing to switch on.
  final bool vpnConfigured;
  final VoidCallback onVpnAdd;
  final bool vpnEnabled;
  final String vpnState;
  final ValueChanged<bool> onVpnChanged;
  final GoProxyController goProxy;
  final VoidCallback onGoProxy;
  final bool browserOpen;
  final VoidCallback onBrowser;

  /// The entry shows once something was dictated, on pages that take text
  /// ([onDictations] not null).
  final RecentDictations dictations;
  final VoidCallback? onDictations;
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
          if (!vpnConfigured)
            action(
              key: const Key('vpn-add'),
              icon: Icons.vpn_lock_outlined,
              label: 'Add VPN',
              onTap: onVpnAdd,
            )
          else
            MergeSemantics(
              child: Semantics(
                label: 'VPN, ${vpnState.toLowerCase()}',
                child: Row(
                  key: const Key('vpn-enabled-toggle'),
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Tooltip(
                      message: 'VPN: ${vpnState.toLowerCase()}',
                      excludeFromSemantics: true,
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
              ),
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
          if (onDictations != null && dictations.entries.isNotEmpty)
            action(
              key: const Key('recent-dictations'),
              icon: Icons.history_rounded,
              label: 'Dictated',
              tooltip: 'Recent dictations',
              onTap: onDictations!,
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
