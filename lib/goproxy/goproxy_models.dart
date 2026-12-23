/// Parsed GoProxy admin-API answers (go-proxy `core/internal/admin`,
/// shapes verified against the Go structs). Every parser is defensive:
/// missing fields and nulls become empty values, never exceptions.
library;

import 'dart:convert';
import 'dart:io' show InternetAddress;

part 'goproxy_catalog.dart';
part 'goproxy_routing.dart';

/// 1234, 12.3k, 4.5M.
String fmtCount(num n) {
  if (n >= 1000000) return '${(n / 1000000).toStringAsFixed(1)}M';
  if (n >= 10000) return '${(n / 1000).toStringAsFixed(1)}k';
  return n.round().toString();
}

String fmtUsd(double v) => '\$${v.toStringAsFixed(2)}';

Map<String, Object?> _map(Object? v) =>
    v is Map ? v.cast<String, Object?>() : const {};

List<Object?> _list(Object? v) => v is List ? v : const [];

String _str(Object? v) => v is String ? v : '';

List<String> _strings(Object? v) => [
  for (final x in _list(v))
    if (x is String) x,
];

int _int(Object? v) => v is num ? v.toInt() : 0;

double _num(Object? v) => v is num ? v.toDouble() : 0;

double? _numOrNull(Object? v) => v is num ? v.toDouble() : null;

bool _bool(Object? v) => v == true;

/// GoProxy writes unset `time.Time` fields as year 1 — that is "none".
DateTime? _time(Object? v) {
  if (v is! String || v.isEmpty) return null;
  final t = DateTime.tryParse(v);
  if (t == null || t.year <= 1) return null;
  return t.toUtc();
}

String gpProviderLabel(String provider) => switch (provider) {
  'commandcode' => 'Command Code',
  'open-design' => 'Open-Design',
  _ => 'OpenCode Go',
};

// ---- health ---------------------------------------------------------------

enum GpHealthLevel { none, green, amber, red }

/// The last 5 minutes (all accounts, or one account).
class GpHealth {
  const GpHealth({
    required this.level,
    required this.requests,
    required this.failed,
    required this.speedTps,
    required this.firstTokenMs,
  });

  factory GpHealth.fromJson(Object? json) {
    final m = _map(json);
    return GpHealth(
      level: switch (m['level']) {
        'green' => GpHealthLevel.green,
        'amber' => GpHealthLevel.amber,
        'red' => GpHealthLevel.red,
        _ => GpHealthLevel.none,
      },
      requests: _int(m['requests']),
      failed: _int(m['failed']),
      speedTps: _int(m['speedTps']),
      firstTokenMs: _int(m['firstTokenMs']),
    );
  }

  final GpHealthLevel level;
  final int requests;
  final int failed;

  /// Output tokens per second (0 = not measured).
  final int speedTps;

  /// Average time to first token (0 = not measured).
  final int firstTokenMs;
}

// ---- state / accounts -----------------------------------------------------

/// One quota window of an account.
class GpQuotaWindow {
  const GpQuotaWindow({
    required this.label,
    required this.percent,
    required this.limited,
    this.resetsAt,
    this.unit = '',
    this.used = 0,
    this.limit = 0,
    this.known = true,
    this.fullAt,
    this.goproxyCredits = 0,
    this.goproxyListUsd = 0,
  });

  final String label;
  final double percent;
  final bool limited;
  final DateTime? resetsAt;

  /// usd | credits | percent, for [used] and [limit].
  final String unit;
  final double used;
  final double limit;

  /// False: no reading yet ([percent] says nothing).
  final bool known;

  /// When it reaches 100 % at the present pace.
  final DateTime? fullAt;

  /// Open-Design: what GoProxy itself sent in the window, in plan credits
  /// and at list price.
  final double goproxyCredits;
  final double goproxyListUsd;

  /// "$3.00 of $12.00", "1.6M of 4.0M credits", '' when only the percent
  /// is known.
  String get amount => !known || limit <= 0
      ? ''
      : switch (unit) {
          'credits' => '${fmtCount(used)} of ${fmtCount(limit)} credits',
          'usd' => '${fmtUsd(used)} of ${fmtUsd(limit)}',
          _ => '',
        };
}

class GpAccount {
  const GpAccount({
    required this.id,
    required this.name,
    required this.provider,
    required this.enabled,
    required this.state,
    required this.invalid,
    required this.windows,
    required this.health,
    this.cooldownUntil,
    this.cooldownReason = '',
    this.keyMasked = '',
    this.noApiAccess = false,
    this.quotaAdvisory = false,
    this.vpnEnabled = false,
    this.tracked5h,
    this.tracked7d,
    this.control = const {},
  });

  factory GpAccount.fromJson(Object? json) {
    final m = _map(json);
    final quota = _map(m['quota']);
    const labels = {'rolling': '5h', 'weekly': 'Week', 'monthly': 'Month'};
    final windows = <GpQuotaWindow>[
      if (m['windows'] is List)
        for (final w in _list(m['windows']))
          GpQuotaWindow(
            label: labels[_map(w)['name']] ?? _str(_map(w)['label']),
            percent: _num(_map(w)['percent']).clamp(0, 100).toDouble(),
            limited: _map(w)['status'] == 'rate-limited',
            resetsAt: _time(_map(w)['resetsAt']),
            unit: _str(_map(w)['unit']),
            used: _num(_map(w)['used']),
            limit: _num(_map(w)['limit']),
            known: _bool(_map(w)['known']),
            fullAt: _time(_map(w)['fullAt']),
            goproxyCredits: _num(_map(w)['goproxyCredits']),
            goproxyListUsd: _num(_map(w)['goproxyListUsd']),
          )
      else // GoProxy 1.0 sends only the raw reading.
        for (final e in labels.entries)
          if (quota[e.key] is Map)
            () {
              final q = _map(quota[e.key]);
              final percent = _num(q['percent']).clamp(0, 100).toDouble();
              final limit = _num(q['allowance']);
              return GpQuotaWindow(
                label: e.value,
                percent: percent,
                limited: q['status'] == 'rate-limited',
                resetsAt: _time(q['resetsAt']),
                unit: 'usd',
                used: limit * percent / 100,
                limit: limit,
              );
            }(),
    ];
    final provider = _str(m['provider']);
    return GpAccount(
      id: _str(m['id']),
      name: _str(m['name']),
      provider: provider.isEmpty ? 'opencode' : provider,
      enabled: _bool(m['enabled']),
      state: _str(m['state']).isEmpty ? 'unknown' : _str(m['state']),
      invalid: _bool(m['invalid']),
      windows: windows,
      health: GpHealth.fromJson(m['health5m']),
      cooldownUntil: _time(m['cooldownUntil']),
      cooldownReason: _str(m['cooldownReason']),
      keyMasked: _str(m['keyMasked']),
      noApiAccess: _bool(m['noApiAccess']),
      quotaAdvisory: _bool(m['quotaAdvisory']),
      vpnEnabled: _bool(_map(m['vpn'])['enabled']),
      tracked5h: _tracked(_map(m['localUsage'])['window5h']),
      tracked7d: _tracked(_map(m['localUsage'])['window7d']),
      control: _map(quota['control']),
    );
  }

  static ({int requests, int tokens})? _tracked(Object? json) {
    if (json is! Map) return null;
    final m = _map(json);
    return (requests: _int(m['requests']), tokens: _int(m['totalTokens']));
  }

  final String id;
  final String name;

  /// opencode | commandcode | open-design.
  final String provider;
  final bool enabled;

  /// unknown | ok | near-limit | rate-limited.
  final String state;
  final bool invalid;
  final List<GpQuotaWindow> windows;
  final GpHealth health;
  final DateTime? cooldownUntil;
  final String cooldownReason;
  final String keyMasked;

  /// The key works, but not for the API (Go plan without API access).
  final bool noApiAccess;

  /// Open-Design: the control plane's limits are advisory.
  final bool quotaAdvisory;
  final bool vpnEnabled;

  /// Open-Design: GoProxy's own count (until a control reading exists).
  final ({int requests, int tokens})? tracked5h;
  final ({int requests, int tokens})? tracked7d;

  /// Open-Design control plane: tier, balanceUsd, windows, note …
  final Map<String, Object?> control;

  String get providerLabel => gpProviderLabel(provider);

  /// Benched right now (cooldown in the future).
  bool get benched => cooldownUntil?.isAfter(DateTime.now().toUtc()) ?? false;

  /// Percent used of the 5-hour window (Open-Design: its plan's 5-hour
  /// window); null without a reading.
  double? get usage5h => _usage(18000, '5h');

  /// Percent used of the 7-day window (OpenCode Go / Command Code: the
  /// weekly window; Open-Design: its plan's 7-day window).
  double? get usage7d => _usage(604800, 'Week');

  double? _usage(int seconds, String label) {
    for (final w in _list(control['windows'])) {
      final m = _map(w);
      if (_int(m['durationSeconds']) == seconds) {
        return _numOrNull(m['percent']);
      }
    }
    return windows
        .where((w) => w.label == label && w.known)
        .firstOrNull
        ?.percent;
  }

  /// Out of quota or benched right now.
  bool get limited =>
      state == 'rate-limited' ||
      invalid ||
      (cooldownUntil?.isAfter(DateTime.now().toUtc()) ?? false);
}

class GpState {
  const GpState({
    required this.version,
    required this.warnings,
    required this.paused,
    required this.health,
    required this.accounts,
    required this.sessionsActive,
    required this.sessionsWaiting,
    this.machineCheckSec = 60,
    this.raw = const {},
    this.settings = const {},
    this.rules = const [],
    this.order = const [],
    this.preferred = '',
    this.next,
    this.groups = const [],
    this.requests = const [],
    this.cacheBlocked = const [],
    this.cacheGuardEnabled = false,
    this.sessionsBlocked = 0,
    this.sessionsPausedSwitch = 0,
    this.peakActive = false,
    this.peakWindowEnd,
    this.peakNextStart,
    this.vpn = const {},
    this.users = const [],
    this.models = const [],
    this.modelProtocols = const {},
  });

  factory GpState.fromJson(Object? json) {
    final m = _map(json);
    final sessions = _map(m['sessions']);
    final routing = _map(m['routing']);
    final peak = _map(sessions['peak']);
    final rules =
        [
          for (final r in _list(routing['rules']))
            GpRule(
              model: _str(_map(r)['model']),
              chain: _strings(_map(r)['chain']),
              useOthers: _bool(_map(r)['useOthers']),
            ),
        ]..sort((a, b) {
          if (a.model == '*') return -1;
          if (b.model == '*') return 1;
          return a.model.compareTo(b.model);
        });
    return GpState(
      raw: m,
      settings: _map(m['settings']),
      rules: rules,
      order: [
        for (final o in _list(routing['order']))
          if (o is String) o,
      ],
      preferred: _str(routing['preferred']),
      next: GpNext.fromJson(routing['next']),
      groups: [for (final g in _list(m['groups'])) GpGroup.fromJson(g)],
      requests: [for (final r in _list(m['requests'])) GpRequest.fromJson(r)],
      cacheGuardEnabled: _bool(_map(m['cacheGuard'])['enabled']),
      cacheBlocked: [
        for (final b in _list(_map(m['cacheGuard'])['blocked']))
          GpBlockedSession.fromJson(b),
      ],
      sessionsBlocked: _int(sessions['blocked']),
      sessionsPausedSwitch: _int(sessions['pausedSwitch']),
      peakActive: _bool(peak['active']),
      peakWindowEnd: _time(peak['windowEnd']),
      peakNextStart: _time(peak['nextStart']),
      vpn: {
        for (final e in _map(m['vpn']).entries) e.key: GpVpn.fromJson(e.value),
      },
      users: [for (final u in _list(m['users'])) GpUser.fromJson(u)],
      models: [
        for (final x in _list(m['models']))
          if (x is String) x,
      ],
      modelProtocols: {
        for (final e in _map(m['modelProtocols']).entries)
          if (e.value is String) e.key: e.value as String,
      },
      version: _str(m['version']),
      warnings: [
        for (final w in _list(m['warnings']))
          if (w is String) w,
      ],
      paused: _bool(_map(m['routing'])['paused']),
      health: GpHealth.fromJson(m['health5m']),
      accounts: [for (final a in _list(m['accounts'])) GpAccount.fromJson(a)],
      sessionsActive: _int(sessions['active']),
      sessionsWaiting: _int(sessions['waiting']),
      machineCheckSec: _map(m['settings'])['machineCheckSec'] is num
          ? _int(_map(m['settings'])['machineCheckSec'])
          : 60,
    );
  }

  final String version;
  final List<String> warnings;

  /// Routing paused: requests fail fast.
  final bool paused;
  final GpHealth health;
  final List<GpAccount> accounts;
  final int sessionsActive;
  final int sessionsWaiting;

  /// Remote-PC auto-check interval (0 = off).
  final int machineCheckSec;

  /// The whole snapshot (catalog pages read their parts from it).
  final Map<String, Object?> raw;

  /// Resolved settings (`state.settings`).
  final Map<String, Object?> settings;

  /// Routing rules, the default rule `*` first, then by model.
  final List<GpRule> rules;

  /// The account routing order.
  final List<String> order;

  /// Preferred account id ('' = automatic).
  final String preferred;

  /// Who GoProxy would use next (null: an older GoProxy does not say).
  final GpNext? next;
  final List<GpGroup> groups;

  /// Newest first, at most 50.
  final List<GpRequest> requests;
  final bool cacheGuardEnabled;
  final List<GpBlockedSession> cacheBlocked;
  final int sessionsBlocked;
  final int sessionsPausedSwitch;
  final bool peakActive;
  final DateTime? peakWindowEnd;
  final DateTime? peakNextStart;

  /// Per-account VPN status.
  final Map<String, GpVpn> vpn;
  final List<GpUser> users;

  /// OpenCode model ids.
  final List<String> models;
  final Map<String, String> modelProtocols;

  int get proxyPort =>
      settings['proxyPort'] is num ? _int(settings['proxyPort']) : 4880;

  bool get proxyTokenSet => _bool(settings['proxyTokenSet']);

  bool get globalVpn => _bool(_map(settings['globalVpn'])['enabled']);

  /// The account GoProxy uses right now: the one it names itself, or the
  /// newest request's while that depends on the model. GoProxy 1.0 does not
  /// say: then the preferred account if free, else the first free one in
  /// routing order (one near its limit only when nothing better is free).
  /// Null while paused or when no account can serve.
  GpAccount? get activeAccount {
    if (paused) return null;
    if (next?.dependsOnModel ?? groups.any((g) => g.enabled && !g.paused)) {
      final id = requests.firstOrNull?.accountId ?? '';
      return accounts.where((a) => a.id == id).firstOrNull;
    }
    if (next != null) {
      return accounts.where((a) => a.id == next!.accountId).firstOrNull;
    }
    final byId = {for (final a in accounts) a.id: a};
    final chain = <GpAccount>[];
    void push(String id) {
      final a = byId[id];
      if (a != null && !chain.contains(a)) chain.add(a);
    }

    if (preferred.isNotEmpty) push(preferred);
    order.forEach(push);
    accounts.map((a) => a.id).forEach(push);
    bool off(GpAccount a) =>
        !a.enabled ||
        a.invalid ||
        a.noApiAccess ||
        a.benched ||
        a.state == 'rate-limited';
    return chain
            .where((a) => !off(a) && (a.state == 'ok' || a.state == 'unknown'))
            .firstOrNull ??
        chain.where((a) => !off(a)).firstOrNull;
  }

  /// The account whose usage the drawer shows: the active one, else (all
  /// out of quota) the one GoProxy used last, else the first enabled one
  /// in routing order.
  GpAccount? get shownAccount {
    final active = activeAccount;
    if (active != null) return active;
    final last = requests.firstOrNull?.accountId ?? '';
    final used = accounts.where((a) => a.id == last).firstOrNull;
    if (used != null) return used;
    for (final id in [...order, ...accounts.map((a) => a.id)]) {
      final a = accounts.where((x) => x.id == id).firstOrNull;
      if (a != null && a.enabled) return a;
    }
    return null;
  }

  /// All accounts in the user's order.
  List<GpAccount> get accountsInOrder {
    int at(GpAccount a) {
      final i = order.indexOf(a.id);
      return i < 0 ? order.length : i;
    }

    // Dart's sort is not stable: ties keep GoProxy's order.
    final list = accounts.indexed.toList()
      ..sort((x, y) {
        final d = at(x.$2) - at(y.$2);
        return d != 0 ? d : x.$1 - y.$1;
      });
    return [for (final (_, a) in list) a];
  }

  GpGroup? groupOf(String accountId) =>
      groups.where((g) => g.accounts.contains(accountId)).firstOrNull;

  String accountName(String id) =>
      accounts.where((a) => a.id == id).firstOrNull?.name ?? id;

  int get enabledAccounts => accounts.where((a) => a.enabled).length;

  /// Every enabled account is out of quota or benched.
  bool get allLimited {
    final enabled = accounts.where((a) => a.enabled).toList();
    return enabled.isNotEmpty && enabled.every((a) => a.limited);
  }
}

// ---- stats ----------------------------------------------------------------

/// cache read ÷ input, in percent (null without input).
double? _cachePct(int cacheRead, int tokensIn) =>
    tokensIn <= 0 ? null : cacheRead * 100 / tokensIn;

class GpModelStats {
  const GpModelStats({
    required this.model,
    required this.requests,
    required this.tokens,
    required this.costUsd,
    this.provider = '',
    this.tokensIn = 0,
    this.cacheRead = 0,
    this.errors = 0,
    this.tps = 0,
    this.speedSamples = 0,
    this.firstTokenMs = 0,
  });

  factory GpModelStats.fromJson(String key, Object? json) {
    final m = _map(json);
    return GpModelStats(
      model: _str(m['model']).isEmpty ? key : _str(m['model']),
      provider: _str(m['provider']),
      requests: _int(m['requests']),
      tokens: _int(m['tokens']),
      tokensIn: _int(m['tokensIn']),
      cacheRead: _int(m['cacheReadTokens']),
      errors: _int(m['errorRequests']),
      costUsd: _num(m['estimatedCost']),
      tps: _num(m['tps']),
      speedSamples: _int(m['speedSamples']),
      firstTokenMs: _int(m['firstTokenMs']),
    );
  }

  final String model;
  final String provider;
  final int requests;
  final int tokens;
  final int tokensIn;
  final int cacheRead;
  final int errors;
  final double costUsd;
  final double tps;
  final int speedSamples;
  final int firstTokenMs;

  double? get cacheHitPercent => _cachePct(cacheRead, tokensIn);
}

class GpUserStats {
  const GpUserStats({
    required this.id,
    required this.name,
    required this.requests,
    required this.tokens,
    required this.errors,
    required this.costUsd,
    this.tokensIn = 0,
    this.cacheRead = 0,
    this.tps = 0,
    this.speedSamples = 0,
    this.monthlyBudget = 0,
  });

  final String id;
  final String name;
  final int requests;
  final int tokens;
  final int errors;
  final double costUsd;
  final int tokensIn;
  final int cacheRead;
  final double tps;
  final int speedSamples;

  /// USD per month (0 = none).
  final double monthlyBudget;

  double? get cacheHitPercent => _cachePct(cacheRead, tokensIn);
}

class GpSessionStats {
  const GpSessionStats({
    required this.id,
    required this.name,
    required this.model,
    required this.requests,
    required this.tokens,
    required this.costUsd,
    required this.subagents,
    this.tokensIn = 0,
    this.cacheRead = 0,
    this.errors = 0,
    this.tps = 0,
    this.speedSamples = 0,
    this.firstTokenMs = 0,
    this.firstSeen,
    this.lastSeen,
  });

  final String id;
  final String name;
  final String model;
  final int requests;
  final int tokens;
  final double costUsd;
  final int subagents;
  final int tokensIn;
  final int cacheRead;
  final int errors;
  final double tps;
  final int speedSamples;
  final int firstTokenMs;
  final DateTime? firstSeen;
  final DateTime? lastSeen;

  double? get cacheHitPercent => _cachePct(cacheRead, tokensIn);
}

/// Totals for one window (`GET /api/stats`).
class GpStats {
  const GpStats({
    required this.requests,
    required this.tokens,
    required this.tokensIn,
    required this.tokensOut,
    required this.errors,
    required this.avgLatencyMs,
    required this.costUsd,
    required this.speedTps,
    required this.firstTokenMs,
    required this.models,
    this.cacheHitRate,
    this.users = const [],
    this.sessions = const [],
    this.userList = const [],
    this.freshInput = 0,
    this.cacheRead = 0,
    this.cacheWrite = 0,
    this.speedSamples = 0,
    this.oldestRecord,
    this.errorsClearedAt,
  });

  factory GpStats.fromJson(Object? json) {
    final root = _map(json);
    final s = _map(root['stats']);
    return GpStats(
      requests: _int(s['totalRequests']),
      tokens: _int(s['totalTokens']),
      tokensIn: _int(s['totalTokensIn']),
      tokensOut: _int(s['totalTokensOut']),
      freshInput: _int(s['freshInputTokens']),
      cacheRead: _int(s['cacheReadTokens']),
      cacheWrite: _int(s['cacheWriteTokens']),
      errors: _int(s['errorRequests']),
      avgLatencyMs: _num(s['avgLatencyMs']),
      costUsd: _num(s['estimatedCost']),
      speedTps: _num(s['speedTps']),
      speedSamples: s.containsKey('speedSamples')
          ? _int(s['speedSamples'])
          : (_num(s['speedTps']) > 0 ? 1 : 0),
      firstTokenMs: _int(s['firstTokenMs']),
      cacheHitRate: _numOrNull(s['cacheHitRate']),
      oldestRecord: _time(s['oldestRecord']),
      errorsClearedAt: _time(root['errorsClearedAt']),
      userList: [
        for (final u in _list(s['users']))
          (id: _str(_map(u)['userId']), name: _str(_map(u)['userName'])),
      ],
      models: [
        for (final e in _map(s['perModel']).entries)
          GpModelStats.fromJson(e.key, e.value),
      ]..sort((a, b) => b.tokens.compareTo(a.tokens)),
      users: [
        for (final e in _map(s['perUser']).entries)
          () {
            final u = _map(e.value);
            return GpUserStats(
              id: _str(u['userId']).isEmpty ? e.key : _str(u['userId']),
              name: _str(u['userName']).isEmpty
                  ? (e.key.isEmpty ? 'Admin / proxy token' : e.key)
                  : _str(u['userName']),
              requests: _int(u['requests']),
              tokens: _int(u['tokens']),
              tokensIn: _int(u['tokensIn']),
              cacheRead: _int(u['cacheReadTokens']),
              errors: _int(u['errorRequests']),
              costUsd: _num(u['estimatedCost']),
              tps: _num(u['tps']),
              speedSamples: _int(u['speedSamples']),
              monthlyBudget: _num(u['monthlyBudget']),
            );
          }(),
      ]..sort((a, b) => b.tokens.compareTo(a.tokens)),
      sessions: [
        for (final e in _map(s['perSession']).entries)
          () {
            final v = _map(e.value);
            return GpSessionStats(
              id: e.key,
              name: e.key.isEmpty
                  ? 'Other traffic'
                  : (_str(v['name']).isEmpty ? e.key : _str(v['name'])),
              model: _str(v['model']),
              requests: _int(v['requests']),
              tokens: _int(v['tokens']),
              tokensIn: _int(v['tokensIn']),
              cacheRead: _int(v['cacheReadTokens']),
              errors: _int(v['errorRequests']),
              costUsd: _num(v['estimatedCost']),
              tps: _num(v['tps']),
              speedSamples: _int(v['speedSamples']),
              firstTokenMs: _int(v['firstTokenMs']),
              subagents: _int(v['subagents']),
              firstSeen: _time(v['firstSeen']),
              lastSeen: _time(v['lastSeen']),
            );
          }(),
      ]..sort((a, b) => b.requests.compareTo(a.requests)),
    );
  }

  final int requests;
  final int tokens;
  final int tokensIn;
  final int tokensOut;
  final int freshInput;
  final int cacheRead;
  final int cacheWrite;
  final int errors;
  final double avgLatencyMs;
  final double costUsd;
  final double speedTps;
  final int speedSamples;

  /// Median time to first token (pause hours excluded).
  final int firstTokenMs;

  /// 0..1, null when not measured (GoProxy's own figure).
  final double? cacheHitRate;
  final DateTime? oldestRecord;

  /// Failures before this stop counting ("Clear errors").
  final DateTime? errorsClearedAt;

  /// Users with traffic in the window (for the user filter).
  final List<({String id, String name})> userList;

  /// Per model, most tokens first.
  final List<GpModelStats> models;

  /// Per API user, most tokens first.
  final List<GpUserStats> users;

  /// Per opencode session ('' = other traffic), busiest first.
  final List<GpSessionStats> sessions;

  /// The web UI's cache hit: cache read ÷ input tokens.
  double? get cacheHitPercent => _cachePct(cacheRead, tokensIn);

  bool get speedMeasured => speedSamples > 0;
}

class GpSeriesBucket {
  const GpSeriesBucket({
    required this.freshInput,
    required this.cached,
    required this.output,
    required this.requests,
    required this.errors,
    required this.tps,
    this.time,
  });

  final DateTime? time;
  final int freshInput;
  final int cached;
  final int output;
  final int requests;
  final int errors;
  final double tps;

  int get tokens => freshInput + cached + output;
}

/// `GET /api/stats/series`: one bucket per [bucketSeconds], empty ones 0.
class GpSeries {
  const GpSeries({required this.bucketSeconds, required this.buckets});

  factory GpSeries.fromJson(Object? json) {
    final s = _map(_map(json)['series']);
    return GpSeries(
      bucketSeconds: _int(s['bucketSeconds']),
      buckets: [
        for (final b in _list(s['buckets']))
          GpSeriesBucket(
            time: _time(_map(b)['time']),
            freshInput: _int(_map(b)['freshInput']),
            cached: _int(_map(b)['cached']),
            output: _int(_map(b)['output']),
            requests: _int(_map(b)['requests']),
            errors: _int(_map(b)['errors']),
            tps: _num(_map(b)['tps']),
          ),
      ],
    );
  }

  final int bucketSeconds;
  final List<GpSeriesBucket> buckets;

  int get maxRequests =>
      buckets.fold(0, (m, b) => b.requests > m ? b.requests : m);
}

// ---- provider limits ------------------------------------------------------

class GpLimitWindow {
  const GpLimitWindow({
    required this.label,
    required this.requests,
    required this.errors,
    required this.chargedUsd,
    this.percent,
    this.used,
    this.limit,
    this.unit = '',
    this.resetsAt,
    this.seconds = 0,
    this.start,
    this.sliding = false,
    this.readAt,
    this.freshInput = 0,
    this.cached = 0,
    this.cacheWrite = 0,
    this.output = 0,
    this.listUsd = 0,
    this.unpriced = 0,
    this.goproxyCredits,
  });

  final String label;

  /// The provider's own reading (null = GoProxy has no reading).
  final double? percent;
  final double? used;
  final double? limit;

  /// usd | credits.
  final String unit;
  final DateTime? resetsAt;
  final DateTime? readAt;
  final int seconds;
  final DateTime? start;

  /// A rolling window ("last N hours").
  final bool sliding;

  /// GoProxy's own count in the window.
  final int requests;
  final int errors;
  final double chargedUsd;
  final double listUsd;
  final int unpriced;
  final int freshInput;
  final int cached;
  final int cacheWrite;
  final int output;

  /// Open-Design: GoProxy's credit estimate for the window.
  final double? goproxyCredits;

  int get inputTokens => freshInput + cached + cacheWrite;

  /// Open-Design: (GoProxy credits − provider credits) / provider, in %.
  double? get creditGapPercent {
    final g = goproxyCredits ?? 0, p = used;
    if (p == null || p == 0 || unit != 'credits') return null;
    return (g - p) * 100 / p;
  }
}

class GpLimitAccount {
  const GpLimitAccount({
    required this.id,
    required this.name,
    required this.provider,
    required this.windows,
    this.tier = '',
  });

  final String id;
  final String name;
  final String provider;
  final String tier;
  final List<GpLimitWindow> windows;
}

/// `GET /api/stats/providers`: each account's limit windows.
class GpProviderLimits {
  const GpProviderLimits(this.accounts, {this.userFiltered = false});

  factory GpProviderLimits.fromJson(Object? json) => GpProviderLimits([
    for (final a in _list(_map(json)['accounts']))
      GpLimitAccount(
        id: _str(_map(a)['id']),
        name: _str(_map(a)['name']),
        provider: _str(_map(a)['provider']),
        tier: _str(_map(a)['tier']),
        windows: [
          for (final w in _list(_map(a)['windows']))
            () {
              final wm = _map(w);
              final p = _map(wm['provider']);
              final g = _map(wm['goproxy']);
              return GpLimitWindow(
                label: _str(wm['label']),
                seconds: _int(wm['seconds']),
                start: _time(wm['start']),
                resetsAt: _time(wm['resetsAt']),
                sliding: _bool(wm['sliding']),
                percent: p.isEmpty ? null : _numOrNull(p['percent']),
                used: p.isEmpty ? null : _numOrNull(p['used']),
                limit: p.isEmpty ? null : _numOrNull(p['limit']),
                unit: _str(p['unit']),
                readAt: _time(p['readAt']),
                requests: _int(g['requests']),
                errors: _int(g['errors']),
                chargedUsd: _num(g['charged']),
                listUsd: _num(g['listUsd']),
                unpriced: _int(g['unpriced']),
                freshInput: _int(g['freshInput']),
                cached: _int(g['cached']),
                cacheWrite: _int(g['cacheWrite']),
                output: _int(g['output']),
                goproxyCredits: _numOrNull(wm['goproxyCredits']),
              );
            }(),
        ],
      ),
  ], userFiltered: _bool(_map(json)['userFiltered']));

  final List<GpLimitAccount> accounts;

  /// Provider figures cover the whole account (a user is selected).
  final bool userFiltered;
}

/// One request in a provider window (`/api/stats/providers/requests`).
class GpWindowRequest {
  const GpWindowRequest({
    required this.model,
    required this.status,
    required this.input,
    required this.cached,
    required this.freshInput,
    required this.output,
    required this.listUsd,
    required this.charged,
    required this.priced,
    required this.latencyMs,
    this.time,
    this.session = '',
    this.error = '',
    this.credits = 0,
  });

  factory GpWindowRequest.fromJson(Object? json) {
    final m = _map(json);
    return GpWindowRequest(
      time: _time(m['time']),
      model: _str(m['model']),
      status: _int(m['status']),
      session: _str(m['session']),
      input: _int(m['input']),
      cached: _int(m['cached']),
      freshInput: _int(m['freshInput']),
      output: _int(m['output']),
      listUsd: _num(m['listUsd']),
      charged: _num(m['charged']),
      priced: _bool(m['priced']),
      latencyMs: _int(m['latencyMs']),
      error: _str(m['error']),
      credits: _num(m['credits']),
    );
  }

  final DateTime? time;
  final String model;
  final int status;
  final String session;
  final int input;
  final int cached;
  final int freshInput;
  final int output;
  final double listUsd;
  final double charged;
  final bool priced;
  final int latencyMs;
  final String error;

  /// Open-Design: plan credits (0 = another provider).
  final double credits;
}

// ---- failed requests ------------------------------------------------------

class GpFailedItem {
  const GpFailedItem({
    required this.model,
    required this.account,
    required this.status,
    required this.error,
    this.time,
    this.provider = '',
    this.sessionId = '',
    this.latencyMs = 0,
    this.cleared = false,
  });

  final DateTime? time;
  final String model;
  final String account;
  final String provider;
  final String sessionId;

  /// HTTP status (0 = no answer).
  final int status;
  final String error;

  /// How long it took to fail (0 = an older GoProxy does not say).
  final int latencyMs;

  /// Before the clear mark (listed only with `cleared=1`).
  final bool cleared;
}

/// One entry of `GET /api/events/history`: what GoProxy tells the user.
class GpNotification {
  const GpNotification({
    required this.title,
    required this.message,
    this.severity = 'info',
    this.time,
  });

  factory GpNotification.fromJson(Object? json) {
    final m = _map(json);
    return GpNotification(
      title: _str(m['title']),
      message: _str(m['message']),
      severity: _str(m['severity']),
      time: _time(m['time']),
    );
  }

  final String title;
  final String message;

  /// info, warn or error.
  final String severity;
  final DateTime? time;
}

class GpFailedGroup {
  const GpFailedGroup({
    required this.status,
    required this.error,
    required this.count,
  });

  final int status;
  final String error;
  final int count;
}

/// `GET /api/stats/failed`.
class GpFailed {
  const GpFailed({
    required this.items,
    required this.groups,
    required this.total,
    required this.clearedCount,
    this.errorsClearedAt,
  });

  factory GpFailed.fromJson(Object? json) {
    final m = _map(json);
    return GpFailed(
      items: [
        for (final f in _list(m['failed']))
          GpFailedItem(
            time: _time(_map(f)['time']),
            model: _str(_map(f)['model']),
            account: _str(_map(f)['account']),
            provider: _str(_map(f)['provider']),
            sessionId: _str(_map(f)['sessionId']),
            status: _int(_map(f)['status']),
            error: _str(_map(f)['error']),
            latencyMs: _int(_map(f)['latencyMs']),
            cleared: _bool(_map(f)['cleared']),
          ),
      ],
      groups: [
        for (final g in _list(m['groups']))
          GpFailedGroup(
            status: _int(_map(g)['status']),
            error: _str(_map(g)['error']),
            count: _int(_map(g)['count']),
          ),
      ],
      total: _int(m['total']),
      clearedCount: _int(m['clearedCount']),
      errorsClearedAt: _time(m['errorsClearedAt']),
    );
  }

  /// Newest first.
  final List<GpFailedItem> items;

  /// Top errors by count.
  final List<GpFailedGroup> groups;
  final int total;
  final int clearedCount;
  final DateTime? errorsClearedAt;
}

// ---- sessions -------------------------------------------------------------

class GpSession {
  const GpSession({
    required this.id,
    required this.label,
    required this.model,
    required this.requests,
    required this.paused,
    required this.pauseActive,
    required this.waiting,
    required this.blocked,
    this.lastSeen,
    this.cacheHitPct,
    this.parentId = '',
    this.firstSeen,
    this.firstPrompt = '',
    this.title = '',
    this.name = '',
    this.customHours = false,
    this.pauseWindows = const [],
    this.inputTokens = 0,
    this.outputTokens = 0,
  });

  final String id;

  /// The root session of a subagent ('' = a root session).
  final String parentId;
  final DateTime? firstSeen;
  final String firstPrompt;
  final String title;
  final String name;

  /// Its own pause hours (else the general peak schedule).
  final bool customHours;

  /// Its own UTC windows (raw `{days, from, to}`).
  final List<Object?> pauseWindows;
  final int inputTokens;
  final int outputTokens;

  /// Title, else the first prompt, else the session name.
  final String label;
  final String model;
  final int requests;

  /// Paused during peak hours (the user's switch).
  final bool paused;

  /// Its pause hours are in force right now.
  final bool pauseActive;

  /// A request is waiting because of the pause.
  final bool waiting;

  /// Stopped by the cache guard.
  final bool blocked;
  final DateTime? lastSeen;
  final double? cacheHitPct;
}

/// `GET /api/sessions`.
class GpSessions {
  const GpSessions({
    required this.peakActive,
    required this.items,
    this.pauseNewSessions = false,
    this.peakModels = const [],
    this.peakWindows = const [],
    this.peakWindowEnd,
    this.peakNextStart,
  });

  factory GpSessions.fromJson(Object? json) {
    final m = _map(json);
    final items = [
      for (final s in _list(m['sessions']))
        () {
          final sm = _map(s);
          final title = _str(sm['title']).trim();
          final prompt = _str(sm['firstPrompt']).trim();
          return GpSession(
            id: _str(sm['id']),
            label: title.isNotEmpty
                ? title
                : prompt.isNotEmpty
                ? prompt
                : _str(sm['name']),
            model: _str(sm['model']),
            requests: _int(sm['requests']),
            paused: _bool(sm['pausePeak']),
            pauseActive: _bool(_map(sm['pauseHours'])['active']),
            waiting: _bool(sm['waiting']),
            blocked: _bool(sm['blocked']),
            lastSeen: _time(sm['lastSeen']),
            cacheHitPct: _numOrNull(sm['cacheHitPct']),
            parentId: _str(sm['parentId']),
            firstSeen: _time(sm['firstSeen']),
            firstPrompt: _str(sm['firstPromptFull']).isNotEmpty
                ? _str(sm['firstPromptFull'])
                : prompt,
            title: title,
            name: _str(sm['name']),
            customHours: _bool(_map(sm['pauseHours'])['custom']),
            pauseWindows: _list(_map(sm['pauseHours'])['windows']),
            inputTokens: _int(sm['inputTokens']),
            outputTokens: _int(sm['outputTokens']),
          );
        }(),
    ];
    items.sort(
      (a, b) =>
          (b.lastSeen ?? DateTime(0)).compareTo(a.lastSeen ?? DateTime(0)),
    );
    final peak = _map(m['peak']);
    return GpSessions(
      peakActive: _bool(peak['active']),
      items: items,
      pauseNewSessions: _bool(_map(m['defaults'])['pauseNewSessions']),
      peakModels: [
        for (final x in _list(peak['models']))
          if (x is String) x,
      ],
      peakWindows: _list(peak['windows']),
      peakWindowEnd: _time(peak['windowEnd']),
      peakNextStart: _time(peak['nextStart']),
    );
  }

  /// A peak window is in force now.
  final bool peakActive;

  /// New sessions start paused in peak hours.
  final bool pauseNewSessions;

  /// Models the peak schedule applies to ([] = all).
  final List<String> peakModels;

  /// The general peak schedule (UTC windows).
  final List<Object?> peakWindows;
  final DateTime? peakWindowEnd;
  final DateTime? peakNextStart;

  /// The pause switch only matters for sessions the schedule covers.
  bool coversModel(GpSession s) =>
      s.customHours ||
      s.model.isEmpty ||
      peakModels.isEmpty ||
      peakModels.contains(s.model);

  /// Latest activity first.
  final List<GpSession> items;
}

// ---- remote PCs -----------------------------------------------------------

/// opencode's default web UI port on a Remote PC (machines/actions.go).
const int kOpencodeWebUiPort = 49374;

/// GoProxy's default port for a PC's DSH web UI.
const int kDshWebUiPort = 3080;

/// Whether [host] is the machine itself.
bool isLoopbackHost(String host) =>
    host == 'localhost' ||
    (InternetAddress.tryParse(
          host.replaceAll(RegExp(r'[\[\]]'), ''),
        )?.isLoopback ??
        false);

/// What opencode or DSH on a PC does with GoProxy now.
class GpWork {
  const GpWork({required this.open, this.since, this.ended});

  factory GpWork.fromJson(Map<String, Object?> m) => GpWork(
    open: _int(m['open']),
    since: _time(m['since']),
    ended: _time(m['ended']),
  );

  /// Open requests; the oldest started at [since], the last one [ended].
  final int open;
  final DateTime? since;
  final DateTime? ended;
}

/// A shell GoProxy keeps on a PC, so that a terminal can go on with it.
class GpTerminal {
  const GpTerminal({
    required this.id,
    this.started,
    this.left,
    this.open = false,
  });

  final String id;
  final DateTime? started;

  /// When the last window left it; null while [open].
  final DateTime? left;
  final bool open;
}

class GpMachine {
  const GpMachine({
    required this.id,
    required this.name,
    required this.host,
    required this.confirmed,
    required this.hostKeyChanged,
    required this.online,
    required this.connected,
    required this.webUiHost,
    required this.webUiPort,
    required this.webUiOn,
    this.checked,
    this.error = '',
    this.os = '',
    this.opencodeVersion = '',
    this.opencodeTooOld = false,
    this.port = 22,
    this.user = '',
    this.addedAt,
    this.fingerprint = '',
    this.pendingFingerprint = '',
    this.consoleUserId = '',
    this.webUiLan = false,
    this.headerTimeoutSec = 0,
    this.arch = '',
    this.osVersion = '',
    this.opencodePath = '',
    this.opencodeUntested = false,
    this.lastUsed,
    this.mcpMachines = const [],
    this.mcpAllMachines = false,
    this.dshVersion = '',
    this.dshNode = '',
    this.dshService = '',
    this.dshListen = '',
    this.dshWebOn = false,
    this.dshConnected = false,
    this.dshLastUsed,
    this.dshPort = 0,
    this.dshLocalOnly = false,
    this.dshMcpMachines = const [],
    this.dshMcpAllMachines = false,
    this.dshPrevious = '',
    this.dshSkipVersion = '',
    this.dshStopsAtLogout = false,
    this.dshOverridden = false,
    this.opencodeUpdate = '',
    this.dshUpdate = '',
    this.work = const {},
    this.terminals = const [],
    this.job,
    this.waitingJob,
  });

  factory GpMachine.fromJson(Object? json) {
    final m = _map(json);
    final s = _map(m['status']);
    final port = _int(s['webUIPort']);
    return GpMachine(
      id: _str(m['id']),
      name: _str(m['name']),
      host: _str(m['host']),
      confirmed: _bool(m['confirmed']),
      hostKeyChanged: _bool(_map(m['pendingKey'])['changed']),
      online: _bool(s['online']),
      checked: _time(s['checked']),
      error: _str(s['error']),
      os: _str(s['os']),
      opencodeVersion: _str(s['opencodeVersion']),
      opencodeTooOld: _bool(s['opencodeTooOld']),
      connected: _bool(s['connected']),
      webUiHost: _str(s['webUIHost']),
      webUiPort: port > 0
          ? port
          : (_int(m['webUIPort']) > 0
                ? _int(m['webUIPort'])
                : kOpencodeWebUiPort),
      webUiOn: _bool(s['webUIOn']),
      port: _int(m['port']) > 0 ? _int(m['port']) : 22,
      user: _str(m['user']),
      addedAt: _time(m['addedAt']),
      fingerprint: _str(m['fingerprint']),
      pendingFingerprint: _str(_map(m['pendingKey'])['fingerprint']),
      consoleUserId: _str(m['consoleUserID']),
      webUiLan: _bool(m['webUILAN']),
      headerTimeoutSec: _int(m['headerTimeoutSec']),
      arch: _str(s['arch']),
      osVersion: _str(s['osVersion']),
      opencodePath: _str(s['opencodePath']),
      opencodeUntested: _bool(s['opencodeUntested']),
      lastUsed: _time(s['lastUsed']),
      mcpMachines: [
        for (final x in _list(m['mcpMachines']))
          if (x is String) x,
      ],
      mcpAllMachines: _bool(m['mcpAllMachines']),
      dshVersion: _str(s['dshVersion']),
      dshNode: _str(s['dshNode']),
      dshService: _str(s['dshService']),
      dshListen: _str(s['dshListen']),
      dshWebOn: _bool(s['dshWebOn']),
      dshConnected: _bool(s['dshConnected']),
      dshLastUsed: _time(s['dshLastUsed']),
      dshPort: _int(m['dshPort']),
      dshLocalOnly: _bool(m['dshLocalOnly']),
      dshMcpMachines: [
        for (final x in _list(m['dshMCPMachines']))
          if (x is String) x,
      ],
      dshMcpAllMachines: _bool(m['dshMCPAllMachines']),
      dshPrevious: _str(s['dshPrevious']),
      dshSkipVersion: _str(m['dshSkipVersion']),
      dshStopsAtLogout: _bool(s['dshStopsAtLogout']),
      dshOverridden: _bool(s['dshOverridden']),
      opencodeUpdate: _str(m['opencodeUpdate']),
      dshUpdate: _str(m['dshUpdate']),
      work: {
        for (final e in _map(m['work']).entries)
          if (e.value is Map) e.key: GpWork.fromJson(_map(e.value)),
      },
      terminals: [
        for (final t in _list(m['terminals']).map(_map))
          if (_str(t['id']).isNotEmpty)
            GpTerminal(
              id: _str(t['id']),
              started: _time(t['started']),
              left: _time(t['left']),
              open: _bool(t['open']),
            ),
      ],
      job: _jobRef(m['job']),
      waitingJob: _jobRef(m['waitingJob']),
    );
  }

  static ({String id, String action})? _jobRef(Object? json) {
    final m = _map(json);
    final id = _str(m['id']);
    return id.isEmpty ? null : (id: id, action: _str(m['action']));
  }

  static List<GpMachine> listFromJson(Object? json) => [
    for (final m in _list(_map(json)['machines'])) GpMachine.fromJson(m),
  ];

  final String id;
  final String name;
  final String host;
  final bool confirmed;
  final bool hostKeyChanged;
  final bool online;
  final DateTime? checked;

  /// Last check's error ('' = none).
  final String error;
  final String os;

  /// '' = opencode not installed.
  final String opencodeVersion;
  final bool opencodeTooOld;

  /// The PC's opencode is signed in to GoProxy.
  final bool connected;
  final String webUiHost;
  final int webUiPort;

  /// GoProxy reached the web UI's port at the last check.
  final bool webUiOn;

  final int port;
  final String user;
  final DateTime? addedAt;

  /// The confirmed SSH host key.
  final String fingerprint;

  /// A host key waiting for confirmation (new PC, or a changed key).
  final String pendingFingerprint;

  /// The PC's GoProxy user (its opencode signs in as it).
  final String consoleUserId;

  /// GoProxy last set the web UI to the local network.
  final bool webUiLan;

  /// This PC's wait for the first answer (0 = the general value).
  final int headerTimeoutSec;
  final String arch;
  final String osVersion;
  final String opencodePath;

  /// Not an OpenCode 2.5.x GoProxy was tested with.
  final bool opencodeUntested;
  final DateTime? lastUsed;

  /// Remote PCs this PC's opencode may use through its own MCP key (set by
  /// Setup OpenCode; ids only).
  final List<String> mcpMachines;

  /// That key is for every PC, PCs added later included (a GoProxy with
  /// all-PCs keys sends it only when true).
  final bool mcpAllMachines;

  /// DeepSeek Harness (DSH): GoProxy's copy ('' = not installed) and its
  /// Node.
  final String dshVersion;
  final String dshNode;

  /// DSH's web UI service: 'active', 'inactive', 'failed', '' = none.
  final String dshService;

  /// host:port DSH's web UI listens on ('' = not running).
  final String dshListen;

  /// GoProxy reached DSH's web UI on the LAN at the last check.
  final bool dshWebOn;

  /// The key in the PC's DSH is its GoProxy user's.
  final bool dshConnected;
  final DateTime? dshLastUsed;

  /// DSH web UI settings GoProxy last applied (0 = the default port).
  final int dshPort;
  final bool dshLocalOnly;

  /// Remote PCs DSH on this PC may use through its own MCP key (ids), or
  /// all of them.
  final List<String> dshMcpMachines;
  final bool dshMcpAllMachines;

  /// The other DSH version kept on the PC, and the one it went back from.
  final String dshPrevious;
  final String dshSkipVersion;

  /// DSH's web UI ends when the PC's user logs out.
  final bool dshStopsAtLogout;

  /// DSH's own web settings define a provider named goproxy, so it cannot
  /// use GoProxy's.
  final bool dshOverridden;

  /// Newer versions than the PC has ('' = none known).
  final String opencodeUpdate;
  final String dshUpdate;

  /// `opencode` / `dsh` → what a restart would interrupt now.
  final Map<String, GpWork> work;

  /// The shells GoProxy keeps on this PC.
  final List<GpTerminal> terminals;

  /// The kept terminal used last ('' = none).
  String get lastTerminal => _last(terminals);

  /// The same without those somebody has open.
  String get lastLeftTerminal => _last(terminals.where((t) => !t.open));

  static String _last(Iterable<GpTerminal> terminals) {
    GpTerminal? last;
    DateTime at(GpTerminal t) =>
        t.open ? DateTime(9999) : (t.left ?? t.started ?? DateTime(0));
    for (final t in terminals) {
      if (last == null || !at(t).isBefore(at(last))) last = t;
    }
    return last?.id ?? '';
  }

  /// The action that runs on the PC, and the one that waits for it to be
  /// idle.
  final ({String id, String action})? job;
  final ({String id, String action})? waitingJob;

  /// DSH's web UI port, GoProxy's default when none was set.
  int get dshPortOrDefault => dshPort > 0 ? dshPort : kDshWebUiPort;

  bool get dshInstalled => dshVersion.isNotEmpty;

  /// codeview can open DSH directly: its web UI answers on a LAN address.
  bool get dshOpenable {
    if (!dshWebOn || dshLocalOnly || dshListen.isEmpty) return false;
    final host = Uri.tryParse('http://$dshListen')?.host ?? '';
    return host.isNotEmpty && !isLoopbackHost(host);
  }

  /// DSH's web UI runs, but only GoProxy reaches it (over SSH): it answers
  /// on the PC itself, or a firewall is in the way.
  bool get dshThroughGoProxy =>
      confirmed && online && dshListen.isNotEmpty && !dshOpenable;

  /// codeview can open DSH, one way or the other.
  bool get dshRunning => dshOpenable || dshThroughGoProxy;

  /// `http://<listen>/` of DSH's web UI.
  String get dshUrl => 'http://$dshListen/';

  /// "linux/amd64 · CachyOS".
  String get system => [
    [os, arch].where((p) => p.isNotEmpty).join('/'),
    osVersion,
  ].where((p) => p.isNotEmpty).join(' · ');

  /// `http://host:port` of the PC's opencode web UI (IPv6 bracketed).
  String get webUiUrl {
    final h = host.contains(':') && !host.startsWith('[') ? '[$host]' : host;
    return 'http://$h:$webUiPort';
  }

  /// The reference client's rule (go-proxy web/app.js): confirmed host key,
  /// checked, online, web UI on the LAN (0.0.0.0) and answering.
  bool get webUiOpenable =>
      confirmed &&
      !hostKeyChanged &&
      checked != null &&
      online &&
      webUiHost == '0.0.0.0' &&
      webUiOn;
}

/// One line of a PC's activity log.
class GpActivity {
  const GpActivity({
    required this.action,
    required this.result,
    this.detail = '',
    this.time,
  });

  final DateTime? time;
  final String action;
  final String result;
  final String detail;
}

/// `GET /api/machines/{id}`.
class GpMachineDetail {
  const GpMachineDetail({
    required this.machine,
    required this.activity,
    this.headerTimeoutEffectiveSec = 0,
  });

  factory GpMachineDetail.fromJson(Object? json) {
    final m = _map(json);
    final machine = _map(m['machine']);
    return GpMachineDetail(
      machine: GpMachine.fromJson(machine),
      headerTimeoutEffectiveSec: _int(machine['headerTimeoutEffectiveSec']),
      activity: [
        for (final a in _list(m['activity']))
          GpActivity(
            time: _time(_map(a)['time']),
            action: _str(_map(a)['action']),
            result: _str(_map(a)['result']),
            detail: _str(_map(a)['detail']),
          ),
      ],
    );
  }

  final GpMachine machine;

  /// Newest first.
  final List<GpActivity> activity;

  /// The value opencode on this PC actually uses.
  final int headerTimeoutEffectiveSec;
}

/// A Remote-PC job (setup, install, update, connect, disconnect, web UI,
/// models, header timeout): `GET /api/machines/{id}/jobs/{jobId}`.
class GpJob {
  const GpJob({
    required this.id,
    required this.action,
    required this.done,
    required this.ok,
    required this.lines,
    this.error = '',
    this.waiting = false,
  });

  factory GpJob.fromJson(Object? json) {
    final j = _map(_map(json)['job']);
    return GpJob(
      id: _str(j['id']),
      action: _str(j['action']),
      done: _bool(j['done']),
      ok: _bool(j['ok']),
      error: _str(j['error']),
      waiting: _bool(j['waiting']),
      lines: [
        for (final l in _list(j['lines']))
          if (l is String) l,
      ],
    );
  }

  final String id;
  final String action;
  final bool done;
  final bool ok;
  final String error;

  /// The last 100 output lines (secret-looking lines removed by GoProxy).
  final List<String> lines;

  /// It starts when the PC is idle.
  final bool waiting;
}

/// One PC's answer to "Update everything".
class GpUpdateStart {
  const GpUpdateStart({required this.name, this.jobId = '', this.skipped = ''});

  final String name;
  final String jobId;

  /// Why it was left out ('' = started).
  final String skipped;
}

class GpPcModel {
  const GpPcModel({
    required this.id,
    required this.name,
    required this.on,
    this.context = 0,
  });

  final String id;
  final String name;
  final bool on;
  final int context;
}

/// `GET /api/machines/{id}/models`.
class GpMachineModels {
  const GpMachineModels({
    required this.items,
    required this.defaultModel,
    required this.set,
    required this.suggested,
  });

  factory GpMachineModels.fromJson(Object? json) {
    final m = _map(json);
    return GpMachineModels(
      items: [
        for (final x in _list(m['models']))
          GpPcModel(
            id: _str(_map(x)['id']),
            name: _str(_map(x)['name']).isEmpty
                ? _str(_map(x)['id'])
                : _str(_map(x)['name']),
            on: _bool(_map(x)['on']),
            context: _int(_map(x)['context']),
          ),
      ],
      defaultModel: _str(m['default']),
      set: _bool(m['set']),
      suggested: _str(m['suggested']),
    );
  }

  final List<GpPcModel> items;
  final String defaultModel;

  /// The PC has its own choice (else it follows "Show in opencode").
  final bool set;
  final String suggested;
}

/// An API user (`GET /api/users`).
class GpUser {
  const GpUser({
    required this.id,
    required this.name,
    required this.enabled,
    this.consoleSignins = 0,
    this.monthlyBudget = 0,
    this.rpm = 0,
    this.tpm = 0,
    this.allowedModels = const [],
    this.deniedModels = const [],
    this.createdAt,
    this.lastSeen,
  });

  factory GpUser.fromJson(Object? json) {
    final m = _map(json);
    return GpUser(
      id: _str(m['id']),
      name: _str(m['name']),
      enabled: _bool(m['enabled']),
      consoleSignins: _int(m['consoleSignins']),
      monthlyBudget: _num(m['monthlyBudget']),
      rpm: _int(m['rpm']),
      tpm: _int(m['tpm']),
      allowedModels: [
        for (final x in _list(m['allowedModels']))
          if (x is String) x,
      ],
      deniedModels: [
        for (final x in _list(m['deniedModels']))
          if (x is String) x,
      ],
      createdAt: _time(m['createdAt']),
      lastSeen: _time(m['lastSeen']),
    );
  }

  final String id;
  final String name;
  final bool enabled;

  /// opencode sign-ins holding a token for this user.
  final int consoleSignins;

  /// USD per month (0 = none).
  final double monthlyBudget;
  final int rpm;
  final int tpm;
  final List<String> allowedModels;
  final List<String> deniedModels;
  final DateTime? createdAt;
  final DateTime? lastSeen;
}

/// One request record (`/api/requests`, `state.requests`, SSE request.done).
class GpRequest {
  const GpRequest({
    required this.model,
    required this.status,
    required this.latencyMs,
    this.time,
    this.id = '',
    this.accountId = '',
    this.provider = '',
    this.userName = '',
    this.tokensIn = 0,
    this.tokensOut = 0,
    this.cached = 0,
    this.costUsd = 0,
    this.error = '',
    this.captured = false,
    this.replayId = '',
    this.sessionId = '',
    this.firstTokenMs = 0,
    this.speedTps,
    this.imagesShrunk = 0,
    this.imageBytesSaved = 0,
  });

  factory GpRequest.fromJson(Object? json) {
    final m = _map(json);
    final t = _map(m['tokens']);
    return GpRequest(
      time: _time(m['time']),
      id: _str(m['id']),
      model: _str(m['model']),
      accountId: _str(m['accountId']),
      provider: _str(m['provider']),
      userName: _str(m['userName']),
      status: _int(m['status']),
      latencyMs: _int(m['latencyMs']),
      tokensIn: _int(t['input']),
      tokensOut: _int(t['output']),
      cached: _int(t['cached']),
      costUsd: _num(m['estimatedCost']),
      error: _str(m['error']),
      captured: _bool(m['captured']),
      replayId: _str(m['replayId']),
      sessionId: _str(m['sessionId']),
      firstTokenMs: _int(m['firstTokenMs']),
      speedTps: _num(m['speedTps']) > 0 ? _num(m['speedTps']) : null,
      imagesShrunk: _int(m['imagesShrunk']),
      imageBytesSaved: _int(m['imageBytesSaved']),
    );
  }

  final DateTime? time;
  final String id;
  final String model;
  final String accountId;
  final String provider;
  final String userName;

  /// HTTP status (499 = the client cancelled).
  final int status;
  final int latencyMs;
  final int tokensIn;
  final int tokensOut;
  final int cached;
  final double costUsd;
  final String error;
  final bool captured;
  final String replayId;
  final String sessionId;
  final int firstTokenMs;

  /// Output tokens per second from the first to the last token, measured by
  /// GoProxy; null = not measured.
  final double? speedTps;
  final int imagesShrunk;
  final int imageBytesSaved;

  bool get ok => status >= 200 && status < 400;
  bool get cancelled => status == 499;
}

/// A captured response (`/api/requests/{id}/response`), body decoded.
class GpCapturedResponse {
  const GpCapturedResponse({
    required this.status,
    required this.contentType,
    required this.body,
    required this.truncated,
  });

  factory GpCapturedResponse.fromJson(Object? json) {
    final m = _map(json);
    var body = '';
    try {
      body = utf8.decode(base64Decode(_str(m['body'])), allowMalformed: true);
    } on FormatException {
      body = _str(m['body']);
    }
    return GpCapturedResponse(
      status: _int(m['status']),
      contentType: _str(m['contentType']),
      body: body,
      truncated: _bool(m['truncated']),
    );
  }

  final int status;
  final String contentType;
  final String body;
  final bool truncated;
}

/// A device (phone app) token, without its secret.
class GpDeviceTokenInfo {
  const GpDeviceTokenInfo({
    required this.id,
    required this.name,
    required this.prefix,
    this.createdAt,
    this.lastUsedAt,
  });

  factory GpDeviceTokenInfo.fromJson(Object? json) {
    final m = _map(json);
    return GpDeviceTokenInfo(
      id: _str(m['id']),
      name: _str(m['name']),
      prefix: _str(m['prefix']),
      createdAt: _time(m['createdAt']),
      lastUsedAt: _time(m['lastUsedAt']),
    );
  }

  final String id;
  final String name;
  final String prefix;
  final DateTime? createdAt;
  final DateTime? lastUsedAt;
}

class GpPendingSignin {
  const GpPendingSignin({
    required this.userCode,
    required this.ip,
    required this.userAgent,
    this.created,
    this.expires,
  });

  final String userCode;
  final String ip;
  final String userAgent;
  final DateTime? created;
  final DateTime? expires;
}

/// `GET /api/opencode/signins`.
class GpSignins {
  const GpSignins({required this.pending, required this.users});

  factory GpSignins.fromJson(Object? json) {
    final m = _map(json);
    return GpSignins(
      pending: [
        for (final p in _list(m['pending']))
          GpPendingSignin(
            userCode: _str(_map(p)['userCode']),
            ip: _str(_map(p)['ip']),
            userAgent: _str(_map(p)['userAgent']),
            created: _time(_map(p)['created']),
            expires: _time(_map(p)['expires']),
          ),
      ],
      users: [for (final u in _list(m['users'])) GpUser.fromJson(u)],
    );
  }

  final List<GpPendingSignin> pending;
  final List<GpUser> users;
}

class GpMcpKey {
  const GpMcpKey({
    required this.id,
    required this.name,
    required this.machines,
    this.allMachines = false,
    required this.active,
    this.createdAt,
    this.lastUsed,
  });

  final String id;
  final String name;
  final List<String> machines;

  /// Every PC, also ones added later; [machines] is empty then.
  final bool allMachines;

  /// A call is running with it now.
  final bool active;
  final DateTime? createdAt;
  final DateTime? lastUsed;
}

/// `GET /api/mcp`: the Remote-PC MCP server and its keys.
class GpMcp {
  const GpMcp({required this.enabled, required this.url, required this.keys});

  factory GpMcp.fromJson(Object? json) {
    final m = _map(json);
    return GpMcp(
      enabled: _bool(m['enabled']),
      url: _str(m['url']),
      keys: [
        for (final k in _list(m['keys']))
          GpMcpKey(
            id: _str(_map(k)['id']),
            name: _str(_map(k)['name']),
            machines: [
              for (final x in _list(_map(k)['machines']))
                if (x is String) x,
            ],
            allMachines: _bool(_map(k)['allMachines']),
            active: _bool(_map(k)['active']),
            createdAt: _time(_map(k)['createdAt']),
            lastUsed: _time(_map(k)['lastUsed']),
          ),
      ],
    );
  }

  final bool enabled;
  final String url;
  final List<GpMcpKey> keys;
}

/// A routing rule: [model] ('*' = default) → ordered account [chain].
class GpRule {
  const GpRule({
    required this.model,
    required this.chain,
    this.useOthers = false,
  });

  final String model;
  final List<String> chain;

  /// When the chain cannot serve, the other accounts help out.
  final bool useOthers;

  Map<String, Object?> toJson() => {
    'model': model,
    'chain': chain,
    'useOthers': useOthers,
  };
}

/// A provider group (pool of accounts with internal failover).
class GpGroup {
  const GpGroup({
    required this.id,
    required this.name,
    required this.accounts,
    required this.models,
    required this.enabled,
    required this.paused,
  });

  factory GpGroup.fromJson(Object? json) {
    final m = _map(json);
    return GpGroup(
      id: _str(m['id']),
      name: _str(m['name']),
      accounts: [
        for (final a in _list(m['accounts']))
          if (a is String) a,
      ],
      models: [
        for (final x in _list(m['models']))
          if (x is String) x,
      ],
      enabled: _bool(m['enabled']),
      paused: _bool(m['paused']),
    );
  }

  final String id;
  final String name;

  /// Members in failover order.
  final List<String> accounts;

  /// Models it serves ([] = all).
  final List<String> models;
  final bool enabled;
  final bool paused;
}

/// A session stopped by the prompt-cache guard.
class GpBlockedSession {
  const GpBlockedSession({
    required this.id,
    required this.model,
    required this.evaluated,
    required this.misses,
    required this.wastedTokens,
    required this.cause,
    this.blockedAt,
  });

  factory GpBlockedSession.fromJson(Object? json) {
    final m = _map(json);
    return GpBlockedSession(
      id: _str(m['id']),
      model: _str(m['model']),
      evaluated: _int(m['evaluated']),
      misses: _int(m['misses']),
      wastedTokens: _int(m['wastedTokens']),
      cause: _str(m['cause']),
      blockedAt: _time(m['blockedAt']),
    );
  }

  final String id;
  final String model;
  final int evaluated;
  final int misses;
  final int wastedTokens;
  final String cause;
  final DateTime? blockedAt;

  /// The web UI's short id: first 6 … last 6.
  String get shortId => id.length <= 14
      ? id
      : '${id.substring(0, 6)}…${id.substring(id.length - 6)}';
}

/// Per-account VPN status (`state.vpn[accountId]`).
class GpVpn {
  const GpVpn({
    required this.enabled,
    required this.connected,
    this.egressIp = '',
    this.error = '',
  });

  factory GpVpn.fromJson(Object? json) {
    final m = _map(json);
    return GpVpn(
      enabled: _bool(m['enabled']),
      connected: _bool(m['connected']),
      egressIp: _str(m['egressIp']),
      error: _str(m['error']),
    );
  }

  final bool enabled;
  final bool connected;
  final String egressIp;
  final String error;

  String get label => error.isNotEmpty
      ? 'VPN: error'
      : egressIp.isNotEmpty
      ? 'VPN: $egressIp'
      : connected
      ? 'VPN: connected'
      : 'VPN: connecting…';
}
