import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:codeview/data/settings_store.dart';
import 'package:codeview/goproxy/goproxy_client.dart';
import 'package:codeview/goproxy/goproxy_connect.dart';
import 'package:codeview/goproxy/goproxy_connection.dart';
import 'package:codeview/goproxy/goproxy_controller.dart';
import 'package:codeview/goproxy/goproxy_import.dart';
import 'package:codeview/goproxy/goproxy_models.dart';
import 'package:codeview/goproxy/ui/goproxy_settings_tab.dart';

class _FakeClient extends GoProxyClient {
  _FakeClient() : super(adminUrl: 'http://gp');
  final revoked = <String>[];

  @override
  Future<GpState> state() async => GpState.fromJson({
    'version': '1.0.0',
    'health5m': {'level': 'green', 'requests': 3},
    'accounts': [
      {'id': 'a', 'name': 'A', 'enabled': true, 'state': 'ok'},
    ],
  });

  @override
  Future<void> revokeDeviceToken(String id) async => revoked.add(id);
}

const _conn = GoProxyConnection(
  adminUrl: 'http://192.168.1.20:4881',
  proxyUrl: 'http://192.168.1.20:4880',
  deviceToken: 'gpx_1',
  deviceTokenId: 't1',
);

PcImportPlan _plan() => const PcImportPlan(
  servers: [],
  added: ['Office PC'],
  updated: [],
  unchanged: [],
  skipped: {},
);

void main() {
  late SettingsStore store;
  late _FakeClient client;
  late GoProxyController controller;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    store = SettingsStore();
    client = _FakeClient();
    controller = GoProxyController(store: store, clientFor: (_) => client);
  });

  Future<void> pump(WidgetTester tester, Widget tab) async {
    tester.view.physicalSize = const Size(1080, 2600);
    tester.view.devicePixelRatio = 2.6;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: tab)));
    await tester.pumpAndSettle();
  }

  testWidgets('connect: one login, PCs imported with the fresh session, AI '
      'editing configured; only the device token is kept', (tester) async {
    String? sentPassword, importSession, aiFor;
    await pump(
      tester,
      GoProxySettingsTab(
        controller: controller,
        connect:
            ({
              required address,
              required username,
              required password,
              required deviceName,
            }) async {
              sentPassword = password;
              expect(address, '192.168.1.20');
              expect(username, 'admin');
              return const GoProxyConnectResult(
                connection: _conn,
                sessionToken: 'sess',
              );
            },
        onImportPcs: (session, adminPassword) async {
          importSession = session.token;
          return _plan();
        },
        configureAi: (connection) async {
          aiFor = connection.proxyUrl;
          return 'deepseek-v4.1-flash';
        },
      ),
    );

    await tester.enterText(
      find.byKey(const Key('goproxy-address')),
      '192.168.1.20',
    );
    await tester.enterText(find.byKey(const Key('goproxy-password')), 'pw');
    await tester.tap(find.byKey(const Key('goproxy-connect')));
    await tester.pumpAndSettle();

    expect(sentPassword, 'pw');
    expect(importSession, 'sess');
    expect(aiFor, 'http://192.168.1.20:4880');
    expect((await store.loadGoProxy()).deviceToken, 'gpx_1');
    expect(find.textContaining('added Office PC'), findsOneWidget);
    expect(find.textContaining('deepseek-v4.1-flash'), findsOneWidget);
    // Now shows the connected view.
    expect(find.byKey(const Key('goproxy-disconnect')), findsOneWidget);
  });

  testWidgets('the options can be switched off', (tester) async {
    var imported = false, configured = false;
    await pump(
      tester,
      GoProxySettingsTab(
        controller: controller,
        connect:
            ({
              required address,
              required username,
              required password,
              required deviceName,
            }) async => const GoProxyConnectResult(
              connection: _conn,
              sessionToken: 'sess',
            ),
        onImportPcs: (session, adminPassword) async {
          imported = true;
          return _plan();
        },
        configureAi: (connection) async {
          configured = true;
          return 'm';
        },
      ),
    );
    await tester.enterText(find.byKey(const Key('goproxy-address')), 'gp');
    await tester.enterText(find.byKey(const Key('goproxy-password')), 'pw');
    await tester.tap(find.byKey(const Key('goproxy-import-pcs')));
    await tester.tap(find.byKey(const Key('goproxy-use-ai')));
    await tester.tap(find.byKey(const Key('goproxy-connect')));
    await tester.pumpAndSettle();
    expect(imported, isFalse);
    expect(configured, isFalse);
  });

  testWidgets('a failed connect shows the reason and stores nothing', (
    tester,
  ) async {
    await pump(
      tester,
      GoProxySettingsTab(
        controller: controller,
        connect:
            ({
              required address,
              required username,
              required password,
              required deviceName,
            }) async =>
                throw const GoProxyException(401, 'Invalid credentials.'),
      ),
    );
    await tester.enterText(find.byKey(const Key('goproxy-address')), 'gp');
    await tester.enterText(find.byKey(const Key('goproxy-password')), 'bad');
    await tester.tap(find.byKey(const Key('goproxy-connect')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Invalid credentials.'), findsOneWidget);
    expect((await store.loadGoProxy()).isConfigured, isFalse);
  });

  testWidgets('connected: status shown; Disconnect revokes and forgets', (
    tester,
  ) async {
    await store.setGoProxy(_conn);
    await controller.load();
    await pump(tester, GoProxySettingsTab(controller: controller));
    expect(find.textContaining('192.168.1.20'), findsWidgets);
    expect(find.textContaining('GoProxy 1.0.0'), findsOneWidget);

    await tester.tap(find.byKey(const Key('goproxy-disconnect')));
    await tester.pumpAndSettle();
    expect(client.revoked, ['t1']);
    expect(find.byKey(const Key('goproxy-connect')), findsOneWidget);
  });

  testWidgets('connected: re-import asks the admin password, logs in once, '
      'never stores it', (tester) async {
    await store.setGoProxy(_conn);
    await controller.load();
    String? loginUser, loginPassword, importPassword, importSession;
    await pump(
      tester,
      GoProxySettingsTab(
        controller: controller,
        login: (adminUrl, username, password) async {
          loginUser = username;
          loginPassword = password;
          return const GoProxyLogin(token: 'sess2', mustChangePassword: false);
        },
        onImportPcs: (session, adminPassword) async {
          importSession = session.token;
          importPassword = adminPassword;
          return _plan();
        },
      ),
    );
    await tester.tap(find.byKey(const Key('goproxy-reimport')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('goproxy-admin-password')),
      'pw2',
    );
    await tester.tap(find.byKey(const Key('goproxy-admin-password-ok')));
    await tester.pumpAndSettle();
    expect(loginUser, 'admin');
    expect(loginPassword, 'pw2');
    expect(importSession, 'sess2');
    expect(importPassword, 'pw2');
    expect(find.textContaining('added Office PC'), findsOneWidget);
    final prefs = await SharedPreferences.getInstance();
    expect(
      prefs.getKeys().map(prefs.get).whereType<String>(),
      isNot(contains('pw2')),
    );
  });
}
