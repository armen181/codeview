import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:codeview/goproxy/goproxy_connection.dart';
import 'package:codeview/utils/tls_trust.dart';

/// GoProxy's live events (`GET /api/events`, Server-Sent Events): keeps one
/// stream open and connects again when it is lost. GoProxy sends a line at
/// least every 15 s, so a longer [silence] means that it is gone, also when
/// the phone was never told (Wi-Fi changed, the computer sleeps).
class GoProxyLive {
  GoProxyLive({
    required this.onEvent,
    required this.onChange,
    this.retry = const Duration(seconds: 3),
    this.retryMax = const Duration(seconds: 60),
    this.silence = const Duration(seconds: 40),
  });

  /// One event: its name and its JSON text.
  final void Function(String event, String data) onEvent;

  /// The stream connected, or a try to connect or the stream ended.
  final void Function() onChange;

  /// The wait before the first new try; it doubles up to [retryMax].
  final Duration retry;
  final Duration retryMax;
  final Duration silence;

  GoProxyConnection? _to;

  /// The connection that counts; the end of an older one means nothing.
  HttpClient? _client;
  Timer? _silent;
  Timer? _again;
  int _tries = 0;
  bool _connected = false;

  bool get connected => _connected;

  /// Follows [to] until [stop].
  void start(GoProxyConnection to) {
    stop();
    _to = to;
    _connect();
  }

  void stop() {
    _to = null;
    _tries = 0;
    _again?.cancel();
    _again = null;
    _drop();
  }

  /// Connects now when it is not connected: GoProxy is there again.
  void hurry() {
    if (_to == null || _client != null) return;
    _tries = 0;
    _connect();
  }

  void _drop() {
    _silent?.cancel();
    final client = _client;
    _client = null;
    client?.close(force: true);
    _connected = false;
  }

  void _heard(HttpClient client) {
    _silent?.cancel();
    _silent = Timer(silence, () => _ended(client));
  }

  Future<void> _connect() async {
    _again?.cancel();
    _again = null;
    final to = _to;
    if (to == null) return;
    final base = Uri.parse(to.adminUrl);
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 10)
      ..badCertificateCallback = (_, host, _) =>
          allowUntrustedCertificate(host: host, configuredHost: base.host);
    _client = client;
    _heard(client);
    var refused = false;
    try {
      final request = await client.getUrl(base.resolve('/api/events'));
      request.headers
        ..set(HttpHeaders.authorizationHeader, 'Bearer ${to.deviceToken}')
        ..set(HttpHeaders.acceptHeader, 'text/event-stream');
      final response = await request.close();
      if (_client != client) return;
      if (response.statusCode == 200) {
        await _read(client, response);
      } else {
        refused = response.statusCode == 401;
      }
    } catch (_) {
      // Lost or never there: tried again.
    }
    _ended(client, refused: refused);
  }

  Future<void> _read(HttpClient client, HttpClientResponse response) async {
    _connected = true;
    onChange();
    var event = '';
    final data = StringBuffer();
    final lines = response
        .transform(const Utf8Decoder(allowMalformed: true))
        .transform(const LineSplitter());
    await for (final line in lines) {
      if (_client != client) return;
      _heard(client);
      _tries = 0;
      if (line.isEmpty) {
        if (event.isNotEmpty) onEvent(event, data.toString());
        event = '';
        data.clear();
      } else if (line.startsWith('event:')) {
        event = line.substring(6).trim();
      } else if (line.startsWith('data:')) {
        data.write(line.substring(5).trimLeft());
      }
    }
  }

  void _ended(HttpClient client, {bool refused = false}) {
    if (_client != client) return;
    _drop();
    // A refused token stays refused: only a new connection helps.
    if (!refused && _to != null) {
      final wait = retry * (1 << _tries.clamp(0, 10));
      if (wait < retryMax) _tries++;
      _again = Timer(wait < retryMax ? wait : retryMax, _connect);
    }
    onChange();
  }
}
