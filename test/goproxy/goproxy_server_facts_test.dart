import 'package:flutter_test/flutter_test.dart';

import 'package:codeview/goproxy/goproxy_models.dart';

/// What GoProxy works out itself (docs/API.md) is shown as it is: codeview
/// has no rules of its own for windows, speed, the next account or models.
void main() {
  test('windows come ready from GoProxy, in dollars or credits', () {
    final a = GpAccount.fromJson({
      'id': 'od',
      'provider': 'open-design',
      'enabled': true,
      'state': 'ok',
      // The raw reading differs: windows[] wins.
      'quota': {
        'rolling': {'percent': 99},
        'monthly': {'percent': 99},
      },
      'windows': [
        {
          'name': 'rolling',
          'label': '5-hour',
          'unit': 'credits',
          'percent': 40,
          'used': 1600000,
          'limit': 4000000,
          'resetsAt': '2026-12-23T12:00:00Z',
          'known': true,
          'fullAt': '2026-12-23T11:00:00Z',
          'goproxyCredits': 1500000,
          'goproxyListUsd': 150.0,
        },
        {'name': 'weekly', 'unit': 'percent', 'percent': 0, 'known': false},
      ],
    });
    expect(a.windows.map((w) => w.label), ['5h', 'Week']);
    final five = a.windows.first;
    expect(five.amount, '1.6M of 4.0M credits');
    expect(five.fullAt, DateTime.utc(2026, 12, 23, 11));
    expect(five.goproxyCredits, 1500000);
    expect(five.known, isTrue);
    expect(a.windows.last.known, isFalse);
    expect(a.windows.last.amount, '');
    expect(a.usage5h, 40);
    expect(a.usage7d, isNull, reason: 'no reading is not 0 %');

    final oc = GpAccount.fromJson({
      'id': 'oc',
      'windows': [
        {
          'name': 'monthly',
          'unit': 'usd',
          'percent': 25,
          'used': 15,
          'limit': 60,
          'status': 'rate-limited',
          'known': true,
        },
      ],
    });
    expect(oc.windows.single.label, 'Month');
    expect(oc.windows.single.amount, r'$15.00 of $60.00');
    expect(oc.windows.single.limited, isTrue);
  });

  test('an older GoProxy without windows[] still shows its readings', () {
    final a = GpAccount.fromJson({
      'id': 'a',
      'quota': {
        'rolling': {'percent': 12, 'allowance': 10},
      },
    });
    expect(a.windows.single.percent, 12);
    expect(a.windows.single.amount, r'$1.20 of $10.00');
    expect(a.usage5h, 12);
  });

  test('the speed of a request is GoProxy\'s, never worked out here', () {
    GpRequest r(Map<String, Object?> more) => GpRequest.fromJson({
      'status': 200,
      'latencyMs': 1200,
      'firstTokenMs': 200,
      'tokens': {'output': 500},
      ...more,
    });
    expect(r({'speedTps': 61.4}).speedTps, 61.4);
    expect(r({}).speedTps, isNull);
  });

  group('the next account', () {
    Map<String, Object?> state(Object? next, {bool paused = false}) => {
      'routing': {
        'paused': paused,
        'order': ['a', 'b'],
        'next': ?next,
      },
      'accounts': [
        {'id': 'a', 'enabled': true, 'state': 'ok'},
        {'id': 'b', 'enabled': true, 'state': 'ok'},
      ],
      'requests': [
        {'accountId': 'a', 'status': 200},
      ],
    };
    test('is the one GoProxy names', () {
      final s = GpState.fromJson(
        state({'accountId': 'b', 'provider': 'opencode'}),
      );
      expect(s.activeAccount?.id, 'b');
    });
    test('is the last used one while it depends on the model', () {
      final s = GpState.fromJson(
        state({'dependsOnModel': true, 'note': 'depends on the model'}),
      );
      expect(s.activeAccount?.id, 'a');
    });
    test('is none when GoProxy has none', () {
      final s = GpState.fromJson(state({'note': 'all are out of quota'}));
      expect(s.activeAccount, isNull);
    });
    test('is none while routing is paused', () {
      final s = GpState.fromJson(state({'accountId': 'b'}, paused: true));
      expect(s.activeAccount, isNull);
    });
  });

  test('an exception keeps "use my other accounts"', () {
    final s = GpState.fromJson({
      'routing': {
        'rules': [
          {
            'model': 'kimi-k3',
            'chain': ['a'],
            'useOthers': true,
          },
          {
            'model': '*',
            'chain': ['b'],
          },
        ],
      },
    });
    expect(s.rules.map((r) => r.toJson()), [
      {
        'model': '*',
        'chain': ['b'],
        'useOthers': false,
      },
      {
        'model': 'kimi-k3',
        'chain': ['a'],
        'useOthers': true,
      },
    ]);
  });

  final catalog = GpCatalog.fromJson({
    'days': 30,
    'families': [
      {
        'name': 'Kimi',
        'requests': 12,
        'models': [
          {
            'key': 'kimi-k3',
            'id': 'kimi-k3',
            'name': 'Kimi K3',
            'requests': 12,
            'pinned': true,
            'popular': true,
            'context': 262144,
            'maxOutput': 32768,
            'vision': true,
            'next': {'accountId': 'a', 'accountName': 'Work'},
            'because': 'its quota resets first, in 2 h',
            'opencodeIds': ['kimi-k3', 'commandcode/kimi-k3'],
            'inOpencode': true,
            'offers': [
              {
                'provider': 'opencode',
                'id': 'opencode-go/kimi-k3',
                'usable': true,
                'cheapest': true,
                'price': {
                  'input': 0.6,
                  'output': 2.5,
                  'cacheRead': 0.15,
                  'peakInput': 1.2,
                  'peakOutput': 5,
                  'long': [
                    {'over': 200000, 'input': 1.2, 'output': 5},
                  ],
                },
                'plans': {'go': 12},
              },
              {
                'provider': 'commandcode',
                'id': 'commandcode/kimi-k3',
                'build': '1214',
                'usable': false,
                'why': 'no account',
                'monthlyUsd': 100,
              },
            ],
          },
          {
            'key': 'kimi-old',
            'id': 'kimi-old',
            'name': 'Kimi Old',
            'unavailable': 'all accounts are out of quota',
            'opencodeIds': ['kimi-old'],
            'inOpencode': true,
          },
        ],
      },
    ],
  });

  test('the model list is GoProxy\'s: families, prices, next account', () {
    expect(catalog.days, 30);
    final m = catalog.families.single.models.first;
    expect(m.next?.accountName, 'Work');
    expect(m.because, 'its quota resets first, in 2 h');
    expect(m.pinned && m.popular && m.vision, isTrue);
    expect((m.context, m.maxOutput), (262144, 32768));
    final oc = m.offers.first, cc = m.offers.last;
    expect((oc.price!.input, oc.price!.peakOutput), (0.6, 5.0));
    expect(oc.price!.long.single.over, 200000);
    expect(oc.cheapest, isTrue);
    expect(oc.plans, {'go': 12.0});
    expect(cc.price, isNull);
    expect((cc.usable, cc.why, cc.monthlyUsd), (false, 'no account', 100.0));
    expect(cc.buildDate, 'Dec 14');
    expect(catalog.models.last.unavailable, 'all accounts are out of quota');
    expect(catalog.models.last.popular, isFalse);
  });

  test('"Show in opencode" writes the full list on the first choice', () {
    final m = catalog.models.first;
    expect(
      catalog.opencodeModels(const [], modelsSet: false, model: m, show: false),
      ['kimi-old'],
    );
    expect(
      catalog.opencodeModels(
        const ['x'],
        modelsSet: true,
        model: m,
        show: true,
      ),
      ['x', 'kimi-k3', 'commandcode/kimi-k3'],
    );
  });

  test('the routing preview: next, why, and every account', () {
    final p = GpPreview.fromJson({
      'model': 'kimi-k3',
      'next': {'accountId': 'a', 'accountName': 'Work', 'provider': 'opencode'},
      'because': 'its quota resets first, in 2 h',
      'accounts': [
        {
          'id': 'a',
          'name': 'Work',
          'provider': 'opencode',
          'place': 1,
          'state': 'next',
          'because': 'its quota resets first, in 2 h',
        },
        {
          'id': 'b',
          'name': 'Home',
          'place': 0,
          'state': 'waiting',
          'because': 'out of quota for another 3 h',
          'until': '2026-12-23T15:00:00Z',
        },
      ],
    });
    expect(p.next?.accountName, 'Work');
    expect(p.accounts.last.place, 0);
    expect(p.accounts.last.until, DateTime.utc(2026, 12, 23, 15));
    final none = GpPreview.fromJson({
      'error': {'message': 'all accounts are turned off'},
    });
    expect(none.next, isNull);
    expect(none.error, 'all accounts are turned off');
  });

  test('open requests say in words what they do', () {
    GpActive a(Map<String, Object?> json) => GpActive.fromJson(json);
    expect(
      a({'phase': 'uploading', 'inputTokens': 120000}).doing,
      'uploading 120.0k tokens',
    );
    expect(
      a({'phase': 'waiting_first_token', 'expectedFirstTokenMs': 4200}).doing,
      'waiting for first token (≈4 s expected)',
    );
    expect(
      a({'phase': 'streaming', 'speedTps': 61.4, 'firstTokenMs': 1300}).doing,
      'streaming 61 tok/s · first token 1.3 s',
    );
    expect(a({'phase': 'streaming'}).doing, 'streaming');
    expect(
      a({'phase': 'quota_wait', 'detail': 'busy, waiting for a place'}).doing,
      'busy, waiting for a place',
    );
    expect(a({'phase': 'paused_peak'}).doing, 'paused for peak hours');
    expect(a({'phase': 'new_word'}).doing, 'new_word');
    expect(a({'id': 'r', 'canCancel': true}).canCancel, isTrue);
  });
}
