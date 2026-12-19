import 'dart:convert';
import 'dart:io';

import 'package:shelf/shelf.dart';
import 'package:shelf/shelf_io.dart' as shelf_io;

/// In-process HTTP server that stands in for an opencode web UI.
///
/// Runs inside the test process ON the device; the app's webview loads
/// its pages over 127.0.0.1 loopback (cleartext HTTP is enabled in the
/// manifest). The request log is the navigation proof: if the webview
/// navigated to a path, the server recorded it.
class MockWebServer {
  MockWebServer._(
    this._server,
    this.requests,
    this.userAgents,
    this.composerTexts,
    this._auth,
    this._vscode,
    this._dsh,
  );

  final HttpServer _server;
  final List<String> requests;

  /// User-Agent of every recorded request, in order (used to verify PC
  /// mode: a desktop UA appears after the toggle).
  final List<String> userAgents;

  /// Bodies of POSTs to /api/composer-text (the mock chat page mirrors the
  /// composer's content there on every input event) — the voice-input
  /// suite test asserts recognized text landed in the composer via this.
  final List<String> composerTexts;

  /// Mutable counters shared between the (static) request handler and the
  /// instance getters — the handler runs before/independently of the
  /// instance, so a plain int field would be a stale copy.
  final _AuthCounters _auth;

  /// Mutable code-server login counters (see `/login`).
  final _VscodeCounters _vscode;

  /// Mutable DSH counters (see `/dsh/`).
  final _DshCounters _dsh;

  /// How many times `/dsh/` answered "sign in" (401).
  int get dshUnauthorized => _dsh.unauthorized;

  /// How many times DSH's login link (`/dsh/?token=`) was used.
  int get dshTokenUses => _dsh.tokenUses;

  /// How many login-form POSTs `/vscodelogin` received (proof the app
  /// signed into code-server with the stored password before first load).
  int get vscodeLoginPosts => _vscode.posts;

  /// How many of those POSTs carried the correct password.
  int get vscodeLoginOk => _vscode.accepted;

  /// How many 401 challenges /authpage returned so far.
  int get authChallenges => _auth.challenges;

  /// How many requests to /authpage carried the CORRECT stored password in
  /// their Authorization header (proof the app auto-submitted the stored
  /// credentials rather than opening the manual dialog).
  int get authWithStoredPassword => _auth.withStoredPassword;

  /// How many requests to /authpage carried a WRONG password (proof the
  /// auto-submit loop kept retrying before the challenge cap kicked in).
  int get authWrongPassword => _auth.wrongPassword;

  static const String page1Marker = 'MOCK-PAGE-1';
  static const String page2Marker = 'MOCK-PAGE-2';
  static const String authOkMarker = 'AUTH-OK';
  static const String vscodeIdeMarker = 'VSCODE-IDE-OK';
  static const String dshPageMarker = 'DSH-PAGE-OK';

  /// The launch token of the mock DSH (`/dsh/?token=…` signs in).
  static const String dshLoginToken = 'mock-dsh-token';

  /// Session value the mock `/vscodelogin` grants (mirrors code-server's
  /// `code-server-session` cookie name, which is what the app looks for).
  static const String _vscodeSessionValue = 'mock-vscode-session';

  /// Base URL (`http://127.0.0.1:<port>`). Resolve paths off this:
  /// `mock.baseUrl.resolve('/page')`.
  Uri get baseUrl => Uri.parse('http://127.0.0.1:${_server.port}');

  /// Username the mock's `/authpage` route expects (mirrors the app's
  /// per-type fixed usernames: 'opencode' or 'vscode').
  String get authUsername => _auth.username;

  /// Starts the mock. With [authPassword] set, `/authpage` models a
  /// password server's Basic auth including a session-expiry re-challenge:
  /// requests without credentials get 401, the FIRST request with the
  /// correct credentials is 401'd too (server-side session invalidation),
  /// and only the second authenticated request is accepted. Wrong
  /// credentials are always challenged. This drives the webview's
  /// onReceivedHttpAuthRequest into a multi-challenge sequence, exactly the
  /// case that used to fall through to the manual login dialog.
  /// [authUsername] is the fixed username the route expects ('opencode'
  /// by default, 'vscode' for VS Code servers).
  static Future<MockWebServer> start({
    String? authPassword,
    String authUsername = 'opencode',
  }) async {
    final requests = <String>[];
    final userAgents = <String>[];
    final composerTexts = <String>[];
    // Mutable counter holder: the handler closure mutates it while the
    // instance getters read the same object.
    final auth = _AuthCounters(authUsername);
    final vscode = _VscodeCounters();
    final dshCounters = _DshCounters();

    Future<Response> handle(Request request) async {
      // shelf's Request.url.path is handler-relative (no leading slash);
      // requestedUri.path is the client-visible path, e.g. '/page'.
      requests.add('${request.method} ${request.requestedUri.path}');
      userAgents.add(request.headers['user-agent'] ?? '');
      switch (request.requestedUri.path) {
        case '/page':
          return Response.ok(
            '<!DOCTYPE html><html><head><title>Mock page</title></head>'
            '<body><h1>$page1Marker</h1><img src="/pixel.png"></body></html>',
            headers: {'content-type': 'text/html; charset=utf-8'},
          );
        case '/page2':
          return Response.ok(
            '<!DOCTYPE html><html><head><title>Mock page 2</title></head>'
            '<body><h1>$page2Marker</h1></body></html>',
            headers: {'content-type': 'text/html; charset=utf-8'},
          );
        case '/chat':
          // Mimics the current OpenCode composer structure: form >
          // composer-scroll > contenteditable composer-editor, with the
          // placeholder as the editor's SIBLING (so text from the wrong
          // element would carry the placeholder and fail assertions).
          // On every input event the editor content is POSTed back so
          // tests can assert recognized text landed in the input.
          return Response.ok(
            '<!DOCTYPE html><html><head><title>Mock chat</title></head>'
            '<body>'
            '<form data-component="composer">'
            '<div data-slot="composer-content">'
            '<div data-component="composer-scroll">'
            '<div data-component="composer-editor" role="textbox" '
            'contenteditable="true"></div>'
            '<div>Ask anything, / for commands, @ for context…</div>'
            '</div></div></form>'
            '<script>'
            'const el = document.querySelector('
            '"[data-component=composer-editor]");'
            'el.addEventListener("input", () => {'
            '  fetch("/api/composer-text", {'
            '    method: "POST", body: el.textContent'
            '  });'
            '});'
            '</script>'
            '</body></html>',
            headers: {'content-type': 'text/html; charset=utf-8'},
          );
        case '/backtest':
          // Two-page history for the system-back test: a big, fixed
          // position link to /page2. Tapping it inside the webview then
          // pressing system back must re-request /backtest. The no-store
          // header disables the back-forward cache so the back really
          // hits the server (the request log is the proof).
          return Response.ok(
            '<!DOCTYPE html><html><head><title>Back test</title></head>'
            '<body>'
            '<a id="go" href="/page2" style="position:fixed;top:300px;'
            'left:150px;font-size:48px;background:#333;padding:20px">GO'
            '</a>'
            '<script>'
            'window.addEventListener("load", () => {'
            '  fetch("/api/loaded");'
            '});'
            '</script>'
            '</body></html>',
            headers: {
              'content-type': 'text/html; charset=utf-8',
              'cache-control': 'no-store',
            },
          );
        case '/externallinks':
          // A page with a link to an EXTERNAL origin (unreachable — the
          // interception must happen before any request). Clicking it
          // must open a temporary tab in the app, not navigate the
          // webview or hit the network.
          return Response.ok(
            '<!DOCTYPE html><html><head><title>External links</title></head>'
            '<body>'
            '<a id="ext" href="http://10.255.255.1/site" '
            'style="position:fixed;top:300px;left:150px;font-size:48px;'
            'background:#333;padding:20px">EXT</a>'
            '<script>'
            'window.addEventListener("load", () => {'
            '  fetch("/api/loaded");'
            '});'
            '</script>'
            '</body></html>',
            headers: {'content-type': 'text/html; charset=utf-8'},
          );
        case '/redirect':
          // A server-side redirect (like http://google.com -> https://).
          // Following it must stay in the SAME tab — never spawn new
          // temporary tabs per redirect step.
          return Response(302, headers: {'location': '/page2'});
        case '/':
          // code-server IDE root: serves the app only with a valid
          // session cookie, otherwise bounces to the login form (exactly
          // what the real code-server does).
          if (authPassword != null &&
              (request.headers['cookie'] ?? '').contains(
                'code-server-session=$_vscodeSessionValue',
              )) {
            return Response.ok(
              '<!DOCTYPE html><html><head><title>VS Code mock</title></head>'
              '<body><h1>$vscodeIdeMarker</h1>'
              '<script>fetch("/api/loaded");</script>'
              '</body></html>',
              headers: {'content-type': 'text/html; charset=utf-8'},
            );
          }
          return Response(302, headers: {'location': '/login'});
        case '/login':
          if (authPassword == null) return Response.notFound('no auth');
          if (request.method == 'POST') {
            final fields = Uri.splitQueryString(await request.readAsString());
            vscode.posts++;
            if (fields['password'] == authPassword) {
              vscode.accepted++;
              return Response(
                302,
                headers: {
                  'location': '/',
                  'set-cookie':
                      'code-server-session=$_vscodeSessionValue; '
                      'Path=/; SameSite=Lax',
                },
              );
            }
            // Wrong password re-renders the form with no cookie (and the
            // app must NOT retry — it falls back to the manual form).
            return Response.ok(
              '<form class="login-form" method="post">try again</form>',
              headers: {'content-type': 'text/html; charset=utf-8'},
            );
          }
          return Response.ok(
            '<form class="login-form" method="post">mock login</form>',
            headers: {'content-type': 'text/html; charset=utf-8'},
          );
        case '/authpage':
          if (authPassword == null) return Response.notFound('no auth');
          final authHeader = request.headers['authorization'];
          final expected =
              'Basic ${base64Encode(utf8.encode('$authUsername:$authPassword'))}';
          if (authHeader == null) {
            auth.challenges++;
            return Response(
              401,
              headers: {'www-authenticate': 'Basic realm="$authUsername"'},
            );
          }
          if (authHeader == expected) {
            auth.withStoredPassword++;
            // Session-expiry semantics: the FIRST authenticated request is
            // still challenged (the server had invalidated the session), the
            // second is accepted. This pushes the webview's failure count to
            // 2 — the regression this suite test guards.
            if (auth.withStoredPassword <= 1) {
              auth.challenges++;
              return Response(
                401,
                headers: {'www-authenticate': 'Basic realm="$authUsername"'},
              );
            }
            return Response.ok(
              '<!DOCTYPE html><html><head><title>Auth ok</title></head>'
              '<body><h1>$authOkMarker</h1>'
              '<script>fetch("/api/loaded");</script>'
              '</body></html>',
              headers: {'content-type': 'text/html; charset=utf-8'},
            );
          }
          auth.wrongPassword++;
          auth.challenges++;
          return Response(
            401,
            headers: {'www-authenticate': 'Basic realm="$authUsername"'},
          );
        case '/dsh/':
          // A DeepSeek Harness web UI (dsh-client-connection's BrowserAuth):
          // the one-time login link `?token=` sets the cookie and redirects
          // to `./`; without the cookie every page load is a plain 401 (no
          // Basic challenge). The page has DSH's composer card.
          final token = request.requestedUri.queryParameters['token'];
          if (token == MockWebServer.dshLoginToken) {
            dshCounters.tokenUses++;
            return Response(
              303,
              headers: {
                'location': './',
                'set-cookie':
                    'dsh-auth-mock=ok; Path=/dsh/; HttpOnly; SameSite=Strict',
              },
            );
          }
          if (token == null &&
              (request.headers['cookie'] ?? '').contains('dsh-auth-mock=ok')) {
            return Response.ok(
              '<!DOCTYPE html><html><head><title>DSH mock</title></head>'
              '<body><h1>${MockWebServer.dshPageMarker}</h1>'
              '<div data-composer-card="true" tabindex="-1">'
              '<div data-composer-input="true" role="textbox" '
              'contenteditable="true"></div>'
              '<div data-model-compact=""><button aria-label="Send message">'
              '↑</button></div></div>'
              '<script>fetch("/api/loaded");</script>'
              '</body></html>',
              headers: {'content-type': 'text/html; charset=utf-8'},
            );
          }
          dshCounters.unauthorized++;
          return Response(
            401,
            body:
                'dsh web authentication required; reopen the URL printed '
                'by dsh web.\n',
            headers: {'content-type': 'text/plain; charset=utf-8'},
          );
        case '/api/loaded':
          return Response.ok('ok');
        case '/api/composer-text':
          composerTexts.add(await request.readAsString());
          return Response.ok('ok');
        case '/pixel.png':
          // 1x1 placeholder; the webview never decodes it, it only
          // exercises the subresource request path.
          return Response.ok(
            List<int>.filled(43, 0),
            headers: {'content-type': 'image/png'},
          );
        default:
          return Response.notFound('not found');
      }
    }

    final server = await shelf_io.serve(handle, '127.0.0.1', 0);
    return MockWebServer._(
      server,
      requests,
      userAgents,
      composerTexts,
      auth,
      vscode,
      dshCounters,
    );
  }

  /// True if a request with this method+path was recorded at least once.
  bool hasRequest(String method, String path) => requestCount(method, path) > 0;

  /// How many times this method+path was requested (use for reload
  /// assertions — presence alone can't prove a second navigation).
  int requestCount(String method, String path) =>
      requests.where((r) => r == '$method $path').length;

  Future<void> close() => _server.close(force: true);
}

/// Mutable Basic-auth counters for the /authpage route. Shared between the
/// static request handler (which runs before the instance exists) and the
/// instance getters — a plain int field would be a stale copy.
class _AuthCounters {
  _AuthCounters(this.username);

  final String username;
  int challenges = 0;
  int withStoredPassword = 0;
  int wrongPassword = 0;
}

/// Mutable code-server form-login counters for the `/login` route.
class _VscodeCounters {
  int posts = 0;
  int accepted = 0;
}

/// Mutable counters for the mock DSH (`/dsh/`).
class _DshCounters {
  int unauthorized = 0;
  int tokenUses = 0;
}
