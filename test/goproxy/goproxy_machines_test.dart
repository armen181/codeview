import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:codeview/goproxy/goproxy_client.dart';
import 'package:codeview/goproxy/goproxy_models.dart';

typedef _Reply = (int, Object?);

Future<(HttpServer, String, List<String>)> _serve(
  Map<String, _Reply Function(Map? body)> routes,
) async {
  final log = <String>[];
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  server.listen((request) async {
    final raw = await utf8.decoder.bind(request).join();
    final body = raw.isEmpty ? null : jsonDecode(raw) as Map;
    final key = '${request.method} ${request.uri}';
    log.add(body == null ? key : '$key ${jsonEncode(body)}');
    final (status, reply) =
        routes[key]?.call(body) ?? (404, {'error': 'not found'});
    request.response
      ..statusCode = status
      ..headers.contentType = ContentType.json
      ..write(reply == null ? '' : jsonEncode(reply));
    await request.response.close();
  });
  return (server, 'http://127.0.0.1:${server.port}', log);
}

Map<String, Object?> _dshPc({
  String listen = '192.0.2.5:3080',
  bool webOn = true,
  bool localOnly = false,
  String version = '0.3.0-rc.4',
}) => {
  'id': 'pc1',
  'name': 'PC1',
  'host': '192.0.2.5',
  'confirmed': true,
  'dshUserID': 'u1',
  'dshPort': 3080,
  'dshLocalOnly': localOnly,
  'dshMCPMachines': ['pc1', 'pc2'],
  'dshMCPAllMachines': true,
  'mcpAllMachines': true,
  'status': {
    'online': true,
    'checked': '2026-12-19T10:00:00Z',
    'dshVersion': version,
    'dshNode': 'v24.11.1',
    'dshService': 'active',
    'dshListen': listen,
    'dshWebOn': webOn,
    'dshConnected': true,
    'dshLastUsed': '2026-12-19T09:00:00Z',
  },
};

void main() {
  group('DSH fields of a Remote PC', () {
    test('GpMachine parses the DSH fields', () {
      final m = GpMachine.fromJson(_dshPc());
      expect(m.dshVersion, '0.3.0-rc.4');
      expect(m.dshNode, 'v24.11.1');
      expect(m.dshService, 'active');
      expect(m.dshListen, '192.0.2.5:3080');
      expect(m.dshWebOn, isTrue);
      expect(m.dshConnected, isTrue);
      expect(m.dshLastUsed, DateTime.utc(2026, 12, 19, 9));
      expect(m.dshPort, 3080);
      expect(m.dshLocalOnly, isFalse);
      expect(m.dshMcpMachines, ['pc1', 'pc2']);
      expect(m.dshMcpAllMachines, isTrue);
      expect(m.mcpAllMachines, isTrue);
      expect(m.dshInstalled, isTrue);
      expect(m.dshOpenable, isTrue);
      expect(m.dshUrl, 'http://192.0.2.5:3080/');
    });

    test('old GoProxy JSON parses as no DSH', () {
      final m = GpMachine.fromJson({
        'id': 'pc1',
        'name': 'PC1',
        'host': '192.0.2.5',
        'status': {'online': true},
      });
      expect(m.dshInstalled, isFalse);
      expect(m.dshOpenable, isFalse);
      expect(m.dshPortOrDefault, 3080);
      expect(m.dshMcpMachines, isEmpty);
      expect(m.dshMcpAllMachines, isFalse);
      expect(m.mcpAllMachines, isFalse);
    });

    test('dshOpenable false for a loopback listen, localOnly or no web UI', () {
      expect(
        GpMachine.fromJson(_dshPc(listen: '127.0.0.1:3080')).dshOpenable,
        isFalse,
      );
      expect(GpMachine.fromJson(_dshPc(localOnly: true)).dshOpenable, isFalse);
      expect(GpMachine.fromJson(_dshPc(webOn: false)).dshOpenable, isFalse);
      expect(GpMachine.fromJson(_dshPc(listen: '')).dshOpenable, isFalse);
    });

    test('dshUrl brackets an IPv6 listen address', () {
      final m = GpMachine.fromJson(_dshPc(listen: '[fd00::5]:3080'));
      expect(m.dshUrl, 'http://[fd00::5]:3080/');
      expect(m.dshOpenable, isTrue);
    });

    test('supportsAllPcsMcp reads GoProxy\'s API description', () async {
      final (server, url, _) = await _serve({
        'GET /api/openapi.json': (_) => (
          200,
          {
            'paths': {
              '/api/machines/{id}/actions/setup': {'mcpAllMachines': {}},
            },
          },
        ),
      });
      addTearDown(() => server.close(force: true));
      expect(
        await GoProxyClient(adminUrl: url, token: 't').supportsAllPcsMcp(),
        isTrue,
      );
    });

    test('supportsAllPcsMcp is false without the field or on errors', () async {
      final (server, url, _) = await _serve({
        'GET /api/openapi.json': (_) => (200, {'paths': {}}),
      });
      addTearDown(() => server.close(force: true));
      expect(
        await GoProxyClient(adminUrl: url, token: 't').supportsAllPcsMcp(),
        isFalse,
      );
      final (server404, url404, _) = await _serve({});
      addTearDown(() => server404.close(force: true));
      expect(
        await GoProxyClient(adminUrl: url404, token: 't').supportsAllPcsMcp(),
        isFalse,
      );
    });
  });

  test('PC detail: all fields and the activity log', () {
    final d = GpMachineDetail.fromJson({
      'machine': {
        'id': 'm1',
        'name': 'Office',
        'host': '192.168.1.30',
        'port': 2222,
        'user': 'armen',
        'addedAt': '2026-12-10T10:00:00Z',
        'confirmed': true,
        'fingerprint': 'SHA256:abc',
        'pendingKey': {'fingerprint': 'SHA256:new', 'changed': true},
        'consoleUserID': 'u5',
        'webUILAN': true,
        'webUIPort': 50000,
        'headerTimeoutSec': 900,
        'headerTimeoutEffectiveSec': 900,
        'mcpMachines': ['m1', 'm2'],
        'status': {
          'online': true,
          'checked': '2026-12-18T11:00:00Z',
          'os': 'linux',
          'arch': 'amd64',
          'osVersion': 'CachyOS',
          'opencodePath': '/home/armen/.opencode/bin/opencode',
          'opencodeVersion': '2.5.3',
          'opencodeUntested': false,
          'connected': true,
          'lastUsed': '2026-12-18T10:00:00Z',
          'webUIHost': '0.0.0.0',
          'webUIPort': 50000,
          'webUIOn': true,
        },
      },
      'activity': [
        {
          'time': '2026-12-18T11:00:00Z',
          'action': 'Checked',
          'result': 'ok',
          'detail': 'online',
        },
      ],
    });
    final m = d.machine;
    expect(m.port, 2222);
    expect(m.user, 'armen');
    expect(m.fingerprint, 'SHA256:abc');
    expect(m.pendingFingerprint, 'SHA256:new');
    expect(m.hostKeyChanged, isTrue);
    expect(m.consoleUserId, 'u5');
    expect(m.webUiLan, isTrue);
    expect(m.webUiPort, 50000);
    expect(m.headerTimeoutSec, 900);
    expect(m.mcpMachines, ['m1', 'm2']);
    expect(m.system, 'linux/amd64 · CachyOS');
    expect(m.opencodePath, endsWith('opencode'));
    expect(m.lastUsed, DateTime.utc(2026, 12, 18, 10));
    expect(d.headerTimeoutEffectiveSec, 900);
    expect(d.activity.single.action, 'Checked');
    expect(d.activity.single.detail, 'online');
  });

  test('a PC job: done, ok, error, output lines', () {
    final job = GpJob.fromJson({
      'job': {
        'id': 'j1',
        'machineId': 'm1',
        'action': 'setup',
        'started': '2026-12-18T11:00:00Z',
        'done': true,
        'ok': false,
        'error': 'this PC cannot reach GoProxy',
        'lines': ['installing…', 'connecting…'],
      },
    });
    expect(job.done, isTrue);
    expect(job.ok, isFalse);
    expect(job.error, contains('cannot reach'));
    expect(job.lines, hasLength(2));
  });

  test('PC models: which are on, the default, the suggestion', () {
    final models = GpMachineModels.fromJson({
      'models': [
        {'id': 'kimi-k3', 'name': 'Kimi K3', 'on': true, 'context': 262144},
        {'id': 'deepseek-v4.1-flash', 'name': 'DeepSeek', 'on': false},
      ],
      'default': 'kimi-k3',
      'set': true,
      'suggested': 'deepseek-v4.1-flash',
    });
    expect(models.items.map((m) => m.id), ['kimi-k3', 'deepseek-v4.1-flash']);
    expect(models.items.first.on, isTrue);
    expect(models.defaultModel, 'kimi-k3');
    expect(models.suggested, 'deepseek-v4.1-flash');
  });

  test('PC calls: detail, check, rename, delete, actions, web UI, models, '
      'timeout, jobs', () async {
    final (server, url, log) = await _serve({
      'GET /api/machines/m1': (_) => (
        200,
        {
          'machine': {'id': 'm1'},
        },
      ),
      'POST /api/machines/m1/check': (_) => (
        200,
        {
          'status': {'online': true},
        },
      ),
      'PATCH /api/machines/m1': (_) => (200, {'id': 'm1'}),
      'DELETE /api/machines/m1?removeKey=1': (_) => (204, null),
      'POST /api/machines/m1/actions/setup': (_) => (202, {'jobId': 'j1'}),
      'POST /api/machines/m1/actions/update': (_) =>
          (409, {'error': 'another action is running on this PC'}),
      'POST /api/machines/m1/webui': (_) => (202, {'jobId': 'j2'}),
      'GET /api/machines/m1/models': (_) => (200, {'models': <Object>[]}),
      'PUT /api/machines/m1/models': (_) => (202, {'jobId': 'j3'}),
      'PUT /api/machines/m1/header-timeout': (_) => (202, {'jobId': 'j4'}),
      'GET /api/machines/m1/jobs/j1': (_) => (
        200,
        {
          'job': {
            'id': 'j1',
            'done': false,
            'lines': ['…'],
          },
        },
      ),
    });
    addTearDown(() => server.close(force: true));
    final api = GoProxyClient(adminUrl: url, token: 'sess');

    expect((await api.machine('m1')).machine.id, 'm1');
    expect((await api.checkMachine('m1')).online, isTrue);
    await api.renameMachine('m1', 'Desk');
    await api.deleteMachine('m1', removeKey: true);
    expect(
      await api.startMachineAction(
        'm1',
        'setup',
        body: {'password': 'p', 'port': 49374, 'defaultModel': 'kimi-k3'},
      ),
      'j1',
    );
    await expectLater(
      api.startMachineAction('m1', 'update'),
      throwsA(isA<GoProxyException>().having((e) => e.status, 'status', 409)),
    );
    expect(await api.setMachineWebUi('m1', lan: true, port: 49374), 'j2');
    await api.machineModels('m1');
    expect(
      await api.setMachineModels('m1', ['kimi-k3'], defaultModel: 'kimi-k3'),
      'j3',
    );
    expect(await api.setMachineHeaderTimeout('m1', 900), 'j4');
    expect((await api.machineJob('m1', 'j1')).done, isFalse);

    expect(log, [
      'GET /api/machines/m1',
      'POST /api/machines/m1/check {}',
      'PATCH /api/machines/m1 {"name":"Desk"}',
      'DELETE /api/machines/m1?removeKey=1',
      'POST /api/machines/m1/actions/setup '
          '{"password":"p","port":49374,"defaultModel":"kimi-k3"}',
      'POST /api/machines/m1/actions/update {}',
      'POST /api/machines/m1/webui '
          '{"lan":true,"port":49374,"rotatePassword":false}',
      'GET /api/machines/m1/models',
      'PUT /api/machines/m1/models {"models":["kimi-k3"],"default":"kimi-k3"}',
      'PUT /api/machines/m1/header-timeout {"headerTimeoutSec":900}',
      'GET /api/machines/m1/jobs/j1',
    ]);
  });

  test(
    'add a PC, confirm its key, install GoProxy\'s key, SSH key line, '
    'terminal ticket, auto-check, revoke sign-ins, users, user stats',
    () async {
      final (server, url, log) = await _serve({
        'POST /api/machines': (_) => (
          201,
          {
            'machine': {
              'id': 'm9',
              'name': 'New',
              'host': '192.168.1.40',
              'confirmed': false,
              'pendingKey': {'fingerprint': 'SHA256:pk', 'changed': false},
            },
          },
        ),
        'POST /api/machines/m9/hostkey': (_) => (
          200,
          {
            'machine': {'id': 'm9', 'confirmed': true},
          },
        ),
        'POST /api/machines/m9/install-key': (_) => (
          200,
          {
            'machine': {'id': 'm9', 'confirmed': true},
          },
        ),
        'GET /api/machines/ssh-key': (_) => (
          200,
          {
            'publicKey': 'ssh-ed25519 AAAA goproxy',
            'command': 'mkdir -p ~/.ssh',
          },
        ),
        'POST /api/machines/m9/terminal-ticket': (body) =>
            body?['password'] == null
            ? (401, {'error': 'password required'})
            : (200, {'ticket': 'tk_1', 'expiresIn': 60}),
        'DELETE /api/machines/m9/terminals/t%2F1': (_) => (204, null),
        'DELETE /api/machines/m9/terminals/gone': (_) => (404, null),
        'POST /api/machines/m9/check': (_) => (
          200,
          {
            'status': {'online': true},
          },
        ),
        'POST /api/users/u5/console-revoke': (_) => (200, {'ok': true}),
        'GET /api/users': (_) => (
          200,
          {
            'users': [
              {
                'id': 'u5',
                'name': 'opencode on New',
                'enabled': true,
                'consoleSignins': 2,
                'monthlyBudget': 20.0,
                'rpm': 0,
                'tpm': 0,
                'lastSeen': '0001-01-01T00:00:00Z',
              },
            ],
          },
        ),
        'GET /api/stats?hours=168&userId=u5': (_) => (
          200,
          {
            'stats': {'totalRequests': 3},
          },
        ),
      });
      addTearDown(() => server.close(force: true));
      final api = GoProxyClient(adminUrl: url, token: 'sess');

      final added = await api.addMachine(
        name: 'New',
        host: '192.168.1.40',
        port: 22,
        user: 'armen',
      );
      expect(added.pendingFingerprint, 'SHA256:pk');
      expect((await api.confirmHostKey('m9', 'SHA256:pk')).confirmed, isTrue);
      expect((await api.installKey('m9', 'sshpw')).confirmed, isTrue);
      final key = await api.sshKey();
      expect(key.publicKey, startsWith('ssh-ed25519'));
      expect(key.command, startsWith('mkdir'));
      await expectLater(
        api.terminalTicket('m9', cols: 80, rows: 24),
        throwsA(isA<GoProxyException>()),
      );
      expect(
        await api.terminalTicket(
          'm9',
          cols: 100,
          rows: 30,
          terminal: 't/1',
          password: 'pw',
        ),
        'tk_1',
      );
      await api.endTerminal('m9', 't/1');
      await api.endTerminal('m9', 'gone'); // 404: it ended by itself
      await api.checkMachine('m9', auto: true);
      await api.consoleRevoke('u5');
      final users = await api.users();
      expect(users.single.consoleSignins, 2);
      expect(users.single.monthlyBudget, 20.0);
      expect(users.single.lastSeen, isNull);
      expect((await api.stats(hours: 168, userId: 'u5')).requests, 3);

      expect(log, [
        'POST /api/machines {"name":"New","host":"192.168.1.40","port":22,'
            '"user":"armen"}',
        'POST /api/machines/m9/hostkey {"fingerprint":"SHA256:pk"}',
        'POST /api/machines/m9/install-key {"password":"sshpw"}',
        'GET /api/machines/ssh-key',
        'POST /api/machines/m9/terminal-ticket '
            '{"cols":80,"rows":24,"keep":true}',
        'POST /api/machines/m9/terminal-ticket '
            '{"cols":100,"rows":30,"keep":true,"terminal":"t/1",'
            '"password":"pw"}',
        'DELETE /api/machines/m9/terminals/t%2F1',
        'DELETE /api/machines/m9/terminals/gone',
        'POST /api/machines/m9/check {"auto":true}',
        'POST /api/users/u5/console-revoke',
        'GET /api/users',
        'GET /api/stats?hours=168&userId=u5',
      ]);
    },
  );
}
