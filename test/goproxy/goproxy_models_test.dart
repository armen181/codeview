import 'package:flutter_test/flutter_test.dart';

import 'package:codeview/goproxy/goproxy_models.dart';

const _zero = '0001-01-01T00:00:00Z';

Map<String, Object?> _health(String level, {int requests = 10}) => {
  'requests': requests,
  'failed': 1,
  'speedSamples': 4,
  'speedTps': 62,
  'firstTokenSamples': 4,
  'firstTokenMs': 830,
  'level': level,
};

Map<String, Object?> _window(double percent, String resets) => {
  'status': percent >= 100 ? 'rate-limited' : 'ok',
  'percent': percent,
  'resetsAt': resets,
};

void main() {
  test('state: version, pause, health, accounts with quota windows', () {
    final state = GpState.fromJson({
      'version': '1.0.0-dev+7ed427c',
      'warnings': ['proxy listens on loopback only'],
      'settings': {'proxyPort': 4880},
      'routing': {'paused': true, 'rules': null},
      'health5m': _health('amber'),
      'sessions': {'enabled': true, 'active': 3, 'waiting': 1},
      'accounts': [
        {
          'id': 'a1',
          'name': 'Main',
          'keyMasked': 'sk-…xx',
          'enabled': true,
          'state': 'near-limit',
          'quota': {
            'rolling': _window(81.5, '2026-12-18T15:00:00Z'),
            'weekly': _window(40, '2026-12-21T00:00:00Z'),
            'monthly': _window(12, _zero),
          },
          'cooldownUntil': _zero,
          'invalid': false,
          'health5m': _health('green'),
        },
        {
          'id': 'a2',
          'name': 'Open-Design',
          'provider': 'open-design',
          'enabled': false,
          'state': 'rate-limited',
          'quota': {'rolling': _window(100, _zero), 'unsupported': true},
          'cooldownUntil': '2026-12-18T16:00:00Z',
          'cooldownReason': 'rolling limit',
          'invalid': false,
          'health5m': _health('none', requests: 0),
        },
      ],
    });
    expect(state.version, '1.0.0-dev+7ed427c');
    expect(state.paused, isTrue);
    expect(state.warnings.single, contains('loopback'));
    expect(state.health.level, GpHealthLevel.amber);
    expect(state.health.speedTps, 62);
    expect(state.sessionsActive, 3);
    expect(state.machineCheckSec, 60); // missing = GoProxy's default
    expect(state.sessionsWaiting, 1);

    final main = state.accounts.first;
    expect(main.provider, 'opencode'); // missing provider = opencode
    expect(main.providerLabel, 'OpenCode Go');
    expect(main.state, 'near-limit');
    expect(main.windows.map((w) => w.label), ['5h', 'Week', 'Month']);
    expect(main.windows.first.percent, 81.5);
    expect(main.windows.first.resetsAt, DateTime.utc(2026, 12, 18, 15));
    expect(main.windows.last.resetsAt, isNull); // year 1 = unknown
    expect(main.cooldownUntil, isNull);

    final od = state.accounts.last;
    expect(od.providerLabel, 'Open-Design');
    expect(od.enabled, isFalse);
    expect(od.limited, isTrue);
    expect(od.cooldownUntil, DateTime.utc(2026, 12, 18, 16));
    expect(od.cooldownReason, 'rolling limit');
  });

  test('state tolerates nulls and missing parts', () {
    final state = GpState.fromJson({'accounts': null, 'routing': null});
    expect(state.accounts, isEmpty);
    expect(state.paused, isFalse);
    expect(state.health.level, GpHealthLevel.none);
  });

  test('stats totals', () {
    final stats = GpStats.fromJson({
      'stats': {
        'totalRequests': 120,
        'totalTokens': 2500000,
        'totalTokensIn': 2000000,
        'totalTokensOut': 500000,
        'errorRequests': 4,
        'avgLatencyMs': 1834.2,
        'estimatedCost': 3.75,
        'speedTps': 55.4,
        'firstTokenMs': 900,
        'cacheHitRate': 0.82,
        'perModel': {
          'deepseek-v4.1-flash': {
            'model': 'deepseek-v4.1-flash',
            'requests': 100,
            'tokens': 2000000,
            'estimatedCost': 3.0,
          },
          'kimi-k3': {'model': 'kimi-k3', 'requests': 20, 'tokens': 500000},
        },
      },
      'errorsClearedAt': '',
    });
    expect(stats.requests, 120);
    expect(stats.errors, 4);
    expect(stats.costUsd, 3.75);
    expect(stats.cacheHitRate, 0.82);
    // Busiest model first.
    expect(stats.models.map((m) => m.model), [
      'deepseek-v4.1-flash',
      'kimi-k3',
    ]);
    expect(stats.models.first.costUsd, 3.0);
  });

  test(
    'provider limits: provider reading when present, else GoProxy count',
    () {
      final limits = GpProviderLimits.fromJson({
        'now': '2026-12-18T12:00:00Z',
        'userFiltered': false,
        'accounts': [
          {
            'id': 'a1',
            'name': 'Main',
            'provider': 'opencode',
            'windows': [
              {
                'label': '5-hour limit (rolling)',
                'seconds': 18000,
                'start': '2026-12-18T07:00:00Z',
                'sliding': true,
                'provider': {
                  'percent': 64.0,
                  'used': 6.4,
                  'limit': 10.0,
                  'unit': 'usd',
                },
                'goproxy': {
                  'requests': 41,
                  'errors': 0,
                  'listUsd': 6.1,
                  'charged': 6.2,
                },
              },
              {
                'label': 'Weekly limit',
                'seconds': 604800,
                'start': '2026-12-15T00:00:00Z',
                'resetsAt': '2026-12-22T00:00:00Z',
                'sliding': false,
                'goproxy': {
                  'requests': 300,
                  'errors': 2,
                  'listUsd': 30.0,
                  'charged': 31.0,
                },
              },
            ],
          },
        ],
      });
      final windows = limits.accounts.single.windows;
      expect(windows.first.label, '5-hour limit (rolling)');
      expect(windows.first.percent, 64.0);
      expect((windows.first.used, windows.first.limit), (6.4, 10.0));
      expect(windows.first.requests, 41);
      expect(windows.last.percent, isNull);
      expect(windows.last.resetsAt, DateTime.utc(2026, 12, 22));
    },
  );

  test('failed requests', () {
    final failed = GpFailed.fromJson({
      'failed': [
        {
          'time': '2026-12-18T11:00:00Z',
          'model': 'kimi-k3',
          'provider': 'opencode',
          'accountId': 'a1',
          'account': 'Main',
          'status': 429,
          'error': 'rate limited',
          'latencyMs': 120,
        },
      ],
      'groups': [
        {'status': 429, 'error': 'rate limited', 'count': 7},
      ],
      'total': 7,
      'clearedCount': 2,
      'errorsClearedAt': '2026-12-18T10:00:00Z',
    });
    expect(failed.total, 7);
    expect(failed.clearedCount, 2);
    expect(failed.groups.single.count, 7);
    expect(failed.items.single.account, 'Main');
    expect(failed.items.single.status, 429);
  });

  test('sessions: title, waiting, pause state, newest activity first', () {
    final sessions = GpSessions.fromJson({
      'enabled': true,
      'peak': {'active': true},
      'sessions': [
        {
          'id': 's1',
          'name': 'ses_1',
          'title': 'Old work',
          'lastSeen': '2026-12-18T09:00:00Z',
          'requests': 4,
          'pausePeak': false,
          'waiting': false,
          'blocked': false,
          'pauseHours': {'active': false},
        },
        {
          'id': 's2',
          'name': 'ses_2',
          'firstPrompt': 'fix the login bug',
          'model': 'kimi-k3',
          'lastSeen': '2026-12-18T11:00:00Z',
          'requests': 30,
          'pausePeak': true,
          'waiting': true,
          'blocked': false,
          'cacheHitPct': 91.5,
          'pauseHours': {'active': true},
        },
      ],
    });
    expect(sessions.peakActive, isTrue);
    expect(sessions.items.map((s) => s.id), ['s2', 's1']);
    expect(sessions.items.first.label, 'fix the login bug');
    expect(sessions.items.last.label, 'Old work');
    expect(sessions.items.first.paused, isTrue);
    expect(sessions.items.first.waiting, isTrue);
    expect(sessions.items.first.cacheHitPct, 91.5);
  });

  group('machines', () {
    Map<String, Object?> pc({
      bool confirmed = true,
      bool changed = false,
      String? checked = '2026-12-18T11:59:00Z',
      bool online = true,
      String webHost = '0.0.0.0',
      bool webOn = true,
      int? webPort = 49374,
    }) => {
      'id': 'm1',
      'name': 'Office PC',
      'host': '192.168.1.30',
      'port': 22,
      'user': 'armen',
      'addedAt': '2026-12-10T10:00:00Z',
      'confirmed': confirmed,
      'pendingKey': ?(changed
          ? {'fingerprint': 'SHA256:x', 'changed': true}
          : null),
      'webUILAN': true,
      'headerTimeoutSec': 0,
      'status': {
        'online': online,
        'checked': ?checked,
        'os': 'linux',
        'opencodeVersion': '2.5.3',
        'opencodeUntested': false,
        'opencodeTooOld': false,
        'connected': true,
        'webUIHost': webHost,
        'webUIPort': ?webPort,
        'webUIOn': webOn,
      },
    };

    test('a PC whose opencode web UI is on the LAN can be opened', () {
      final m = GpMachine.fromJson(pc());
      expect(m.online, isTrue);
      expect(m.opencodeVersion, '2.5.3');
      expect(m.connected, isTrue);
      expect(m.webUiOpenable, isTrue);
      expect(m.webUiUrl, 'http://192.168.1.30:49374');
    });

    test('the web UI URL uses the default port and brackets IPv6', () {
      final m = GpMachine.fromJson({...pc(webPort: null), 'host': 'fd00::30'});
      expect(m.webUiUrl, 'http://[fd00::30]:49374');
    });

    test('not openable: offline, never checked, loopback only, port '
        'closed, unconfirmed or changed host key', () {
      for (final m in [
        pc(online: false),
        pc(checked: null),
        pc(webHost: '127.0.0.1'),
        pc(webOn: false),
        pc(confirmed: false),
        pc(changed: true),
      ]) {
        expect(GpMachine.fromJson(m).webUiOpenable, isFalse, reason: '$m');
      }
    });

    test('the list keeps GoProxy\'s order', () {
      final list = GpMachine.listFromJson({
        'machines': [
          pc(),
          {...pc(), 'id': 'm2', 'name': 'Laptop'},
        ],
        'publicKey': 'ssh-ed25519 AAAA goproxy',
      });
      expect(list.map((m) => m.name), ['Office PC', 'Laptop']);
    });
  });

  test('stats: per user and per session, busiest first', () {
    final stats = GpStats.fromJson({
      'stats': {
        'totalRequests': 30,
        'perUser': {
          'u1': {
            'userId': 'u1',
            'userName': 'codeview',
            'requests': 5,
            'tokens': 100,
            'estimatedCost': 0.5,
            'errorRequests': 1,
          },
          'u2': {
            'userId': 'u2',
            'userName': 'opencode on Office',
            'requests': 25,
            'tokens': 900,
            'estimatedCost': 2.5,
          },
        },
        'perSession': {
          '': {'id': '', 'name': '', 'requests': 2, 'tokens': 10},
          'ses_9': {
            'id': 'ses_9',
            'name': 'Fix login',
            'model': 'kimi-k3',
            'requests': 9,
            'tokens': 400,
            'estimatedCost': 1.2,
            'subagents': 2,
            'lastSeen': '2026-12-18T11:00:00Z',
          },
        },
      },
    });
    expect(stats.users.map((u) => u.name), ['opencode on Office', 'codeview']);
    expect(stats.users.last.errors, 1);
    expect(stats.sessions.first.name, 'Fix login');
    expect(stats.sessions.first.subagents, 2);
    expect(stats.sessions.last.name, 'Other traffic');
  });

  test('series: buckets with requests, errors, tokens and speed', () {
    final series = GpSeries.fromJson({
      'series': {
        'bucketSeconds': 3600,
        'buckets': [
          {
            'time': '2026-12-18T10:00:00Z',
            'freshInput': 100,
            'cached': 900,
            'output': 50,
            'requests': 4,
            'errors': 1,
            'tps': 61.5,
          },
          {
            'time': '2026-12-18T11:00:00Z',
            'freshInput': 0,
            'cached': 0,
            'output': 0,
            'requests': 0,
            'errors': 0,
            'tps': 0,
          },
        ],
      },
    });
    expect(series.bucketSeconds, 3600);
    expect(series.buckets, hasLength(2));
    expect(series.buckets.first.tokens, 1050);
    expect(series.buckets.first.requests, 4);
    expect(series.buckets.first.errors, 1);
    expect(series.buckets.first.tps, 61.5);
    expect(series.maxRequests, 4);
  });
}
