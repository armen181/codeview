import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:codeview/data/bookmarks_store.dart';
import 'package:codeview/data/server_store.dart';
import 'package:codeview/goproxy/goproxy_connection.dart';
import 'package:codeview/goproxy/goproxy_controller.dart';
import 'package:codeview/goproxy/terminal_server.dart';
import 'package:codeview/goproxy/ui/goproxy_screen.dart';
import 'package:codeview/goproxy/ui/goproxy_settings_tab.dart';
import 'package:codeview/models/server.dart';
import 'package:codeview/screens/home_screen.dart';
import 'package:codeview/screens/server_form_sheet.dart';
import 'package:codeview/speech/speech_service.dart';
import 'package:codeview/vpn/vpn_controller.dart';
import 'package:codeview/widgets/browser_panel.dart';

import '../goproxy/fake_goproxy.dart';
import '../speech/speech_controller_test.dart' show FakeSpeechService;
import '../support/fake_vpn_engine.dart';
import '../support/fake_web_pages.dart';
import '../support/still_screen.dart';

/// A PC's terminal as a server of the list.
void main() {
  late FakeWebPages web;
  late FakeGoProxy fake;
  late GoProxyController gp;
  late ServerStore store;

  const a = Server(id: 'a', name: 'Alpha', url: 'http://192.0.2.1:4096');
  const b = Server(id: 'b', name: 'Beta', url: 'http://192.0.2.2:4096');
  final shell = terminalServer(
    machineId: 'm1',
    pcName: 'Office',
    adminUrl: 'http://gp:4881',
  );
  final shellRow = Key('server-row-${shell.id}');

  Iterable<FakeWebPage> terminals() =>
      web.pages.where((p) => p.isTerminal && !p.gone);

  setUp(() async {
    web = FakeWebPages();
    InAppWebViewPlatform.instance = web;
    fake = FakeGoProxy();
    fake.answers['GET /api/machines'] = (_) => {'machines': const []};
    fake.answers['POST /api/machines/m1/terminal-ticket'] = (_) => {
      'ticket': 't',
    };
    gp = await fakeController(fake);
    await gp.withWeb(
      () async => const GoProxyPassword('adminpw'),
      (web, _) async => true,
    );
  });

  Future<void> home(
    WidgetTester tester,
    List<Server> servers, {
    VpnController? vpn,
    SpeechService? speech,
  }) async {
    stillScreen(tester);
    store = ServerStore();
    await store.save(servers);
    if (vpn != null) {
      await gp.store.setVpnConfig('client\nremote 1.2.3.4');
      await gp.store.setVpnEnabled(true);
      await gp.store.setVpnReloadDelay(0);
    }
    await tester.pumpWidget(
      MaterialApp(
        home: HomeScreen(
          store: store,
          settingsStore: gp.store,
          goProxyController: gp,
          serverProbe: (_) async => true,
          restartApp: () async {},
          vpnController: vpn,
          speechService: speech,
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> openMenu(WidgetTester tester) async {
    await tester.timedDragFrom(
      const Offset(180, 100),
      const Offset(130, 0),
      const Duration(milliseconds: 300),
    );
    await tester.pumpAndSettle();
  }

  Future<void> goTo(WidgetTester tester, String id) async {
    await openMenu(tester);
    await tester.tap(find.byKey(Key('server-row-$id')));
    await tester.pumpAndSettle();
  }

  /// The shown terminal's page runs and has its shell.
  Future<FakeWebPage> connect(WidgetTester tester) async {
    final page = terminals().single..ready();
    await tester.pumpAndSettle();
    page.opens();
    await tester.pumpAndSettle();
    return page;
  }

  testWidgets('a tap opens it, and it stays connected behind another server', (
    tester,
  ) async {
    await home(tester, [a, shell]);
    await goTo(tester, shell.id);
    final page = await connect(tester);
    expect(find.text('Connected to Office · Terminal'), findsOneWidget);

    await goTo(tester, 'a');
    await tester.pump(const Duration(seconds: 30));
    expect(page.gone, isFalse);
    await goTo(tester, shell.id);
    expect(page.connects, hasLength(1));
    expect(terminals(), hasLength(1));
  });

  testWidgets('it is never made ahead: GoProxy allows eight shells', (
    tester,
  ) async {
    await home(tester, [a, shell, b]);
    await tester.pump(const Duration(seconds: 5));
    await tester.pump(const Duration(seconds: 5));
    await tester.pump(const Duration(seconds: 5));
    // The other neighbour is.
    expect(web.live(b.url), hasLength(1));
    expect(terminals(), isEmpty);
  });

  testWidgets('codeview starts where it was left, also in a terminal', (
    tester,
  ) async {
    await ServerStore().saveActiveId(shell.id);
    await home(tester, [a, shell]);
    await connect(tester);
    expect(terminals().single.connects, hasLength(1));
  });

  testWidgets('its row says what it is, without an address or a dot', (
    tester,
  ) async {
    await home(tester, [a, shell]);
    await openMenu(tester);
    final row = find.byKey(shellRow);
    expect(
      find.descendant(of: row, matching: find.text('Terminal')),
      findsOneWidget,
    );
    expect(find.byKey(const Key('server-dot-a-on')), findsOneWidget);
    expect(find.byKey(Key('server-dot-${shell.id}-on')), findsNothing);
    await tester.tap(find.byKey(Key('server-menu-${shell.id}')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('server-edit')), findsOneWidget);
    expect(find.byKey(const Key('server-reorder')), findsOneWidget);
    expect(find.byKey(const Key('server-copy')), findsNothing);
  });

  testWidgets('"Edit" changes its name, and leaves the shell alone', (
    tester,
  ) async {
    await home(tester, [a, shell]);
    await goTo(tester, shell.id);
    final page = await connect(tester);
    await openMenu(tester);
    await tester.tap(find.byKey(Key('server-menu-${shell.id}')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('server-edit')));
    await tester.pumpAndSettle();
    expect(find.byKey(serverUrlFieldKey), findsNothing);
    expect(find.byKey(serverPasswordFieldKey), findsNothing);
    expect(find.byKey(const Key('server-check')), findsNothing);
    expect(find.text('OpenCode'), findsNothing);
    await tester.enterText(find.byKey(serverNameFieldKey), 'Shell');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    final saved = (await store.load()).last;
    expect(saved.toJson(), shell.copyWith(name: 'Shell').toJson());
    expect(page.gone, isFalse);
    expect(page.connects, hasLength(1));
  });

  testWidgets('deleting it says what becomes of the shell', (tester) async {
    await home(tester, [a, shell]);
    await openMenu(tester);
    await tester.tap(find.byKey(Key('server-menu-${shell.id}')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('server-delete')));
    await tester.pumpAndSettle();
    expect(find.textContaining('24 hours'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
    await tester.pumpAndSettle();
    expect((await store.load()).map((s) => s.id), ['a']);
  });

  testWidgets('the swipe to another server begins above its keys', (
    tester,
  ) async {
    await home(tester, [a, shell]);
    final strip = find.byKey(const Key('server-switch-detector'));
    final bottom = tester.getRect(strip).bottom;
    final height = tester.getSize(strip).height;
    expect(bottom, tester.getSize(find.byType(HomeScreen)).height);
    await goTo(tester, shell.id);
    final keys = tester.getRect(find.byKey(const Key('terminal-keys')));
    expect(tester.getRect(strip).bottom, keys.top);
    expect(tester.getSize(strip).height, height);
  });

  testWidgets("the menu's reload and text size reach it; it has no PC mode", (
    tester,
  ) async {
    await home(tester, [a, shell]);
    await goTo(tester, shell.id);
    final page = await connect(tester);
    await openMenu(tester);
    expect(
      tester.widget<Switch>(find.byKey(const Key('pc-mode-switch'))).onChanged,
      isNull,
    );
    for (var i = 0; i < 4; i++) {
      await tester.tap(find.byKey(const Key('zoom-in')));
    }
    await tester.pumpAndSettle();
    expect(page.scripts.last, 'cvFont(16)');
    await tester.tap(find.byKey(const Key('reload-button')));
    await tester.pumpAndSettle();
    expect(page.connects, hasLength(2));
    expect(terminals(), hasLength(1));
  });

  testWidgets('a terminal is no page to bookmark', (tester) async {
    await home(tester, [a, shell]);
    await goTo(tester, shell.id);
    await openMenu(tester);
    await tester.tap(find.byKey(const Key('browser-button')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('browser-bookmarks')));
    await tester.pumpAndSettle();
    expect(find.byType(BookmarksSheet), findsOneWidget);
    expect(find.byKey(const Key('bookmark-current')), findsNothing);
    expect(await const BookmarksStore().load(), isEmpty);
  });

  testWidgets('without GoProxy it says so, and leads to its settings', (
    tester,
  ) async {
    await gp.setConnection(const GoProxyConnection.none());
    await home(tester, [a, shell]);
    await goTo(tester, shell.id);
    expect(terminals(), isEmpty);
    expect(find.textContaining('comes through GoProxy'), findsOneWidget);
    await tester.tap(find.text('Connect GoProxy'));
    await tester.pumpAndSettle();
    expect(find.byType(GoProxySettingsTab), findsOneWidget);
  });

  Future<void> delete(WidgetTester tester) async {
    await openMenu(tester);
    await tester.tap(find.byKey(Key('server-menu-${shell.id}')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('server-delete')));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
    await tester.pumpAndSettle();
  }

  testWidgets('deleting it ends a shell nobody used', (tester) async {
    fake.answers['DELETE /api/machines/m1/terminals/sh1'] = (_) => null;
    await home(tester, [a, shell]);
    await goTo(tester, shell.id);
    await connect(tester);
    await delete(tester);
    expect(fake.writes.last, 'DELETE /api/machines/m1/terminals/sh1');
  });

  testWidgets('deleting it leaves one that was used', (tester) async {
    await home(tester, [a, shell]);
    await goTo(tester, shell.id);
    (await connect(tester)).say('cvTyped');
    await delete(tester);
    expect(fake.writes.where((w) => w.startsWith('DELETE')), isEmpty);
  });

  testWidgets('GoProxy has another address: a new page there', (tester) async {
    await home(tester, [a, shell]);
    await goTo(tester, shell.id);
    final before = await connect(tester);
    await gp.setConnection(
      const GoProxyConnection(
        adminUrl: 'http://gp2:4881',
        proxyUrl: 'http://gp2:4880',
        deviceToken: 'gpx_test',
        deviceTokenId: 'd1',
      ),
    );
    await tester.pumpAndSettle();
    expect(before.gone, isTrue);
    expect(terminals().single.url, 'http://gp2:4881/');
  });

  testWidgets('the VPN mended a break: a terminal that was loading starts '
      'again', (tester) async {
    final vpn = VpnController(
      vpn: FakeVpnEngine(),
      readTunnel: () async => {'10.8.0.2'},
      isOnline: () async => true,
    );
    await home(tester, [a, shell], vpn: vpn);
    vpn.engineConnected();
    await tester.pump(const Duration(seconds: 1));
    await goTo(tester, shell.id);
    final before = terminals().single;
    vpn.engineLosesConnection();
    await tester.pump(const Duration(seconds: 1));
    vpn.engineReconnects();
    await tester.pump(const Duration(seconds: 5));
    expect(before.gone, isTrue);
    expect(terminals(), hasLength(1));
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(minutes: 3));
  });

  group('"Show as server" on the terminal page', () {
    /// GoProxy > PCs > Terminal, with the shell [id] running.
    Future<FakeWebPage> openPage(WidgetTester tester, {String id = 'x'}) async {
      await openMenu(tester);
      await tester.tap(find.byKey(const Key('goproxy-drawer-row')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('PCs').last);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('goproxy-terminal-m1')));
      await tester.pumpAndSettle();
      final page = terminals().last..ready();
      await tester.pumpAndSettle();
      page.opens(id: id);
      await tester.pumpAndSettle();
      return page;
    }

    List<Object?> shells() => [
      for (final w in fake.writes)
        if (w.contains('terminal-ticket'))
          (jsonDecode(w.substring(w.indexOf('{'))) as Map)['terminal'],
    ];

    setUp(() {
      fake.answers['GET /api/machines'] = (_) => {
        'machines': [
          {
            'id': 'm1',
            'name': 'Office',
            'host': 'office',
            'confirmed': true,
            'status': {'online': true, 'checked': '2026-12-24T11:00:00Z'},
          },
        ],
      };
    });

    testWidgets('adds it, shows it, and goes on in the same shell', (
      tester,
    ) async {
      await home(tester, [a]);
      final page = await openPage(tester);
      await tester.tap(find.byKey(const Key('terminal-as-server')));
      await tester.pumpAndSettle();
      expect(find.byType(GoProxyScreen), findsNothing);
      expect(page.gone, isTrue);
      // Nobody typed in it: leaving the page would have ended it.
      expect(page.scripts.where((s) => s.startsWith('cvClose')), isEmpty);
      expect((await store.load()).map((s) => s.id), ['a', shell.id]);
      await connect(tester);
      expect(shells(), [null, 'x']);
      expect(find.text('Connected to Office · Terminal'), findsOneWidget);
      // On its own page in the list there is nothing to add.
      expect(find.byKey(const Key('terminal-as-server')), findsNothing);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(minutes: 1));
    });

    testWidgets('it is in the list already, with another shell: takes this '
        'one', (tester) async {
      await home(tester, [a, shell]);
      await goTo(tester, shell.id);
      final before = await connect(tester);
      await openPage(tester, id: 'y');
      await tester.tap(find.byKey(const Key('terminal-as-server')));
      await tester.pumpAndSettle();
      expect(before.gone, isTrue);
      expect((await store.load()), hasLength(2));
      await connect(tester);
      expect(shells().last, 'y');
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(minutes: 1));
    });
  });

  group('dictation', () {
    late FakeSpeechService speech;

    Future<FakeWebPage> dictating(
      WidgetTester tester, {
      bool ai = false,
    }) async {
      speech = FakeSpeechService();
      await gp.store.setVoiceEnabled(true);
      await gp.store.setVoiceAutoSend(true);
      if (ai) {
        await gp.store.setAiEnabled(true);
        await gp.store.setAiSecondButton(true);
      }
      await home(tester, [shell, a], speech: speech);
      return connect(tester);
    }

    Future<void> say(WidgetTester tester, String text) async {
      final finger = await tester.startGesture(
        tester.getCenter(find.byKey(const Key('voice-input-button'))),
      );
      await tester.pump(const Duration(milliseconds: 400));
      speech.emit(SpeechEvent.listening(session: speech.sessions.last));
      await tester.pump(const Duration(milliseconds: 400));
      await finger.up();
      await tester.pump(const Duration(milliseconds: 50));
      speech.emit(SpeechEvent.result(text, session: speech.sessions.last));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
    }

    List<String> typed(FakeWebPage page) => [
      for (final s in page.scripts)
        if (s.startsWith('cvInsert(')) s,
    ];

    Future<void> finish(WidgetTester tester) async {
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(minutes: 2));
    }

    testWidgets('is typed, but never sent: Enter would run it', (tester) async {
      final page = await dictating(tester);
      final before = DateTime.now().millisecondsSinceEpoch;
      await say(tester, 'git status\nrm all');
      final call = RegExp(
        r'^cvInsert\("git status rm all", (\d+)\)$',
      ).firstMatch(typed(page).single)!;
      // A page that hangs must not type it after it was offered.
      expect(
        int.parse(call.group(1)!),
        inInclusiveRange(before + 3000, before + 5000),
      );
      await finish(tester);
    });

    testWidgets('a closed terminal gives the text back', (tester) async {
      final page = await dictating(tester);
      page.closes(1000);
      await tester.pump();
      await say(tester, 'git status');
      expect(find.text('The terminal is not connected.'), findsOneWidget);
      page.opens();
      await tester.tap(find.byKey(const Key('dictation-offer-insert')));
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump(const Duration(milliseconds: 500));
      expect(typed(page), hasLength(2));
      expect(find.byKey(const Key('dictation-offer')), findsNothing);
      await finish(tester);
    });

    testWidgets('there is nothing for the AI to edit', (tester) async {
      final page = await dictating(tester, ai: true);
      expect(find.byKey(const Key('ai-voice-input-button')), findsNothing);
      await say(tester, 'make it polite');
      expect(typed(page), [startsWith('cvInsert("make it polite", ')]);
      await goTo(tester, 'a');
      expect(find.byKey(const Key('ai-voice-input-button')), findsOneWidget);
      await finish(tester);
    });

    testWidgets('it stays with the terminal it was started in', (tester) async {
      final page = await dictating(tester);
      final finger = await tester.startGesture(
        tester.getCenter(find.byKey(const Key('voice-input-button'))),
      );
      await tester.pump(const Duration(milliseconds: 400));
      speech.emit(SpeechEvent.listening(session: speech.sessions.last));
      await tester.pump(const Duration(milliseconds: 400));
      await finger.up();
      await tester.pump(const Duration(milliseconds: 50));
      // Its button still works on it, which never settles.
      await tester.timedDragFrom(
        const Offset(700, 500),
        const Offset(-500, 0),
        const Duration(milliseconds: 300),
      );
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 1));
      speech.emit(SpeechEvent.result('ls', session: speech.sessions.last));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text('Inserted on Office · Terminal.'), findsOneWidget);
      expect(typed(page), [startsWith('cvInsert("ls", ')]);
      await finish(tester);
    });

    testWidgets('no microphone without GoProxy', (tester) async {
      await gp.setConnection(const GoProxyConnection.none());
      await gp.store.setVoiceEnabled(true);
      await home(tester, [shell, a], speech: FakeSpeechService());
      expect(find.byKey(const Key('voice-input-button')), findsNothing);
      await finish(tester);
    });
  });
}
