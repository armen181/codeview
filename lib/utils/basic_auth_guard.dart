import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:codeview/utils/tls_trust.dart';

/// What the server said about a password checked directly
/// ([checkBasicAuth]).
enum BasicAuthCheck {
  /// Not 401: the server took the password.
  accepted,

  /// 401: the password is wrong.
  rejected,

  /// No answer (unreachable, timeout): nothing is known.
  unknown,
}

typedef BasicAuthChecker =
    Future<BasicAuthCheck> Function(String username, String password);

/// Decides whether a server webview answers an HTTP Basic challenge with
/// the server's stored password, or asks the user.
///
/// The webview plugin's `previousFailureCount` is NOT a failure count: on
/// Android it is one static counter for all webviews, raised by every
/// challenge and reset only when some page finishes loading. A single-page
/// app like opencode never finishes another page, so every legitimate
/// re-challenge of a long session (and those of the other servers) added
/// up, and the third one opened the password dialog although the stored
/// password was right.
///
/// Instead, the guard counts its OWN submissions in a short [window]. A
/// wrong password makes the platform re-challenge at once, in a tight
/// loop; challenges spread over a session do not. The first [freeTries]
/// in a window are submitted as they come; beyond that the password is
/// checked once against the server directly ([check]): rejected or
/// unanswered → the dialog, accepted → keep submitting. [loopLimit]
/// submissions within a window end even a loop the check cannot explain.
///
/// The password only ever goes to [serverHost], the configured server.
class BasicAuthGuard {
  BasicAuthGuard({
    required this.serverHost,
    required this.check,
    DateTime Function()? now,
    this.window = const Duration(seconds: 10),
    this.freeTries = 2,
    this.loopLimit = 20,
  }) : _now = now ?? DateTime.now;

  final String serverHost;
  final BasicAuthChecker check;
  final Duration window;
  final int freeTries;
  final int loopLimit;
  final DateTime Function() _now;

  final List<DateTime> _submitted = [];

  /// The stored password the server rejected — never auto-submitted again
  /// (a password typed in the dialog replaces it and is tried).
  String? _rejected;

  /// The running or recent check, shared by a burst of challenges.
  ({String password, DateTime at, Future<BasicAuthCheck> result})? _check;

  /// True to answer the challenge from [host] with [password] (the stored
  /// one) automatically; false to show the login dialog.
  Future<bool> shouldSubmit({
    required String host,
    required String username,
    required String password,
  }) async {
    if (_bare(host) != _bare(serverHost)) return false;
    if (password == _rejected) return false;
    final now = _now();
    _submitted.removeWhere((at) => now.difference(at) > window);
    if (_submitted.length >= loopLimit) return false;
    if (_submitted.length >= freeTries) {
      // Counted before the await, so a burst waits on ONE check.
      _submitted.add(now);
      final result = await _checkOnce(username, password, now);
      if (result == BasicAuthCheck.rejected) _rejected = password;
      return result == BasicAuthCheck.accepted;
    }
    _submitted.add(now);
    return true;
  }

  /// An IPv6 address comes with brackets from one side and without from the
  /// other.
  static String _bare(String host) =>
      host.toLowerCase().replaceAll(RegExp(r'^\[|\]$'), '');

  Future<BasicAuthCheck> _checkOnce(
    String username,
    String password,
    DateTime now,
  ) {
    final last = _check;
    if (last != null &&
        last.password == password &&
        now.difference(last.at) <= window) {
      return last.result;
    }
    final result = check(username, password);
    _check = (password: password, at: now, result: result);
    return result;
  }
}

/// How long [checkBasicAuth] waits for the server.
const Duration kBasicAuthCheckTimeout = Duration(seconds: 8);

/// Asks the server at [url] directly whether [username]/[password] is
/// right: one GET with the Basic credentials, redirects not followed.
/// An untrusted certificate is accepted only as in the webview (LAN hosts
/// or this exact host, see tls_trust.dart).
Future<BasicAuthCheck> checkBasicAuth(
  Uri url,
  String username,
  String password,
) async {
  final client = HttpClient()
    ..connectionTimeout = kBasicAuthCheckTimeout
    ..badCertificateCallback = (_, host, _) =>
        allowUntrustedCertificate(host: host, configuredHost: url.host);
  try {
    final request = await client.getUrl(url).timeout(kBasicAuthCheckTimeout);
    request.followRedirects = false;
    request.headers.set(
      HttpHeaders.authorizationHeader,
      'Basic ${base64Encode(utf8.encode('$username:$password'))}',
    );
    final response = await request.close().timeout(kBasicAuthCheckTimeout);
    await response.drain<void>();
    return response.statusCode == HttpStatus.unauthorized
        ? BasicAuthCheck.rejected
        : BasicAuthCheck.accepted;
  } catch (_) {
    return BasicAuthCheck.unknown;
  } finally {
    client.close(force: true);
  }
}
