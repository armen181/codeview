import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:codeview/models/server.dart';
import 'package:codeview/utils/tls_trust.dart';

/// What an address answered ([checkServer]).
enum ServerCheckState {
  /// It works (with the given password, when it wants one).
  ok,
  needsPassword,
  wrongPassword,

  /// It answers with an error of its own (5xx).
  failing,
  noAnswer,
}

/// [type]: what kind of server it is; null when the answer does not say.
typedef ServerCheck = ({ServerType? type, ServerCheckState state});

/// Asks [url] once, without a login, and tells from the answer what is
/// there: opencode asks for a Basic login, DSH answers 401 without one,
/// code-server leads to its login page. Then, for opencode, tries
/// [password]; it is sent to nobody else.
///
/// An untrusted certificate is accepted as in the webview (see
/// tls_trust.dart).
Future<ServerCheck> checkServer(
  Uri url, {
  String? password,
  Duration timeout = const Duration(seconds: 8),
}) async {
  final client = HttpClient()
    ..connectionTimeout = timeout
    ..badCertificateCallback = (_, host, _) =>
        allowUntrustedCertificate(host: host, configuredHost: url.host);
  Future<(int, HttpHeaders)> ask({String? login}) async {
    final request = await client.getUrl(url);
    request.followRedirects = false;
    if (login != null) {
      request.headers.set(
        HttpHeaders.authorizationHeader,
        'Basic ${base64Encode(utf8.encode(login))}',
      );
    }
    final response = await request.close();
    await response.drain<void>();
    return (response.statusCode, response.headers);
  }

  try {
    final (status, headers) = await ask().timeout(timeout);
    if (status == HttpStatus.unauthorized) {
      final challenge = headers.value(HttpHeaders.wwwAuthenticateHeader) ?? '';
      if (!challenge.toLowerCase().startsWith('basic')) {
        return (type: ServerType.dsh, state: ServerCheckState.ok);
      }
      const type = ServerType.opencode;
      if (password == null || password.isEmpty) {
        return (type: type, state: ServerCheckState.needsPassword);
      }
      final (again, _) = await ask(
        login: 'opencode:$password',
      ).timeout(timeout);
      return (
        type: type,
        state: again == HttpStatus.unauthorized
            ? ServerCheckState.wrongPassword
            : ServerCheckState.ok,
      );
    }
    final location = headers.value(HttpHeaders.locationHeader);
    if (status >= 300 && status < 400 && location != null) {
      final path = Uri.tryParse(location)?.path ?? '';
      if (path == 'login' || path.endsWith('/login')) {
        return (type: ServerType.vscode, state: ServerCheckState.ok);
      }
    }
    return (
      type: null,
      state: status >= 500 ? ServerCheckState.failing : ServerCheckState.ok,
    );
  } catch (_) {
    return (type: null, state: ServerCheckState.noAnswer);
  } finally {
    client.close(force: true);
  }
}

/// [check] in words.
String describeServerCheck(ServerCheck check) {
  final who = switch (check.type) {
    ServerType.opencode => 'opencode',
    ServerType.dsh => 'DSH',
    ServerType.vscode => 'VS Code',
    _ => 'A page',
  };
  return switch (check.state) {
    ServerCheckState.ok => '$who answers.',
    ServerCheckState.needsPassword => '$who answers and asks for a password.',
    ServerCheckState.wrongPassword =>
      '$who answers, but does not accept this password.',
    ServerCheckState.failing =>
      'Something answers there, but with an error. It may still be starting.',
    ServerCheckState.noAnswer =>
      'No answer. Is the PC on, and can this phone reach it (Wi-Fi, VPN)?',
  };
}
