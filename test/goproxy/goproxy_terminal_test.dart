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
    expect(terminalCloseText(4002), startsWith('Too many terminals open'));
    expect(terminalCloseText(4003), "This PC's identity changed");
    expect(terminalCloseText(4004), "Couldn't connect");
    expect(
      terminalCloseText(4005),
      'Opened in another window or on another device',
    );
    expect(terminalCloseText(4006), 'This terminal has ended');
    expect(terminalCloseText(1006), 'Connection lost');
  });

  group('the shell GoProxy keeps', () {
    test('a lost connection goes back to it, a few times by itself', () {
      final link = TerminalLink()..started('t1', replay: false);
      final waits = [for (var i = 0; i < 6; i++) link.closed(1006)];
      expect(waits, everyElement(isNotNull));
      expect(waits.first!.inMilliseconds, 500);
      expect(waits.last!.inSeconds, 15);
      expect(link.closed(1006), isNull);
      expect(link.id, 't1');
      expect(link.lost, isTrue);
      // The phone is in use again: it tries again from the start.
      link.tryAgain();
      expect(link.closed(1006)!.inMilliseconds, 500);
      link.started('t1', replay: true);
      expect(link.lost, isFalse);
    });

    test('idle or opened elsewhere: the shell goes on', () {
      for (final code in [4001, 4005]) {
        final link = TerminalLink()..started('t1', replay: false);
        expect(link.closed(code), isNull);
        expect(link.id, 't1', reason: '$code');
        expect(link.lost, isFalse);
      }
    });

    test('ended: the next one is new', () {
      for (final code in [1000, 1001, 4002, 4003, 4004, 4006]) {
        final link = TerminalLink()..started('t1', replay: true);
        expect(link.closed(code), isNull);
        expect(link.id, '', reason: '$code');
        expect(link.typed, isFalse);
      }
    });

    test('an older GoProxy keeps none: a lost connection stays closed', () {
      final link = TerminalLink();
      expect(link.closed(1006), isNull);
      expect(link.goesOn, isFalse);
    });

    test('leaving: it goes on when something was typed in it', () {
      final link = TerminalLink()..started('t1', replay: false);
      expect(link.goesOn, isFalse);
      link.typed = true;
      expect(link.goesOn, isTrue);
      expect((TerminalLink()..started('t1', replay: true)).goesOn, isTrue);
    });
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
    // A kept shell: its id goes to codeview, one nobody used is ended.
    expect(html, contains("host('cvTerminal', m.id, !!m.replay)"));
    expect(html, contains("type: 'end'"));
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
