import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

import 'package:codeview/goproxy/goproxy_client.dart';
import 'package:codeview/goproxy/goproxy_controller.dart';
import 'package:codeview/goproxy/ui/goproxy_format.dart';
import 'package:codeview/platform/keep_alive.dart';

/// `ws(s)://<admin host>/api/machines/<id>/terminal?ticket=…` — the ticket
/// is the only credential (go-proxy admin/terminal.go).
String terminalSocketUrl(String adminUrl, String machineId, String ticket) {
  final base = Uri.parse(adminUrl);
  final socket = Uri(
    scheme: base.scheme == 'https' ? 'wss' : 'ws',
    host: base.host,
    port: base.port,
    path: '/api/machines/${Uri.encodeComponent(machineId)}/terminal',
  );
  return '$socket?ticket=${Uri.encodeQueryComponent(ticket)}';
}

/// GoProxy's own texts for the server's close codes.
String terminalCloseText(int code) => switch (code) {
  1000 => 'Shell exited',
  1001 => 'Session ended',
  1008 => 'Login ended',
  4001 => 'Closed after 30 minutes idle',
  4002 => 'Too many terminals open (4 max)',
  4003 => "This PC's identity changed",
  4004 => "Couldn't connect",
  _ => 'Connection lost',
};

/// codeview's OWN terminal page (not a server page): xterm.js 5.5 served by
/// GoProxy (`/vendor/xterm/`, no auth) with GoProxy's terminal theme. It
/// never holds a credential: codeview fetches the one-time ticket natively
/// and calls `cvConnect(url)`. Wire format (go-proxy terminal.go): input
/// as BINARY frames (≤ 16 KiB, cut on UTF-8 boundaries), resize as TEXT
/// JSON, output as binary.
String buildTerminalHtml() => r'''
<!doctype html><html><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1,maximum-scale=1,user-scalable=no">
<link rel="stylesheet" href="/vendor/xterm/xterm.css">
<style>html,body{margin:0;height:100%;background:#0F172A;overflow:hidden}
#t{position:absolute;inset:4px}</style>
<script src="/vendor/xterm/xterm.js"></script>
<script src="/vendor/xterm/addon-fit.js"></script>
</head><body><div id="t"></div><script>
(() => {
  const host = (name, ...args) => {
    if (window.flutter_inappwebview) {
      window.flutter_inappwebview.callHandler(name, ...args);
    }
  };
  if (!window.Terminal) { host('cvStatus', 'failed', 0, 'xterm.js did not load'); return; }
  const theme = {
    background: '#0F172A', foreground: '#F1F5F9', cursor: '#F1F5F9',
    cursorAccent: '#0F172A', selectionBackground: '#475569',
    black: '#1E293B', red: '#F87171', green: '#4ADE80', yellow: '#FACC15',
    blue: '#60A5FA', magenta: '#E879F9', cyan: '#22D3EE', white: '#E2E8F0',
    brightBlack: '#A3B1C6', brightRed: '#FCA5A5', brightGreen: '#86EFAC',
    brightYellow: '#FDE047', brightBlue: '#93C5FD', brightMagenta: '#F0ABFC',
    brightCyan: '#67E8F9', brightWhite: '#FFFFFF'
  };
  const xt = new Terminal({ cursorBlink: true, scrollback: 2000, fontSize: 13,
    lineHeight: 1.25, theme, minimumContrastRatio: 4.5,
    fontFamily: 'ui-monospace, Menlo, Consolas, monospace' });
  const fit = new FitAddon.FitAddon();
  xt.loadAddon(fit);
  xt.open(document.getElementById('t'));
  fit.fit();
  const enc = new TextEncoder();
  let ws = null, ctrl = false, timer = null;
  const open = () => ws && ws.readyState === 1;
  const send = (s) => {
    if (!open()) return;
    const b = enc.encode(s);
    let i = 0;
    while (i < b.length) {
      let end = Math.min(b.length, i + 16384);
      while (end < b.length && end > i && (b[end] & 0xC0) === 0x80) end--;
      ws.send(b.subarray(i, end));
      i = end;
    }
  };
  const sendResize = () => {
    if (open()) ws.send(JSON.stringify({ type: 'resize', cols: xt.cols, rows: xt.rows }));
  };
  const reasons = { 1000: 'Shell exited', 1001: 'Session ended', 1008: 'Login ended',
    4001: 'Closed after 30 minutes idle', 4002: 'Too many terminals open (4 max)',
    4003: "This PC's identity changed", 4004: "Couldn't connect" };
  xt.onData((d) => {
    if (!open()) { if (d === '\r') host('cvReconnect'); return; }
    if (ctrl && d.length === 1) {
      const c = d.charCodeAt(0);
      if (c >= 0x40 && c <= 0x7f) d = String.fromCharCode(c & 0x1f);
      ctrl = false; host('cvCtrl', false);
    }
    send(d);
  });
  window.addEventListener('resize', () => {
    fit.fit(); clearTimeout(timer); timer = setTimeout(sendResize, 150);
  });
  window.cvConnect = (url) => {
    if (ws) { try { ws.close(1000); } catch (e) {} }
    xt.reset();
    host('cvStatus', 'connecting', 0, '');
    ws = new WebSocket(url);
    ws.binaryType = 'arraybuffer';
    ws.onopen = () => { host('cvStatus', 'open', 0, ''); fit.fit(); sendResize(); xt.focus(); };
    ws.onmessage = (e) => { if (typeof e.data !== 'string') xt.write(new Uint8Array(e.data)); };
    ws.onclose = (e) => {
      ws = null;
      const r = reasons[e.code] || 'Connection lost';
      xt.write('\r\n\x1b[0m\x1b[31m' + r + '.\x1b[0m Press Enter to connect again.\r\n');
      host('cvStatus', 'closed', e.code, r);
    };
  };
  window.cvKey = (k) => {
    const app = xt.modes && xt.modes.applicationCursorKeysMode;
    const map = { esc: '\x1b', tab: '\t', ctrlc: '\x03',
      up: app ? '\x1bOA' : '\x1b[A', down: app ? '\x1bOB' : '\x1b[B',
      right: app ? '\x1bOC' : '\x1b[C', left: app ? '\x1bOD' : '\x1b[D' };
    if (map[k]) send(map[k]);
    xt.focus();
  };
  window.cvSetCtrl = (on) => { ctrl = !!on; xt.focus(); };
  window.cvPaste = (text) => { xt.paste(text); xt.focus(); };
  window.cvClose = () => { if (ws) ws.close(1000); };
  window.cvSize = () => [xt.cols, xt.rows];
  window.cvFocus = () => xt.focus();
  let readySent = false;
  const ready = () => { if (!readySent && window.flutter_inappwebview) { readySent = true; host('cvReady', xt.cols, xt.rows); } };
  window.addEventListener('flutterInAppWebViewPlatformReady', ready);
  ready();
})();
</script></body></html>
''';

/// The terminal page's webview settings: renderer death is handled (see
/// `serverWebViewSettings`).
InAppWebViewSettings terminalWebViewSettings() => InAppWebViewSettings(
  javaScriptEnabled: true,
  supportZoom: false,
  transparentBackground: false,
  useOnRenderProcessGone: true,
);

/// Full-screen terminal to a Remote PC (needs GoProxy's web login and the
/// 10-minute admin-password re-check: the remembered password, else asked
/// like the web UI does). While it is open the app keeps running in the
/// background ([BackgroundKeepAlive]), so switching apps does not close it.
class TerminalPage extends StatefulWidget {
  const TerminalPage({
    super.key,
    required this.controller,
    required this.machineId,
    required this.label,
    this.keepAlive,
  });

  final GoProxyController controller;
  final String machineId;

  /// "user@host".
  final String label;

  /// Defaults to [BackgroundKeepAlive.instance].
  final BackgroundKeepAlive? keepAlive;

  @override
  State<TerminalPage> createState() => _TerminalPageState();
}

class _TerminalPageState extends State<TerminalPage> {
  InAppWebViewController? _web;
  String _status = 'Starting…';
  bool _connected = false;
  bool _ctrl = false;
  bool _fetching = false;

  /// Bumped when Android stopped the page's renderer: a new page is made
  /// (and connects again).
  int _generation = 0;
  late final VoidCallback _releaseKeepAlive;

  @override
  void initState() {
    super.initState();
    _releaseKeepAlive = (widget.keepAlive ?? BackgroundKeepAlive.instance).hold(
      'Terminal open: ${widget.label}',
    );
  }

  @override
  void dispose() {
    _releaseKeepAlive();
    super.dispose();
  }

  /// Handled, the app lives on (unhandled, Android kills the whole app).
  /// The shell session died with the page; a new one connects.
  void _rendererGone() {
    if (!mounted) return;
    setState(() {
      _web = null;
      _connected = false;
      _fetching = false;
      _status = 'Android stopped the terminal — connecting again…';
      _generation++;
    });
  }

  Future<void> _connect(int cols, int rows) async {
    if (_fetching) return;
    _fetching = true;
    setState(() => _status = 'Connecting to ${widget.label}…');
    try {
      final ticket = await widget.controller.withWeb(
        () => askGoProxyAdminPassword(
          context,
          username: widget.controller.connection.username,
          action: 'Open terminal',
        ),
        (web, password) => web.terminalTicket(
          widget.machineId,
          cols: cols.clamp(20, 500),
          rows: rows.clamp(5, 200),
          password: password,
        ),
      );
      if (!mounted) return;
      if (ticket == null) {
        setState(() => _status = 'Cancelled — tap Reconnect');
        return;
      }
      final url = terminalSocketUrl(
        widget.controller.connection.adminUrl,
        widget.machineId,
        ticket,
      );
      await _web?.evaluateJavascript(source: 'cvConnect(${jsonEncode(url)})');
    } on GoProxyException catch (e) {
      if (mounted) setState(() => _status = e.message);
    } finally {
      _fetching = false;
    }
  }

  Future<void> _reconnect() async {
    final size = await _web?.evaluateJavascript(source: 'cvSize()');
    final list = size is List ? size : const [80, 24];
    await _connect(
      (list.isNotEmpty ? list[0] as num : 80).toInt(),
      (list.length > 1 ? list[1] as num : 24).toInt(),
    );
  }

  void _key(String key) =>
      _web?.evaluateJavascript(source: 'cvKey(${jsonEncode(key)})');

  Future<void> _paste() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text ?? '';
    if (text.isEmpty) return;
    await _web?.evaluateJavascript(source: 'cvPaste(${jsonEncode(text)})');
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return PopScope(
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) _web?.evaluateJavascript(source: 'cvClose()');
      },
      child: Scaffold(
        backgroundColor: const Color(0xFF0F172A),
        appBar: AppBar(
          backgroundColor: const Color(0xFF0F172A),
          foregroundColor: const Color(0xFFF1F5F9),
          title: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(widget.label, style: const TextStyle(fontSize: 16)),
              Text(
                _status,
                style: theme.textTheme.labelSmall?.copyWith(
                  color: _connected
                      ? Colors.green.shade300
                      : const Color(0xFFA3B1C6),
                ),
              ),
            ],
          ),
          actions: [
            IconButton(
              key: const Key('terminal-reconnect'),
              tooltip: 'Reconnect',
              icon: const Icon(Icons.refresh_rounded),
              onPressed: _connected || _fetching ? null : _reconnect,
            ),
          ],
        ),
        body: SafeArea(
          child: Column(
            children: [
              Expanded(
                child: InAppWebView(
                  key: ValueKey(_generation),
                  initialData: InAppWebViewInitialData(
                    data: buildTerminalHtml(),
                    baseUrl: WebUri(
                      '${widget.controller.connection.adminUrl}/',
                    ),
                  ),
                  initialSettings: terminalWebViewSettings(),
                  onRenderProcessGone: (c, detail) => _rendererGone(),
                  onWebViewCreated: (c) {
                    _web = c;
                    c.addJavaScriptHandler(
                      handlerName: 'cvReady',
                      callback: (args) {
                        _connect(
                          args.isNotEmpty ? (args[0] as num).toInt() : 80,
                          args.length > 1 ? (args[1] as num).toInt() : 24,
                        );
                        return null;
                      },
                    );
                    c.addJavaScriptHandler(
                      handlerName: 'cvStatus',
                      callback: (args) {
                        if (!mounted) return null;
                        final state = args.isNotEmpty ? '${args[0]}' : '';
                        setState(() {
                          _connected = state == 'open';
                          _status = switch (state) {
                            'open' => 'Connected to ${widget.label}',
                            'connecting' => 'Connecting to ${widget.label}…',
                            'failed' => 'Terminal failed: ${args.last}',
                            _ =>
                              'Closed: ${args.length > 2 ? args[2] : 'Connection lost'}',
                          };
                        });
                        return null;
                      },
                    );
                    c.addJavaScriptHandler(
                      handlerName: 'cvReconnect',
                      callback: (_) {
                        _reconnect();
                        return null;
                      },
                    );
                    c.addJavaScriptHandler(
                      handlerName: 'cvCtrl',
                      callback: (args) {
                        if (mounted) setState(() => _ctrl = args.first == true);
                        return null;
                      },
                    );
                  },
                ),
              ),
              _KeyBar(
                ctrl: _ctrl,
                onKey: _key,
                onCtrl: () {
                  setState(() => _ctrl = !_ctrl);
                  _web?.evaluateJavascript(source: 'cvSetCtrl($_ctrl)');
                },
                onPaste: _paste,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The phone key bar under the terminal (the soft keyboard lacks these).
class _KeyBar extends StatelessWidget {
  const _KeyBar({
    required this.ctrl,
    required this.onKey,
    required this.onCtrl,
    required this.onPaste,
  });

  final bool ctrl;
  final ValueChanged<String> onKey;
  final VoidCallback onCtrl;
  final VoidCallback onPaste;

  @override
  Widget build(BuildContext context) {
    Widget key(
      String label,
      VoidCallback onTap, {
      bool on = false,
      Key? k,
    }) => Padding(
      padding: const EdgeInsets.symmetric(horizontal: 3),
      child: Material(
        color: on ? const Color(0xFF60A5FA) : const Color(0xFF1E293B),
        borderRadius: BorderRadius.circular(8),
        child: InkWell(
          key: k,
          borderRadius: BorderRadius.circular(8),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            child: Text(
              label,
              style: TextStyle(
                color: on ? const Color(0xFF0F172A) : const Color(0xFFF1F5F9),
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ),
      ),
    );
    return Container(
      color: const Color(0xFF0B1222),
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 6),
        child: Row(
          children: [
            key('Esc', () => onKey('esc')),
            key('Tab', () => onKey('tab')),
            key('Ctrl', onCtrl, on: ctrl, k: const Key('terminal-ctrl')),
            key('←', () => onKey('left')),
            key('↑', () => onKey('up')),
            key('↓', () => onKey('down')),
            key('→', () => onKey('right')),
            key('^C', () => onKey('ctrlc')),
            key('Paste', onPaste),
          ],
        ),
      ),
    );
  }
}
