import 'package:flutter_test/flutter_test.dart';

import 'package:codeview/goproxy/ui/terminal_page.dart';

void main() {
  test('socket URL: same host as the admin API, ws/wss, ticket encoded', () {
    expect(
      terminalSocketUrl('http://192.168.5.144:4881', 'm 1', 'a+b/c='),
      'ws://192.168.5.144:4881/api/machines/m%201/terminal?ticket=a%2Bb%2Fc%3D',
    );
    expect(
      terminalSocketUrl('https://gp.lan:9443', 'm1', 't'),
      'wss://gp.lan:9443/api/machines/m1/terminal?ticket=t',
    );
  });

  test('close codes read like GoProxy\'s web UI', () {
    expect(terminalCloseText(1000), 'Shell exited');
    expect(terminalCloseText(4001), 'Closed after 30 minutes idle');
    expect(terminalCloseText(4002), 'Too many terminals open (4 max)');
    expect(terminalCloseText(4003), "This PC's identity changed");
    expect(terminalCloseText(4004), "Couldn't connect");
    expect(terminalCloseText(1006), 'Connection lost');
  });

  test('the page loads xterm from GoProxy and talks to codeview only '
      'through its handlers', () {
    final html = buildTerminalHtml();
    expect(html, contains('/vendor/xterm/xterm.js'));
    expect(html, contains('/vendor/xterm/addon-fit.js'));
    expect(html, contains('/vendor/xterm/xterm.css'));
    // GoProxy's terminal theme.
    expect(html, contains('#0F172A'));
    // Binary input, JSON resize, 16 KiB chunks, Enter reconnects.
    expect(html, contains("binaryType = 'arraybuffer'"));
    expect(html, contains("type: 'resize'"));
    expect(html, contains('16384'));
    expect(html, contains('cvReconnect'));
    // Sticky Ctrl and application cursor keys.
    expect(html, contains('& 0x1f'));
    expect(html, contains('applicationCursorKeysMode'));
    // No token or ticket is ever baked into the page.
    expect(html, isNot(contains('ticket=')));
  });

  test('a renderer Android stops is handled (the app is not killed)', () {
    expect(terminalWebViewSettings().useOnRenderProcessGone, isTrue);
  });
}
