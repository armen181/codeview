import 'package:flutter_test/flutter_test.dart';

import 'package:codeview/goproxy/goproxy_models.dart';

void main() {
  test('state: routing, groups, requests, cache guard, sessions summary, '
      'settings, vpn, users, models', () {
    final s = GpState.fromJson({
      'version': '1.0',
      'settings': {
        'proxyPort': 4880,
        'adminPort': 4881,
        'proxyTokenSet': true,
        'switchThreshold': 0.9,
        'globalVpn': {'enabled': false},
      },
      'routing': {
        'rules': [
          {
            'model': 'kimi-k3',
            'chain': ['a2', 'a1'],
          },
          {
            'model': '*',
            'chain': ['a1'],
          },
        ],
        'order': ['a1', 'a2'],
        'preferred': 'a2',
        'paused': false,
        'threshold': 0.9,
      },
      'groups': [
        {
          'id': 'g1',
          'name': 'Pool',
          'accounts': ['a1'],
          'models': ['m'],
          'enabled': true,
          'paused': true,
        },
      ],
      'accounts': [
        {
          'id': 'a1',
          'name': 'One',
          'keyMasked': 'sk-…1',
          'enabled': true,
          'state': 'ok',
          'noApiAccess': true,
          'quotaAdvisory': true,
          'vpn': {'enabled': true},
          'quota': {
            'rolling': {'percent': 50.0, 'allowance': 12.0},
          },
          'localUsage': {
            'window5h': {'requests': 3, 'totalTokens': 900},
          },
        },
        {'id': 'a2', 'name': 'Two', 'enabled': true, 'state': 'ok'},
      ],
      'requests': [
        {
          'model': 'kimi-k3',
          'status': 200,
          'latencyMs': 1200,
          'firstTokenMs': 200,
          'speedTps': 500,
          'tokens': {'output': 500},
        },
      ],
      'cacheGuard': {
        'enabled': true,
        'blocked': [
          {
            'id': 'ses_abcdefghijklmnop',
            'model': 'kimi-k3',
            'evaluated': 10,
            'misses': 7,
            'wastedTokens': 1500000,
            'cause': 'prefix changed',
            'blockedAt': '2026-12-18T11:00:00Z',
          },
        ],
      },
      'sessions': {
        'enabled': true,
        'active': 4,
        'waiting': 1,
        'blocked': 1,
        'pausedSwitch': 2,
        'peak': {
          'active': true,
          'windowEnd': '2026-12-18T13:00:00Z',
          'nextStart': '2026-12-19T06:00:00Z',
        },
      },
      'vpn': {
        'a1': {'enabled': true, 'connected': true, 'egressIp': '1.2.3.4'},
      },
      'users': [
        {'id': 'u1', 'name': 'codeview', 'enabled': true},
      ],
      'models': ['kimi-k3', 'deepseek-v4.1-flash'],
      'modelProtocols': {'kimi-k3': 'chat'},
    });
    expect(s.proxyPort, 4880);
    expect(s.proxyTokenSet, isTrue);
    expect(s.preferred, 'a2');
    expect(s.order, ['a1', 'a2']);
    expect(s.rules.first.model, '*'); // default rule first
    expect(s.rules.last.chain, ['a2', 'a1']);
    expect(s.groups.single.paused, isTrue);
    expect(s.groups.single.accounts, ['a1']);
    expect(s.requests.single.speedTps, 500.0);
    expect(s.cacheBlocked.single.misses, 7);
    expect(s.cacheBlocked.single.shortId, 'ses_ab…klmnop');
    expect(s.sessionsBlocked, 1);
    expect(s.peakActive, isTrue);
    expect(s.peakWindowEnd, DateTime.utc(2026, 12, 18, 13));
    expect(s.peakNextStart, DateTime.utc(2026, 12, 19, 6));
    expect(s.vpn['a1']!.egressIp, '1.2.3.4');
    expect(s.users.single.name, 'codeview');
    expect(s.models, ['kimi-k3', 'deepseek-v4.1-flash']);
    expect(s.modelProtocols['kimi-k3'], 'chat');
    expect(s.settings['switchThreshold'], 0.9);
    expect(s.raw['version'], '1.0');
    final a1 = s.accounts.first;
    expect(a1.keyMasked, 'sk-…1');
    expect(a1.noApiAccess, isTrue);
    expect(a1.quotaAdvisory, isTrue);
    expect(a1.vpnEnabled, isTrue);
    expect(a1.windows.first.limit, 12.0);
    expect(a1.tracked5h, (requests: 3, tokens: 900));
    expect(s.groupOf('a1')?.id, 'g1');
    expect(s.groupOf('a2'), isNull);
    expect(s.accountName('a2'), 'Two');
  });
}
