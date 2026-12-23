import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:codeview/data/settings_store.dart';
import 'package:codeview/goproxy/goproxy_client.dart';
import 'package:codeview/goproxy/goproxy_connection.dart';
import 'package:codeview/goproxy/goproxy_controller.dart';
import 'package:codeview/goproxy/goproxy_models.dart';
import 'package:codeview/goproxy/ui/pc_pages.dart';
import 'package:codeview/goproxy/ui/terminal_page.dart';

/// DSH on the PC: not installed (empty), installed, connected, openable.
Map<String, Object?> _dshTop = const {};
Map<String, Object?> _dshStatus = const {};

/// The PC's web UI as GoProxy reports it, when a test changes it.
Map<String, Object?> _webTop = const {};
Map<String, Object?> _webStatus = const {};

const _dshInstalled = {
  'dshVersion': '0.3.0-rc.4',
  'dshNode': 'v24.11.1',
  'dshService': 'active',
  'dshListen': '192.168.1.30:3080',
  'dshWebOn': true,
};

Map<String, Object?> _pcJson({bool confirmed = true, bool changed = false}) => {
  ..._dshTop,
  'id': 'm1',
  'name': 'Office',
  'host': '192.168.1.30',
  'port': 22,
  'user': 'armen',
  'confirmed': confirmed,
  'fingerprint': 'SHA256:old',
  'pendingKey': ?(confirmed && !changed
      ? null
      : {'fingerprint': 'SHA256:new', 'changed': changed}),
  'webUILAN': true,
  'headerTimeoutSec': 0,
  'status': {
    'online': true,
    'checked': '2026-12-18T11:00:00Z',
    'os': 'linux',
    'opencodeVersion': '2.5.3',
    'connected': true,
    'webUIHost': '0.0.0.0',
    'webUIOn': true,
    ..._dshStatus,
    ..._webStatus,
  },
  ..._webTop,
};

/// One fake for the device token and the web session.
class _Fake extends GoProxyClient {
  _Fake() : super(adminUrl: 'http://gp');

  bool confirmed = true;
  final calls = <String>[];
  int jobPolls = 0;

  /// Answers a job poll instead of the usual two-poll job.
  Future<GpJob> Function(String jobId)? onJob;
  int modelReads = 0;
  bool recentPassword = false;
  bool mcpRecheck = false;
  bool allPcsSupported = true;
  bool mcpEnabled = true;
  bool machinesFail = false;
  Future<void>? machinesWait;

  /// PCs whose check fails, and the PCs that were checked.
  Set<String> checkFails = const {};
  final checked = <String>[];

  @override
  Future<bool> supportsAllPcsMcp() async => allPcsSupported;

  @override
  Future<GpMcp> mcp() async =>
      GpMcp(enabled: mcpEnabled, url: 'http://gp:4880/mcp', keys: const []);

  @override
  Future<GpMcp> setMcp({required bool enabled, String? password}) async {
    calls.add('mcp-on $enabled admin=${password ?? '-'}');
    mcpEnabled = enabled;
    return GpMcp(enabled: enabled, url: 'http://gp:4880/mcp', keys: const []);
  }

  @override
  Future<List<GpMachine>> machines() async {
    await machinesWait;
    if (machinesFail) throw const GoProxyException(500, 'boom');
    return [
      GpMachine.fromJson(_pcJson()),
      GpMachine.fromJson({..._pcJson(), 'id': 'm2', 'name': 'Laptop'}),
    ];
  }

  @override
  Future<GpMachineDetail> machine(String id) async => GpMachineDetail.fromJson({
    'machine': _pcJson(confirmed: confirmed),
    'activity': [
      {'time': '2026-12-18T11:00:00Z', 'action': 'Checked', 'result': 'ok'},
    ],
  });

  @override
  Future<List<GpUser>> users() async => [];

  @override
  Future<GpMachine> confirmHostKey(String id, String fingerprint) async {
    calls.add('hostkey $fingerprint');
    confirmed = true;
    return GpMachine.fromJson(_pcJson());
  }

  @override
  Future<GpMachine> checkMachine(String id, {bool auto = false}) async {
    calls.add('check');
    checked.add(id);
    if (checkFails.contains(id)) {
      throw const GoProxyException(0, 'GoProxy at gp did not answer');
    }
    return GpMachine.fromJson(_pcJson());
  }

  @override
  Future<void> renameMachine(String id, String name) async =>
      calls.add('rename $name');

  @override
  Future<void> deleteMachine(String id, {bool removeKey = false}) async =>
      calls.add('delete removeKey=$removeKey');

  @override
  Future<GpMachineModels> machineModels(String id) async {
    modelReads++;
    return GpMachineModels.fromJson({
      'models': [
        {'id': 'kimi-k3', 'name': 'Kimi K3', 'on': true},
        {'id': 'glm-9', 'name': 'GLM 9', 'on': false},
      ],
      'default': 'kimi-k3',
      'set': true,
    });
  }

  @override
  Future<String> setMachineModels(
    String id,
    List<String> models, {
    required String defaultModel,
    bool whenIdle = false,
  }) async {
    calls.add('models $models default=$defaultModel');
    return 'j-models';
  }

  @override
  Future<String> setMachineWebUi(
    String id, {
    required bool lan,
    int? port,
    bool rotatePassword = false,
    String? password,
    bool whenIdle = false,
  }) async {
    calls.add('webui lan=$lan port=$port password=${password ?? '-'}');
    return 'j-webui';
  }

  @override
  Future<String> startMachineAction(
    String id,
    String action, {
    Map<String, Object?> body = const {},
  }) async {
    calls.add(
      'action $action ${body['password']} ${body['defaultModel']}'
      '${body['whenIdle'] == true ? ' when idle' : ''}',
    );
    if (body.containsKey('mcpAllMachines')) {
      calls.add(
        'mcp-all ${body['mcpAllMachines']} '
        'admin=${body['adminPassword'] ?? '-'}',
      );
    }
    if (body.containsKey('mcpMachines')) {
      calls.add(
        'mcp ${body['mcpMachines']} admin=${body['adminPassword'] ?? '-'}',
      );
      // A session older than 10 minutes: GoProxy wants the password again.
      if (mcpRecheck && body['adminPassword'] == null) {
        throw const GoProxyException(401, 'password required');
      }
    }
    return 'j1';
  }

  @override
  Future<void> endTerminal(String id, String terminal) async {
    calls.add('end $terminal');
    _dshTop = const {};
  }

  @override
  Future<void> endJobWait(String id, String jobId, {required bool now}) async {
    calls.add('wait $jobId ${now ? 'now' : 'cancel'}');
    _dshTop = const {};
  }

  @override
  Future<List<GpUpdateStart>> updateAllMachines({bool whenIdle = false}) async {
    calls.add('update all${whenIdle ? ' when idle' : ''}');
    return const [
      GpUpdateStart(name: 'Office', jobId: 'j1'),
      GpUpdateStart(name: 'Laptop', skipped: 'offline'),
    ];
  }

  @override
  Future<GpJob> machineJob(String id, String jobId) async {
    jobPolls++;
    if (onJob != null) return onJob!(jobId);
    return GpJob.fromJson({
      'job': {
        'id': jobId,
        'action': 'setup',
        'done': jobPolls >= 2,
        'ok': true,
        'lines': ['installing opencode…', if (jobPolls >= 2) 'done'],
      },
    });
  }

  @override
  Future<String?> webUiPassword(String id, {String? adminPassword}) async {
    calls.add('webui-password ${adminPassword ?? '-'}');
    if (!recentPassword && adminPassword == null) {
      throw const GoProxyException(401, 'password required');
    }
    return 'OpenCodePw123';
  }

  @override
  Future<GpMachine> addMachine({
    required String name,
    required String host,
    required int port,
    required String user,
  }) async {
    calls.add('add $name $host $port $user');
    return GpMachine.fromJson({
      ..._pcJson(confirmed: false),
      'pendingKey': {'fingerprint': 'SHA256:new', 'changed': false},
    });
  }

  @override
  Future<GpMachine> installKey(String id, String password) async {
    calls.add('install-key $password');
    return GpMachine.fromJson(_pcJson());
  }
}

void main() {
  late _Fake fake;
  late GoProxyController gp;
  late List<String> logins;

  setUp(() async {
    _dshTop = const {};
    _dshStatus = const {};
    _webTop = const {};
    _webStatus = const {};
    SharedPreferences.setMockInitialValues({});
    final store = SettingsStore();
    await store.setGoProxy(
      const GoProxyConnection(
        adminUrl: 'http://gp:4881',
        proxyUrl: 'http://gp:4880',
        deviceToken: 'gpx_1',
      ),
    );
    fake = _Fake();
    logins = [];
    gp = GoProxyController(
      store: store,
      clientFor: (_) => fake,
      webClientFor: (_, _) => fake,
      login: (url, user, password) async {
        logins.add(password);
        return const GoProxyLogin(token: 'sess', mustChangePassword: false);
      },
    );
    await gp.load();
  });

  Future<void> pumpPage(
    WidgetTester tester, {
    Future<void> Function(GpMachine machine)? onOpenDsh,
    Future<String?> Function(GpMachine machine)? onRefreshPc,
    TerminalAsServer? onTerminalAsServer,
  }) async {
    tester.view.physicalSize = const Size(1080, 2600);
    tester.view.devicePixelRatio = 2.6;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: FilledButton(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => PcPage(
                      controller: gp,
                      machineId: 'm1',
                      onOpenPc: (_) async {},
                      onOpenDsh: onOpenDsh,
                      onRefreshPc: onRefreshPc,
                      onTerminalAsServer: onTerminalAsServer,
                      jobPollEvery: const Duration(milliseconds: 100),
                    ),
                  ),
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  /// Scrolls the lazily built PC page to a section and opens it.
  Finder pageScrollable() => find
      .descendant(
        of: find.byKey(const Key('goproxy-pc-list')),
        matching: find.byType(Scrollable),
      )
      .first;

  Future<void> scrollTo(WidgetTester tester, Finder target) async {
    await tester.scrollUntilVisible(target, 200, scrollable: pageScrollable());
    await tester.pumpAndSettle();
  }

  Future<void> openSection(WidgetTester tester, String title) async {
    final section = find.byKey(Key('goproxy-pc-section-$title'));
    await tester.scrollUntilVisible(
      section,
      300,
      scrollable: find
          .descendant(
            of: find.byKey(const Key('goproxy-pc-list')),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    final heading = find.descendant(of: section, matching: find.text(title));
    await tester.ensureVisible(heading);
    await tester.pumpAndSettle();
    await tester.tap(heading);
    await tester.pumpAndSettle();
  }

  Future<void> enterAdminPassword(WidgetTester tester, String pw) async {
    await tester.enterText(find.byKey(const Key('goproxy-admin-password')), pw);
    await tester.tap(find.byKey(const Key('goproxy-admin-password-ok')));
    await tester.pumpAndSettle();
  }

  testWidgets('overview facts and the activity log', (tester) async {
    await pumpPage(tester);
    expect(find.text('Office'), findsWidgets);
    expect(find.text('armen@192.168.1.30:22'), findsOneWidget);
    expect(find.text('opencode 2.5.3'), findsOneWidget);
    await openSection(tester, 'Activity');
    expect(find.text('Checked'), findsOneWidget);
  });

  testWidgets('an unconfirmed PC: confirm its key (web login asked once)', (
    tester,
  ) async {
    fake.confirmed = false;
    await pumpPage(tester);
    expect(find.byKey(const Key('goproxy-confirm-key')), findsOneWidget);
    await tester.tap(find.byKey(const Key('goproxy-confirm-key')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('gp-confirm-ok'))); // it matches
    await tester.pumpAndSettle();
    await enterAdminPassword(tester, 'adminpw');
    expect(logins, ['adminpw']);
    expect(fake.calls, contains('hostkey SHA256:new'));
    expect(find.byKey(const Key('goproxy-confirm-key')), findsNothing);
  });

  testWidgets('Setup OpenCode runs a job with a live log until it finishes', (
    tester,
  ) async {
    await pumpPage(tester);
    await tester.tap(find.byKey(const Key('goproxy-pc-setup')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('goproxy-setup-password')),
      'webpass123',
    );
    await tester.tap(find.byKey(const Key('goproxy-setup-start')));
    await tester.pumpAndSettle();
    await enterAdminPassword(tester, 'adminpw');
    expect(fake.calls, contains('action setup webpass123 kimi-k3'));
    expect(find.byKey(const Key('goproxy-job-panel')), findsOneWidget);
    expect(find.textContaining('installing opencode'), findsOneWidget);

    await tester.pump(const Duration(milliseconds: 150));
    await tester.pumpAndSettle();
    expect(find.text('Done'), findsOneWidget);
    expect(find.textContaining('Setup OpenCode finished'), findsOneWidget);
    expect(fake.calls, contains('check'));
  });

  testWidgets('Setup can give opencode on the PC the Remote PCs (MCP); the '
      're-check password goes as adminPassword', (tester) async {
    fake.mcpRecheck = true;
    await pumpPage(tester);
    await tester.tap(find.byKey(const Key('goproxy-pc-setup')));
    await tester.pumpAndSettle();
    expect(find.text('AI access to Remote PCs'), findsOneWidget);
    await tester.tap(find.byKey(const Key('goproxy-setup-mcp-m2')));
    await tester.pump();
    await tester.ensureVisible(find.byKey(const Key('goproxy-setup-start')));
    await tester.tap(find.byKey(const Key('goproxy-setup-start')));
    await tester.pumpAndSettle();
    await enterAdminPassword(tester, 'adminpw'); // web login
    expect(fake.calls, contains('mcp [m2] admin=adminpw'));
    expect(find.byKey(const Key('goproxy-job-panel')), findsOneWidget);
  });

  testWidgets('Show password: right after the login no second prompt; with '
      'an older session the 10-minute re-check asks once', (tester) async {
    await pumpPage(tester);
    await openSection(tester, 'Web UI');
    await scrollTo(tester, find.byKey(const Key('goproxy-pc-webui-show')));
    await tester.tap(find.byKey(const Key('goproxy-pc-webui-show')));
    await tester.pumpAndSettle();
    await enterAdminPassword(tester, 'adminpw'); // web login
    // The password just typed doubles as the re-check: asked once.
    expect(find.byKey(const Key('goproxy-admin-password')), findsNothing);
    expect(fake.calls, ['webui-password adminpw']);
    expect(find.text('OpenCodePw123'), findsOneWidget);

    // Later, with the session but no recent password entry.
    await tester.tap(find.text('Hide'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('goproxy-pc-webui-show')));
    await tester.pumpAndSettle();
    await enterAdminPassword(tester, 'again');
    expect(fake.calls.skip(1), ['webui-password -', 'webui-password again']);
    expect(logins, ['adminpw']); // the session itself was kept
    expect(find.text('OpenCodePw123'), findsOneWidget);
  });

  group('web UI section', () {
    Finder port() => find.descendant(
      of: find.byKey(const Key('goproxy-pc-section-Web UI')),
      matching: find.byType(TextField),
    );
    String portText(WidgetTester tester) =>
        tester.widget<TextField>(port()).controller!.text;
    bool lan(WidgetTester tester) => tester
        .widget<SwitchListTile>(find.byKey(const Key('goproxy-pc-webui-lan')))
        .value;

    Future<void> refresh(WidgetTester tester) async {
      await tester.tap(find.byTooltip('Refresh'));
      await tester.pumpAndSettle();
    }

    setUp(() {
      _webTop = {'webUILAN': false};
      _webStatus = {
        'webUIHost': '127.0.0.1',
        'webUIPort': 4096,
        'webUIOn': false,
      };
    });

    void setUpDone() {
      _webTop = {'webUILAN': true};
      _webStatus = {'webUIHost': '0.0.0.0', 'webUIPort': 4200, 'webUIOn': true};
    }

    testWidgets('shows what the PC has after it changed; New password keeps '
        'it so', (tester) async {
      await pumpPage(tester);
      await openSection(tester, 'Web UI');
      expect(lan(tester), isFalse);
      setUpDone(); // Setup OpenCode ran
      await refresh(tester);
      await scrollTo(tester, find.byKey(const Key('goproxy-pc-webui-apply')));
      expect(lan(tester), isTrue);
      expect(portText(tester), '4200');
      await tester.tap(find.text('New password'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('gp-prompt-field')),
        'webpass123',
      );
      await tester.tap(find.byKey(const Key('gp-prompt-ok')));
      await tester.pumpAndSettle();
      await enterAdminPassword(tester, 'adminpw');
      expect(
        fake.calls,
        contains('webui lan=true port=4200 password=webpass123'),
      );
    });

    testWidgets('keeps what the user changed until it is applied', (
      tester,
    ) async {
      await pumpPage(tester);
      await openSection(tester, 'Web UI');
      await tester.enterText(port(), '4300');
      await tester.tap(find.byKey(const Key('goproxy-pc-webui-lan')));
      await tester.pumpAndSettle();
      _webStatus = {..._webStatus, 'webUIPort': 4200};
      await refresh(tester);
      await scrollTo(tester, find.byKey(const Key('goproxy-pc-webui-apply')));
      expect(lan(tester), isTrue);
      expect(portText(tester), '4300');

      // Only the password changes: the rest stays as the PC has it.
      await tester.tap(find.text('New password'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('gp-prompt-field')),
        'webpass123',
      );
      await tester.tap(find.byKey(const Key('gp-prompt-ok')));
      await tester.pumpAndSettle();
      await enterAdminPassword(tester, 'adminpw');
      expect(
        fake.calls,
        contains('webui lan=false port=4200 password=webpass123'),
      );
      await tester.pump(const Duration(milliseconds: 150));
      await tester.pumpAndSettle();
      await scrollTo(tester, find.byKey(const Key('goproxy-pc-webui-apply')));
      await tester.tap(find.byKey(const Key('goproxy-pc-webui-apply')));
      await tester.pumpAndSettle();
      expect(fake.calls, contains('webui lan=true port=4300 password=-'));

      // Applied: from now on it follows the PC again.
      _webTop = {'webUILAN': true};
      _webStatus = {'webUIHost': '0.0.0.0', 'webUIPort': 4300, 'webUIOn': true};
      await refresh(tester);
      _webStatus = {..._webStatus, 'webUIPort': 4400};
      await refresh(tester);
      await scrollTo(tester, find.byKey(const Key('goproxy-pc-webui-apply')));
      expect(portText(tester), '4400');
    });

    testWidgets('Apply refuses a port that is none', (tester) async {
      await pumpPage(tester);
      await openSection(tester, 'Web UI');
      await tester.enterText(port(), '99999');
      await scrollTo(tester, find.byKey(const Key('goproxy-pc-webui-apply')));
      await tester.tap(find.byKey(const Key('goproxy-pc-webui-apply')));
      await tester.pumpAndSettle();
      expect(find.text('Enter a valid port'), findsOneWidget);
      expect(fake.calls, isEmpty);
    });
  });

  group('jobs', () {
    Future<void> startUpdate(WidgetTester tester) async {
      await tester.tap(find.text('Single steps'));
      await tester.pumpAndSettle();
      await scrollTo(tester, find.byKey(const Key('goproxy-pc-update')));
      await tester.tap(find.byKey(const Key('goproxy-pc-update')));
      await tester.pumpAndSettle();
    }

    GpJob job(String id, {bool done = false, String line = 'working'}) =>
        GpJob.fromJson({
          'job': {
            'id': id,
            'action': 'update',
            'done': done,
            'ok': done,
            'lines': [line],
          },
        });

    testWidgets('one that ends keeps the ticks which are not saved yet', (
      tester,
    ) async {
      await pumpPage(tester);
      await openSection(tester, 'Models');
      final glm = find.descendant(
        of: find.ancestor(of: find.text('GLM 9'), matching: find.byType(Row)),
        matching: find.byType(Checkbox),
      );
      await scrollTo(tester, glm);
      await tester.tap(glm);
      await tester.pumpAndSettle();
      expect(find.textContaining('2 of 2 on · not saved yet'), findsOneWidget);
      await tester.drag(pageScrollable(), const Offset(0, 3000));
      await tester.pumpAndSettle();
      await startUpdate(tester);
      await enterAdminPassword(tester, 'adminpw');
      await tester.pump(const Duration(milliseconds: 150));
      await tester.pumpAndSettle();
      expect(find.text('Done'), findsOneWidget);
      await scrollTo(tester, glm);
      expect(find.textContaining('2 of 2 on · not saved yet'), findsOneWidget);

      // Saved: the list is read again.
      final reads = fake.modelReads;
      fake.jobPolls = 0;
      await scrollTo(tester, find.byKey(const Key('goproxy-pc-models-save')));
      await tester.tap(find.byKey(const Key('goproxy-pc-models-save')));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 150));
      await tester.pumpAndSettle();
      expect(
        fake.calls.where((c) => c.startsWith('models ')).single,
        contains('glm-9'),
      );
      expect(fake.modelReads, reads + 1);
    });

    testWidgets('a slow answer is waited for and ends the job once', (
      tester,
    ) async {
      final answers = <Completer<GpJob>>[];
      fake.onJob = (id) {
        answers.add(Completer<GpJob>());
        return answers.last.future;
      };
      await pumpPage(tester);
      await startUpdate(tester);
      await tester.enterText(
        find.byKey(const Key('goproxy-admin-password')),
        'adminpw',
      );
      await tester.tap(find.byKey(const Key('goproxy-admin-password-ok')));
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(answers, hasLength(1)); // not one more every poll
      answers.single.complete(job('j1', done: true));
      await tester.pumpAndSettle();
      expect(fake.calls.where((c) => c == 'check'), hasLength(1));
      expect(find.text('Done'), findsOneWidget);
    });

    testWidgets('one that cannot be read says so, and can be tried again', (
      tester,
    ) async {
      fake.onJob = (_) async => throw const GoProxyException(0, 'no answer');
      await pumpPage(tester);
      await startUpdate(tester);
      await tester.enterText(
        find.byKey(const Key('goproxy-admin-password')),
        'adminpw',
      );
      await tester.tap(find.byKey(const Key('goproxy-admin-password-ok')));
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      await tester.pumpAndSettle(); // no spinner any more
      expect(find.text('Cannot follow this job'), findsOneWidget);
      expect(find.textContaining('no answer'), findsWidgets);
      expect(find.text('Waiting for output…'), findsNothing);

      fake.onJob = null;
      fake.jobPolls = 1; // done at the next read
      await tester.tap(find.byKey(const Key('goproxy-job-again')));
      await tester.pumpAndSettle();
      expect(find.text('Cannot follow this job'), findsNothing);
      expect(find.text('Done'), findsOneWidget);
    });

    testWidgets('one that cannot be read can be closed', (tester) async {
      fake.onJob = (_) async => throw const GoProxyException(0, 'no answer');
      await pumpPage(tester);
      await startUpdate(tester);
      await tester.enterText(
        find.byKey(const Key('goproxy-admin-password')),
        'adminpw',
      );
      await tester.tap(find.byKey(const Key('goproxy-admin-password-ok')));
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(
          of: find.byKey(const Key('goproxy-job-panel')),
          matching: find.byTooltip('Close'),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('goproxy-job-panel')), findsNothing);
      // The page is not held up by the job any more.
      expect(
        tester
            .widget<FilledButton>(find.byKey(const Key('goproxy-pc-setup')))
            .onPressed,
        isNotNull,
      );
    });
  });

  testWidgets('rename and remove (with GoProxy\'s key)', (tester) async {
    await pumpPage(tester);
    await tester.tap(find.byKey(const Key('goproxy-pc-rename')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('gp-prompt-field')), 'Desk');
    await tester.tap(find.byKey(const Key('gp-prompt-ok')));
    await tester.pumpAndSettle();
    await enterAdminPassword(tester, 'adminpw');
    expect(fake.calls, contains('rename Desk'));

    await openSection(tester, 'Remove');
    await scrollTo(tester, find.byKey(const Key('goproxy-pc-remove')));
    await tester.tap(find.byKey(const Key('goproxy-pc-remove')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('gp-confirm-ok')));
    await tester.pumpAndSettle();
    expect(fake.calls, contains('delete removeKey=true'));
    expect(find.byType(PcPage), findsNothing); // popped
  });

  testWidgets('Add PC: details → host key → SSH password once → done', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1080, 2600);
    tester.view.devicePixelRatio = 2.6;
    addTearDown(tester.view.reset);
    GpMachine? result;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: FilledButton(
              onPressed: () async {
                result = await Navigator.of(context).push<GpMachine>(
                  MaterialPageRoute(builder: (_) => AddPcPage(controller: gp)),
                );
              },
              child: const Text('add'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('add'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('goproxy-addpc-name')), 'New');
    await tester.enterText(
      find.byKey(const Key('goproxy-addpc-host')),
      '192.168.1.40',
    );
    await tester.enterText(find.byKey(const Key('goproxy-addpc-user')), 'me');
    await tester.tap(find.byKey(const Key('goproxy-addpc-next')));
    // The progress bar animates behind the password dialog: no settle.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await enterAdminPassword(tester, 'adminpw');
    expect(fake.calls, contains('add New 192.168.1.40 22 me'));
    expect(find.text('SHA256:new'), findsOneWidget);

    await tester.tap(find.byKey(const Key('goproxy-addpc-confirm')));
    await tester.pumpAndSettle();
    expect(fake.calls, contains('hostkey SHA256:new'));

    await tester.enterText(
      find.byKey(const Key('goproxy-addpc-sshpw')),
      'sshpw',
    );
    await tester.tap(find.byKey(const Key('goproxy-addpc-install')));
    await tester.pumpAndSettle();
    expect(fake.calls, containsAll(['install-key sshpw', 'check']));
    expect(find.text('Connected'), findsOneWidget);

    await tester.tap(find.byKey(const Key('goproxy-addpc-done')));
    await tester.pumpAndSettle();
    expect(result?.id, 'm1');
  });

  testWidgets('Add PC: a port that is no port is not sent as 22', (
    tester,
  ) async {
    await tester.pumpWidget(MaterialApp(home: AddPcPage(controller: gp)));
    await tester.enterText(
      find.byKey(const Key('goproxy-addpc-host')),
      '192.0.2.40',
    );
    await tester.enterText(find.byKey(const Key('goproxy-addpc-user')), 'me');
    final port = find.byKey(const Key('goproxy-addpc-port'));
    for (final typed in ['22o2', '', '70000']) {
      await tester.enterText(port, typed);
      await tester.tap(find.byKey(const Key('goproxy-addpc-next')));
      await tester.pumpAndSettle();
      expect(find.text('Enter a valid port'), findsOneWidget, reason: typed);
      expect(find.byKey(const Key('goproxy-admin-password')), findsNothing);
    }
    await tester.enterText(port, '2202');
    await tester.pump();
    expect(find.text('Enter a valid port'), findsNothing);
  });

  testWidgets('one PC that cannot be checked does not end the round', (
    tester,
  ) async {
    await gp.withWeb(() async => const GoProxyPassword('adminpw'), (
      _,
      _,
    ) async {
      return true;
    });
    fake.checkFails = {'m1'};
    await tester.pumpWidget(
      MaterialApp(
        home: PcListTab(controller: gp, onOpenPc: (_) async {}),
      ),
    );
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 61));
    await tester.pumpAndSettle();
    expect(fake.checked, ['m1', 'm2']);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a slow setup: one dialog, and the button says it runs', (
    tester,
  ) async {
    final pcs = Completer<void>();
    fake.machinesWait = pcs.future;
    await pumpPage(tester);
    final setup = find.byKey(const Key('goproxy-pc-setup'));
    await tester.tap(setup);
    await tester.pump(const Duration(milliseconds: 100));
    expect(
      find.descendant(
        of: setup,
        matching: find.byType(CircularProgressIndicator),
      ),
      findsOneWidget,
    );
    await tester.tap(setup, warnIfMissed: false);
    await tester.pump(const Duration(milliseconds: 100));
    pcs.complete();
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('goproxy-setup-start')), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('goproxy-setup-start')), findsNothing);
  });

  testWidgets('Update everything: what changes, then every PC', (tester) async {
    _dshTop = {
      'opencodeUpdate': '2.6.7',
      'work': {
        'opencode': {'open': 1, 'since': '2026-12-18T11:00:00Z'},
      },
    };
    await tester.pumpWidget(
      MaterialApp(
        home: PcListTab(controller: gp, onOpenPc: (_) async {}),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('goproxy-update-all')));
    await tester.pumpAndSettle();
    expect(find.textContaining('opencode 2.5.3 → 2.6.7'), findsNWidgets(2));
    expect(find.textContaining('Working now'), findsNWidgets(2));
    await tester.tap(find.byKey(const Key('goproxy-busy-idle')));
    await tester.pumpAndSettle();
    await enterAdminPassword(tester, 'adminpw');
    expect(fake.calls, contains('update all when idle'));
    expect(
      find.text('Started on Office. Left out: Laptop (offline).'),
      findsOneWidget,
    );
  });

  group('DeepSeek Harness (DSH)', () {
    Future<void> tapKey(WidgetTester tester, String key) async {
      final f = find.byKey(Key(key));
      await scrollTo(tester, f);
      await tester.tap(f);
      await tester.pumpAndSettle();
    }

    Future<void> startDialog(WidgetTester tester) async {
      final start = find.byKey(const Key('goproxy-dsh-start'));
      await tester.ensureVisible(start);
      await tester.tap(start);
      await tester.pumpAndSettle();
    }

    testWidgets('DSH section shows Set up DSH for a PC without DSH', (
      tester,
    ) async {
      await pumpPage(tester);
      final setup = find.byKey(const Key('goproxy-pc-dsh-setup'));
      await scrollTo(tester, setup);
      expect(
        find.descendant(of: setup, matching: find.text('Set up DSH')),
        findsOneWidget,
      );
      expect(find.text('Not installed'), findsOneWidget);
      expect(find.byKey(const Key('goproxy-pc-dsh-update')), findsNothing);
    });

    testWidgets('Connect to GoProxy when installed but not connected', (
      tester,
    ) async {
      _dshStatus = {..._dshInstalled, 'dshConnected': false};
      await pumpPage(tester);
      final setup = find.byKey(const Key('goproxy-pc-dsh-setup'));
      await scrollTo(tester, setup);
      expect(
        find.descendant(of: setup, matching: find.text('Connect to GoProxy')),
        findsOneWidget,
      );
      expect(find.textContaining('not connected to GoProxy'), findsOneWidget);
      expect(find.text('Web UI on 192.168.1.30:3080'), findsOneWidget);
    });

    testWidgets('Open DSH calls onOpenDsh when openable', (tester) async {
      _dshStatus = {..._dshInstalled, 'dshConnected': true};
      final opened = <String>[];
      await pumpPage(tester, onOpenDsh: (m) async => opened.add(m.id));
      await tapKey(tester, 'goproxy-pc-dsh-open');
      expect(opened, ['m1']);
    });

    testWidgets('Set up DSH sends mcpAllMachines when GoProxy supports it', (
      tester,
    ) async {
      await pumpPage(tester);
      await tapKey(tester, 'goproxy-pc-dsh-setup');
      expect(find.text('Set up DSH'), findsWidgets);
      final all = tester.widget<CheckboxListTile>(
        find.byKey(const Key('goproxy-dsh-mcp-all')),
      );
      expect(all.value, isTrue);
      await startDialog(tester);
      await enterAdminPassword(tester, 'adminpw');
      expect(fake.calls, contains('action dsh-setup null kimi-k3'));
      expect(fake.calls, contains('mcp-all true admin=adminpw'));
      expect(fake.calls.where((c) => c.startsWith('mcp-on')), isEmpty);
      expect(find.byKey(const Key('goproxy-job-panel')), findsOneWidget);
    });

    testWidgets('falls back to every confirmed PC id when it does not', (
      tester,
    ) async {
      fake.allPcsSupported = false;
      await pumpPage(tester);
      await tapKey(tester, 'goproxy-pc-dsh-setup');
      expect(
        find.text('This GoProxy gives access to the PCs it has now.'),
        findsOneWidget,
      );
      await startDialog(tester);
      await enterAdminPassword(tester, 'adminpw');
      expect(fake.calls, contains('mcp [m1, m2] admin=adminpw'));
      expect(fake.calls.where((c) => c.startsWith('mcp-all')), isEmpty);
    });

    testWidgets('turns MCP on first when it is off', (tester) async {
      fake.mcpEnabled = false;
      await pumpPage(tester);
      await tapKey(tester, 'goproxy-pc-dsh-setup');
      await startDialog(tester);
      await enterAdminPassword(tester, 'adminpw');
      final on = fake.calls.indexOf('mcp-on true admin=adminpw');
      final setup = fake.calls.indexOf('action dsh-setup null kimi-k3');
      expect(on, greaterThanOrEqualTo(0));
      expect(setup, greaterThan(on));
    });

    testWidgets('No access on a PC without access sends no mcp fields', (
      tester,
    ) async {
      fake.mcpEnabled = false;
      await pumpPage(tester);
      await tapKey(tester, 'goproxy-pc-dsh-setup');
      await tester.tap(find.byKey(const Key('goproxy-dsh-mcp-all')));
      await tester.pump();
      await startDialog(tester);
      await enterAdminPassword(tester, 'adminpw');
      expect(fake.calls, contains('action dsh-setup null kimi-k3'));
      expect(
        fake.calls.where((c) => c.startsWith('mcp')),
        isEmpty,
        reason: '${fake.calls}',
      );
    });

    testWidgets('only the ticked PCs', (tester) async {
      await pumpPage(tester);
      await tapKey(tester, 'goproxy-pc-dsh-setup');
      await tester.tap(find.byKey(const Key('goproxy-dsh-mcp-all')));
      await tester.pump();
      final m2 = find.byKey(const Key('goproxy-dsh-mcp-m2'));
      await tester.ensureVisible(m2);
      await tester.tap(m2);
      await tester.pump();
      await startDialog(tester);
      await enterAdminPassword(tester, 'adminpw');
      expect(fake.calls, contains('mcp [m2] admin=adminpw'));
    });

    testWidgets(
      'successful dsh-setup job updates what codeview has of the PC',
      (tester) async {
        final refreshed = <String>[];
        await pumpPage(
          tester,
          onRefreshPc: (machine) async {
            refreshed.add(machine.id);
            return 'updated Office · DSH';
          },
        );
        await tapKey(tester, 'goproxy-pc-dsh-setup');
        await startDialog(tester);
        await enterAdminPassword(tester, 'adminpw');
        await tester.pump(const Duration(milliseconds: 150));
        await tester.pumpAndSettle();
        expect(refreshed, ['m1']);
        expect(find.text('updated Office · DSH'), findsOneWidget);
      },
    );

    testWidgets('Disconnect asks first', (tester) async {
      _dshStatus = {..._dshInstalled, 'dshConnected': true};
      await pumpPage(tester);
      await tapKey(tester, 'goproxy-pc-dsh-disconnect');
      expect(find.byKey(const Key('gp-confirm-ok')), findsOneWidget);
      await tester.tap(find.byKey(const Key('gp-confirm-ok')));
      await tester.pumpAndSettle();
      await enterAdminPassword(tester, 'adminpw');
      expect(fake.calls, contains('action dsh-disconnect null null'));
    });

    testWidgets('a web UI only on the PC itself opens through GoProxy', (
      tester,
    ) async {
      _dshStatus = {
        ..._dshInstalled,
        'dshConnected': true,
        'dshListen': '127.0.0.1:3080',
        'dshWebOn': false,
      };
      final opened = <String>[];
      await pumpPage(tester, onOpenDsh: (m) async => opened.add(m.id));
      expect(
        find.text('Web UI on the PC itself, opened through GoProxy'),
        findsOneWidget,
      );
      await tapKey(tester, 'goproxy-pc-dsh-open');
      expect(opened, ['m1']);
    });

    testWidgets('a PC at work: the restart waits when the user says so', (
      tester,
    ) async {
      _dshStatus = {..._dshInstalled, 'dshConnected': true};
      _dshTop = {
        'work': {
          'dsh': {'open': 2, 'since': '2026-12-18T11:00:00Z'},
        },
      };
      await pumpPage(tester);
      await tapKey(tester, 'goproxy-pc-dsh-restart');
      expect(find.textContaining('DSH on Office is working'), findsOneWidget);
      expect(find.textContaining('2 open requests'), findsOneWidget);
      await tester.tap(find.byKey(const Key('goproxy-busy-cancel')));
      await tester.pumpAndSettle();
      expect(fake.calls, isEmpty);

      await tapKey(tester, 'goproxy-pc-dsh-restart');
      await tester.tap(find.byKey(const Key('goproxy-busy-idle')));
      await tester.pumpAndSettle();
      await enterAdminPassword(tester, 'adminpw');
      expect(fake.calls, ['action dsh-restart null null when idle']);
      expect(find.byKey(const Key('goproxy-job-panel')), findsNothing);
      expect(
        find.text('Restart web UI starts when the PC is idle.'),
        findsOneWidget,
      );

      await tapKey(tester, 'goproxy-pc-dsh-restart');
      await tester.tap(find.byKey(const Key('goproxy-busy-now')));
      await tester.pumpAndSettle();
      expect(fake.calls, contains('action dsh-restart null null'));
      expect(find.byKey(const Key('goproxy-job-panel')), findsOneWidget);
    });

    testWidgets('only the program that restarts matters', (tester) async {
      _dshStatus = {..._dshInstalled, 'dshConnected': true};
      _dshTop = {
        'work': {
          'opencode': {'open': 1, 'since': '2026-12-18T11:00:00Z'},
        },
      };
      await pumpPage(tester);
      await tapKey(tester, 'goproxy-pc-dsh-restart');
      await enterAdminPassword(tester, 'adminpw');
      expect(fake.calls, contains('action dsh-restart null null'));
    });

    testWidgets('a kept terminal: back to it, a new one, or end it', (
      tester,
    ) async {
      _dshTop = {
        'terminals': [
          {
            'id': 't1',
            'started': '2026-12-18T09:00:00Z',
            'left': '2026-12-18T09:30:00Z',
          },
          {
            'id': 't2',
            'started': '2026-12-18T08:00:00Z',
            'left': '2026-12-18T10:30:00Z',
          },
        ],
      };
      Future<String> opened(String button) async {
        await tester.tap(find.byKey(Key(button)));
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
        tester.takeException(); // no webview in this test
        final page = tester.widget<TerminalPage>(find.byType(TerminalPage));
        tester.state<NavigatorState>(find.byType(Navigator).first).pop();
        await tester.pumpAndSettle();
        tester.takeException();
        return page.terminal;
      }

      await pumpPage(tester);
      expect(find.text('Back to terminal'), findsOneWidget);
      // The one left last.
      expect(await opened('goproxy-pc-terminal'), 't2');
      expect(await opened('goproxy-pc-terminal-new'), '');
      expect(await opened('goproxy-terminal-go-t1'), 't1');

      // GoProxy notices a moment later that the window is gone.
      final kept = _dshTop;
      await tester.tap(find.byKey(const Key('goproxy-pc-terminal')));
      await tester.pump(const Duration(seconds: 1));
      tester.takeException();
      _dshTop = {
        'terminals': [
          {'id': 't1', 'started': '2026-12-18T09:00:00Z', 'open': true},
        ],
      };
      tester.state<NavigatorState>(find.byType(Navigator).first).pop();
      await tester.pump(const Duration(milliseconds: 300));
      _dshTop = kept;
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(find.text('Terminal, open now'), findsNothing);

      await tester.tap(find.byKey(const Key('goproxy-terminal-end-t1')));
      await tester.pumpAndSettle();
      expect(find.textContaining('What runs in it stops'), findsOneWidget);
      await tester.tap(find.text('End terminal').last);
      await tester.pumpAndSettle();
      await enterAdminPassword(tester, 'adminpw');
      expect(fake.calls, contains('end t1'));
      expect(find.text('Terminal'), findsOneWidget);
    });

    testWidgets('an action that waits: do it now, or cancel', (tester) async {
      const waiting = {
        'waitingJob': {'id': 'w1', 'action': 'dsh-update'},
      };
      _dshTop = waiting;
      await pumpPage(tester);
      expect(find.text('Update DSH'), findsOneWidget);
      expect(find.text('Waits for an idle PC'), findsOneWidget);
      await tester.tap(find.byKey(const Key('goproxy-wait-cancel')));
      await tester.pumpAndSettle();
      await enterAdminPassword(tester, 'adminpw');
      expect(fake.calls, contains('wait w1 cancel'));
      expect(find.text('Waits for an idle PC'), findsNothing);
      expect(find.byKey(const Key('goproxy-job-panel')), findsNothing);

      _dshTop = waiting;
      await tester.tap(find.byTooltip('Refresh'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('goproxy-wait-now')));
      await tester.pumpAndSettle();
      expect(fake.calls, contains('wait w1 now'));
      expect(find.byKey(const Key('goproxy-job-panel')), findsOneWidget);
    });

    testWidgets('go back to the version before, keep running after a logout', (
      tester,
    ) async {
      _dshStatus = {
        ..._dshInstalled,
        'dshConnected': true,
        'dshPrevious': '0.2.0',
        'dshStopsAtLogout': true,
      };
      await pumpPage(tester);
      await tapKey(tester, 'goproxy-pc-dsh-linger');
      await enterAdminPassword(tester, 'adminpw');
      expect(fake.calls, contains('action dsh-linger null null'));
      await tester.pump(const Duration(milliseconds: 150));
      await tester.pumpAndSettle();

      final back = find.byKey(const Key('goproxy-pc-dsh-rollback'));
      await scrollTo(tester, back);
      expect(
        find.descendant(of: back, matching: find.text('Go back to 0.2.0')),
        findsOneWidget,
      );
      await tapKey(tester, 'goproxy-pc-dsh-rollback');
      await tester.tap(find.byKey(const Key('gp-confirm-ok')));
      await tester.pumpAndSettle();
      expect(fake.calls, contains('action dsh-rollback null null'));
    });

    testWidgets("DSH's own settings replace GoProxy's provider: said, with "
        'what to do', (tester) async {
      _dshStatus = {
        ..._dshInstalled,
        'dshConnected': true,
        'dshOverridden': true,
      };
      await pumpPage(tester);
      expect(find.textContaining('DSH cannot use GoProxy'), findsOneWidget);
      expect(find.textContaining('cordis.patch.yml'), findsOneWidget);
      // The other one is opencode's.
      expect(find.textContaining('Connected to GoProxy ·'), findsOneWidget);
    });

    testWidgets('a newer version is named', (tester) async {
      _dshStatus = {..._dshInstalled, 'dshConnected': true};
      _dshTop = {'dshUpdate': '0.4.0', 'opencodeUpdate': '2.6.7'};
      await pumpPage(tester);
      expect(find.textContaining('0.4.0 available'), findsOneWidget);
      expect(find.textContaining('2.6.7 available'), findsOneWidget);
    });

    testWidgets('Restart web UI and Update DSH run as jobs', (tester) async {
      _dshStatus = {..._dshInstalled, 'dshConnected': true};
      await pumpPage(tester);
      await tapKey(tester, 'goproxy-pc-dsh-restart');
      await enterAdminPassword(tester, 'adminpw');
      expect(fake.calls, contains('action dsh-restart null null'));
    });

    testWidgets('opencode Setup offers All PCs', (tester) async {
      await pumpPage(tester);
      await tester.tap(find.byKey(const Key('goproxy-pc-setup')));
      await tester.pumpAndSettle();
      final all = find.byKey(const Key('goproxy-setup-mcp-all'));
      expect(tester.widget<CheckboxListTile>(all).value, isFalse);
      await tester.tap(all);
      await tester.pump();
      expect(find.byKey(const Key('goproxy-setup-mcp-m2')), findsNothing);
      await tester.enterText(
        find.byKey(const Key('goproxy-setup-password')),
        'webpass123',
      );
      final start = find.byKey(const Key('goproxy-setup-start'));
      await tester.ensureVisible(start);
      await tester.tap(start);
      await tester.pumpAndSettle();
      await enterAdminPassword(tester, 'adminpw');
      expect(fake.calls, contains('mcp-all true admin=adminpw'));
    });

    testWidgets('Set up again keeps the access as it is', (tester) async {
      fake.mcpEnabled = false;
      _dshTop = {
        'dshMCPMachines': ['m2'],
      };
      _dshStatus = {..._dshInstalled, 'dshConnected': true};
      await pumpPage(tester);
      await tapKey(tester, 'goproxy-pc-dsh-setup');
      expect(
        tester
            .widget<CheckboxListTile>(
              find.byKey(const Key('goproxy-dsh-mcp-all')),
            )
            .value,
        isFalse,
      );
      expect(
        tester
            .widget<CheckboxListTile>(
              find.byKey(const Key('goproxy-dsh-mcp-m2')),
            )
            .value,
        isTrue,
      );
      await startDialog(tester);
      await enterAdminPassword(tester, 'adminpw');
      expect(fake.calls, contains('action dsh-setup null kimi-k3'));
      // Unchanged: no MCP fields, and GoProxy's MCP switch stays off.
      expect(
        fake.calls.where((c) => c.startsWith('mcp')),
        isEmpty,
        reason: '${fake.calls}',
      );
    });

    testWidgets('a connected DSH without access defaults to no access', (
      tester,
    ) async {
      _dshStatus = {..._dshInstalled, 'dshConnected': true};
      await pumpPage(tester);
      await tapKey(tester, 'goproxy-pc-dsh-setup');
      expect(
        tester
            .widget<CheckboxListTile>(
              find.byKey(const Key('goproxy-dsh-mcp-all')),
            )
            .value,
        isFalse,
      );
    });

    testWidgets('without the PC list the access is left as it is', (
      tester,
    ) async {
      _dshTop = {'dshMCPAllMachines': true};
      _dshStatus = {..._dshInstalled, 'dshConnected': true};
      fake.machinesFail = true;
      await pumpPage(tester);
      await tapKey(tester, 'goproxy-pc-dsh-setup');
      await startDialog(tester);
      await enterAdminPassword(tester, 'adminpw');
      expect(fake.calls, contains('action dsh-setup null kimi-k3'));
      expect(
        fake.calls.where((c) => c.startsWith('mcp')),
        isEmpty,
        reason: '${fake.calls}',
      );
    });

    testWidgets('Setup OpenCode with unchanged access leaves MCP alone', (
      tester,
    ) async {
      fake.mcpEnabled = false;
      _dshTop = {
        'mcpMachines': ['m2'],
      };
      await pumpPage(tester);
      await tester.tap(find.byKey(const Key('goproxy-pc-setup')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('goproxy-setup-password')),
        'webpass123',
      );
      final start = find.byKey(const Key('goproxy-setup-start'));
      await tester.ensureVisible(start);
      await tester.tap(start);
      await tester.pumpAndSettle();
      await enterAdminPassword(tester, 'adminpw');
      expect(fake.calls, contains('action setup webpass123 kimi-k3'));
      expect(
        fake.calls.where((c) => c.startsWith('mcp')),
        isEmpty,
        reason: '${fake.calls}',
      );
    });
  });
}
