import 'dart:async';
import 'dart:collection';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

import 'package:codeview/dsh/dsh_link.dart';
import 'package:codeview/dsh/dsh_page_sign_in.dart';
import 'package:codeview/dsh/dsh_sign_in.dart';
import 'package:codeview/models/bookmark.dart';
import 'package:codeview/models/server.dart';
import 'package:codeview/opencode/bottom_sheet_script.dart';
import 'package:codeview/opencode/composer_script.dart';
import 'package:codeview/pages/page_profile.dart';
import 'package:codeview/utils/basic_auth_guard.dart';
import 'package:codeview/utils/tls_trust.dart';
import 'package:codeview/utils/urls.dart';
import 'package:codeview/vscode/vscode_login.dart';
import 'package:codeview/widgets/crypto_subtle_polyfill.dart';
import 'package:codeview/widgets/dsh_sign_in_view.dart';
import 'package:codeview/widgets/http_auth_dialog.dart';
import 'package:codeview/widgets/webview_controls.dart';

/// The opencode web UI always authenticates with this username.
const String kOpencodeUsername = 'opencode';

/// Fallback username for VS Code servers that challenge with HTTP Basic
/// auth. Real code-server UIs log in through an HTML form instead (see
/// `vscode_login.dart`, which signs in with the stored password and stores
/// the session cookie before the first load) — no username is involved.
const String kVscodeUsername = 'vscode';

/// Fixed HTTP Basic username for password-based server types, or null
/// when the type has no automatic Basic login (DSH signs in with its login
/// link, `lib/dsh/`; plain web pages authenticate manually via the dialog). For VS Code this is
/// only a fallback — code-server signs in via its login form (see
/// `vscode_login.dart`).
String? basicAuthUsername(ServerType type) {
  switch (type) {
    case ServerType.opencode:
      return kOpencodeUsername;
    case ServerType.vscode:
      return kVscodeUsername;
    case ServerType.dsh:
    case ServerType.web:
    case ServerType.terminal:
      return null;
  }
}

/// Desktop user-agent used in PC mode, so sites serve their desktop
/// layout.
const String kDesktopUserAgent =
    'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
    '(KHTML, like Gecko) Chrome/125.0.0.0 Safari/537.36';

/// The layout width forced in PC mode (Chrome's desktop-site viewport).
const int _pcModeViewportWidth = 980;

/// Scripts that run at document start, before the page's own: OpenCode
/// gets its composer helper (no auto-focus of the message box, touch bar
/// only while it holds text); other pages get none.
UnmodifiableListView<UserScript> serverUserScripts(ServerType type) {
  final source = composerHelperScriptFor(type);
  return UnmodifiableListView([
    if (source != null)
      UserScript(
        groupName: 'codeview-composer',
        source: source,
        injectionTime: UserScriptInjectionTime.AT_DOCUMENT_START,
      ),
  ]);
}

/// The settings every server webview is created with (and updated to for
/// zoom changes): pinch disabled (the drawer percentage stays truthful),
/// the per-server text size, the desktop user-agent + fit-to-width layout
/// in PC mode, and renderer-death handling — unhandled, Android kills the
/// whole app when it stops a webview renderer (memory pressure while in
/// the background).
InAppWebViewSettings serverWebViewSettings({
  required bool pcMode,
  required int textZoom,
}) => InAppWebViewSettings(
  supportZoom: false,
  useWideViewPort: true,
  loadWithOverviewMode: pcMode,
  userAgent: pcMode ? kDesktopUserAgent : null,
  textZoom: textZoom,
  useOnRenderProcessGone: true,
  // Set here, not left to the plugin's guess from the callbacks: it guesses
  // only at the creation, and the first settings update (zoom, a server
  // switch) turned link handling off.
  useShouldOverrideUrlLoading: true,
);

/// Decides an HTTPS certificate error from [host] inside [server]'s
/// webview: proceed on private networks (LAN servers commonly self-sign)
/// and for the exact host of a server the user configured; cancel — the
/// platform's normal error — for any other public host, including every
/// site opened in a temporary tab. See `tls_trust.dart`.
ServerTrustAuthResponse serverTrustResponse({
  required String host,
  required Server server,
}) {
  final configuredHost = server.type == ServerType.web
      ? null
      : Uri.tryParse(server.url)?.host;
  return ServerTrustAuthResponse(
    action:
        allowUntrustedCertificate(host: host, configuredHost: configuredHost)
        ? ServerTrustAuthResponseAction.PROCEED
        : ServerTrustAuthResponseAction.CANCEL,
  );
}

/// Asks the page something. Null when it fails or does not answer in time:
/// a page that hangs (or is being replaced) never answers, and dictation
/// would wait for it with the mic blocked.
Future<Object?> askPage(
  Future<Object?> Function() ask, {
  Duration limit = const Duration(seconds: 5),
}) async {
  try {
    return await ask().timeout(limit);
  } catch (_) {
    return null;
  }
}

/// What a page may do with a link.
enum LinkAction {
  /// The page opens it itself.
  allow,

  /// Another site: a tab of its own.
  openTab,

  /// Not a web address (`mailto:`, `tel:`, an app's own): the webview would
  /// put an error page over the server's.
  unsupported,
}

/// Decides a navigation to [target] from the page [reference].
LinkAction linkActionFor({
  required Uri reference,
  required Uri target,
  required bool isRedirect,
  required bool isMainFrame,
}) {
  if (!isMainFrame) return LinkAction.allow;
  const web = {'http', 'https', 'about', 'data', 'blob', 'javascript'};
  if (!web.contains(target.scheme)) return LinkAction.unsupported;
  if (isRedirect) return LinkAction.allow;
  return isExternalUrl(reference, target)
      ? LinkAction.openTab
      : LinkAction.allow;
}

/// Decides a link that wants a window of its own; [LinkAction.allow]: an
/// empty window, nothing to show.
LinkAction newWindowActionFor(Uri target) => switch (target.scheme) {
  'http' || 'https' => LinkAction.openTab,
  '' || 'about' || 'data' || 'blob' || 'javascript' => LinkAction.allow,
  _ => LinkAction.unsupported,
};

/// Full-bleed webview for one server.
///
/// Deliberately bare: no URL rewriting, no content modification — the
/// remote web UI is rendered exactly as served. The only script handler is
/// the read-only opencode bottom-sheet signal (`bottom_sheet_script.dart`,
/// OpenCode servers only), which merely lets the PTT dock step aside.
/// Sessions live in the app-wide cookie jar (shared across servers; see
/// the design doc "Known limitation" note).
///
/// [controls] carries the drawer's reload/zoom commands; only the active
/// server's webview receives it. Zoom is applied as CSS zoom on the
/// document root (the platform exposes no absolute zoom API in 6.1.5), so
/// the percentage shown in the drawer is always truthful.
class ServerWebView extends StatefulWidget {
  const ServerWebView({
    super.key,
    required this.server,
    this.controls,
    this.zoom = 100,
    this.onManualAuth,
    this.onOpenExternalUrl,
    this.onUnsupportedLink,
    this.startUrl,
    this.onLoaded,
    this.onLoadProgress,
    this.onBottomSheetChanged,
    this.onSignInRequired,
    this.signInLink,
    this.onSignInLinkUsed,
    this.onOpenGoProxy,
  });

  final Server server;

  /// For the shown page only.
  final WebViewControls? controls;

  /// The server's own text size in percent, also while its page is not
  /// shown: another size would move the text each time it comes and goes.
  final int zoom;

  /// Called when the user signs in MANUALLY via the HTTP auth dialog
  /// (opencode / VS Code). The caller (HomeScreen) persists the password
  /// into the server configuration so every later restart auto-submits it.
  final ValueChanged<String>? onManualAuth;

  /// Called when a link to a DIFFERENT site (or a target=_blank window)
  /// is clicked. The caller opens it as a temporary tab in the app
  /// instead of the system browser. Navigation is cancelled.
  final ValueChanged<String>? onOpenExternalUrl;

  /// A link that is not a web address (`mailto:`, …) was tapped; nothing
  /// opened.
  final ValueChanged<Uri>? onUnsupportedLink;

  /// The address to begin with instead of the server's own (read once, when
  /// the page is created).
  final Uri? startUrl;

  /// The page finished loading.
  final VoidCallback? onLoaded;

  /// Page-load progress (0..100) as reported by the webview — only the
  /// ACTIVE server receives it (drives the top loading bar).
  final ValueChanged<int>? onLoadProgress;

  /// An opencode bottom sheet ("More…", model picker, …) opened (true) or
  /// closed (false) — reported by a read-only watcher on OpenCode pages so
  /// the PTT dock can slide out of the way.
  final ValueChanged<bool>? onBottomSheetChanged;

  /// DSH asked for sign-in (main-frame 401 on a DSH server). Null result:
  /// a login link is on its way through [signInLink]; else the notice to
  /// show. [force] skips the one-attempt-per-minute guard (Try again).
  final Future<DshNotice?> Function({required bool force})? onSignInRequired;

  /// A DSH login link to load once (from GoProxy or a pasted link). Each
  /// new hand-over (compared by identity) is loaded through the recreate
  /// path; [onSignInLinkUsed] then lets the owner forget it.
  final DshLink? signInLink;
  final VoidCallback? onSignInLinkUsed;

  /// Opens GoProxy (offered by some sign-in notices).
  final VoidCallback? onOpenGoProxy;

  /// True when the webview must present the desktop version of the site.
  bool get pcMode => server.pcMode;

  @override
  State<ServerWebView> createState() => ServerWebViewState();
}

/// Public so HomeScreen can reach the page (via a GlobalKey): history,
/// dictation, and its picture for the switch animation.
class ServerWebViewState extends State<ServerWebView> {
  InAppWebViewController? _controller;
  bool _loadFailed = false;

  /// Answers Basic auth challenges with the stored password (or not).
  late final BasicAuthGuard _authGuard = BasicAuthGuard(
    serverHost: Uri.tryParse(widget.server.url)?.host ?? '',
    check: (username, password) =>
        checkBasicAuth(Uri.parse(widget.server.url), username, password),
  );

  /// Bumped when Android stopped the renderer: a new platform view is
  /// created (keyed by this), loading [_restartUrl].
  int _generation = 0;
  Uri? _restartUrl;

  /// False while the code-server session login is in flight — the first
  /// page load waits for it so the session cookie is already in the jar
  /// (otherwise the IDE would bounce to the login form first).
  bool _vscodeSessionReady = true;
  int _lastReloadTick = 0;

  /// The page currently loaded (updated on every load start) — the
  /// reference for "is this link external". Redirects change it (e.g.
  /// http -> https), so it must NOT be the server's configured URL.
  Uri? _currentUrl;

  /// Where the page is now, also after it moved by itself without loading
  /// (chat pages do that); null before the first answer.
  Uri? _shownUrl;

  /// [_shownUrl] without a login link's token.
  Uri? get currentUrl => _withoutDshToken(_shownUrl ?? _currentUrl);

  /// When the page last finished loading successfully (null = never) —
  /// used to detect stale pages after a VPN reconnect.
  DateTime? lastLoadedAt;

  /// True when the last load failed (the error overlay is showing). The
  /// switch transition uses this to render a proper "Failed to load page"
  /// face instead of capturing the blank white webview surface.
  bool get isFailed => _loadFailed;

  /// True once the page has finished loading successfully at least once
  /// and is not currently failed — the home screen uses it to decide
  /// whether a freshly activated server still needs the loading bar.
  bool get hasLoaded => lastLoadedAt != null && !_loadFailed;

  /// Wakes what waits for this page to be shown (or gone).
  final _whenShown = _Signal();

  /// The login dialog is open (the page waits for the user, not the
  /// server).
  bool _authPrompting = false;

  /// DSH sign-in state (spinner, notice), DSH servers with an owner only.
  late final DshPageSignIn? _dsh =
      widget.server.type == ServerType.dsh && widget.onSignInRequired != null
      ? DshPageSignIn(
          ask: ({required bool force}) =>
              widget.onSignInRequired!(force: force),
          onChanged: () {
            if (mounted) setState(() {});
          },
          active: widget.controls != null,
        )
      : null;

  /// The page asked its server for itself and has had no answer at all
  /// yet: not started (no response committed), not failed, no login
  /// dialog. Seconds after a VPN connect this means stuck connections
  /// (`lib/vpn/stuck_pages.dart`).
  bool get waitingForServer =>
      _controller != null &&
      _currentUrl == null &&
      !_loadFailed &&
      !_authPrompting;

  /// Forces the DESKTOP layout in PC mode: the site's own meta viewport
  /// (`width=device-width`) makes responsive sites render the MOBILE
  /// layout even with a desktop UA — the viewport WIDTH is what decides.
  /// Replacing it with a 980px width makes the site lay out like a desktop
  /// browser; loadWithOverviewMode then fits it to the screen. The user's
  /// size control (textZoom) still works on top of it.
  void _applyPcModeViewport() {
    if (!widget.pcMode || _controller == null) return;
    _controller
        ?.evaluateJavascript(
          source:
              '''
(() => {
  let meta = document.querySelector('meta[name="viewport"]');
  if (!meta) {
    meta = document.createElement('meta');
    meta.setAttribute('name', 'viewport');
    document.head.appendChild(meta);
  }
  meta.setAttribute('content', 'width=$_pcModeViewportWidth');
  window.dispatchEvent(new Event('resize'));
})();
''',
        )
        .catchError((Object _) {});
  }

  /// The full settings for this webview ([serverWebViewSettings]) —
  /// reused for creation and for the zoom updates.
  InAppWebViewSettings _settingsFor() =>
      serverWebViewSettings(pcMode: widget.pcMode, textZoom: widget.zoom);

  /// Makes `crypto.subtle` available on plain-HTTP origins (the opencode
  /// upload flow hashes files with it, and insecure contexts hide it).
  /// No-op when the page already has the real implementation.
  void _applyCryptoSubtlePolyfill() {
    // A public site would take it for the whole of `crypto.subtle`.
    if (_controller == null || widget.server.type == ServerType.web) return;
    _controller
        ?.evaluateJavascript(source: kCryptoSubtleSha256Polyfill)
        .catchError((Object _) {});
  }

  /// Lets pages use the full top of the screen (no status-bar padding).
  void _applySafeAreaTopFix() {
    if (_controller == null) return;
    _controller
        ?.evaluateJavascript(source: kSafeAreaTopFix)
        .catchError((Object _) {});
  }

  /// Captures the current page as an image (null when the webview isn't
  /// ready or on platforms that don't support it).
  ///
  /// JPEG, not PNG: it encodes a full screen several times faster.
  Future<Uint8List?> capture() async {
    final controller = _controller;
    if (controller == null) return null;
    try {
      return await controller.takeScreenshot(
        screenshotConfiguration: ScreenshotConfiguration(
          compressFormat: CompressFormat.JPEG,
          quality: 85,
        ),
      );
    } catch (_) {
      return null;
    }
  }

  /// Goes to [url] through the first-load path (a new platform view).
  void open(Uri url) {
    if (!mounted) return;
    setState(() {
      _controller = null;
      _restartUrl = url;
      _generation++;
    });
  }

  /// The page as a bookmark: its title and where it is now; null before it
  /// has loaded.
  Future<Bookmark?> bookmark() async {
    final url = currentUrl;
    if (url == null || !hasLoaded) return null;
    String? title;
    try {
      title = (await _controller?.getTitle())?.trim();
    } catch (_) {}
    return Bookmark(
      name: title == null || title.isEmpty ? displayNameForUrl('$url') : title,
      url: '$url',
    );
  }

  /// Runs [source] (an insert or read script of lib/speech/) and returns
  /// what it answers; null when the page is not there (not ready, failed)
  /// or does not answer.
  Future<Object?> run(String source) async {
    final controller = _controller;
    if (controller == null || _loadFailed) return null;
    return askPage(() => controller.evaluateJavascript(source: source));
  }

  /// Whether the page has history to go back to (false when the webview
  /// isn't ready or the load failed).
  Future<bool> canGoBack() async {
    final controller = _controller;
    if (controller == null || _loadFailed) return false;
    try {
      return await controller.canGoBack();
    } catch (_) {
      return false;
    }
  }

  /// Navigates one step back in the page history (no-op when there is
  /// none or the webview isn't ready).
  Future<void> goBack() async {
    final controller = _controller;
    if (controller == null || _loadFailed) return;
    try {
      await controller.goBack();
    } catch (_) {}
  }

  /// Whether the page has forward history (false when the webview isn't
  /// ready or the load failed).
  Future<bool> canGoForward() async {
    final controller = _controller;
    if (controller == null || _loadFailed) return false;
    try {
      return await controller.canGoForward();
    } catch (_) {
      return false;
    }
  }

  /// Navigates one step forward in the page history (no-op when there is
  /// none or the webview isn't ready).
  Future<void> goForward() async {
    final controller = _controller;
    if (controller == null || _loadFailed) return;
    try {
      await controller.goForward();
    } catch (_) {}
  }

  /// True when this webview must sign into code-server with the stored
  /// password before its first load (session cookies die with the app
  /// process, so every fresh webview needs one login).
  bool get _needsVscodeLogin =>
      widget.server.type == ServerType.vscode &&
      (widget.server.password?.isNotEmpty ?? false);

  @override
  void initState() {
    super.initState();
    _lastReloadTick = widget.controls?.reloadTick ?? 0;
    widget.controls?.addListener(_onControlsChanged);
    _restartUrl = widget.startUrl;
    final link = widget.signInLink;
    if (link != null) {
      _restartUrl = link.uri;
      _dsh?.linkLoading();
      _signInLinkTaken();
    }
    if (_needsVscodeLogin) {
      _vscodeSessionReady = false;
      final serverUrl = Uri.tryParse(widget.server.url);
      if (serverUrl == null) {
        _vscodeSessionReady = true;
      } else {
        ensureVscodeSession(
          serverUrl: serverUrl,
          password: widget.server.password!,
        ).then((_) {
          if (mounted) setState(() => _vscodeSessionReady = true);
        });
      }
    }
  }

  @override
  void didUpdateWidget(covariant ServerWebView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controls != widget.controls) {
      oldWidget.controls?.removeListener(_onControlsChanged);
      _lastReloadTick = widget.controls?.reloadTick ?? 0;
      widget.controls?.addListener(_onControlsChanged);
    }
    if (oldWidget.zoom != widget.zoom) _applyZoom();
    if (widget.controls != null) _whenShown.complete();
    if ((oldWidget.controls == null) != (widget.controls == null)) {
      _dsh?.setActive(widget.controls != null);
    }
    final link = widget.signInLink;
    if (link != null && !identical(link, oldWidget.signInLink)) {
      _loadSignInLink(link.uri);
      _signInLinkTaken();
    }
  }

  void _signInLinkTaken() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      widget.onSignInLinkUsed?.call();
    });
  }

  /// Loads a DSH login link through the reliable first-load path (a new
  /// platform view): DSH sets its cookie and redirects to its page.
  void _loadSignInLink(Uri link) {
    if (!mounted) return;
    setState(() {
      _controller = null;
      _restartUrl = link;
      _generation++;
    });
    _dsh?.linkLoading();
  }

  bool get _watchesSheets =>
      pageProfileFor(widget.server.type)?.sheetSelector != null;

  /// Installs the read-only sheet watcher (pages whose profile has one).
  void _watchBottomSheets() {
    final source = bottomSheetScriptFor(widget.server.type);
    if (source == null || _controller == null) return;
    _controller?.evaluateJavascript(source: source).catchError((Object _) {});
  }

  /// The OpenCode composer helper (no auto-focus, touch bar only with
  /// text) — also a document-start user script; this repeats it after a
  /// load in case the platform ran no document-start script (idempotent).
  void _applyComposerHelper() {
    final source = composerHelperScriptFor(widget.server.type);
    if (source == null || _controller == null) return;
    _controller?.evaluateJavascript(source: source).catchError((Object _) {});
  }

  @override
  void dispose() {
    widget.controls?.removeListener(_onControlsChanged);
    _whenShown.complete();
    super.dispose();
  }

  void _onControlsChanged() {
    final controls = widget.controls;
    if (controls == null || !mounted) return;
    if (controls.reloadTick != _lastReloadTick) {
      _lastReloadTick = controls.reloadTick;
      reload();
    }
  }

  /// Reloads the current page (no-op when the webview isn't ready).
  Future<void> reload() async {
    final controller = _controller;
    if (controller == null) return;
    _reloading = true;
    try {
      await controller.reload();
    } catch (_) {}
  }

  /// The page was asked for again, and its server has not answered yet.
  bool _reloading = false;

  /// The VPN mended a break. A page that is there stays as it is. One that
  /// was loading may have lost its connection when the tunnel was replaced,
  /// or have made it just then, beside the VPN, where nobody answers: it is
  /// asked for once more.
  void vpnMended() {
    if (_loadFailed || _reloading) {
      reload();
    } else if (waitingForServer) {
      // It never had an answer: there is nothing to reload yet.
      setState(() {
        _controller = null;
        _generation++;
      });
    }
  }

  /// Applies the text-size percentage natively via `textZoom` — the
  /// WebView's font-scale setting: text (and text-based UI) grows/shrinks
  /// while the layout reflows, so there is no horizontal overflow and no
  /// page zoom side effects. The setting persists across reloads.
  /// Errors are swallowed.
  void _applyZoom() {
    if (_controller == null) return;
    _controller
        ?.setSettings(settings: _settingsFor())
        .catchError((Object _) {});
  }

  /// Android stopped this page's renderer (memory pressure while the app
  /// was in the background, or a renderer crash). Handled, the app lives
  /// on: the view is rebuilt and loads the page it showed (the session
  /// cookies and the HTTP auth cache live in the app, not the renderer).
  void _rendererGone() {
    if (!mounted) return;
    setState(() {
      _controller = null;
      _restartUrl = currentUrl;
      _generation++;
      _dsh?.rendererGone();
    });
  }

  /// A DSH login link is good once: a rebuilt view loads the server's own
  /// address instead (its cookie is already set).
  Uri? _withoutDshToken(Uri? url) {
    if (widget.server.type != ServerType.dsh || url == null) return url;
    if (parseDshLoginLink('$url') == null) return url;
    return Uri.tryParse(widget.server.url);
  }

  void _setFailed(bool failed) {
    if (mounted && failed != _loadFailed) setState(() => _loadFailed = failed);
  }

  /// Handles HTTP Basic auth challenges (opencode and VS Code).
  ///
  /// The server answers 401 + WWW-Authenticate: Basic; without a handler
  /// the platform WebView cancels the challenge and the page fails with
  /// ERR_HTTP_RESPONSE_CODE_FAILURE. The stored password is submitted
  /// automatically (the username is fixed per server type) — on every
  /// challenge of a session, however long ([BasicAuthGuard]); when the
  /// server rejects it, or none is configured, a manual-login dialog is
  /// shown. A manual sign-in is persisted back into the server
  /// configuration via [onManualAuth] so future sessions auto-login (the
  /// username field is pre-filled — its value is fixed per type and never
  /// stored).
  Future<HttpAuthResponse?> _onHttpAuthRequest(
    InAppWebViewController controller,
    URLAuthenticationChallenge challenge,
  ) async {
    final username = basicAuthUsername(widget.server.type);
    final stored = widget.server.password;
    if (username != null &&
        stored != null &&
        stored.isNotEmpty &&
        await _authGuard.shouldSubmit(
          host: challenge.protectionSpace.host,
          username: username,
          password: stored,
        )) {
      return HttpAuthResponse(
        action: HttpAuthResponseAction.PROCEED,
        username: username,
        password: stored,
      );
    }
    final host = challenge.protectionSpace.host;
    final creds = await (_logins[host] ??= _askForLogin(host, username ?? ''));
    if (creds == null || !mounted) return HttpAuthResponse();
    return HttpAuthResponse(
      action: HttpAuthResponseAction.PROCEED,
      username: creds.username,
      password: creds.password,
    );
  }

  /// The login dialogs that are open (or wait for the page to be shown):
  /// one for all requests that come at the same time.
  final _logins = <String, Future<HttpAuthCredentials?>>{};

  Future<HttpAuthCredentials?> _askForLogin(
    String host,
    String username,
  ) async {
    _authPrompting = true;
    try {
      // A page made ahead must not ask over the one in use.
      if (widget.controls == null) await _whenShown.next;
      if (!mounted) return null;
      final creds = await showHttpAuthDialog(
        context,
        host: host,
        defaultUsername: username,
      );
      // What another host asked for is not this server's password.
      if (creds != null &&
          mounted &&
          username.isNotEmpty &&
          host == Uri.tryParse(widget.server.url)?.host) {
        widget.onManualAuth?.call(creds.password);
      }
      return creds;
    } finally {
      _authPrompting = false;
      _logins.remove(host);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!_vscodeSessionReady) {
      return const Center(child: CircularProgressIndicator());
    }
    return Stack(
      children: [
        InAppWebView(
          key: ValueKey(_generation),
          // Navigation happens only through the first-load path: HomeScreen
          // keys this widget by server id|url, so a URL edit recreates the
          // view instead of re-navigating it (re-loading a live platform
          // view can be silently dropped).
          initialUrlRequest: URLRequest(
            url: WebUri((_restartUrl ?? widget.server.url).toString()),
          ),
          initialSettings: _settingsFor(),
          initialUserScripts: serverUserScripts(widget.server.type),
          onWebViewCreated: (controller) {
            _controller = controller;
            // The page's sheet watcher reports here (pages whose profile
            // has a sheet selector).
            if (_watchesSheets) {
              controller.addJavaScriptHandler(
                handlerName: kBottomSheetHandler,
                callback: (args) {
                  widget.onBottomSheetChanged?.call(
                    args.isNotEmpty && args.first == true,
                  );
                  return null;
                },
              );
            }
          },
          onProgressChanged: (controller, progress) {
            widget.onLoadProgress?.call(progress);
          },
          onLoadStart: (controller, url) {
            _currentUrl = url;
            _shownUrl = url;
            _reloading = false;
            _setFailed(false);
            // A new page has no sheet open.
            if (_watchesSheets) {
              widget.onBottomSheetChanged?.call(false);
            }
          },
          onUpdateVisitedHistory: (controller, url, isReload) {
            if (url != null) _shownUrl = url;
          },
          onLoadStop: (controller, url) {
            widget.onLoadProgress?.call(100);
            // A page that loaded without DSH's "sign in" answer: signed in.
            _dsh?.loadStopped(url?.toString());
            if (!_loadFailed) lastLoadedAt = DateTime.now();
            _applyPcModeViewport();
            _applyCryptoSubtlePolyfill();
            _applySafeAreaTopFix();
            _applyComposerHelper();
            _watchBottomSheets();
            if (!_loadFailed) widget.onLoaded?.call();
          },
          onReceivedError: (controller, request, error) {
            if (!(request.isForMainFrame ?? true)) return;
            // A cancelled/superseded request (ERR_ABORTED — the navigation
            // was replaced by a new one) is NOT a load failure; marking it
            // would flash the error view over a page that loads fine.
            if (error.type == WebResourceErrorType.CANCELLED) return;
            _setFailed(true);
          },
          onReceivedHttpAuthRequest: _onHttpAuthRequest,
          onRenderProcessGone: (controller, detail) => _rendererGone(),
          onReceivedServerTrustAuthRequest: (controller, challenge) async =>
              serverTrustResponse(
                host: challenge.protectionSpace.host,
                server: widget.server,
              ),
          onReceivedHttpError: (controller, request, response) {
            // 401 is an auth challenge (handled above), not a load failure.
            // On a DSH server it is DSH's "sign in" (no Basic challenge).
            if (response.statusCode == 401) {
              if (widget.server.type == ServerType.dsh &&
                  (request.isForMainFrame ?? true)) {
                _dsh?.unauthorized(request.url.toString());
              }
              return;
            }
            if ((request.isForMainFrame ?? true) &&
                response.statusCode != null &&
                response.statusCode! >= 400) {
              _setFailed(true);
            }
          },
          // Browser-style link handling: links to a DIFFERENT site (and
          // target=_blank windows) open as temporary tabs in the app;
          // same-site navigation and REDIRECTS proceed normally (a
          // redirect chain like http://google.com -> https:// must stay
          // in the same tab, never spawn new ones).
          shouldOverrideUrlLoading: (controller, action) async {
            final target = action.request.url;
            if (target == null) return NavigationActionPolicy.ALLOW;
            switch (linkActionFor(
              reference: _currentUrl ?? Uri.parse(widget.server.url),
              target: target,
              isRedirect: action.isRedirect ?? false,
              isMainFrame: action.isForMainFrame,
            )) {
              case LinkAction.allow:
                return NavigationActionPolicy.ALLOW;
              case LinkAction.openTab:
                widget.onOpenExternalUrl?.call(target.toString());
              case LinkAction.unsupported:
                widget.onUnsupportedLink?.call(target);
            }
            return NavigationActionPolicy.CANCEL;
          },
          onCreateWindow: (controller, createWindowAction) async {
            final url = createWindowAction.request.url;
            if (url != null) {
              switch (newWindowActionFor(url)) {
                case LinkAction.openTab:
                  widget.onOpenExternalUrl?.call(url.toString());
                case LinkAction.unsupported:
                  widget.onUnsupportedLink?.call(url);
                case LinkAction.allow:
              }
            }
            return false; // cancel the new window; handled in-app
          },
        ),
        if (_loadFailed)
          Positioned.fill(child: WebViewErrorView(onRetry: reload)),
        if (_dsh?.phase == DshPagePhase.signingIn)
          const Positioned.fill(child: _DshSigningInView()),
        if (_dsh?.phase == DshPagePhase.notice && _dsh?.notice != null)
          Positioned.fill(
            child: DshSignInView(
              notice: _dsh!.notice!,
              server: widget.server,
              onLink: _loadSignInLink,
              onRetry: _dsh.retry,
              onOpenGoProxy: widget.onOpenGoProxy,
            ),
          ),
      ],
    );
  }
}

class _DshSigningInView extends StatelessWidget {
  const _DshSigningInView();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Material(
      color: theme.colorScheme.surface,
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const CircularProgressIndicator(),
            const SizedBox(height: 16),
            Text('Signing in to DSH…', style: theme.textTheme.titleMedium),
          ],
        ),
      ),
    );
  }
}

class WebViewErrorView extends StatelessWidget {
  const WebViewErrorView({super.key, required this.onRetry});

  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Material(
      color: theme.colorScheme.surface,
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.cloud_off, size: 48, color: theme.colorScheme.outline),
            const SizedBox(height: 12),
            Text('Failed to load page', style: theme.textTheme.titleMedium),
            const SizedBox(height: 16),
            OutlinedButton.icon(
              onPressed: onRetry,
              icon: const Icon(Icons.refresh),
              label: const Text('Retry'),
            ),
          ],
        ),
      ),
    );
  }
}

/// Something that happens now and then, to wait for.
class _Signal {
  Completer<void>? _waiting;

  Future<void> get next => (_waiting ??= Completer<void>()).future;

  void complete() {
    _waiting?.complete();
    _waiting = null;
  }
}
