import 'package:flutter_test/flutter_test.dart';

import 'package:codeview/goproxy/goproxy_models.dart';

Map<String, Object?> _acct(
  String id, {
  String state = 'ok',
  bool enabled = true,
  double five = 0,
  double week = 0,
  String provider = 'opencode',
  Map<String, Object?>? control,
}) => {
  'id': id,
  'name': 'Account $id',
  'provider': provider,
  'enabled': enabled,
  'state': state,
  'quota': {
    'rolling': {'percent': five},
    'weekly': {'percent': week},
    'control': ?control,
  },
};

GpState _state({
  List<Map<String, Object?>> accounts = const [],
  String preferred = '',
  List<String> order = const [],
  bool paused = false,
  List<Object> groups = const [],
  List<Object> requests = const [],
}) => GpState.fromJson({
  'routing': {'preferred': preferred, 'order': order, 'paused': paused},
  'accounts': accounts,
  'groups': groups,
  'requests': requests,
});

void main() {
  group('the active account (GoProxy dashboard "next request" rule)', () {
    test('the preferred account when it is free', () {
      final s = _state(
        accounts: [_acct('a'), _acct('b')],
        preferred: 'b',
        order: ['a', 'b'],
      );
      expect(s.activeAccount?.id, 'b');
    });

    test('else the first free one in routing order', () {
      final s = _state(
        accounts: [
          _acct('a', state: 'rate-limited'),
          _acct('b', enabled: false),
          _acct('c'),
        ],
        preferred: 'a',
        order: ['a', 'b', 'c'],
      );
      expect(s.activeAccount?.id, 'c');
    });

    test('near the limit still counts when nothing better is free', () {
      final s = _state(
        accounts: [_acct('a', state: 'near-limit')],
        order: ['a'],
      );
      expect(s.activeAccount?.id, 'a');
    });

    test('none while paused or when every account is out', () {
      expect(
        _state(
          accounts: [_acct('a')],
          order: ['a'],
          paused: true,
        ).activeAccount,
        isNull,
      );
      expect(
        _state(
          accounts: [_acct('a', state: 'rate-limited')],
          order: ['a'],
        ).activeAccount,
        isNull,
      );
    });

    test('provider groups decide by model: the newest request\'s account', () {
      final s = _state(
        accounts: [_acct('a'), _acct('b')],
        order: ['a', 'b'],
        groups: [
          {
            'id': 'g',
            'name': 'G',
            'accounts': ['a', 'b'],
            'enabled': true,
          },
        ],
        requests: [
          {'accountId': 'b', 'model': 'm', 'status': 200},
        ],
      );
      expect(s.activeAccount?.id, 'b');
    });
  });

  group('5-hour and 7-day usage of one account', () {
    test('OpenCode Go / Command Code: rolling and weekly windows', () {
      final a = GpAccount.fromJson(_acct('a', five: 82.4, week: 40));
      expect(a.usage5h, 82.4);
      expect(a.usage7d, 40);
    });

    test('Open-Design: its plan\'s 5-hour and 7-day windows', () {
      final a = GpAccount.fromJson(
        _acct(
          'od',
          provider: 'open-design',
          control: {
            'windows': [
              {'durationSeconds': 604800, 'percent': 12.0},
              {'durationSeconds': 18000, 'percent': 55.0},
            ],
          },
        ),
      );
      expect(a.usage5h, 55);
      expect(a.usage7d, 12);
    });

    test('no reading: null', () {
      final a = GpAccount.fromJson({'id': 'x', 'quota': <String, Object>{}});
      expect(a.usage5h, isNull);
      expect(a.usage7d, isNull);
    });
  });

  group('the account to show (drawer)', () {
    test('the active one when there is one', () {
      final s = _state(accounts: [_acct('a'), _acct('b')], order: ['a', 'b']);
      expect(s.shownAccount?.id, 'a');
    });

    test('all out of quota: the one GoProxy used last', () {
      final s = _state(
        accounts: [
          _acct('a', state: 'rate-limited', five: 100),
          _acct('b', state: 'rate-limited', five: 100),
        ],
        order: ['a', 'b'],
        requests: [
          {'accountId': 'b', 'model': 'm', 'status': 429},
        ],
      );
      expect(s.activeAccount, isNull);
      expect(s.shownAccount?.id, 'b');
    });

    test('nothing used yet: the first enabled one in routing order', () {
      final s = _state(
        accounts: [
          _acct('a', enabled: false),
          _acct('b', state: 'rate-limited'),
        ],
        order: ['a', 'b'],
      );
      expect(s.shownAccount?.id, 'b');
    });
  });
}
