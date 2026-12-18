import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

import 'package:codeview/models/server.dart';

import 'package:codeview/widgets/server_webview.dart';

void main() {
  test('stored opencode password auto-submits with the fixed username', () {
    final response = autoAuthResponse(
      storedPassword: 'Test-pass-12',
      previousFailureCount: 0, // non-Android platforms
    );
    expect(response, isNotNull);
    expect(response!.action, HttpAuthResponseAction.PROCEED);
    expect(response.username, 'opencode');
    expect(response.password, 'Test-pass-12');
  });

  test('Android first challenge carries count 1 and still auto-submits', () {
    final response = autoAuthResponse(
      storedPassword: 'Test-pass-12',
      previousFailureCount: 1, // Android: incremented before the challenge
    );
    expect(response, isNotNull);
    expect(response!.action, HttpAuthResponseAction.PROCEED);
    expect(response.username, 'opencode');
  });

  test('session-expiry re-challenge (count 2) still auto-submits', () {
    final response = autoAuthResponse(
      storedPassword: 'Test-pass-12',
      previousFailureCount: 2,
    );
    expect(response, isNotNull);
    expect(response!.action, HttpAuthResponseAction.PROCEED);
    expect(response.username, 'opencode');
  });

  test('repeat challenge (wrong stored password) does NOT auto-submit', () {
    final response = autoAuthResponse(
      storedPassword: 'Test-pass-12',
      previousFailureCount: 3,
    );
    expect(response, isNull);
  });

  test('vscode password auto-submits with the vscode username', () {
    final response = autoAuthResponse(
      storedPassword: 'Test-pass-12',
      previousFailureCount: 1,
      username: kVscodeUsername,
    );
    expect(response, isNotNull);
    expect(response!.action, HttpAuthResponseAction.PROCEED);
    expect(response.username, 'vscode');
    expect(response.password, 'Test-pass-12');
  });

  test('basicAuthUsername maps password types, null otherwise', () {
    expect(basicAuthUsername(ServerType.opencode), 'opencode');
    expect(basicAuthUsername(ServerType.vscode), 'vscode');
    expect(basicAuthUsername(ServerType.kimi), isNull);
    expect(basicAuthUsername(ServerType.web), isNull);
  });

  test('missing password never auto-submits', () {
    expect(
      autoAuthResponse(storedPassword: null, previousFailureCount: 0),
      isNull,
    );
  });

  test('untrusted certificates: LAN hosts proceed in every tab, a public '
      'host only for the server it is configured as', () {
    final webTab = Server(
      id: 'w',
      name: 'tab',
      url: 'https://evil.example.com/',
      type: ServerType.web,
    );
    final vscode = Server(
      id: 'v',
      name: 'VS Code',
      url: 'https://code.example.com:8443/?folder=/x',
      type: ServerType.vscode,
    );
    ServerTrustAuthResponseAction? action(String host, Server server) =>
        serverTrustResponse(host: host, server: server).action;

    expect(
      action('192.168.1.10', webTab),
      ServerTrustAuthResponseAction.PROCEED,
    );
    // A temporary tab never vouches for a public site's broken cert.
    expect(
      action('evil.example.com', webTab),
      ServerTrustAuthResponseAction.CANCEL,
    );
    // The user configured this server: its own host is accepted...
    expect(
      action('code.example.com', vscode),
      ServerTrustAuthResponseAction.PROCEED,
    );
    // ...but not a third-party host its page pulls in.
    expect(
      action('cdn.example.net', vscode),
      ServerTrustAuthResponseAction.CANCEL,
    );
  });
}
