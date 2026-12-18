import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:codeview/data/settings_store.dart';
import 'package:codeview/goproxy/goproxy_client.dart';
import 'package:codeview/goproxy/goproxy_connection.dart';
import 'package:codeview/goproxy/goproxy_controller.dart';
import 'package:codeview/goproxy/goproxy_models.dart';
import 'package:codeview/goproxy/ui/pc_pages.dart';

Map<String, Object?> _pcJson({bool confirmed = true, bool changed = false}) => {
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
  },
};

/// One fake for the device token and the web session.
class _Fake extends GoProxyClient {
  _Fake() : super(adminUrl: 'http://gp');

  bool confirmed = true;
  final calls = <String>[];
  int jobPolls = 0;
  bool recentPassword = false;
  bool mcpRecheck = false;

  @override
  Future<List<GpMachine>> machines() async => [
    GpMachine.fromJson(_pcJson()),
    GpMachine.fromJson({..._pcJson(), 'id': 'm2', 'name': 'Laptop'}),
  ];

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
    return GpMachine.fromJson(_pcJson());
  }

  @override
  Future<void> renameMachine(String id, String name) async =>
      calls.add('rename $name');

  @override
  Future<void> deleteMachine(String id, {bool removeKey = false}) async =>
      calls.add('delete removeKey=$removeKey');

  @override
  Future<GpMachineModels> machineModels(String id) async =>
      GpMachineModels.fromJson({
        'models': [
          {'id': 'kimi-k3', 'name': 'Kimi K3', 'on': true},
        ],
        'default': 'kimi-k3',
        'set': true,
      });

  @override
  Future<String> startMachineAction(
    String id,
    String action, {
    Map<String, Object?> body = const {},
  }) async {
    calls.add('action $action ${body['password']} ${body['defaultModel']}');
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
  Future<GpJob> machineJob(String id, String jobId) async {
    jobPolls++;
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

  Future<void> pumpPage(WidgetTester tester) async {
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
}
