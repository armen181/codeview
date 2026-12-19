import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

import 'package:codeview/models/server.dart';

import 'package:codeview/widgets/server_webview.dart';

void main() {
  // When the stored password is submitted: test/utils/basic_auth_guard_test.

  test('a renderer Android stops is handled (the app is not killed)', () {
    for (final pcMode in [false, true]) {
      final settings = serverWebViewSettings(pcMode: pcMode, textZoom: 100);
      expect(settings.useOnRenderProcessGone, isTrue);
    }
  });

  test('basicAuthUsername maps password types, null otherwise', () {
    expect(basicAuthUsername(ServerType.opencode), 'opencode');
    expect(basicAuthUsername(ServerType.vscode), 'vscode');
    expect(basicAuthUsername(ServerType.kimi), isNull);
    expect(basicAuthUsername(ServerType.web), isNull);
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
