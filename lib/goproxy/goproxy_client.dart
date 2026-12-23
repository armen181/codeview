import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:codeview/goproxy/goproxy_models.dart';
import 'package:codeview/utils/tls_trust.dart';

/// A failed GoProxy call. [status] 0 = not reachable / timed out.
class GoProxyException implements Exception {
  const GoProxyException(this.status, this.message);

  final int status;
  final String message;

  /// Missing, wrong or revoked token (connect again).
  bool get isUnauthorized => status == 401;

  /// The route needs a web login (admin password), not a device token.
  bool get needsWebLogin =>
      status == 403 && message.toLowerCase().contains('web login');

  @override
  String toString() =>
      status == 0 ? message : 'GoProxy answered $status: $message';
}

class GoProxyLogin {
  const GoProxyLogin({required this.token, required this.mustChangePassword});

  /// 24-hour web session token (kept in memory only).
  final String token;
  final bool mustChangePassword;
}

class GoProxyDeviceToken {
  const GoProxyDeviceToken({required this.id, required this.token});

  final String id;
  final String token;
}

/// Plain `dart:io` client for GoProxy's admin API (the documented phone
/// API, go-proxy `docs/API.md`). Credentials travel only in the
/// `Authorization` header and only to [adminUrl]'s host; they never appear
/// in exceptions. Untrusted HTTPS certificates are tolerated only on the
/// LAN or for this exact host (`tls_trust.dart`).
class GoProxyClient {
  GoProxyClient({
    required this.adminUrl,
    this.token = '',
    this.timeout = const Duration(seconds: 12),
  });

  final String adminUrl;

  /// Device token (`gpx_…`) or a web session token; '' = none.
  final String token;
  final Duration timeout;

  /// Web login (`POST /api/auth/login`, admin/session.go): answers
  /// `{ok, session, expiresIn, mustChangePassword?}`. GoProxy's first-start
  /// username is `admin`.
  Future<GoProxyLogin> login(String username, String password) async {
    final Object? json;
    try {
      json = await sendJson('POST', '/api/auth/login', {
        'username': username,
        'password': password,
      });
    } on GoProxyException catch (e) {
      // GoProxy says "Invalid token." here too.
      if (!e.isUnauthorized) rethrow;
      throw const GoProxyException(401, 'Wrong user name or password.');
    }
    final map = json is Map ? json : const {};
    final session = map['session'];
    if (session is! String || session.isEmpty) {
      throw const GoProxyException(500, 'login returned no session');
    }
    return GoProxyLogin(
      token: session,
      mustChangePassword: map['mustChangePassword'] == true,
    );
  }

  Future<GoProxyDeviceToken> createDeviceToken(String name) async {
    final json = await sendJson('POST', '/api/tokens', {'name': name});
    final map = json is Map ? json : const {};
    final id = map['id'], value = map['token'];
    if (id is! String || value is! String || value.isEmpty) {
      throw const GoProxyException(500, 'no token in the answer');
    }
    return GoProxyDeviceToken(id: id, token: value);
  }

  Future<void> revokeDeviceToken(String id) =>
      sendJson('DELETE', '/api/tokens/${Uri.encodeComponent(id)}');

  Future<Object?> getJson(String path) => sendJson('GET', path);

  /// A GET whose answer is plain text (CSV exports, logs).
  Future<String> getText(String path) async {
    final json = await sendJson('GET', path, null, true);
    return json is String ? json : '';
  }

  // ---- read (device token OK) ---------------------------------------------

  Future<GpState> state() async =>
      GpState.fromJson(await getJson('/api/state'));

  /// Totals for the last [minutes], else the last [hours] (0 = all
  /// history), optionally for one API user.
  Future<GpStats> stats({int? minutes, int hours = 24, String? userId}) async {
    final window = minutes != null ? 'minutes=$minutes' : 'hours=$hours';
    final user = userId == null || userId.isEmpty
        ? ''
        : '&userId=${Uri.encodeQueryComponent(userId)}';
    return GpStats.fromJson(await getJson('/api/stats?$window$user'));
  }

  Future<List<GpUser>> users() async {
    final json = await getJson('/api/users');
    final list = json is Map && json['users'] is List
        ? json['users'] as List
        : const [];
    return [for (final u in list) GpUser.fromJson(u)];
  }

  /// Revokes every opencode sign-in of API user [userId] (web login).
  Future<void> consoleRevoke(String userId) => sendJson(
    'POST',
    '/api/users/${Uri.encodeComponent(userId)}/console-revoke',
  );

  static String _q(String key, String? value) => value == null || value.isEmpty
      ? ''
      : '&$key=${Uri.encodeQueryComponent(value)}';

  static String _t(DateTime t) =>
      '${t.toUtc().toIso8601String().split('.').first}Z';

  /// Chart buckets for [hours] (0 = all); a session's own range with
  /// [from]/[to].
  Future<GpSeries> statsSeries({
    int hours = 24,
    String? userId,
    String? sessionId,
    DateTime? from,
    DateTime? to,
  }) async => GpSeries.fromJson(
    await getJson(
      '/api/stats/series?hours=$hours${_q('userId', userId)}'
      '${_q('sessionId', sessionId)}'
      '${from == null ? '' : '&from=${_t(from)}'}'
      '${to == null ? '' : '&to=${_t(to)}'}',
    ),
  );

  Future<GpProviderLimits> providerLimits({
    String? userId,
  }) async => GpProviderLimits.fromJson(
    await getJson(
      '/api/stats/providers'
      '${userId == null || userId.isEmpty ? '' : '?userId=${Uri.encodeQueryComponent(userId)}'}',
    ),
  );

  String _windowPath(String account, DateTime from, DateTime to) =>
      '/api/stats/providers/requests?account=${Uri.encodeQueryComponent(account)}'
      '&from=${_t(from)}&to=${_t(to)}';

  /// The requests counted in one account's limit window (newest first).
  Future<List<GpWindowRequest>> windowRequests(
    String account, {
    required DateTime from,
    required DateTime to,
  }) async {
    final json = await getJson(_windowPath(account, from, to));
    final list = json is Map && json['requests'] is List
        ? json['requests'] as List
        : const [];
    return [for (final r in list) GpWindowRequest.fromJson(r)];
  }

  /// The same as CSV text.
  Future<String> windowRequestsCsv(
    String account, {
    required DateTime from,
    required DateTime to,
  }) => getText('${_windowPath(account, from, to)}&format=csv');

  Future<GpFailed> failed({
    int hours = 24,
    int limit = 500,
    String? userId,
    String? model,
    bool cleared = false,
  }) async => GpFailed.fromJson(
    await getJson(
      '/api/stats/failed?hours=$hours&limit=$limit${_q('userId', userId)}'
      '${_q('model', model)}${cleared ? '&cleared=1' : ''}',
    ),
  );

  Future<GpSessions> sessions() async =>
      GpSessions.fromJson(await getJson('/api/sessions'));

  Future<List<GpMachine>> machines() async =>
      GpMachine.listFromJson(await getJson('/api/machines'));

  // ---- safe writes (device token OK) --------------------------------------

  /// Pauses (requests fail fast) or resumes routing; returns the new state.
  Future<bool> setRoutingPaused(bool paused) async {
    final json = await sendJson(
      'POST',
      paused ? '/api/actions/pause' : '/api/actions/resume',
    );
    return json is Map ? json['paused'] == true : paused;
  }

  /// Failures until now stop counting (nothing is deleted). Returns the
  /// new mark and the [previous] one (for Undo).
  Future<({String clearedAt, String previous})> clearErrors() async {
    final json = await sendJson('POST', '/api/actions/clear-errors', {});
    final m = json is Map ? json : const {};
    return (
      clearedAt: m['errorsClearedAt'] is String
          ? m['errorsClearedAt'] as String
          : '',
      previous: m['previous'] is String ? m['previous'] as String : '',
    );
  }

  /// Puts the clear mark back to [previous] ('' = no mark).
  Future<void> undoClearErrors(String previous) =>
      sendJson('POST', '/api/actions/clear-errors', {'until': previous});

  // ---- what is open now -------------------------------------------------------

  /// Requests that are still open: held, waiting, uploading or streaming.
  Future<List<GpActive>> activeRequests() async {
    final json = _asMap(await getJson('/api/requests/active'));
    return [
      if (json['requests'] is List)
        for (final a in json['requests'] as List) GpActive.fromJson(a),
    ];
  }

  String _active(String id) =>
      '/api/requests/active/${Uri.encodeComponent(id)}';

  /// Lets a request held for peak hours go on now.
  Future<void> resumeActive(String id) =>
      sendJson('POST', '${_active(id)}/resume');

  Future<void> cancelActive(String id) =>
      sendJson('POST', '${_active(id)}/cancel');

  /// Re-poll every account's quota now.
  Future<void> recheckQuotas() => sendJson('POST', '/api/actions/recheck');

  Future<void> setSessionPaused(String id, bool paused) => sendJson(
    'PUT',
    '/api/sessions/${Uri.encodeComponent(id)}',
    {'pausePeak': paused},
  );

  /// Lets a paused session run for the rest of the current peak window.
  Future<void> resumeSession(String id) =>
      sendJson('POST', '/api/sessions/${Uri.encodeComponent(id)}/resume');

  /// The token of the API user [name] (created when missing, else its
  /// token regenerated — GoProxy shows a token only once). Used as the
  /// key for AI editing through the proxy listener.
  Future<String> ensureApiUserToken(String name) async {
    final list = await getJson('/api/users');
    final users = list is Map && list['users'] is List
        ? list['users'] as List
        : const [];
    final existing = users.whereType<Map>().where((u) => u['name'] == name);
    // GoProxy rejects a disabled user's token ("Invalid API key").
    if (existing.isNotEmpty && existing.first['enabled'] == false) {
      await sendJson(
        'PATCH',
        '/api/users/${Uri.encodeComponent('${existing.first['id']}')}',
        {'enabled': true},
      );
    }
    final json = existing.isNotEmpty
        ? await sendJson(
            'POST',
            '/api/users/${Uri.encodeComponent('${existing.first['id']}')}'
                '/regenerate-token',
          )
        : await sendJson('POST', '/api/users', {'name': name});
    final token = json is Map ? json['token'] : null;
    if (token is! String || token.isEmpty) {
      throw const GoProxyException(500, 'GoProxy returned no user token');
    }
    return token;
  }

  // ---- web login only ------------------------------------------------------

  /// Calls GoProxy answers only after it talked to the PC: 10 s to connect,
  /// 15 s for a check, 30 s for its key. Hanging up earlier cancels the work.
  static const Duration _pcWork = Duration(seconds: 60);

  /// The opencode web UI password GoProxy set on Remote PC [id] (web
  /// session only). A session whose password entry is older than 10
  /// minutes gets "password required": then it is retried once with
  /// [adminPassword]. Null when the PC has no web UI password.
  Future<String?> webUiPassword(String id, {String? adminPassword}) async {
    final path = '/api/machines/${Uri.encodeComponent(id)}/webui/password';
    Object? json;
    try {
      json = await sendJson('POST', path, const <String, Object?>{});
    } on GoProxyException catch (e) {
      if (e.status == 404 && e.message.contains('no web UI password')) {
        return null;
      }
      final retry =
          e.status == 401 &&
          e.message.contains('password required') &&
          adminPassword != null &&
          adminPassword.isNotEmpty;
      if (!retry) rethrow;
      json = await sendJson('POST', path, {'password': adminPassword});
    }
    final password = json is Map ? json['password'] : null;
    return password is String && password.isNotEmpty ? password : null;
  }

  /// A one-time link that opens the PC's DSH web UI through GoProxy, also
  /// when it answers only on the PC itself. Same password rule and care as
  /// [dshLogin].
  Future<String> dshOpen(String id, {String? password}) async {
    final json = await sendJson(
      'POST',
      '${_pc(id)}/dsh/open',
      {'password': ?password},
      false,
      _pcWork,
    );
    final url = json is Map ? json['url'] : null;
    if (url is! String || url.isEmpty) {
      throw const GoProxyException(502, 'GoProxy sent no DSH link');
    }
    return url;
  }

  /// Whether this GoProxy can make MCP keys for all PCs (PCs added later
  /// included): its API description names `mcpAllMachines`. The PC JSON
  /// cannot tell (GoProxy sends the field only when true). Errors = no.
  Future<bool> supportsAllPcsMcp() async {
    try {
      final text = await sendJson('GET', '/api/openapi.json', null, true);
      return text is String && text.contains('mcpAllMachines');
    } on Exception {
      return false;
    }
  }

  // ---- Remote PCs (writes: web login) ---------------------------------------

  /// The login link of the PC's running DSH web UI (`{url}`), read from
  /// the PC now (web login only; GoProxy's 10-minute password re-check
  /// takes [password]). The link holds DSH's launch token: load it, never
  /// store or log it. 409 = DSH not installed or not running.
  Future<String> dshLogin(String id, {String? password}) async {
    final json = await sendJson(
      'POST',
      '/api/machines/${Uri.encodeComponent(id)}/dsh/login',
      {'password': ?password},
      false,
      _pcWork,
    );
    final url = json is Map ? json['url'] : null;
    if (url is! String || url.isEmpty) {
      throw const GoProxyException(502, 'GoProxy sent no DSH login link');
    }
    return url;
  }

  String _pc(String id) => '/api/machines/${Uri.encodeComponent(id)}';

  Future<GpMachineDetail> machine(String id) async =>
      GpMachineDetail.fromJson(await getJson(_pc(id)));

  /// Runs the status check now; returns the fresh status. [auto] = the
  /// periodic check (stored without an activity entry).
  Future<GpMachine> checkMachine(String id, {bool auto = false}) async {
    final json = await sendJson(
      'POST',
      '${_pc(id)}/check',
      {if (auto) 'auto': true},
      false,
      _pcWork,
    );
    return GpMachine.fromJson({
      'id': id,
      'status': json is Map ? json['status'] : null,
    });
  }

  GpMachine _machineOf(Object? json) =>
      GpMachine.fromJson(json is Map ? json['machine'] : null);

  /// Adds a PC (GoProxy dials it to read its host key; unconfirmed until
  /// [confirmHostKey]).
  Future<GpMachine> addMachine({
    required String name,
    required String host,
    required int port,
    required String user,
  }) async => _machineOf(
    await sendJson(
      'POST',
      '/api/machines',
      {'name': name, 'host': host, 'port': port, 'user': user},
      false,
      _pcWork,
    ),
  );

  /// Pins the host key the user compared (also re-confirms a changed key).
  Future<GpMachine> confirmHostKey(String id, String fingerprint) async =>
      _machineOf(
        await sendJson('POST', '${_pc(id)}/hostkey', {
          'fingerprint': fingerprint,
        }),
      );

  /// Logs in ONCE with the PC's SSH [password] to install GoProxy's key
  /// (never stored by GoProxy or codeview).
  Future<GpMachine> installKey(String id, String password) async => _machineOf(
    await sendJson(
      'POST',
      '${_pc(id)}/install-key',
      {'password': password},
      false,
      _pcWork,
    ),
  );

  /// GoProxy's authorized_keys line and the command to add it by hand.
  Future<({String publicKey, String command})> sshKey() async {
    final json = await getJson('/api/machines/ssh-key');
    final m = json is Map ? json : const {};
    return (
      publicKey: m['publicKey'] is String ? m['publicKey'] as String : '',
      command: m['command'] is String ? m['command'] as String : '',
    );
  }

  /// A one-time (60 s) terminal ticket for [cols]×[rows]; needs the admin
  /// [password] when the last entry is over 10 minutes old. GoProxy keeps the
  /// shell when the phone goes away; [terminal] is a kept one to go back to.
  Future<String> terminalTicket(
    String id, {
    required int cols,
    required int rows,
    String terminal = '',
    String? password,
  }) async {
    final json = await sendJson('POST', '${_pc(id)}/terminal-ticket', {
      'cols': cols,
      'rows': rows,
      'keep': true,
      if (terminal.isNotEmpty) 'terminal': terminal,
      'password': ?password,
    });
    final ticket = json is Map ? json['ticket'] : null;
    if (ticket is! String || ticket.isEmpty) {
      throw const GoProxyException(500, 'no terminal ticket');
    }
    return ticket;
  }

  /// Ends a kept terminal and what runs in it (it may have ended already).
  Future<void> endTerminal(String id, String terminal) async {
    try {
      await sendJson(
        'DELETE',
        '${_pc(id)}/terminals/${Uri.encodeComponent(terminal)}',
      );
    } on GoProxyException catch (e) {
      if (e.status != 404) rethrow;
    }
  }

  Future<void> renameMachine(String id, String name) =>
      sendJson('PATCH', _pc(id), {'name': name});

  /// Forgets the PC; [removeKey] first removes GoProxy's line from its
  /// authorized_keys.
  Future<void> deleteMachine(String id, {bool removeKey = false}) => sendJson(
    'DELETE',
    '${_pc(id)}${removeKey ? '?removeKey=1' : ''}',
    null,
    false,
    removeKey ? _pcWork : null,
  );

  String _jobId(Object? json) {
    final id = json is Map ? json['jobId'] : null;
    if (id is! String || id.isEmpty) {
      throw const GoProxyException(500, 'GoProxy started no job');
    }
    return id;
  }

  /// setup | install | update | connect | disconnect → the job id
  /// (409 while another action runs on the PC).
  Future<String> startMachineAction(
    String id,
    String action, {
    Map<String, Object?> body = const {},
  }) async => _jobId(
    await sendJson(
      'POST',
      '${_pc(id)}/actions/${Uri.encodeComponent(action)}',
      body,
    ),
  );

  Future<GpJob> machineJob(String id, String jobId) async => GpJob.fromJson(
    await getJson('${_pc(id)}/jobs/${Uri.encodeComponent(jobId)}'),
  );

  /// Ends the wait of a job that waits for an idle PC: [now] runs it at
  /// once, else it is cancelled.
  Future<void> endJobWait(String id, String jobId, {required bool now}) =>
      sendJson('POST', '${_pc(id)}/jobs/${Uri.encodeComponent(jobId)}', {
        'do': now ? 'now' : 'cancel',
      });

  /// Updates opencode and DSH on every PC that is online.
  Future<List<GpUpdateStart>> updateAllMachines({bool whenIdle = false}) async {
    final json = await sendJson('POST', '/api/machines/update-all', {
      if (whenIdle) 'whenIdle': true,
    });
    final rows = json is Map ? json['machines'] : null;
    return [
      for (final r in rows is List ? rows : const [])
        if (r is Map)
          GpUpdateStart(
            name: '${r['name'] ?? ''}',
            jobId: '${r['jobId'] ?? ''}',
            skipped: '${r['skipped'] ?? ''}',
          ),
    ];
  }

  /// Turns the PC's opencode web UI on the LAN on/off (job id).
  Future<String> setMachineWebUi(
    String id, {
    required bool lan,
    int? port,
    bool rotatePassword = false,
    String? password,
    bool whenIdle = false,
  }) async => _jobId(
    await sendJson('POST', '${_pc(id)}/webui', {
      'lan': lan,
      'port': ?port,
      'rotatePassword': rotatePassword,
      'password': ?password,
      if (whenIdle) 'whenIdle': true,
    }),
  );

  Future<GpMachineModels> machineModels(String id) async =>
      GpMachineModels.fromJson(await getJson('${_pc(id)}/models'));

  Future<String> setMachineModels(
    String id,
    List<String> models, {
    required String defaultModel,
    bool whenIdle = false,
  }) async => _jobId(
    await sendJson('PUT', '${_pc(id)}/models', {
      'models': models,
      'default': defaultModel,
      if (whenIdle) 'whenIdle': true,
    }),
  );

  /// 0 = the general value, else 60..3600 s (job id).
  Future<String> setMachineHeaderTimeout(
    String id,
    int seconds, {
    bool whenIdle = false,
  }) async => _jobId(
    await sendJson('PUT', '${_pc(id)}/header-timeout', {
      'headerTimeoutSec': seconds,
      if (whenIdle) 'whenIdle': true,
    }),
  );

  // ---- accounts --------------------------------------------------------------

  /// Calls GoProxy answers only after asking the upstream provider
  /// (validation, probes, catalog refresh): up to 90 s on its side.
  static const Duration _slow = Duration(seconds: 100);

  String _acct(String id) => '/api/accounts/${Uri.encodeComponent(id)}';

  Map<String, Object?> _asMap(Object? json) =>
      json is Map ? json.cast<String, Object?>() : <String, Object?>{};

  /// Adds an account (GoProxy checks the key upstream before saving).
  Future<Map<String, Object?>> addAccount({
    required String name,
    required String key,
    required String provider,
    String? controlKey,
  }) async => _asMap(
    await sendJson(
      'POST',
      '/api/accounts',
      {
        'name': name,
        'key': key,
        'provider': provider,
        if (controlKey != null && controlKey.isNotEmpty)
          'controlKey': controlKey,
      },
      false,
      _slow,
    ),
  );

  /// Changes an account: only the given fields (a new [key] is checked).
  Future<void> updateAccount(
    String id, {
    String? name,
    String? key,
    String? provider,
    bool? enabled,
    String? controlKey,
    bool? clearControlKey,
    Map<String, Object?>? vpn,
  }) => sendJson(
    'PUT',
    '/api/accounts',
    {
      'id': id,
      'name': ?name,
      if (key != null && key.isNotEmpty) 'key': key,
      'provider': ?provider,
      'enabled': ?enabled,
      if (controlKey != null && controlKey.isNotEmpty) 'controlKey': controlKey,
      'clearControlKey': ?clearControlKey,
      'vpn': ?vpn,
    },
    false,
    _slow,
  );

  Future<void> deleteAccount(String id) => sendJson('DELETE', _acct(id));

  /// Raw keys are given only to a web login whose password was entered in
  /// the last 10 minutes: enters it again when there is one to enter.
  Future<void> _confirmPassword(String? password) async {
    if (password == null) return;
    await sendJson('POST', '/api/auth/verify-password', {'password': password});
  }

  /// The raw keys (account id → key), for "reveal key" (web login).
  Future<Map<String, String>> accountKeys({String? password}) async {
    await _confirmPassword(password);
    final json = _asMap(await getJson('/api/state?showKeys=1'));
    final list = json['accounts'] is List ? json['accounts'] as List : const [];
    return {
      for (final a in list.whereType<Map>())
        if (a['id'] is String && a['key'] is String)
          a['id'] as String: a['key'] as String,
    };
  }

  /// Tests a stored account against its upstream: `{ok, usage}`.
  Future<Map<String, Object?>> testAccount(String id) async =>
      _asMap(await sendJson('POST', '${_acct(id)}/test', null, false, _slow));

  Future<void> clearCooldown(String id) =>
      sendJson('POST', '${_acct(id)}/clear-cooldown');

  /// The routing order of ALL account ids.
  Future<void> setAccountOrder(List<String> order) =>
      sendJson('PUT', '/api/accounts/order', {'order': order});

  /// Open-Design: on-demand limit probe.
  Future<Map<String, Object?>> amrProbe(String id) async => _asMap(
    await sendJson('POST', '${_acct(id)}/amr-probe', null, false, _slow),
  );

  /// Open-Design "Sign in for usage": start (or reuse) the device login.
  Future<Map<String, Object?>> odLogin(String id) async =>
      _asMap(await sendJson('POST', '${_acct(id)}/od-login'));

  Future<Map<String, Object?>> odLoginStatus(String id) async =>
      _asMap(await getJson('${_acct(id)}/od-login'));

  Future<void> odLoginCancel(String id) =>
      sendJson('DELETE', '${_acct(id)}/od-login');

  // ---- groups and routing ----------------------------------------------------

  /// Creates ([id] null) or replaces a provider group.
  Future<void> saveGroup({
    String? id,
    required String name,
    required List<String> accounts,
    required List<String> models,
    bool enabled = true,
    bool paused = false,
  }) => sendJson(id == null ? 'POST' : 'PUT', '/api/groups', {
    'id': ?id,
    'name': name,
    'accounts': accounts,
    'models': models,
    'enabled': enabled,
    'paused': paused,
  });

  Future<void> deleteGroup(String id) =>
      sendJson('DELETE', '/api/groups/${Uri.encodeComponent(id)}');

  /// Who serves [model] now, and why (nothing is sent to a provider).
  Future<GpPreview> routingPreview(String model) async => GpPreview.fromJson(
    await getJson(
      '/api/routing/preview?model=${Uri.encodeQueryComponent(model)}',
    ),
  );

  /// Every model with prices, limits and the account that is next.
  Future<GpCatalog> models() async =>
      GpCatalog.fromJson(await getJson('/api/models'));

  /// Keeps [model] on top of the list, or no longer.
  Future<void> pinModel(String model, {required bool pinned}) =>
      sendJson('PUT', '/api/models/pin', {'model': model, 'pinned': pinned});

  /// Replaces ALL routing rules and the preferred account ('' = auto).
  Future<void> setRouting({
    required List<Map<String, Object?>> rules,
    required String preferred,
  }) =>
      sendJson('PUT', '/api/routing', {'rules': rules, 'preferred': preferred});

  /// Re-reads every provider's model catalog.
  Future<Map<String, Object?>> refreshModels() async => _asMap(
    await sendJson('POST', '/api/actions/refresh-models', null, false, _slow),
  );

  // ---- users and device tokens -------------------------------------------------

  /// Creates an API user; returns its proxy token (shown once).
  Future<String> createUser({
    required String name,
    double monthlyBudget = 0,
  }) async {
    final json = _asMap(
      await sendJson('POST', '/api/users', {
        'name': name,
        if (monthlyBudget > 0) 'monthlyBudget': monthlyBudget,
      }),
    );
    return json['token'] is String ? json['token'] as String : '';
  }

  String _user(String id) => '/api/users/${Uri.encodeComponent(id)}';

  /// enabled, monthlyBudget, rpm, tpm, allowedModels, deniedModels.
  Future<void> updateUser(String id, Map<String, Object?> patch) =>
      sendJson('PATCH', _user(id), patch);

  Future<String> regenerateUserToken(String id) async {
    final json = _asMap(
      await sendJson('POST', '${_user(id)}/regenerate-token'),
    );
    return json['token'] is String ? json['token'] as String : '';
  }

  Future<void> deleteUser(String id) => sendJson('DELETE', _user(id));

  Future<List<GpDeviceTokenInfo>> deviceTokens() async {
    final json = await getJson('/api/tokens');
    return [
      if (json is List)
        for (final t in json) GpDeviceTokenInfo.fromJson(t),
    ];
  }

  // ---- settings, sessions, cache guard ------------------------------------------

  Future<Map<String, Object?>> settings() async =>
      _asMap(await getJson('/api/settings'));

  /// Saves ONLY the given keys (null resets a key to its default). The
  /// answer includes `restartRequired`.
  Future<Map<String, Object?>> saveSettings(Map<String, Object?> patch) async =>
      _asMap(await sendJson('PUT', '/api/settings', patch));

  Future<void> setSessionDefaults({required bool pauseNewSessions}) => sendJson(
    'PUT',
    '/api/sessions/defaults',
    {'pauseNewSessions': pauseNewSessions},
  );

  /// The session's own pause hours (UTC windows); null = the defaults.
  Future<void> setSessionPauseWindows(
    String id,
    List<Map<String, Object?>>? windows,
  ) => sendJson('PUT', '/api/sessions/${Uri.encodeComponent(id)}', {
    'pauseWindows': windows,
  });

  Future<void> unblockCacheSession(String id) => sendJson(
    'POST',
    '/api/cache-guard/sessions/${Uri.encodeComponent(id)}/unblock',
  );

  /// Tool-result aging: dry run, or the real purge with [confirm].
  Future<Map<String, Object?>> agingPurge({bool confirm = false}) async =>
      _asMap(
        await sendJson(
          'POST',
          '/api/actions/aging/purge${confirm ? '?yes=1' : ''}',
        ),
      );

  // ---- request log, logs, export / import ----------------------------------------

  Future<List<GpRequest>> requests({int n = 200}) async {
    final json = _asMap(await getJson('/api/requests?n=$n'));
    final list = json['requests'] is List ? json['requests'] as List : const [];
    return [for (final r in list) GpRequest.fromJson(r)];
  }

  String _req(String id) => '/api/requests/${Uri.encodeComponent(id)}';

  /// The captured request body as it was sent (JSON, up to many MB).
  Future<String> requestBody(String id) async {
    final text = await sendJson('GET', '${_req(id)}/body', null, true, _slow);
    return text is String ? text : '';
  }

  Future<GpCapturedResponse> requestResponse(String id) async =>
      GpCapturedResponse.fromJson(
        await sendJson('GET', '${_req(id)}/response', null, false, _slow),
      );

  Future<Map<String, Object?>> replay(String id) async =>
      _asMap(await sendJson('POST', '${_req(id)}/replay', null, false, _slow));

  /// What GoProxy reported since it started, the newest first (at most 50).
  Future<List<GpNotification>> notifications() async {
    final json = _asMap(await getJson('/api/events/history'));
    return [
      if (json['events'] is List)
        for (final e in json['events'] as List) GpNotification.fromJson(e),
    ];
  }

  /// The newest daemon log lines, oldest first (web login).
  Future<List<String>> logs({int n = 500}) async {
    final json = _asMap(await getJson('/api/logs?n=$n'));
    return [
      if (json['lines'] is List)
        for (final l in json['lines'] as List)
          if (l is String) l,
    ];
  }

  Future<String> exportConfig() => getText('/api/export/config?keys=0');

  /// With the raw keys (web login).
  Future<String> exportConfigWithKeys({String? password}) async {
    await _confirmPassword(password);
    return getText('/api/export/config?keys=1');
  }

  Future<String> exportRequests() => getText('/api/export/requests?n=0');

  Future<String> exportStats() => getText('/api/export/stats.json');

  /// REPLACES accounts, users and the admin login (web login).
  Future<Map<String, Object?>> importConfig(String json) async {
    final Object? decoded;
    try {
      decoded = jsonDecode(json);
    } on FormatException {
      throw const GoProxyException(400, 'That is not a GoProxy config file');
    }
    return _asMap(
      await sendJson('POST', '/api/import/config', decoded, false, _slow),
    );
  }

  // ---- opencode sign-ins (web login) -------------------------------------------------

  Future<({String server, String command})> opencodeConnect() async {
    final json = _asMap(await getJson('/api/opencode/connect'));
    return (
      server: json['server'] is String ? json['server'] as String : '',
      command: json['command'] is String ? json['command'] as String : '',
    );
  }

  Future<GpSignins> signins() async =>
      GpSignins.fromJson(await getJson('/api/opencode/signins'));

  /// Approves for an existing user, or creates [newUserName].
  Future<void> approveSignin(
    String userCode, {
    String? userId,
    String? newUserName,
  }) => sendJson('POST', '/api/opencode/signins/approve', {
    'userCode': userCode,
    'userID': ?userId,
    'newUserName': ?newUserName,
  });

  Future<void> denySignin(String userCode) =>
      sendJson('POST', '/api/opencode/signins/deny', {'userCode': userCode});

  // ---- MCP for Remote PCs (web login + password re-check) ---------------------------

  Future<GpMcp> mcp() async => GpMcp.fromJson(await getJson('/api/mcp'));

  Future<GpMcp> setMcp({required bool enabled, String? password}) async =>
      GpMcp.fromJson(
        await sendJson('PUT', '/api/mcp', {
          'enabled': enabled,
          'password': ?password,
        }),
      );

  /// Creates a key for [machines]; returns the key (shown once).
  Future<String> createMcpKey({
    required String name,
    required List<String> machines,
    bool allMachines = false,
    String? password,
  }) async {
    final json = _asMap(
      await sendJson('POST', '/api/mcp/keys', {
        'name': name,
        'machines': machines,
        if (allMachines) 'allMachines': true,
        'password': ?password,
      }),
    );
    return json['key'] is String ? json['key'] as String : '';
  }

  Future<void> updateMcpKey(
    String id, {
    String? name,
    List<String>? machines,
    bool? allMachines,
    String? password,
  }) => sendJson('PATCH', '/api/mcp/keys/${Uri.encodeComponent(id)}', {
    'name': ?name,
    'machines': ?machines,
    'allMachines': ?allMachines,
    'password': ?password,
  });

  Future<void> deleteMcpKey(String id) =>
      sendJson('DELETE', '/api/mcp/keys/${Uri.encodeComponent(id)}');

  // ---- proxy listener (this client's adminUrl = the proxy URL) -------------

  /// Model ids of `GET /v1/models` (token: an API user's token).
  Future<List<String>> proxyModels() async {
    final json = await getJson('/v1/models');
    final data = json is Map && json['data'] is List
        ? json['data'] as List
        : const [];
    return [
      for (final m in data)
        if (m is Map && m['id'] is String) m['id'] as String,
    ];
  }

  /// One request; returns the decoded JSON body (null when empty).
  Future<Object?> sendJson(
    String method,
    String path, [
    Object? body,
    bool raw = false,
    Duration? timeoutOverride,
  ]) async {
    final timeout = timeoutOverride ?? this.timeout;
    final base = Uri.parse(adminUrl);
    final uri = base.resolve(path);
    final client = HttpClient()..connectionTimeout = this.timeout;
    client.badCertificateCallback = (_, host, _) =>
        allowUntrustedCertificate(host: host, configuredHost: base.host);
    try {
      final request = await client.openUrl(method, uri).timeout(timeout);
      request.headers.set(HttpHeaders.acceptHeader, 'application/json');
      if (token.isNotEmpty) {
        request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
      }
      if (body != null) {
        request.headers.contentType = ContentType.json;
        request.add(utf8.encode(jsonEncode(body)));
      }
      final response = await request.close().timeout(timeout);
      final text = await response
          .transform(utf8.decoder)
          .join()
          .timeout(timeout);
      final status = response.statusCode;
      if (status < 200 || status >= 300) {
        throw GoProxyException(status, _scrub(_errorText(text, status)));
      }
      if (raw) return text;
      if (text.trim().isEmpty) return null;
      try {
        return jsonDecode(text);
      } on FormatException {
        throw GoProxyException(status, 'not a GoProxy answer');
      }
    } on GoProxyException {
      rethrow;
    } on TimeoutException {
      throw GoProxyException(0, 'GoProxy at ${base.host} did not answer');
    } on HandshakeException {
      throw GoProxyException(0, 'TLS failed for ${base.host}');
    } on SocketException catch (e) {
      throw GoProxyException(
        0,
        'Cannot reach GoProxy at ${base.host}:${base.port} '
        '(${e.osError?.message ?? e.message})',
      );
    } on HttpException catch (e) {
      throw GoProxyException(0, 'Connection to GoProxy failed: ${e.message}');
    } finally {
      client.close(force: true);
    }
  }

  /// `{"error": "…"}` or `{"error": {"message": "…"}}`, else the raw text.
  static String _errorText(String text, int status) {
    try {
      final json = jsonDecode(text);
      if (json is Map) {
        final error = json['error'];
        if (error is String) return error;
        if (error is Map && error['message'] is String) {
          return error['message'] as String;
        }
      }
    } on FormatException {
      // fall through
    }
    final trimmed = text.trim();
    if (trimmed.isEmpty) return 'HTTP $status';
    return trimmed.length > 200 ? '${trimmed.substring(0, 200)}…' : trimmed;
  }

  /// Never let our own token travel into an error message.
  String _scrub(String message) =>
      token.isEmpty ? message : message.replaceAll(token, '•••');
}
