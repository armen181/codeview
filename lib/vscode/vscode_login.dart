import 'dart:async';
import 'dart:io';

import 'package:flutter_inappwebview/flutter_inappwebview.dart';

import 'package:codeview/utils/tls_trust.dart';

/// code-server form login (https://github.com/coder/code-server).
///
/// Real VS Code servers (code-server) do NOT use HTTP Basic auth: `GET /`
/// answers `302 ./login` and the login page is a plain HTML form. Posting
/// the stored password yields a `code-server-session` cookie (session-only,
/// `Path=/`, `SameSite=Lax`), so every app restart needs a fresh login —
/// that is why a stored password alone never sufficed.
///
/// This client reproduces the form POST with plain `dart:io HttpClient`
/// (no new dependencies) and drops the session cookie into the webview's
/// cookie jar BEFORE the first page load, so the IDE opens directly.
/// Self-signed HTTPS is tolerated for the configured server's own host (and
/// private networks), matching the webview's policy (`tls_trust.dart`). On
/// any failure (wrong password,
/// unreachable host, non-code-server page) it returns null/false and the
/// webview falls back to the manual login form — it never loops.

/// Session cookie set by code-server's `/login` POST on success.
const String kVscodeSessionCookie = 'code-server-session';

/// Per-attempt budget for the login POST (LAN servers answer in ms).
const Duration kVscodeLoginTimeout = Duration(seconds: 10);

/// The session cookie returned by a successful code-server login.
class VscodeSessionCookie {
  const VscodeSessionCookie({required this.name, required this.value});

  final String name;
  final String value;
}

/// Login endpoint for a configured server URL: code-server serves the
/// form at `<server>/login` (a URL already pointing at it is kept).
Uri vscodeLoginUrl(Uri serverUrl) {
  final path = serverUrl.path;
  if (path == '/login' || path.endsWith('/login')) return serverUrl;
  // Without the last slash, `resolve` would replace the path's last part.
  final folder = path.endsWith('/') ? path : '$path/';
  return serverUrl.replace(path: folder).resolve('login');
}

/// Raw login POST, exposed for tests.
typedef VscodeHttpPost =
    Future<Map<String, List<String>>> Function(Uri url, String body);

/// POSTs the code-server login form; returns the response headers
/// (redirects are NOT followed so the `Set-Cookie` stays visible).
Future<Map<String, List<String>>> _postLoginForm(Uri url, String body) async {
  final client = HttpClient();
  // Self-signed is tolerated only for this configured server's own host
  // (or private networks) — never a third party (see tls_trust.dart).
  client.badCertificateCallback = (_, host, _) =>
      allowUntrustedCertificate(host: host, configuredHost: url.host);
  client.connectionTimeout = kVscodeLoginTimeout;
  try {
    final request = await client.postUrl(url);
    request.followRedirects = false;
    request.headers.contentType = ContentType(
      'application',
      'x-www-form-urlencoded',
      charset: 'utf-8',
    );
    request.write(body);
    final response = await request.close().timeout(kVscodeLoginTimeout);
    final headers = <String, List<String>>{};
    response.headers.forEach((name, values) {
      headers[name.toLowerCase()] = values;
    });
    headers[':status'] = [response.statusCode.toString()];
    await response.drain();
    return headers;
  } finally {
    client.close(force: true);
  }
}

/// Extracts [cookieName] from `Set-Cookie` response headers (null when
/// the server granted no session — e.g. a wrong password re-renders the
/// login form with `200` and no cookie).
VscodeSessionCookie? vscodeSessionFromHeaders(
  Map<String, List<String>> headers, [
  String cookieName = kVscodeSessionCookie,
]) {
  for (final setCookie in headers['set-cookie'] ?? const <String>[]) {
    final pair = setCookie.split(';').first.trim();
    final equals = pair.indexOf('=');
    if (equals <= 0) continue;
    if (pair.substring(0, equals).trim() == cookieName) {
      return VscodeSessionCookie(
        name: cookieName,
        value: pair.substring(equals + 1).trim(),
      );
    }
  }
  return null;
}

/// Logs into a code-server with the stored password. Returns the session
/// cookie, or null when the login did not grant one.
Future<VscodeSessionCookie?> loginVscode({
  required Uri serverUrl,
  required String password,
  VscodeHttpPost post = _postLoginForm,
}) async {
  final loginUrl = vscodeLoginUrl(serverUrl);
  final body =
      'base=${Uri.encodeComponent('.')}'
      '&href=${Uri.encodeComponent(loginUrl.toString())}'
      '&password=${Uri.encodeComponent(password)}';
  final headers = await post(loginUrl, body).timeout(kVscodeLoginTimeout);
  return vscodeSessionFromHeaders(headers);
}

/// Destination for the session cookie (the webview jar in production,
/// a fake in tests).
abstract class VscodeCookieSink {
  Future<void> setSessionCookie({
    required Uri url,
    required String name,
    required String value,
  });
}

/// [VscodeCookieSink] backed by the app-wide webview cookie jar.
class WebViewVscodeCookieSink implements VscodeCookieSink {
  @override
  Future<void> setSessionCookie({
    required Uri url,
    required String name,
    required String value,
  }) {
    final origin = Uri(scheme: url.scheme, host: url.host, port: url.port);
    return CookieManager.instance().setCookie(
      url: WebUri(origin.toString()),
      name: name,
      value: value,
      path: '/',
      isSecure: url.scheme == 'https',
      sameSite: HTTPCookieSameSitePolicy.LAX,
    );
  }
}

/// Logs into code-server and stores the session cookie so the webview
/// opens the IDE directly. True on success, false on any failure
/// (the caller falls back to the manual login form).
Future<bool> ensureVscodeSession({
  required Uri serverUrl,
  required String password,
  VscodeCookieSink? sink,
  VscodeHttpPost post = _postLoginForm,
}) async {
  try {
    final cookie = await loginVscode(
      serverUrl: serverUrl,
      password: password,
      post: post,
    ).timeout(kVscodeLoginTimeout + const Duration(seconds: 5));
    if (cookie == null) return false;
    await (sink ?? WebViewVscodeCookieSink()).setSessionCookie(
      url: serverUrl,
      name: cookie.name,
      value: cookie.value,
    );
    return true;
  } catch (_) {
    return false;
  }
}
