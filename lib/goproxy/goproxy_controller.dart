import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'package:codeview/data/settings_store.dart';
import 'package:codeview/goproxy/goproxy_client.dart';
import 'package:codeview/goproxy/goproxy_connection.dart';
import 'package:codeview/goproxy/goproxy_models.dart';
import 'package:codeview/utils/tls_trust.dart';

/// What the admin-password prompt returns.
class GoProxyPassword {
  const GoProxyPassword(this.value, {this.remember = false});

  final String value;

  /// Keep it on this phone (encrypted) so it is not asked again.
  final bool remember;
}

/// Asks GoProxy's admin password (null = cancelled).
typedef GoProxyPasswordPrompt = Future<GoProxyPassword?> Function();

/// Keeps GoProxy's admin password on the phone when the user chose to
/// (encrypted with an Android Keystore key: `goproxy_password_vault.dart`).
abstract class GoProxyPasswordVault {
  /// Whether one is kept (without decrypting it).
  Future<bool> has();

  /// The kept password; null when there is none or it cannot be decrypted.
  Future<String?> read();

  Future<void> write(String password);

  Future<void> clear();
}

typedef GoProxyLoginCall =
    Future<GoProxyLogin> Function(
      String adminUrl,
      String username,
      String password,
    );

Future<GoProxyLogin> _defaultLogin(String url, String user, String pw) =>
    GoProxyClient(adminUrl: url).login(user, pw);

/// App-wide GoProxy status: the stored connection and the latest
/// `/api/state`. It never polls by itself — the drawer refreshes it when it
/// opens and the GoProxy screen while it is visible.
class GoProxyController extends ChangeNotifier {
  GoProxyController({
    required this.store,
    GoProxyClient Function(GoProxyConnection connection)? clientFor,
    GoProxyLoginCall? login,
    GoProxyClient Function(String adminUrl, String session)? webClientFor,
    this._vault,
    this.liveRetry = const Duration(seconds: 3),
    this.liveRefreshGap = const Duration(seconds: 1),
  }) : _clientFor = clientFor ?? _defaultClient,
       _login = login ?? _defaultLogin,
       _webClientFor = webClientFor ?? _defaultWebClient;

  static GoProxyClient _defaultWebClient(String url, String session) =>
      GoProxyClient(adminUrl: url, token: session);

  static GoProxyClient _defaultClient(GoProxyConnection c) =>
      GoProxyClient(adminUrl: c.adminUrl, token: c.deviceToken);

  final SettingsStore store;

  /// Wait before reconnecting the live stream.
  final Duration liveRetry;

  /// At most one snapshot refresh per this gap while events stream in.
  final Duration liveRefreshGap;
  final GoProxyClient Function(GoProxyConnection) _clientFor;
  final GoProxyLoginCall _login;
  final GoProxyClient Function(String, String) _webClientFor;
  final GoProxyPasswordVault? _vault;

  /// GoProxy web session (24 h absolute, 2 h idle) — MEMORY ONLY, never
  /// stored; after an app restart a new one is made with the remembered
  /// admin password, or by asking.
  String? _webSession;

  bool get hasWebSession => _webSession != null;

  bool _passwordRemembered = false;

  /// The admin password is kept on this phone (see [GoProxyPasswordVault]).
  bool get passwordRemembered => _passwordRemembered;

  /// Keeps [password] on this phone for the steps that need it.
  Future<void> rememberPassword(String password) async {
    final vault = _vault;
    if (vault == null || password.isEmpty) return;
    await vault.write(password);
    _setRemembered(await vault.has());
  }

  /// Forgets the kept admin password (it is asked again when needed).
  Future<void> forgetPassword() async {
    await _vault?.clear();
    _setRemembered(false);
  }

  void _setRemembered(bool value) {
    if (_passwordRemembered == value) return;
    _passwordRemembered = value;
    notifyListeners();
  }

  // ---- live updates (GET /api/events, Server-Sent Events) -----------------

  bool _liveWanted = false;
  bool _live = false;
  HttpClient? _liveClient;
  StreamSubscription<String>? _liveSub;
  Timer? _liveRetryTimer;
  Timer? _liveRefreshTimer;
  final _notices = StreamController<String>.broadcast();

  /// The event stream is connected (the web UI's "live" pill).
  bool get live => _live;

  /// Things worth a toast: all accounts limited, an account rate-limited
  /// or invalid, a session stopped by the cache guard.
  Stream<String> get notices => _notices.stream;

  /// Follows GoProxy's live events while a GoProxy screen is open.
  void startLive() {
    if (_liveWanted) return;
    _liveWanted = true;
    _connectLive();
  }

  void stopLive() {
    _liveWanted = false;
    _liveRetryTimer?.cancel();
    _liveRefreshTimer?.cancel();
    _liveRefreshTimer = null;
    _liveSub?.cancel();
    _liveSub = null;
    _liveClient?.close(force: true);
    _liveClient = null;
    _setLive(false);
  }

  void _setLive(bool value) {
    if (_live == value) return;
    _live = value;
    notifyListeners();
  }

  Future<void> _connectLive() async {
    if (!_liveWanted || !isConfigured) return;
    final base = Uri.parse(_connection.adminUrl);
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 10)
      ..badCertificateCallback = (_, host, _) =>
          allowUntrustedCertificate(host: host, configuredHost: base.host);
    _liveClient = client;
    try {
      final request = await client.getUrl(base.resolve('/api/events'));
      request.headers
        ..set(
          HttpHeaders.authorizationHeader,
          'Bearer ${_connection.deviceToken}',
        )
        ..set(HttpHeaders.acceptHeader, 'text/event-stream');
      final response = await request.close();
      if (response.statusCode != 200) {
        await response.drain<void>();
        throw HttpException('events answered ${response.statusCode}');
      }
      _setLive(true);
      String? event;
      final data = StringBuffer();
      _liveSub = response
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .listen(
            (line) {
              if (line.isEmpty) {
                if (event != null) _onEvent(event!, data.toString());
                event = null;
                data.clear();
              } else if (line.startsWith('event:')) {
                event = line.substring(6).trim();
              } else if (line.startsWith('data:')) {
                data.write(line.substring(5).trimLeft());
              }
            },
            onDone: _liveEnded,
            onError: (Object _) => _liveEnded(),
            cancelOnError: true,
          );
    } catch (_) {
      _liveEnded();
    }
  }

  void _liveEnded() {
    _liveSub = null;
    _liveClient?.close(force: true);
    _liveClient = null;
    _setLive(false);
    if (!_liveWanted) return;
    _liveRetryTimer?.cancel();
    _liveRetryTimer = Timer(liveRetry, () {
      // Resync after a reconnect, like the web UI.
      refresh();
      _connectLive();
    });
  }

  void _onEvent(String event, String data) {
    Map<String, Object?> json = const {};
    try {
      final decoded = jsonDecode(data);
      if (decoded is Map) json = decoded.cast<String, Object?>();
    } on FormatException {
      return;
    }
    if (event == 'state') {
      _state = GpState.fromJson(json);
      _error = null;
      _updatedAt = DateTime.now();
      notifyListeners();
      return;
    }
    final message = json['message'] is String ? json['message'] as String : '';
    switch (event) {
      case 'all.limited':
        _notices.add(
          message.isEmpty ? 'All accounts are out of quota' : message,
        );
      case 'account.state':
        final st = json['state'];
        if (st == 'rate-limited' || st == 'invalid') {
          final name =
              _state?.accountName('${json['accountId']}') ??
              '${json['accountId']}';
          _notices.add('$name is $st');
        }
      case 'cache.blocked':
        _notices.add(
          message.isEmpty ? 'The cache guard stopped a session' : message,
        );
    }
    // Everything else changes the snapshot: refresh it, throttled.
    _liveRefreshTimer ??= Timer(liveRefreshGap, () {
      _liveRefreshTimer = null;
      refresh();
    });
  }

  @override
  void dispose() {
    stopLive();
    _notices.close();
    super.dispose();
  }

  GoProxyConnection _connection = const GoProxyConnection.none();
  GpState? _state;
  String? _error;
  bool _refreshing = false;
  DateTime? _updatedAt;

  GoProxyConnection get connection => _connection;
  bool get isConfigured => _connection.isConfigured;
  GpState? get state => _state;
  String? get error => _error;
  bool get refreshing => _refreshing;
  DateTime? get updatedAt => _updatedAt;

  /// Client with codeview's device token (monitoring + safe writes).
  GoProxyClient get api => _clientFor(_connection);

  Future<void> load() async {
    _connection = await store.loadGoProxy();
    _passwordRemembered = await _vault?.has() ?? false;
    notifyListeners();
  }

  Future<void> setConnection(GoProxyConnection connection) async {
    await store.setGoProxy(connection);
    _connection = connection;
    _state = null;
    _error = null;
    notifyListeners();
  }

  /// Revokes codeview's device token (best effort: an unreachable GoProxy
  /// must not keep the phone connected) and forgets the connection.
  Future<void> disconnect() async {
    if (_connection.deviceTokenId.isNotEmpty) {
      try {
        await api.revokeDeviceToken(_connection.deviceTokenId);
      } on GoProxyException {
        // Revoke it in GoProxy's web UI (Settings → API tokens) later.
      }
    }
    _webSession = null;
    stopLive();
    await forgetPassword();
    await setConnection(const GoProxyConnection.none());
  }

  /// Runs [action] with a WEB session client — for everything a device
  /// token may not do (Remote-PC changes, terminal, MCP, users' sign-ins,
  /// settings that need the web login). Like GoProxy's own web UI:
  ///
  /// - no session yet → log in with the admin password;
  /// - `401 password required` (the 10-minute re-check) → re-run with the
  ///   password, which [action] puts in its request body;
  /// - session gone (expired, daemon restarted) → log in again, once.
  ///
  /// The password is the remembered one when there is one ([ask] is not
  /// called), else [ask]ed. GoProxy rejecting the remembered one forgets
  /// it at once and asks instead: never retried, as wrong passwords count
  /// toward GoProxy's login lockout. A typed one is kept when the user
  /// ticked "remember" and GoProxy took it. Null when the prompt is
  /// cancelled.
  Future<T?> withWeb<T>(
    GoProxyPasswordPrompt ask,
    Future<T> Function(GoProxyClient web, String? password) action,
  ) async {
    final pw = _PasswordSource(this, ask);
    if (_webSession == null) {
      if (!await pw.next()) return null;
      if (!await _signInWith(pw)) return null;
    }
    var relogged = false;
    while (true) {
      try {
        final result = await action(
          _webClientFor(_connection.adminUrl, _webSession!),
          pw.value,
        );
        await pw.accepted();
        return result;
      } on GoProxyException catch (e) {
        final msg = e.message.toLowerCase();
        final unauthorized = e.status == 401;
        if (unauthorized && msg.contains('password required')) {
          if (pw.value != null) rethrow;
          if (!await pw.next()) return null;
          continue;
        }
        if (unauthorized && msg.contains('wrong password') && pw.saved) {
          await forgetPassword();
          if (!await pw.next()) return null;
          continue;
        }
        final sessionGone =
            unauthorized &&
            !msg.contains('wrong password') &&
            !msg.contains('password required');
        if (sessionGone && !relogged) {
          relogged = true;
          _webSession = null;
          if (pw.value == null && !await pw.next()) return null;
          if (!await _signInWith(pw)) return null;
          continue;
        }
        rethrow;
      }
    }
  }

  /// Logs in with [pw]'s password. A remembered one GoProxy rejects is
  /// forgotten and the user asked instead (once); false when cancelled.
  Future<bool> _signInWith(_PasswordSource pw) async {
    try {
      await _signIn(pw.value!);
    } on GoProxyException catch (e) {
      if (e.status != 401 || !pw.saved) rethrow;
      await forgetPassword();
      if (!await pw.next()) return false;
      await _signIn(pw.value!);
    }
    await pw.accepted();
    return true;
  }

  Future<void> _signIn(String password) async {
    try {
      final login = await _login(
        _connection.adminUrl,
        _connection.username,
        password,
      );
      if (login.mustChangePassword) {
        throw const GoProxyException(
          403,
          'GoProxy asks you to change its password first (in its web UI).',
        );
      }
      _webSession = login.token;
    } on GoProxyException {
      _webSession = null;
      rethrow;
    }
  }

  Future<void> refresh() async {
    if (!isConfigured || _refreshing) return;
    _refreshing = true;
    notifyListeners();
    try {
      _state = await api.state();
      _error = null;
      _updatedAt = DateTime.now();
    } on GoProxyException catch (e) {
      _error = e.isUnauthorized
          ? 'GoProxy no longer accepts codeview — connect again in Settings'
          : e.message;
    } finally {
      _refreshing = false;
      notifyListeners();
    }
  }

  /// Traffic-light level for the drawer dot (errors are red).
  GpHealthLevel get level {
    if (_error != null) return GpHealthLevel.red;
    final s = _state;
    if (s == null) return GpHealthLevel.none;
    if (s.paused || s.allLimited) return GpHealthLevel.amber;
    return s.health.level;
  }

  /// One line for the drawer.
  String get summary {
    if (!isConfigured) return '';
    if (_error != null) return _error!;
    final s = _state;
    if (s == null) return 'Not loaded yet';
    if (s.paused) return 'Routing paused — requests fail fast';
    if (s.allLimited) return 'All accounts out of quota';
    final free = s.accounts.where((a) => a.enabled && !a.limited).length;
    return '$free of ${s.enabledAccounts} accounts free · '
        '${s.health.requests} requests in 5 min';
  }
}

/// The admin password for one [GoProxyController.withWeb] call: the
/// remembered one first, then what the user types.
class _PasswordSource {
  _PasswordSource(this._gp, this._ask);

  final GoProxyController _gp;
  final GoProxyPasswordPrompt _ask;

  String? value;

  /// [value] is the remembered password.
  bool saved = false;
  bool _remember = false;
  bool _triedSaved = false;

  /// Takes the next password to try; false when the user cancels.
  Future<bool> next() async {
    if (!_triedSaved) {
      _triedSaved = true;
      final kept = await _gp._vault?.read();
      if (kept != null && kept.isNotEmpty) {
        value = kept;
        saved = true;
        return true;
      }
    }
    final typed = await _ask();
    if (typed == null || typed.value.isEmpty) return false;
    value = typed.value;
    saved = false;
    _remember = typed.remember;
    return true;
  }

  /// GoProxy took [value]: keep it when the user asked to.
  Future<void> accepted() async {
    final password = value;
    if (!_remember || password == null) return;
    _remember = false;
    await _gp.rememberPassword(password);
  }
}
