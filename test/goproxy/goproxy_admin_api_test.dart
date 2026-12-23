import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:codeview/goproxy/goproxy_client.dart';

/// Every admin call codeview makes, checked against GoProxy's wire format
/// (go-proxy core/internal/admin): method, path, query and JSON body.
void main() {
  late HttpServer server;
  late GoProxyClient api;
  final log = <String>[];
  final replies = <String, Object?>{};

  setUp(() async {
    log.clear();
    replies.clear();
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      final raw = await utf8.decoder.bind(request).join();
      final key = '${request.method} ${request.uri}';
      log.add(raw.isEmpty ? key : '$key $raw');
      final reply = replies[key];
      request.response
        ..statusCode = 200
        ..headers.contentType = reply is String
            ? ContentType.text
            : ContentType.json
        ..write(reply is String ? reply : jsonEncode(reply ?? {'ok': true}));
      await request.response.close();
    });
    api = GoProxyClient(
      adminUrl: 'http://127.0.0.1:${server.port}',
      token: 't',
    );
  });

  tearDown(() => server.close(force: true));

  test('accounts', () async {
    replies['GET /api/state?showKeys=1'] = {
      'accounts': [
        {'id': 'a1', 'key': 'sk-live-1'},
      ],
    };
    replies['POST /api/accounts/a1/test'] = {
      'ok': true,
      'usage': {
        'rolling': {'percent': 12.0},
        'weekly': {'percent': 30.0},
      },
    };
    replies['POST /api/accounts/a2/amr-probe'] = {
      'concurrencyLimit': 4,
      'concurrencyUsed': 1,
      'tier': 'pro',
    };
    replies['POST /api/accounts/a2/od-login'] = {
      'state': 'pending',
      'activationUrl': 'https://x/activate',
      'userCode': 'ABCD-1234',
    };
    replies['GET /api/accounts/a2/od-login'] = {
      'state': 'approved',
      'controlKeyMasked': 'vela…xx',
    };

    await api.addAccount(name: 'Main', key: 'sk-1', provider: 'opencode');
    await api.addAccount(
      name: 'OD',
      key: 'k',
      provider: 'open-design',
      controlKey: 'vela_ctrl_1',
    );
    await api.updateAccount('a1', name: 'Renamed', key: 'sk-2');
    await api.updateAccount('a1', enabled: false);
    await api.updateAccount('a2', clearControlKey: true);
    await api.updateAccount(
      'a1',
      vpn: {'enabled': true, 'ovpn': 'remote x 1194', 'authUser': 'u'},
    );
    await api.deleteAccount('a1');
    expect(await api.accountKeys(), {'a1': 'sk-live-1'});
    // GoProxy asked for the password again: entered first.
    expect(await api.accountKeys(password: 'pw'), {'a1': 'sk-live-1'});
    final test = await api.testAccount('a1');
    expect(test['ok'], true);
    await api.clearCooldown('a1');
    await api.setAccountOrder(['a2', 'a1']);
    expect((await api.amrProbe('a2'))['tier'], 'pro');
    expect((await api.odLogin('a2'))['userCode'], 'ABCD-1234');
    expect((await api.odLoginStatus('a2'))['state'], 'approved');
    await api.odLoginCancel('a2');

    expect(log, [
      'POST /api/accounts {"name":"Main","key":"sk-1","provider":"opencode"}',
      'POST /api/accounts {"name":"OD","key":"k","provider":"open-design",'
          '"controlKey":"vela_ctrl_1"}',
      'PUT /api/accounts {"id":"a1","name":"Renamed","key":"sk-2"}',
      'PUT /api/accounts {"id":"a1","enabled":false}',
      'PUT /api/accounts {"id":"a2","clearControlKey":true}',
      'PUT /api/accounts {"id":"a1","vpn":{"enabled":true,'
          '"ovpn":"remote x 1194","authUser":"u"}}',
      'DELETE /api/accounts/a1',
      'GET /api/state?showKeys=1',
      'POST /api/auth/verify-password {"password":"pw"}',
      'GET /api/state?showKeys=1',
      'POST /api/accounts/a1/test',
      'POST /api/accounts/a1/clear-cooldown',
      'PUT /api/accounts/order {"order":["a2","a1"]}',
      'POST /api/accounts/a2/amr-probe',
      'POST /api/accounts/a2/od-login',
      'GET /api/accounts/a2/od-login',
      'DELETE /api/accounts/a2/od-login',
    ]);
  });

  test('groups and routing', () async {
    replies['POST /api/actions/refresh-models'] = {'ok': true, 'count': 42};
    await api.saveGroup(name: 'Pool', accounts: ['a1', 'a2'], models: const []);
    await api.saveGroup(
      id: 'grp-1',
      name: 'Pool',
      accounts: ['a2'],
      models: ['kimi-k3'],
      enabled: false,
      paused: false,
    );
    await api.deleteGroup('grp-1');
    await api.setRouting(
      rules: [
        {
          'model': '*',
          'chain': ['a1'],
        },
      ],
      preferred: 'a2',
    );
    expect((await api.refreshModels())['count'], 42);
    expect(log, [
      'POST /api/groups {"name":"Pool","accounts":["a1","a2"],"models":[],'
          '"enabled":true,"paused":false}',
      'PUT /api/groups {"id":"grp-1","name":"Pool","accounts":["a2"],'
          '"models":["kimi-k3"],"enabled":false,"paused":false}',
      'DELETE /api/groups/grp-1',
      'PUT /api/routing {"rules":[{"model":"*","chain":["a1"]}],'
          '"preferred":"a2"}',
      'POST /api/actions/refresh-models',
    ]);
  });

  test('users and device tokens', () async {
    replies['POST /api/users'] = {'id': 'u1', 'name': 'bob', 'token': 'tk'};
    replies['POST /api/users/u1/regenerate-token'] = {
      'id': 'u1',
      'token': 'tk2',
    };
    replies['GET /api/tokens'] = [
      {
        'id': 't1',
        'name': 'Phone',
        'createdAt': '2026-12-18T10:00:00Z',
        'lastUsedAt': null,
        'prefix': 'gpx_abcd',
      },
    ];
    expect(await api.createUser(name: 'bob', monthlyBudget: 20), 'tk');
    await api.updateUser('u1', {'enabled': false});
    await api.updateUser('u1', {'rpm': 10, 'tpm': 1000});
    expect(await api.regenerateUserToken('u1'), 'tk2');
    await api.deleteUser('u1');
    final tokens = await api.deviceTokens();
    expect(tokens.single.name, 'Phone');
    expect(tokens.single.lastUsedAt, isNull);
    expect(tokens.single.prefix, 'gpx_abcd');
    expect(log, [
      'POST /api/users {"name":"bob","monthlyBudget":20.0}',
      'PATCH /api/users/u1 {"enabled":false}',
      'PATCH /api/users/u1 {"rpm":10,"tpm":1000}',
      'POST /api/users/u1/regenerate-token',
      'DELETE /api/users/u1',
      'GET /api/tokens',
    ]);
  });

  test('settings, sessions, cache guard, aging, recheck', () async {
    replies['GET /api/settings'] = {
      'proxyPort': 4880,
      'opencode': {'publicURL': ''},
    };
    replies['PUT /api/settings'] = {
      'proxyPort': 4890,
      'restartRequired': ['proxyPort'],
    };
    replies['POST /api/actions/aging/purge'] = {
      'ok': true,
      'dryRun': true,
      'purged': 3,
      'bytes': 1000,
    };
    expect((await api.settings())['proxyPort'], 4880);
    final saved = await api.saveSettings({'proxyPort': 4890});
    expect(saved['restartRequired'], ['proxyPort']);
    await api.setSessionDefaults(pauseNewSessions: true);
    await api.setSessionPauseWindows('s1', null);
    await api.setSessionPauseWindows('s1', [
      {
        'days': ['mon'],
        'from': '08:00',
        'to': '12:00',
      },
    ]);
    await api.unblockCacheSession('s1');
    expect((await api.agingPurge())['purged'], 3);
    await api.agingPurge(confirm: true);
    await api.recheckQuotas();
    expect(log, [
      'GET /api/settings',
      'PUT /api/settings {"proxyPort":4890}',
      'PUT /api/sessions/defaults {"pauseNewSessions":true}',
      'PUT /api/sessions/s1 {"pauseWindows":null}',
      'PUT /api/sessions/s1 {"pauseWindows":[{"days":["mon"],'
          '"from":"08:00","to":"12:00"}]}',
      'POST /api/cache-guard/sessions/s1/unblock',
      'POST /api/actions/aging/purge',
      'POST /api/actions/aging/purge?yes=1',
      'POST /api/actions/recheck',
    ]);
  });

  test('request log, inspect, replay, logs, export, import', () async {
    replies['GET /api/requests?n=200'] = {
      'requests': [
        {
          'id': 'r1',
          'model': 'kimi-k3',
          'status': 200,
          'latencyMs': 900,
          'tokens': {'input': 10, 'output': 5, 'cached': 3},
        },
      ],
    };
    replies['GET /api/requests/r1/body'] = {'model': 'kimi-k3'};
    replies['GET /api/requests/r1/response'] = {
      'id': 'r1',
      'status': 200,
      'contentType': 'application/json',
      'body': base64Encode(utf8.encode('{"ok":1}')),
      'truncated': false,
    };
    replies['POST /api/requests/r1/replay'] = {'ok': true, 'status': 200};
    replies['GET /api/logs?n=500'] = {
      'lines': ['a', 'b'],
    };
    replies['GET /api/export/config?keys=0'] = {'accounts': <Object>[]};
    replies['GET /api/export/requests?n=0'] = '{"a":1}\n';
    replies['GET /api/export/stats.json'] = {'stats': <String, Object>{}};
    replies['POST /api/import/config'] = {'ok': true, 'accounts': 2};

    final reqs = await api.requests();
    expect(reqs.single.id, 'r1');
    expect(reqs.single.tokensIn, 10);
    expect(await api.requestBody('r1'), contains('kimi-k3'));
    expect((await api.requestResponse('r1')).body, '{"ok":1}');
    expect((await api.replay('r1'))['status'], 200);
    expect(await api.logs(), ['a', 'b']);
    expect(await api.exportConfig(), contains('accounts'));
    expect(await api.exportRequests(), contains('"a":1'));
    expect(await api.exportStats(), contains('stats'));
    expect((await api.importConfig('{"accounts":[]}'))['accounts'], 2);
    expect(log.last, 'POST /api/import/config {"accounts":[]}');
  });

  test('opencode sign-ins and MCP', () async {
    replies['GET /api/opencode/connect'] = {
      'server': 'http://gp:4880/console',
      'command': 'opencode auth login opencode --method device',
    };
    replies['GET /api/opencode/signins'] = {
      'pending': [
        {
          'userCode': 'AB12-CD34',
          'ip': '192.168.1.5',
          'userAgent': 'opencode',
          'created': '2026-12-18T11:00:00Z',
          'expires': '2026-12-18T11:10:00Z',
        },
      ],
      'users': [
        {'id': 'u1', 'name': 'codeview', 'consoleSignins': 1},
      ],
    };
    replies['GET /api/mcp'] = {
      'enabled': true,
      'url': 'http://gp:4880/mcp',
      'keys': [
        {
          'id': 'k1',
          'name': 'laptop',
          'machines': ['m1'],
          'createdAt': '2026-12-18T10:00:00Z',
          'lastUsed': '',
          'active': true,
        },
      ],
    };
    replies['POST /api/mcp/keys'] = {
      'id': 'k2',
      'name': 'new',
      'machines': ['m1'],
      'key': 'gpm_secret',
    };
    final connect = await api.opencodeConnect();
    expect(connect.command, startsWith('opencode auth login'));
    final signins = await api.signins();
    expect(signins.pending.single.userCode, 'AB12-CD34');
    expect(signins.users.single.name, 'codeview');
    await api.approveSignin('AB12-CD34', userId: 'u1');
    await api.approveSignin('AB12-CD34', newUserName: 'opencode on x');
    await api.denySignin('AB12-CD34');
    final mcp = await api.mcp();
    expect(mcp.enabled, isTrue);
    expect(mcp.keys.single.machines, ['m1']);
    expect(mcp.keys.single.lastUsed, isNull);
    await api.setMcp(enabled: true, password: 'pw');
    await api.setMcp(enabled: false);
    expect(
      await api.createMcpKey(name: 'new', machines: ['m1'], password: 'pw'),
      'gpm_secret',
    );
    await api.updateMcpKey('k2', name: 'renamed', machines: ['m1', 'm2']);
    await api.deleteMcpKey('k2');
    expect(log.sublist(2), [
      'POST /api/opencode/signins/approve '
          '{"userCode":"AB12-CD34","userID":"u1"}',
      'POST /api/opencode/signins/approve '
          '{"userCode":"AB12-CD34","newUserName":"opencode on x"}',
      'POST /api/opencode/signins/deny {"userCode":"AB12-CD34"}',
      'GET /api/mcp',
      'PUT /api/mcp {"enabled":true,"password":"pw"}',
      'PUT /api/mcp {"enabled":false}',
      'POST /api/mcp/keys {"name":"new","machines":["m1"],"password":"pw"}',
      'PATCH /api/mcp/keys/k2 {"name":"renamed","machines":["m1","m2"]}',
      'DELETE /api/mcp/keys/k2',
    ]);
  });

  test(
    'what GoProxy works out itself: models, preview, open requests',
    () async {
      replies['GET /api/models'] = {
        'families': [
          {
            'models': [
              {'key': 'k', 'id': 'kimi-k3', 'name': 'Kimi K3'},
            ],
          },
        ],
      };
      replies['GET /api/requests/active'] = {
        'requests': [
          {'id': 'r/1', 'phase': 'streaming'},
        ],
      };
      replies['POST /api/machines/pc1/dsh/open'] = {
        'url': 'http://gp:4882/pc/pc1/dsh/?gp_ticket=t',
      };
      expect((await api.models()).models.single.name, 'Kimi K3');
      await api.pinModel('kimi-k3', pinned: true);
      await api.routingPreview('zai-org/GLM-5.2');
      expect((await api.activeRequests()).single.id, 'r/1');
      await api.resumeActive('r/1');
      await api.cancelActive('r/1');
      expect(
        await api.dshOpen('pc1', password: 'pw'),
        'http://gp:4882/pc/pc1/dsh/?gp_ticket=t',
      );
      expect(log, [
        'GET /api/models',
        'PUT /api/models/pin {"model":"kimi-k3","pinned":true}',
        'GET /api/routing/preview?model=zai-org%2FGLM-5.2',
        'GET /api/requests/active',
        'POST /api/requests/active/r%2F1/resume',
        'POST /api/requests/active/r%2F1/cancel',
        'POST /api/machines/pc1/dsh/open {"password":"pw"}',
      ]);
    },
  );

  test('the config with keys: the password first, when it was asked', () async {
    replies['GET /api/export/config?keys=1'] = 'with keys';
    replies['GET /api/export/config?keys=0'] = 'without';
    expect(await api.exportConfig(), 'without');
    expect(await api.exportConfigWithKeys(), 'with keys');
    expect(await api.exportConfigWithKeys(password: 'pw'), 'with keys');
    expect(log, [
      'GET /api/export/config?keys=0',
      'GET /api/export/config?keys=1',
      'POST /api/auth/verify-password {"password":"pw"}',
      'GET /api/export/config?keys=1',
    ]);
  });
}
