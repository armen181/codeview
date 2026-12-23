import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:codeview/data/server_store.dart';
import 'package:codeview/data/settings_store.dart';
import 'package:codeview/goproxy/goproxy_client.dart';
import 'package:codeview/goproxy/goproxy_connection.dart';
import 'package:codeview/goproxy/goproxy_controller.dart';
import 'package:codeview/goproxy/goproxy_models.dart';
import 'package:codeview/goproxy/ui/goproxy_screen.dart';
import 'package:codeview/goproxy/ui/pc_pages.dart';
import 'package:codeview/models/server.dart';
import 'package:codeview/screens/home_screen.dart';
import 'package:codeview/widgets/webview_controls.dart';

Widget _fakeWebView(Server server, WebViewControls? controls) =>
    ColoredBox(key: ValueKey('webview-${server.id}'), color: Colors.black);

class _FakeGoProxy extends GoProxyClient {
  _FakeGoProxy() : super(adminUrl: 'http://gp');
  int stateCalls = 0;
  bool paused = false;

  /// The PC also runs DSH with its web UI on the LAN.
  bool dsh = false;

  /// Its web UI answers only on the PC itself.
  bool dshLocal = false;

  @override
  Future<String> dshOpen(String id, {String? password}) async =>
      'http://gp:4883/pc/$id/dsh/?gp_ticket=t';

  @override
  Future<GpState> state() async {
    stateCalls++;
    return GpState.fromJson({
      'version': '1.0.0',
      'routing': {'paused': paused},
      'health5m': {'level': 'green', 'requests': 7},
      'accounts': [
        {
          'id': 'a',
          'name': 'A',
          'enabled': true,
          'state': 'ok',
          'quota': {
            'rolling': {'percent': 82.4},
            'weekly': {'percent': 40.0},
          },
        },
        {'id': 'b', 'name': 'B', 'enabled': true, 'state': 'ok'},
      ],
    });
  }

  /// The PC takes its time to say its password.
  Completer<void>? slow;

  @override
  Future<String?> webUiPassword(String id, {String? adminPassword}) async {
    await slow?.future;
    return 'web-ui-pw';
  }

  @override
  Future<GpMachineDetail> machine(String id) async => GpMachineDetail(
    machine: (await machines()).first,
    activity: const [],
    headerTimeoutEffectiveSec: 0,
  );

  @override
  Future<List<GpUser>> users() async => const [];

  @override
  Future<List<GpMachine>> machines() async => GpMachine.listFromJson({
    'machines': [
      {
        'id': 'm1',
        'name': 'Office PC',
        'host': '192.168.1.30',
        'confirmed': true,
        'status': {
          'online': true,
          'checked': '2026-12-18T11:00:00Z',
          'opencodeVersion': '2.5.3',
          'webUIHost': '0.0.0.0',
          'webUIOn': true,
          if (dsh) ...{
            'dshVersion': '0.3.0-rc.4',
            'dshListen': dshLocal ? '127.0.0.1:3080' : '192.168.1.30:3080',
            'dshWebOn': !dshLocal,
            'dshConnected': true,
          },
        },
      },
    ],
  });
}

Future<void> _openDrawer(WidgetTester tester) async {
  await tester.timedDragFrom(
    const Offset(180, 100),
    const Offset(130, 0),
    const Duration(milliseconds: 300),
  );
  await tester.pumpAndSettle();
}

void main() {
  late SettingsStore settingsStore;
  late ServerStore serverStore;
  late _FakeGoProxy fake;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    settingsStore = SettingsStore();
    serverStore = ServerStore();
    fake = _FakeGoProxy();
  });

  Future<GoProxyController> pumpHome(
    WidgetTester tester, {
    bool connected = true,
    List<Server> servers = const [],
  }) async {
    if (connected) {
      await settingsStore.setGoProxy(
        const GoProxyConnection(
          adminUrl: 'http://gp:4881',
          proxyUrl: 'http://gp:4880',
          deviceToken: 'gpx_1',
        ),
      );
    }
    await serverStore.save(servers);
    final controller = GoProxyController(
      store: settingsStore,
      clientFor: (_) => fake,
      webClientFor: (_, _) => fake,
      login: (url, user, password) async =>
          const GoProxyLogin(token: 'sess', mustChangePassword: false),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: HomeScreen(
          store: serverStore,
          settingsStore: settingsStore,
          webViewBuilder: _fakeWebView,
          goProxyController: controller,
        ),
      ),
    );
    await tester.pumpAndSettle();
    return controller;
  }

  testWidgets('drawer: no GoProxy row until connected', (tester) async {
    await pumpHome(
      tester,
      connected: false,
      servers: const [Server(id: 'a', name: 'A', url: 'http://a:1')],
    );
    await _openDrawer(tester);
    expect(find.byKey(const Key('goproxy-drawer-row')), findsNothing);
  });

  testWidgets('drawer: live GoProxy summary, refreshed when it opens; tap '
      'opens the GoProxy screen', (tester) async {
    await pumpHome(
      tester,
      servers: const [Server(id: 'a', name: 'A', url: 'http://a:1')],
    );
    final before = fake.stateCalls;
    await _openDrawer(tester);
    expect(fake.stateCalls, greaterThan(before));
    expect(find.byKey(const Key('goproxy-drawer-row')), findsOneWidget);
    // The summary is the GoProxy button's tooltip (the dot shows health).
    expect(
      find.byWidgetPredicate(
        (w) =>
            w is Tooltip && (w.message ?? '').contains('2 of 2 accounts free'),
      ),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const Key('goproxy-drawer-row')));
    await tester.pumpAndSettle();
    expect(find.byType(GoProxyScreen), findsOneWidget);
  });

  testWidgets('Open on an imported PC switches to its server', (tester) async {
    await pumpHome(
      tester,
      servers: const [
        Server(id: 'a', name: 'A', url: 'http://a:1'),
        Server(
          id: 'goproxy-m1',
          name: 'Office PC',
          url: 'http://192.168.1.30:49374',
          password: 'p',
        ),
      ],
    );
    await _openDrawer(tester);
    await tester.tap(find.byKey(const Key('goproxy-drawer-row')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('PCs').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('goproxy-open-pc-m1')));
    await tester.pumpAndSettle();

    expect(find.byType(GoProxyScreen), findsNothing);
    // The PC's server is now the visible one.
    final stack = tester.widget<IndexedStack>(find.byType(IndexedStack).first);
    expect(stack.index, 1);
  });

  testWidgets('Open web UI on a PC\'s own page leaves every GoProxy page', (
    tester,
  ) async {
    await pumpHome(
      tester,
      servers: const [
        Server(id: 'a', name: 'A', url: 'http://a:1'),
        Server(
          id: 'goproxy-m1',
          name: 'Office PC',
          url: 'http://192.168.1.30:49374',
          password: 'p',
        ),
      ],
    );
    await _openDrawer(tester);
    await tester.tap(find.byKey(const Key('goproxy-drawer-row')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('PCs').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('goproxy-pc-m1')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Open web UI'));
    await tester.pumpAndSettle();

    expect(find.byType(PcPage), findsNothing);
    expect(find.byType(GoProxyScreen), findsNothing);
    final stack = tester.widget<IndexedStack>(find.byType(IndexedStack).first);
    expect(stack.index, 1);
  });

  testWidgets('Open DSH switches to the PC\'s DSH server, adding just that', (
    tester,
  ) async {
    fake.dsh = true;
    await pumpHome(
      tester,
      servers: const [Server(id: 'a', name: 'A', url: 'http://a:1')],
    );
    await _openDrawer(tester);
    await tester.tap(find.byKey(const Key('goproxy-drawer-row')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('PCs').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('goproxy-open-dsh-m1')));
    await tester.pumpAndSettle();
    // At its own address it needs no login of GoProxy.
    expect(find.byKey(const Key('goproxy-admin-password')), findsNothing);

    expect(find.byType(GoProxyScreen), findsNothing);
    final saved = await serverStore.load();
    expect(saved.map((s) => s.id), ['a', 'goproxy-dsh-m1']);
    final dsh = saved.last;
    expect(dsh.type, ServerType.dsh);
    expect(dsh.url, 'http://192.168.1.30:3080/');
    // The DSH server is the visible one.
    final stack = tester.widget<IndexedStack>(find.byType(IndexedStack).first);
    expect(saved[stack.index!].id, 'goproxy-dsh-m1');
  });

  testWidgets('Open DSH on a PC that now answers only there: its server moves '
      'to GoProxy', (tester) async {
    fake
      ..dsh = true
      ..dshLocal = true;
    await pumpHome(
      tester,
      servers: const [
        Server(id: 'a', name: 'A', url: 'http://a:1'),
        Server(
          id: 'goproxy-dsh-m1',
          name: 'My DSH',
          url: 'http://192.168.1.30:3080/',
          type: ServerType.dsh,
        ),
      ],
    );
    await _openDrawer(tester);
    await tester.tap(find.byKey(const Key('goproxy-drawer-row')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('PCs').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('goproxy-open-dsh-m1')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('goproxy-admin-password')),
      'adminpw',
    );
    await tester.tap(find.byKey(const Key('goproxy-admin-password-ok')));
    await tester.pumpAndSettle();

    final saved = await serverStore.load();
    final dsh = saved.singleWhere((s) => s.id == 'goproxy-dsh-m1');
    expect(dsh.url, 'http://gp:4883/pc/m1/dsh/');
    expect(dsh.name, 'My DSH');
    final stack = tester.widget<IndexedStack>(find.byType(IndexedStack).first);
    expect(saved[stack.index!].id, 'goproxy-dsh-m1');
  });

  // Bug: deleting the last server left the active index at -1; importing
  // the Remote PCs then filled the list, and every frame read
  // _servers[-1] ("RangeError: Only valid value is 0: -1").
  testWidgets('importing Remote PCs after the last server was deleted', (
    tester,
  ) async {
    await pumpHome(
      tester,
      servers: const [Server(id: 'a', name: 'A', url: 'http://a:1')],
    );
    await _openDrawer(tester);
    await tester.tap(find.byIcon(Icons.more_vert).first);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('server-delete')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    expect(await serverStore.load(), isEmpty);

    await tester.tap(find.byKey(const Key('goproxy-drawer-row')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('PCs').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('goproxy-import-all')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('pc-import-go')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('goproxy-admin-password')),
      'adminpw',
    );
    await tester.tap(find.byKey(const Key('goproxy-admin-password-ok')));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    final saved = await serverStore.load();
    expect(saved.single.id, 'goproxy-m1');
    expect(saved.single.password, 'web-ui-pw');
    expect(find.byKey(const ValueKey('webview-goproxy-m1')), findsOneWidget);
  });

  Future<void> openPcs(WidgetTester tester) async {
    await _openDrawer(tester);
    await tester.tap(find.byKey(const Key('goproxy-drawer-row')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('PCs').last);
    await tester.pumpAndSettle();
  }

  Future<void> password(WidgetTester tester) async {
    await tester.enterText(
      find.byKey(const Key('goproxy-admin-password')),
      'adminpw',
    );
    await tester.tap(find.byKey(const Key('goproxy-admin-password-ok')));
    await tester.pumpAndSettle();
  }

  testWidgets('"Open" on a PC adds its opencode, and nothing else', (
    tester,
  ) async {
    fake.dsh = true;
    await pumpHome(
      tester,
      servers: const [Server(id: 'a', name: 'A', url: 'http://a:1')],
    );
    await openPcs(tester);
    await tester.tap(find.byKey(const Key('goproxy-open-pc-m1')));
    await tester.pumpAndSettle();
    await password(tester);
    final saved = await serverStore.load();
    expect(saved.map((s) => s.id), ['a', 'goproxy-m1']);
    expect(saved.last.password, 'web-ui-pw');
    final stack = tester.widget<IndexedStack>(find.byType(IndexedStack).first);
    expect(stack.index, 1);
  });

  testWidgets('a chosen terminal is added without the password; the rest is '
      'left out', (tester) async {
    fake.dsh = true;
    await pumpHome(
      tester,
      servers: const [Server(id: 'a', name: 'A', url: 'http://a:1')],
    );
    await openPcs(tester);
    await tester.tap(find.byKey(const Key('goproxy-import-all')));
    await tester.pumpAndSettle();
    for (final id in ['goproxy-m1', 'goproxy-dsh-m1', 'goproxy-terminal-m1']) {
      await tester.tap(find.byKey(Key('pc-import-$id')));
      await tester.pump();
    }
    await tester.tap(find.byKey(const Key('pc-import-go')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('goproxy-admin-password')), findsNothing);
    expect(find.text('added Office PC · Terminal'), findsOneWidget);
    final saved = await serverStore.load();
    expect(saved.map((s) => s.id), ['a', 'goproxy-terminal-m1']);
    expect(saved.last.url, 'http://gp:4881');
    expect(saved.last.type, ServerType.terminal);
  });

  testWidgets('cancelled while GoProxy is asked: nothing is imported', (
    tester,
  ) async {
    const mine = Server(id: 'a', name: 'A', url: 'http://a:1');
    await pumpHome(tester, servers: const [mine]);
    await openPcs(tester);
    await tester.tap(find.byKey(const Key('goproxy-import-all')));
    await tester.pumpAndSettle();
    fake.slow = Completer();
    await tester.tap(find.byKey(const Key('pc-import-go')));
    await tester.pumpAndSettle();
    await password(tester);
    expect(find.text('Importing…'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    // Also while the sheet still slides away.
    await tester.pump(const Duration(milliseconds: 50));
    fake.slow!.complete();
    await tester.pumpAndSettle();
    expect(await serverStore.load(), [mine]);
  });

  testWidgets('what is there and has no tick stays as it is', (tester) async {
    const mine = Server(
      id: 'goproxy-m1',
      name: 'Mine',
      url: 'http://192.168.1.99:49374',
      password: 'old',
    );
    fake.dsh = true;
    await pumpHome(tester, servers: const [mine]);
    await openPcs(tester);
    await tester.tap(find.byKey(const Key('goproxy-import-all')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('pc-import-goproxy-m1')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('pc-import-go')));
    await tester.pumpAndSettle();
    final saved = await serverStore.load();
    expect(saved.map((s) => s.id), ['goproxy-m1', 'goproxy-dsh-m1']);
    expect(saved.first.toJson(), mine.toJson());
  });

  testWidgets('after an action on a PC only what codeview has of it follows', (
    tester,
  ) async {
    fake.dsh = true;
    const mine = Server(
      id: 'goproxy-dsh-m1',
      name: 'My DSH',
      url: 'http://192.168.1.99:3080/',
      type: ServerType.dsh,
    );
    await pumpHome(tester, servers: const [mine]);
    await openPcs(tester);
    final screen = tester.widget<GoProxyScreen>(find.byType(GoProxyScreen));
    final pc = (await fake.machines()).single;
    expect(await screen.onRefreshPc!(pc), 'updated My DSH');
    expect(await screen.onRefreshPc!(pc), isNull);
    final saved = await serverStore.load();
    expect(saved.single.url, 'http://192.168.1.30:3080/');
  });

  testWidgets('drawer: the active account\'s 5 h and 7 d usage on GoProxy', (
    tester,
  ) async {
    await pumpHome(
      tester,
      servers: const [Server(id: 'x', name: 'X', url: 'http://x:1')],
    );
    await _openDrawer(tester);
    final item = find.byKey(const Key('goproxy-drawer-row'));
    Finder inItem(String text) =>
        find.descendant(of: item, matching: find.text(text));
    expect(inItem('5h 82%'), findsOneWidget);
    expect(inItem('7d 40%'), findsOneWidget);
    expect(
      find.byWidgetPredicate(
        (w) => w is Tooltip && (w.message ?? '').startsWith('A · 5h 82%'),
      ),
      findsOneWidget,
    );

    fake.paused = true;
    await tester.tap(find.byKey(const Key('goproxy-drawer-row')));
    await tester.pumpAndSettle();
    await tester.pageBack();
    await tester.pumpAndSettle();
    await _openDrawer(tester);
    expect(inItem('paused'), findsOneWidget);
  });
}
