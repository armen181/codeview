import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'package:codeview/data/settings_store.dart';
import 'package:codeview/goproxy/goproxy_client.dart';
import 'package:codeview/goproxy/goproxy_connection.dart';
import 'package:codeview/goproxy/goproxy_live.dart';
import 'package:codeview/goproxy/goproxy_models.dart';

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
/// `/api/state`. The drawer refreshes it when it opens. Only while a page
/// that shows it is looked at ([startLive] … [stopLive]) it follows GoProxy by
/// itself: live events, and a read every [livePoll] when these are missing.
class GoProxyController extends ChangeNotifier {
  GoProxyController({
    required this.store,
    GoProxyClient Function(GoProxyConnection connection)? clientFor,
    GoProxyLoginCall? login,
    GoProxyClient Function(String adminUrl, String session)? webClientFor,
    this._vault,
    this.liveRetry = const Duration(seconds: 3),
    this.liveSilence = const Duration(seconds: 40),
    this.liveRefreshGap = const Duration(seconds: 1),
    this.liveBusyGap = const Duration(milliseconds: 2500),
    this.livePoll = const Duration(seconds: 15),
  }) : _clientFor = clientFor ?? _defaultClient,
       _login = login ?? _defaultLogin,
       _webClientFor = webClientFor ?? _defaultWebClient;

  static GoProxyClient _defaultWebClient(String url, String session) =>
      GoProxyClient(adminUrl: url, token: session);

  static GoProxyClient _defaultClient(GoProxyConnection c) =>
      GoProxyClient(adminUrl: c.adminUrl, token: c.deviceToken);

  final SettingsStore store;

  /// Wait before reconnecting the live stream (longer after more failures).
  final Duration liveRetry;

  /// A live stream without a line for this long is dead.
  final Duration liveSilence;

  /// At most one snapshot refresh per this gap while events stream in.
  final Duration liveRefreshGap;

  /// The same for the events which come all the time while GoProxy works
  /// (each step of an open request, each line of a PC's job).
  final Duration liveBusyGap;

  /// How often the snapshot is read while the live events are missing.
  final Duration livePoll;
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

  late final _stream = GoProxyLive(
    onEvent: onLiveEvent,
    onChange: _liveChanged,
    retry: liveRetry,
    silence: liveSilence,
  );

  /// The open pages that follow GoProxy now.
  int _watchers = 0;
  bool _disposed = false;

  /// The stream runs (it ends a moment after the last page).
  bool _following = false;
  bool _live = false;
  Timer? _livePollTimer;
  Timer? _liveRefreshTimer;

  /// The refresh that is due comes after [liveBusyGap].
  bool _liveRefreshBusy = false;
  final _notices = StreamController<String>.broadcast();

  /// The event stream is connected (the web UI's "live" pill).
  bool get live => _live;

  /// Things worth a toast: all accounts limited, an account rate-limited
  /// or invalid, a session stopped by the cache guard.
  Stream<String> get notices => _notices.stream;

  final _notifications = StreamController<void>.broadcast();

  /// GoProxy reported something: a new entry of [GoProxyClient.notifications].
  Stream<void> get notifications => _notifications.stream;

  /// Follows GoProxy while a page that shows it is looked at; each page ends
  /// it with [stopLive] when it is not any more.
  void startLive() {
    _watchers++;
    if (_watchers == 1 && !_following) _follow();
  }

  void stopLive() {
    if (_watchers == 0) return;
    _watchers--;
    // Pages end it while they are built or taken away, when no other page may
    // be told; and the next page may already follow it.
    scheduleMicrotask(() {
      if (_watchers == 0 && !_disposed) _unfollow();
    });
  }

  void _follow() {
    if (_watchers == 0 || !isConfigured) return;
    _following = true;
    _stream.start(_connection);
    _livePollTimer?.cancel();
    _livePollTimer = Timer.periodic(livePoll, (_) {
      // A token GoProxy refused is not tried again and again.
      if (!_live && !_refused) refresh();
    });
  }

  void _unfollow() {
    _following = false;
    _livePollTimer?.cancel();
    _liveRefreshTimer?.cancel();
    _liveRefreshTimer = null;
    _stream.stop();
    _setLive(false);
  }

  void _setLive(bool value) {
    if (_live == value) return;
    _live = value;
    notifyListeners();
  }

  void _liveChanged() {
    final lost = _live && !_stream.connected;
    _setLive(_stream.connected);
    // Is GoProxy gone, or only the stream?
    if (lost && _watchers > 0) refresh();
  }

  /// Reads the snapshot soon: many events, one read.
  void _refreshSoon({bool busy = false}) {
    if (_liveRefreshTimer != null && (busy || !_liveRefreshBusy)) return;
    _liveRefreshTimer?.cancel();
    _liveRefreshBusy = busy;
    _liveRefreshTimer = Timer(busy ? liveBusyGap : liveRefreshGap, () {
      _liveRefreshTimer = null;
      refresh();
    });
  }

  @visibleForTesting
  void onLiveEvent(String event, String data) {
    Map<String, Object?> json = const {};
    try {
      final decoded = jsonDecode(data);
      if (decoded is Map) json = decoded.cast<String, Object?>();
    } on FormatException {
      return;
    }
    if (event == 'state') {
      _show(GpState.fromJson(json));
      return;
    }
    final message = json['message'] is String ? json['message'] as String : '';
    switch (event) {
      case 'notification':
        _notifications.add(null);
        return; // the state does not change with it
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
    // Everything else changes the snapshot.
    _refreshSoon(busy: event == 'request.active' || event == 'machine.job');
  }

  @override
  void dispose() {
    _watchers = 0;
    _unfollow();
    _disposed = true;
    _notices.close();
    _notifications.close();
    refreshing.dispose();
    super.dispose();
  }

  GoProxyConnection _connection = const GoProxyConnection.none();
  GpState? _state;
  String? _error;
  bool _refused = false;
  DateTime? _updatedAt;

  /// When the listeners were last told about a snapshot.
  DateTime? _shownAt;

  GoProxyConnection get connection => _connection;
  bool get isConfigured => _connection.isConfigured;
  GpState? get state => _state;
  String? get error => _error;

  /// GoProxy answered, but no longer accepts codeview's token.
  bool get refused => _refused;

  /// A read of the snapshot is under way. Not one of the changes this
  /// controller tells its listeners about: pages do not need it.
  final ValueNotifier<bool> refreshing = ValueNotifier(false);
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
    _refused = false;
    if (_watchers > 0) {
      _unfollow();
      _follow();
    }
    notifyListeners();
  }

  /// Revokes codeview's device token (best effort: an unreachable GoProxy
  /// must not keep the phone connected) and forgets the connection. False =
  /// GoProxy may still accept the token: the user has to revoke it there.
  Future<bool> disconnect() async {
    var revoked = false;
    if (_connection.deviceTokenId.isNotEmpty) {
      try {
        await api.revokeDeviceToken(_connection.deviceTokenId);
        revoked = true;
      } on GoProxyException catch (e) {
        // Refused or not there: it was revoked before.
        revoked = e.isUnauthorized || e.status == 404;
      }
    }
    _webSession = null;
    _unfollow();
    await forgetPassword();
    await setConnection(const GoProxyConnection.none());
    return revoked;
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

  Future<void>? _reading;
  Future<void>? _readNext;

  /// Reads the snapshot. Asked while a read is under way (which may have begun
  /// before the change the caller made), it reads once more after that; all
  /// who ask meanwhile share that one.
  Future<void> refresh() {
    if (!isConfigured) return Future.value();
    final reading = _reading;
    if (reading == null) {
      return _reading = _read().whenComplete(() => _reading = null);
    }
    return _readNext ??= reading.then((_) {}, onError: (_) {}).then((_) {
      _readNext = null;
      return refresh();
    });
  }

  Future<void> _read() async {
    final from = _connection;
    refreshing.value = true;
    try {
      final state = await api.state();
      if (from == _connection) _show(state);
    } on GoProxyException catch (e) {
      if (from != _connection) return;
      final error = e.isUnauthorized
          ? 'GoProxy no longer accepts codeview — connect again in Settings'
          : e.message;
      if (error == _error) return;
      _error = error;
      _refused = e.isUnauthorized;
      notifyListeners();
    } finally {
      refreshing.value = false;
    }
  }

  /// Takes a snapshot; the listeners hear of it when something in it changed,
  /// and every 30 s for the times ("resets in 2h").
  void _show(GpState state) {
    final now = DateTime.now();
    final same =
        _error == null &&
        _state != null &&
        _sameJson(_state!.raw, state.raw, except: 'time');
    final wasAway = _error != null;
    _state = state;
    _error = null;
    _refused = false;
    _updatedAt = now;
    if (wasAway) _stream.hurry();
    final shown = _shownAt;
    if (same &&
        shown != null &&
        now.difference(shown) < const Duration(seconds: 30)) {
      return;
    }
    _shownAt = now;
    notifyListeners();
  }

  static bool _sameJson(Object? a, Object? b, {String? except}) {
    if (a is Map && b is Map) {
      if (a.length != b.length) return false;
      for (final MapEntry(:key, :value) in a.entries) {
        if (key == except) continue;
        if (!b.containsKey(key) || !_sameJson(value, b[key])) return false;
      }
      return true;
    }
    if (a is List && b is List) {
      if (a.length != b.length) return false;
      for (var i = 0; i < a.length; i++) {
        if (!_sameJson(a[i], b[i])) return false;
      }
      return true;
    }
    return a == b;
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
