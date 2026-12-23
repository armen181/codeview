import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

import 'package:codeview/goproxy/goproxy_client.dart';
import 'package:codeview/goproxy/goproxy_controller.dart';
import 'package:codeview/goproxy/ui/goproxy_format.dart';
import 'package:codeview/goproxy/ui/goproxy_web.dart';
import 'package:codeview/platform/keep_alive.dart';
import 'package:codeview/platform/notification_permission.dart';
import 'package:codeview/speech/insert_script.dart' show insertDeadline;
import 'package:codeview/widgets/webview_controls.dart';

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
  4002 => "Too many terminals open. End one on its PC's page first",
  4003 => "This PC's identity changed",
  4004 => "Couldn't connect",
  4005 => 'Opened in another window or on another device',
  4006 => 'This terminal has ended',
  _ => _lostText,
};

const _lostText = 'Connection lost';

/// [text] as it may be typed into a shell by itself: a line break in it
/// would run a command nobody has looked at, so it becomes a space, like every
/// other control character.
String terminalText(String text) => text
    .replaceAll(RegExp('[\\x00-\\x1f\\x7f-\\x9f\\u2028\\u2029]+'), ' ')
    .trim();

/// What a terminal page knows about its shell. GoProxy keeps the shell when
/// the connection ends (a phone that sleeps); an older GoProxy never says an
/// [id] and keeps none.
class TerminalLink {
  TerminalLink([this.id = '']);

  static const _waits = [500, 1000, 2000, 4000, 8000, 15000];

  /// The kept shell ('' = none yet).
  String id;

  /// Something was typed in it. One nobody used ends with the page.
  bool typed = false;

  /// The connection broke off and the shell goes on.
  bool lost = false;
  int _tries = 0;

  /// The shell goes on when the page is left.
  bool get goesOn => id.isNotEmpty && typed;

  void started(String id, {required bool replay}) {
    this.id = id;
    lost = false;
    tryAgain();
    if (replay) typed = true;
  }

  void tryAgain() => _tries = 0;

  /// The wait before the next try by itself; null after the last one.
  Duration? nextTry() =>
      _tries < _waits.length ? Duration(milliseconds: _waits[_tries++]) : null;

  /// The socket closed with [code]: the wait before going back to the shell,
  /// null when that is up to the user.
  Duration? closed(int code) {
    if (id.isNotEmpty && terminalCloseText(code) == _lostText) {
      lost = true;
      return nextTry();
    }
    // Idle, or opened somewhere else: the shell still runs.
    if (code != 4001 && code != 4005) ended();
    lost = false;
    return null;
  }

  /// The shell is gone.
  void ended() {
    id = '';
    typed = false;
    lost = false;
  }
}

/// Asks, then ends a kept terminal; whether it has ended.
Future<bool> gpEndTerminal(
  BuildContext context,
  GoProxyController gp, {
  required String machineId,
  required String name,
  required String terminal,
}) async {
  if (!await gpConfirm(
    context,
    title: 'End terminal',
    body: 'End this terminal on $name? What runs in it stops.',
    ok: 'End terminal',
    danger: true,
  )) {
    return false;
  }
  if (!context.mounted) return false;
  final done = await gpWeb(context, gp, (web, _) async {
    await web.endTerminal(machineId, terminal);
    return true;
  }, verb: 'End terminal');
  return done == true;
}

/// codeview's OWN terminal page (not a server page): xterm.js 5.5 served by
/// GoProxy (`/vendor/xterm/`, no auth) with GoProxy's terminal theme. It
/// never holds a credential: codeview fetches the one-time ticket natively
/// and calls `cvConnect(url)`. Wire format (go-proxy terminal.go): input
/// as BINARY frames (≤ 16 KiB, cut on UTF-8 boundaries), resize as TEXT
/// JSON, output as binary.
String buildTerminalHtml({int fontSize = _fontSize}) =>
    _terminalHtml.replaceFirst('fontSize: 13,', 'fontSize: $fontSize,');

/// At a text size of 100 %.
const _fontSize = 13;

const _terminalHtml = r'''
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
  let ws = null, ctrl = false, timer = null, typed = false, mute = 0;
  // What the terminal itself answers to a shell that asks (its kind, the
  // cursor, a color, the focus): nobody typed that.
  const answer = /^\x1b(\[[?>][\d;]*\$?[A-Za-z]|\[[\d;]*[cRn]|\[[IO]$|\]\d|P.)/;
  const open = () => ws && ws.readyState === 1;
  const send = (s) => {
    if (!open()) return;
    if (!typed && !answer.test(s)) { typed = true; host('cvTyped'); }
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
  xt.onData((d) => {
    if (mute) return;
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
  // goOn: back to a shell GoProxy kept (its last output comes first).
  window.cvConnect = (url, goOn) => {
    if (ws) { try { ws.close(1000); } catch (e) {} }
    if (!goOn) { xt.reset(); typed = false; }
    host('cvStatus', 'connecting', 0, '');
    const s = new WebSocket(url);
    let replay = false; // the next bytes are the shell's last output
    ws = s;
    s.binaryType = 'arraybuffer';
    s.onopen = () => {
      if (ws !== s) return;
      host('cvStatus', 'open', 0, ''); fit.fit(); sendResize(); xt.focus();
    };
    s.onmessage = (e) => {
      if (ws !== s) return;
      if (typeof e.data === 'string') {
        const m = JSON.parse(e.data);
        if (m.type !== 'terminal') return;
        replay = !!m.replay;
        xt.reset(); // what an old connection left on the screen
        host('cvTerminal', m.id, !!m.replay);
        return;
      }
      if (!replay) { xt.write(new Uint8Array(e.data)); return; }
      // Old output may hold questions to the terminal. They were answered
      // then: an answer now would be typed input.
      replay = false;
      mute++;
      xt.write(new Uint8Array(e.data), () => { mute--; });
    };
    s.onclose = (e) => {
      if (ws !== s) return;
      ws = null;
      host('cvClosed', e.code);
    };
  };
  window.cvSay = (text, next) => {
    xt.write('\r\n\x1b[0m\x1b[31m' + text + '.\x1b[0m Press Enter ' + next + '.\r\n');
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
  // A word ends right before the cursor.
  const behindWord = () => {
    const b = xt.buffer.active;
    let y = b.baseY + b.cursorY, x = b.cursorX, line = b.getLine(y);
    if (!x && line && line.isWrapped) { line = b.getLine(y - 1); x = xt.cols; }
    return !!x && !!line && /\S/.test(line.translateToString(false, x - 1, x));
  };
  // A dictation: no focus, that would bring up the keyboard; and a lit Ctrl
  // key waits for a typed letter. Not after `until`: see insertDeadline. Says
  // whether the shell got it.
  window.cvInsert = (text, until) => {
    if (!open() || mute || Date.now() > until) return false;
    const held = ctrl;
    ctrl = false;
    xt.paste((behindWord() ? ' ' : '') + text);
    ctrl = held;
    return true;
  };
  // end: nobody used the shell, GoProxy need not keep it.
  window.cvClose = (end) => {
    if (!ws) return;
    if (end && open()) ws.send(JSON.stringify({ type: 'end' }));
    ws.close(1000);
  };
  window.cvFont = (px) => { xt.options.fontSize = px; fit.fit(); sendResize(); };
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

/// Terminal to a Remote PC (needs GoProxy's web login and the 10-minute
/// admin-password re-check: the remembered password, else asked like the web
/// UI does). While it is open the app keeps running in the background
/// ([BackgroundKeepAlive]), so switching apps does not close it.
///
/// Either a page opened on top of GoProxy's, or ([inList]) a server of
/// codeview's list, whose page stays when another one is shown.
class TerminalPage extends StatefulWidget {
  const TerminalPage({
    super.key,
    required this.controller,
    required this.machineId,
    required this.label,
    this.terminal = '',
    this.inList = false,
    this.shown = true,
    this.zoom = 100,
    this.controls,
    this.onShowAsServer,
    this.keepAlive,
  });

  final GoProxyController controller;
  final String machineId;

  /// "user@host", or the server's name.
  final String label;

  /// A kept terminal to go back to ('' = a new one; [inList]: the one it had,
  /// see [TerminalPageState._shellToOpen]).
  final String terminal;

  /// It is a server of the list: connects when it is shown, and closing it
  /// leaves the page.
  final bool inList;

  /// The user sees it. A hidden one never asks for the password.
  final bool shown;

  /// The text size in percent.
  final int zoom;

  /// The menu's reload (the shown server's page only).
  final WebViewControls? controls;

  /// Makes this PC's terminal a server of the list and shows it there, with
  /// the shell given. Null: it cannot (or is one already).
  final void Function(String terminal)? onShowAsServer;

  /// Defaults to [BackgroundKeepAlive.instance].
  final BackgroundKeepAlive? keepAlive;

  @override
  State<TerminalPage> createState() => TerminalPageState();
}

/// Public so HomeScreen can reach a terminal of its list (via a GlobalKey).
class TerminalPageState extends State<TerminalPage>
    with WidgetsBindingObserver {
  late final TerminalLink _link;
  Timer? _retryTimer;
  InAppWebViewController? _web;
  String _status = 'Starting…';
  bool _connected = false;
  bool _ctrl = false;
  bool _fetching = false;

  /// The page was told where to connect and has no answer yet.
  bool _opening = false;

  /// Bumped when Android stopped the page's renderer, or the page never got
  /// ready: a new page is made (and connects again).
  int _generation = 0;

  /// xterm.js runs in the page. Without it only a new page helps.
  bool _ready = false;
  Timer? _startTimer;
  static const _startLimit = Duration(seconds: 20);

  /// Not connected because GoProxy did not answer, not because the user or
  /// the shell ended it.
  bool _unreached = false;
  VoidCallback? _releaseKeepAlive;
  int _reloadTick = 0;

  /// xterm.js did not load: nothing comes any more.
  bool _failed = false;

  /// [_shellToOpen] was asked. Afterwards the page knows its shell itself,
  /// and after that one a new one starts.
  bool _shellChosen = false;

  /// The page of the list this is on, and whether nothing lies on top of it.
  ModalRoute<Object?>? _route;
  bool _wasOnTop = true;

  /// It stopped, or needed the password, while the user did not see it.
  bool _missed = false;

  /// The user looks at it. (`shown` alone also says yes when GoProxy's pages
  /// or the settings lie on top of the list.)
  bool get _seen =>
      widget.shown && (!widget.inList || (_route?.isCurrent ?? true));

  int get _font => (_fontSize * widget.zoom / 100).round();

  /// It waits for the first answer of GoProxy (see lib/vpn/stuck_pages.dart).
  bool get waitingForServer => !_ready && !_failed;

  @override
  void initState() {
    super.initState();
    _link = TerminalLink(widget.terminal);
    WidgetsBinding.instance.addObserver(this);
    askForNotifications(widget.controller.store);
    if (!widget.inList) _keepRunning(true);
    _watch(widget.controls);
    _starting();
  }

  @override
  void didUpdateWidget(TerminalPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controls != widget.controls) {
      oldWidget.controls?.removeListener(_onControls);
      _watch(widget.controls);
    }
    if (oldWidget.zoom != widget.zoom) {
      _web?.evaluateJavascript(source: 'cvFont($_font)');
    }
    if (widget.shown && !oldWidget.shown) _comeBack();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!widget.inList) return;
    _route = ModalRoute.of(context);
    final onTop = _route?.isCurrent ?? true;
    final back = onTop && !_wasOnTop;
    _wasOnTop = onTop;
    if (back && widget.shown && _missed) _comeBack();
  }

  void _watch(WebViewControls? controls) {
    _reloadTick = controls?.reloadTick ?? 0;
    controls?.addListener(_onControls);
  }

  void _onControls() {
    final tick = widget.controls?.reloadTick ?? _reloadTick;
    if (tick == _reloadTick) return;
    _reloadTick = tick;
    _link.tryAgain();
    _reconnect();
  }

  /// Holds codeview in memory. A page of the list is there all the time, so
  /// it does that only while it has a shell or is on its way back to it.
  void _keepRunning(bool on) {
    if (on == (_releaseKeepAlive != null)) return;
    if (on) {
      _releaseKeepAlive = (widget.keepAlive ?? BackgroundKeepAlive.instance)
          .hold('Terminal open: ${widget.label}');
    } else {
      _releaseKeepAlive!();
      _releaseKeepAlive = null;
    }
  }

  /// A server of the list is opened again: connects what is not connected.
  void _comeBack() {
    _missed = false;
    if (!widget.inList || _connected || _fetching || _opening) return;
    if (!_ready && _startTimer?.isActive == true) return; // it still starts
    _link.tryAgain();
    // Not in the frame that shows it: it may ask for the password.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !_connected && !_fetching) _reconnect();
    });
  }

  /// The VPN mended a break: what was asked meanwhile may never be answered.
  void vpnMended() {
    if (!_ready) {
      _newPage('Starting…');
    } else if (_link.lost && !_connected) {
      _link.tryAgain();
      _retry(Duration.zero);
    }
  }

  /// Types a dictated [text]; whether the shell got it.
  Future<bool> insertText(String text) async =>
      await _web?.evaluateJavascript(
        source:
            'cvInsert(${jsonEncode(terminalText(text))}, '
            '${insertDeadline(DateTime.now())})',
      ) ==
      true;

  /// It is deleted from the list: a shell nobody used would only take one of
  /// GoProxy's few.
  void endUnused() {
    final id = _link.id;
    if (id.isEmpty || _link.typed) return;
    widget.controller
        .withWeb(
          () async => null,
          (web, _) => web.endTerminal(widget.machineId, id),
        )
        .ignore(); // else it ends in 24 hours
  }

  /// Its picture for the switch between servers.
  Future<Uint8List?> capture() async {
    if (!_ready) return null;
    try {
      return await _web?.takeScreenshot(
        screenshotConfiguration: ScreenshotConfiguration(
          compressFormat: CompressFormat.JPEG,
          quality: 85,
        ),
      );
    } catch (_) {
      return null;
    }
  }

  /// The page has [_startLimit] to load xterm.js from GoProxy.
  void _starting() {
    _ready = false;
    _failed = false;
    _startTimer?.cancel();
    _startTimer = Timer(_startLimit, () {
      if (mounted && !_ready) {
        _unreached = true;
        if (widget.inList) _keepRunning(false);
        setState(() => _status = 'The terminal did not start. Tap Reconnect');
      }
    });
  }

  void _newPage(String status) => setState(() {
    _web = null;
    _connected = false;
    _fetching = false;
    _opening = false;
    _status = status;
    _generation++;
    _starting();
  });

  @override
  void dispose() {
    _retryTimer?.cancel();
    _startTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    widget.controls?.removeListener(_onControls);
    _keepRunning(false);
    super.dispose();
  }

  /// The phone is in use again: back to the shell whose connection was lost.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed || _connected) return;
    if (!_link.lost) {
      if (widget.shown && _unreached) _comeBack();
      return;
    }
    _link.tryAgain();
    _retry(_link.nextTry());
  }

  /// Goes back to the shell after [wait]; null: the tries are used up.
  void _retry(Duration? wait) {
    _retryTimer?.cancel();
    if (wait == null) return _closed(_lostText);
    setState(() => _status = '$_lostText. Connecting again…');
    _retryTimer = Timer(wait, () {
      final state = WidgetsBinding.instance.lifecycleState;
      final hidden = state != null && state != AppLifecycleState.resumed;
      if (mounted && !hidden && !_connected) _reconnect();
    });
  }

  void _closed(String text) {
    if (widget.inList) _keepRunning(false);
    if (!_seen && _link.id.isNotEmpty) _missed = true;
    setState(() => _status = 'Closed: $text');
    final next = _link.id.isEmpty ? 'for a new terminal' : 'to go on';
    _web?.evaluateJavascript(
      source: 'cvSay(${jsonEncode(text)}, ${jsonEncode(next)})',
    );
  }

  void _socketClosed(int code) {
    _connected = false;
    _opening = false;
    final wait = _link.closed(code);
    _rememberShell();
    if (_link.lost) {
      _retry(wait);
    } else {
      _closed(terminalCloseText(code));
    }
  }

  Future<void> _end() async {
    final ended = await gpEndTerminal(
      context,
      widget.controller,
      machineId: widget.machineId,
      name: widget.label,
      terminal: _link.id,
    );
    if (!ended || !mounted) return;
    _retryTimer?.cancel();
    final told = _link.id.isEmpty; // GoProxy closed the connection already
    _link.ended();
    _rememberShell();
    if (widget.inList) {
      if (_connected || _opening || told) {
        setState(() {});
      } else {
        _closed(terminalCloseText(4006));
      }
    } else {
      Navigator.of(context).pop();
    }
  }

  /// The shell goes on as a server of the list.
  bool _handedOver = false;

  void _showAsServer() {
    _handedOver = true;
    widget.onShowAsServer!(_link.id);
  }

  /// The kept shell ('' = none).
  String get shell => _link.id;

  /// Leaving: a shell somebody used goes on, another one ends.
  void _left() {
    if (_handedOver) return;
    _web?.evaluateJavascript(
      source: 'cvClose(${_link.id.isNotEmpty && !_link.typed})',
    );
    if (!_link.goesOn) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      const SnackBar(
        content: Text('The terminal goes on. Open it again within 24 hours.'),
      ),
    );
  }

  /// Handled, the app lives on (unhandled, Android kills the whole app).
  /// A new page connects, and goes on with the shell GoProxy kept.
  void _rendererGone() {
    if (!mounted) return;
    _newPage('Android stopped the terminal — connecting again…');
  }

  /// The shell a terminal of the list goes on with: the one it had, else one
  /// of the PC that nobody looks at. '' = a new one, also when GoProxy does not
  /// know the PC: the ticket then says so.
  Future<String> _shellToOpen() async {
    // Handed over a moment ago ("Show as server").
    if (widget.terminal.isNotEmpty) return widget.terminal;
    final had = await widget.controller.store.loadTerminalShell(
      widget.machineId,
    );
    final machines = await widget.controller.api.machines();
    final pc = machines.where((m) => m.id == widget.machineId).firstOrNull;
    if (pc == null) return '';
    // GoProxy may still take it for open: it does not notice at once that a
    // phone has another network.
    if (pc.terminals.any((t) => t.id == had)) return had;
    return pc.lastLeftTerminal;
  }

  /// codeview may be stopped at any time: the list then finds its shell again.
  void _rememberShell() {
    if (!widget.inList) return;
    widget.controller.store.setTerminalShell(widget.machineId, _link.id);
  }

  Future<void> _connect(int cols, int rows) async {
    if (_fetching) return;
    _retryTimer?.cancel();
    _fetching = true;
    _unreached = false;
    setState(() => _status = 'Connecting to ${widget.label}…');
    try {
      if (widget.inList && !_shellChosen) {
        final shell = await _shellToOpen();
        if (!mounted) return;
        _link.id = shell;
        _shellChosen = true;
      }
      var unseen = false;
      final ticket = await widget.controller.withWeb(
        () async {
          if (!mounted) return null;
          if (!_seen) {
            unseen = true;
            return null;
          }
          return askGoProxyAdminPassword(
            context,
            username: widget.controller.connection.username,
            action: 'Open terminal',
          );
        },
        (web, password) => web.terminalTicket(
          widget.machineId,
          cols: cols.clamp(20, 500),
          rows: rows.clamp(5, 200),
          terminal: _link.id,
          password: password,
        ),
      );
      if (!mounted) return;
      if (ticket == null) {
        if (unseen) _missed = true;
        if (widget.inList) _keepRunning(false);
        setState(() => _status = 'Cancelled — tap Reconnect');
        return;
      }
      final url = terminalSocketUrl(
        widget.controller.connection.adminUrl,
        widget.machineId,
        ticket,
      );
      _keepRunning(true);
      _opening = true;
      await _web?.evaluateJavascript(
        source: 'cvConnect(${jsonEncode(url)}, ${_link.id.isNotEmpty})',
      );
    } on GoProxyException catch (e) {
      if (!mounted) return;
      if (_link.lost && e.status == 0) {
        _retry(_link.nextTry()); // GoProxy did not answer
      } else {
        _unreached = e.status == 0;
        if (widget.inList) _keepRunning(false);
        setState(() => _status = e.message);
      }
    } finally {
      _fetching = false;
    }
  }

  Future<void> _reconnect() async {
    if (!_ready) return _newPage('Starting…');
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
        if (didPop) _left();
      },
      child: Scaffold(
        backgroundColor: const Color(0xFF0F172A),
        appBar: AppBar(
          automaticallyImplyLeading: !widget.inList,
          toolbarHeight: widget.inList ? 48 : null,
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
            if (widget.onShowAsServer != null)
              IconButton(
                key: const Key('terminal-as-server'),
                tooltip: 'Show as server',
                icon: const Icon(Icons.playlist_add_rounded),
                // Without a kept shell it would end what runs here.
                onPressed: _link.id.isEmpty ? null : _showAsServer,
              ),
            IconButton(
              key: const Key('terminal-reconnect'),
              tooltip: 'Reconnect',
              icon: const Icon(Icons.refresh_rounded),
              onPressed: _connected || _fetching ? null : _reconnect,
            ),
            IconButton(
              key: const Key('terminal-end'),
              tooltip: 'End terminal',
              icon: const Icon(Icons.stop_circle_outlined),
              onPressed: _link.id.isEmpty ? null : _end,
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
                    data: buildTerminalHtml(fontSize: _font),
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
                        _ready = true;
                        _startTimer?.cancel();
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
                        _startTimer?.cancel(); // it says itself what is wrong
                        final state = args.isNotEmpty ? '${args[0]}' : '';
                        if (state == 'failed') {
                          _unreached = true;
                          _failed = true;
                          if (widget.inList) _keepRunning(false);
                        }
                        setState(() {
                          _connected = state == 'open';
                          _opening = state == 'connecting';
                          _status = switch (state) {
                            'open' => 'Connected to ${widget.label}',
                            'connecting' => 'Connecting to ${widget.label}…',
                            _ => 'Terminal failed: ${args.last}',
                          };
                        });
                        return null;
                      },
                    );
                    c.addJavaScriptHandler(
                      handlerName: 'cvTerminal',
                      callback: (args) {
                        if (!mounted) return null;
                        setState(
                          () => _link.started(
                            '${args[0]}',
                            replay: args[1] == true,
                          ),
                        );
                        _rememberShell();
                        return null;
                      },
                    );
                    c.addJavaScriptHandler(
                      handlerName: 'cvTyped',
                      callback: (_) {
                        _link.typed = true;
                        return null;
                      },
                    );
                    c.addJavaScriptHandler(
                      handlerName: 'cvClosed',
                      callback: (args) {
                        if (mounted) _socketClosed((args.first as num).toInt());
                        return null;
                      },
                    );
                    c.addJavaScriptHandler(
                      handlerName: 'cvReconnect',
                      callback: (_) {
                        _link.tryAgain();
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

/// The height of the keys under a terminal.
const double terminalKeysHeight = 56;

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
    Widget key(String label, VoidCallback onTap, {bool on = false, Key? k}) =>
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 2),
          child: Material(
            color: on ? const Color(0xFF60A5FA) : const Color(0xFF1E293B),
            borderRadius: BorderRadius.circular(8),
            child: InkWell(
              key: k,
              borderRadius: BorderRadius.circular(8),
              onTap: onTap,
              child: Container(
                constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                padding: const EdgeInsets.symmetric(horizontal: 12),
                alignment: Alignment.center,
                child: Text(
                  label,
                  style: TextStyle(
                    color: on
                        ? const Color(0xFF0F172A)
                        : const Color(0xFFF1F5F9),
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
          ),
        );
    return Container(
      key: const Key('terminal-keys'),
      height: terminalKeysHeight,
      color: const Color(0xFF0B1222),
      padding: const EdgeInsets.symmetric(vertical: 4),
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
