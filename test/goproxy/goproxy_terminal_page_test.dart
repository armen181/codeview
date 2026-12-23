import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:codeview/goproxy/goproxy_client.dart';
import 'package:codeview/goproxy/goproxy_controller.dart';
import 'package:codeview/goproxy/ui/terminal_page.dart';
import 'package:codeview/platform/keep_alive.dart';
import 'package:codeview/widgets/webview_controls.dart';

import '../support/fake_web_pages.dart';
import 'fake_goproxy.dart';

const _otherShell = [
  {'id': 'not-this', 'left': '2026-12-24T11:00:00Z'},
];

void main() {
  late FakeGoProxy fake;
  late GoProxyController gp;
  late FakeWebPages web;

  setUp(() async {
    web = FakeWebPages();
    InAppWebViewPlatform.instance = web;
    fake = FakeGoProxy();
    fake.answers['POST /api/machines/m1/terminal-ticket'] = (_) => {
      'ticket': 't',
    };
    gp = await fakeController(fake);
  });

  Future<void> open(WidgetTester tester) async {
    await pumpOnPhone(
      tester,
      TerminalPage(controller: gp, machineId: 'm1', label: 'me@192.0.2.10'),
    );
  }

  Future<void> reconnect(WidgetTester tester) async {
    await tester.tap(find.byKey(const Key('terminal-reconnect')));
    await pumpFrames(tester);
  }

  testWidgets('xterm.js did not load: Reconnect makes a new page', (
    tester,
  ) async {
    await open(tester);
    web.pages.single.say('cvStatus', ['failed', 0, 'xterm.js did not load']);
    await tester.pump();
    // The reason stays.
    await tester.pump(const Duration(seconds: 21));
    expect(find.textContaining('xterm.js did not load'), findsOneWidget);
    await reconnect(tester);
    expect(web.pages, hasLength(2));
    expect(find.text('Starting…'), findsOneWidget);

    web.pages.last.ready();
    await pumpFrames(tester);
    await typeAdminPassword(tester);
    expect(web.pages.last.connects, hasLength(1));
  });

  testWidgets('a page that never gets ready does not say "Starting" forever', (
    tester,
  ) async {
    await open(tester);
    expect(find.text('Starting…'), findsOneWidget);
    await tester.pump(const Duration(seconds: 21));
    expect(find.text('Starting…'), findsNothing);
    expect(find.textContaining('Tap Reconnect'), findsOneWidget);
    await reconnect(tester);
    expect(web.pages, hasLength(2));
  });

  testWidgets('a page that runs is kept: Reconnect only connects', (
    tester,
  ) async {
    await open(tester);
    web.pages.single.ready();
    await pumpFrames(tester);
    await typeAdminPassword(tester);
    web.pages.single
      ..opens(id: '')
      ..scripts.clear();
    await tester.pump(const Duration(seconds: 21));
    expect(find.textContaining('Connected to'), findsOneWidget);
    web.pages.single.closes(1000);
    await tester.pump();
    await reconnect(tester);
    expect(web.pages, hasLength(1));
    expect(web.pages.single.connects, hasLength(1));
  });

  testWidgets('its notification needs a yes: asked for once', (tester) async {
    var asked = 0;
    const app = MethodChannel('codeview/app');
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(app, (call) async {
      if (call.method == 'askForNotifications') asked++;
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(app, null));
    await open(tester);
    expect(asked, 1);
    await tester.pumpWidget(const SizedBox());
    await open(tester);
    expect(asked, 1);
  });

  testWidgets('the keys are big enough for a finger', (tester) async {
    await open(tester);
    for (final key in ['Esc', '←', '^C']) {
      final size = tester.getSize(
        find.ancestor(of: find.text(key), matching: find.byType(InkWell)),
      );
      expect(size.width, greaterThanOrEqualTo(48), reason: key);
      expect(size.height, greaterThanOrEqualTo(48), reason: key);
    }
  });

  group('in the server list', () {
    late List<String> notes;

    /// What GoProxy says about the PC's kept shells.
    void kept(List<Map<String, Object?>> terminals) =>
        fake.answers['GET /api/machines'] = (_) => {
          'machines': [
            {'id': 'm0', 'name': 'Other', 'terminals': _otherShell},
            {'id': 'm1', 'name': 'Office', 'terminals': terminals},
          ],
        };

    Future<void> show(
      WidgetTester tester, {
      bool shown = true,
      int zoom = 100,
      WebViewControls? controls,
    }) async {
      await pumpOnPhone(
        tester,
        TerminalPage(
          controller: gp,
          machineId: 'm1',
          label: 'Office · Terminal',
          inList: true,
          shown: shown,
          zoom: zoom,
          controls: controls,
          keepAlive: BackgroundKeepAlive(const MethodChannel('test/alive')),
        ),
      );
    }

    /// The shell each ticket was asked for.
    List<Object?> tickets() => [
      for (final w in fake.writes)
        if (w.contains('terminal-ticket'))
          (jsonDecode(w.substring(w.indexOf('{'))) as Map)['terminal'],
    ];

    setUp(() async {
      kept(const []);
      notes = [];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(const MethodChannel('test/alive'), (
            call,
          ) async {
            notes.add(call.method);
            return null;
          });
    });

    /// Signed in once, so no password is asked.
    Future<void> signedIn() => gp.withWeb(
      () async => const GoProxyPassword('adminpw'),
      (web, _) async => true,
    );

    testWidgets('it goes on with the shell the PC has', (tester) async {
      await signedIn();
      kept([
        {'id': 'old', 'left': '2026-12-20T10:00:00Z'},
        {'id': 'last', 'left': '2026-12-24T10:00:00Z'},
      ]);
      await show(tester);
      web.pages.single.ready();
      await pumpFrames(tester);
      expect(tickets(), ['last']);
      expect(web.pages.single.connects.single, contains(', true)'));
    });

    testWidgets('without one a new shell starts', (tester) async {
      await signedIn();
      await show(tester);
      web.pages.single.ready();
      await pumpFrames(tester);
      expect(tickets(), [anyOf(isNull, '')]);
      expect(web.pages.single.connects.single, contains(', false)'));
    });

    testWidgets('hidden, it never asks for the password; shown, it does', (
      tester,
    ) async {
      await show(tester, shown: false);
      web.pages.single.ready();
      await pumpFrames(tester);
      expect(find.byKey(const Key('goproxy-admin-password')), findsNothing);
      expect(web.pages.single.connects, isEmpty);

      await show(tester);
      await typeAdminPassword(tester);
      expect(web.pages.single.connects, hasLength(1));
    });

    testWidgets('shown again after its shell ended, a new one starts', (
      tester,
    ) async {
      await signedIn();
      await show(tester);
      web.pages.single
        ..ready()
        ..say('cvTyped');
      await pumpFrames(tester);
      web.pages.single
        ..opens()
        ..closes(1000);
      await show(tester, shown: false);
      expect(web.pages.single.connects, hasLength(1));
      await show(tester);
      await pumpFrames(tester);
      expect(web.pages.single.connects, hasLength(2));
      expect(web.pages.single.connects.last, contains(', false)'));
      expect(web.pages, hasLength(1));
    });

    testWidgets('shown again while it runs, it is left alone', (tester) async {
      await signedIn();
      await show(tester);
      web.pages.single.ready();
      await pumpFrames(tester);
      web.pages.single.opens();
      await show(tester, shown: false);
      await show(tester);
      await pumpFrames(tester);
      expect(web.pages.single.connects, hasLength(1));
    });

    testWidgets('a quick look elsewhere does not start a second shell', (
      tester,
    ) async {
      await signedIn();
      await show(tester);
      web.pages.single.ready();
      await pumpFrames(tester);
      web.pages.single.say('cvStatus', ['connecting', 0, '']);
      await show(tester, shown: false);
      await show(tester);
      await pumpFrames(tester);
      expect(web.pages.single.connects, hasLength(1));
    });

    testWidgets('it keeps codeview running only while there is a shell', (
      tester,
    ) async {
      await signedIn();
      await show(tester);
      web.pages.single.ready();
      await pumpFrames(tester);
      web.pages.single.opens();
      await tester.pump();
      expect(notes, ['start']);
      // The connection broke off: it comes back by itself.
      web.pages.single.closes(1006);
      await tester.pump(const Duration(seconds: 1));
      await pumpFrames(tester);
      expect(notes, ['start']);
      expect(web.pages.single.connects, hasLength(2));
      web.pages.single.opens(replay: true);
      // Half an hour without a key.
      web.pages.single.closes(4001);
      await tester.pump();
      expect(notes, ['start', 'stop']);
    });

    testWidgets('one GoProxy did not answer for holds nothing', (tester) async {
      await signedIn();
      fake.answers['GET /api/machines'] = (_) =>
          throw const GoProxyException(0, 'GoProxy does not answer');
      await show(tester);
      web.pages.single.ready();
      await pumpFrames(tester);
      expect(find.text('GoProxy does not answer'), findsOneWidget);
      expect(notes, isEmpty);
      // The phone has its network back.
      kept(const []);
      await show(tester, shown: false);
      await show(tester);
      await pumpFrames(tester);
      expect(web.pages.single.connects, hasLength(1));
    });

    testWidgets("the menu's reload connects again, to the same shell", (
      tester,
    ) async {
      await signedIn();
      final controls = WebViewControls();
      await show(tester, controls: controls);
      web.pages.single.ready();
      await pumpFrames(tester);
      web.pages.single.opens(id: 'sh9');
      controls.reload();
      await pumpFrames(tester);
      expect(web.pages.single.connects, hasLength(2));
      expect(tickets().last, 'sh9');
    });

    testWidgets('its text size is the size of its letters', (tester) async {
      await signedIn();
      await show(tester, zoom: 150);
      expect(web.pages.single.html, contains('fontSize: 20,'));
      web.pages.single.ready();
      await show(tester, zoom: 200);
      expect(web.pages.single.scripts, contains('cvFont(26)'));
      expect(web.pages, hasLength(1));
    });

    testWidgets('"End terminal" leaves the entry, for a new shell', (
      tester,
    ) async {
      await signedIn();
      fake.answers['DELETE /api/machines/m1/terminals/sh1'] = (_) => null;
      await show(tester);
      web.pages.single.ready();
      await pumpFrames(tester);
      web.pages.single.opens();
      await tester.pump();
      await tester.tap(find.byKey(const Key('terminal-end')));
      await pumpFrames(tester);
      await tester.tap(find.widgetWithText(FilledButton, 'End terminal'));
      await pumpFrames(tester);
      expect(fake.writes, contains('DELETE /api/machines/m1/terminals/sh1'));
      expect(find.byType(TerminalPage), findsOneWidget);
      web.pages.single.closes(4006);
      await reconnect(tester);
      expect(web.pages.single.connects.last, contains(', false)'));
    });

    testWidgets('after a break of the VPN it does not wait for its next try', (
      tester,
    ) async {
      await signedIn();
      final page = GlobalKey<TerminalPageState>();
      await pumpOnPhone(
        tester,
        TerminalPage(
          key: page,
          controller: gp,
          machineId: 'm1',
          label: 'Office',
          inList: true,
        ),
      );
      // It was loading when the break came.
      expect(page.currentState!.waitingForServer, isTrue);
      page.currentState!.vpnMended();
      await tester.pump();
      expect(web.pages, hasLength(2));
      web.pages.last.ready();
      await pumpFrames(tester);
      expect(page.currentState!.waitingForServer, isFalse);
      web.pages.last
        ..opens()
        ..closes(1006);
      page.currentState!.vpnMended();
      await pumpFrames(tester, 1);
      expect(web.pages.last.connects, hasLength(2));
    });

    testWidgets('it goes back to its own shell, not to the newest', (
      tester,
    ) async {
      await signedIn();
      await show(tester);
      web.pages.single.ready();
      await pumpFrames(tester);
      web.pages.single.opens(id: 'mine');
      await tester.pumpWidget(const SizedBox());
      // GoProxy has not noticed yet that the phone is gone, and another
      // shell is open on the desktop.
      kept([
        {'id': 'mine', 'open': true, 'started': '2026-12-24T09:00:00Z'},
        {'id': 'desktop', 'open': true, 'started': '2026-12-24T10:00:00Z'},
        {'id': 'left', 'left': '2026-12-24T10:00:00Z'},
      ]);
      await show(tester);
      web.pages.last.ready();
      await pumpFrames(tester);
      expect(tickets(), [null, 'mine']);

      // A day later it has ended.
      await tester.pumpWidget(const SizedBox());
      kept(const []);
      await show(tester);
      web.pages.last.ready();
      await pumpFrames(tester);
      expect(tickets().last, isNull);
    });

    testWidgets('a shell somebody looks at is not taken from them', (
      tester,
    ) async {
      await signedIn();
      kept([
        {'id': 'desktop', 'open': true, 'started': '2026-12-24T10:00:00Z'},
      ]);
      await show(tester);
      web.pages.single.ready();
      await pumpFrames(tester);
      expect(tickets(), [null]);
    });

    testWidgets('its shell exited: the next one is new, as it says', (
      tester,
    ) async {
      await signedIn();
      await show(tester);
      web.pages.single.ready();
      await pumpFrames(tester);
      kept([
        {'id': 'another', 'left': '2026-12-24T10:00:00Z'},
      ]);
      web.pages.single
        ..opens()
        ..closes(1000)
        ..say('cvReconnect');
      await pumpFrames(tester);
      expect(tickets(), [null, null]);
    });

    group('with another page on top', () {
      Future<NavigatorState> cover(WidgetTester tester) async {
        final navigator = tester.state<NavigatorState>(find.byType(Navigator));
        navigator.push(
          MaterialPageRoute<void>(builder: (_) => const Text('Settings')),
        );
        await pumpFrames(tester);
        return navigator;
      }

      testWidgets('its shell was opened there: it takes it back after it', (
        tester,
      ) async {
        await signedIn();
        await show(tester);
        web.pages.single.ready();
        await pumpFrames(tester);
        web.pages.single.opens();
        final navigator = await cover(tester);
        web.pages.single.closes(4005);
        await pumpFrames(tester);
        expect(web.pages.single.connects, hasLength(1));
        navigator.pop();
        await pumpFrames(tester);
        expect(web.pages.single.connects, hasLength(2));
        expect(tickets().last, 'sh1');
      });

      testWidgets('its shell ended there: no new one by itself', (
        tester,
      ) async {
        await signedIn();
        await show(tester);
        web.pages.single.ready();
        await pumpFrames(tester);
        web.pages.single.opens();
        final navigator = await cover(tester);
        web.pages.single.closes(4006);
        navigator.pop();
        await pumpFrames(tester);
        expect(web.pages.single.connects, hasLength(1));
      });

      testWidgets('it asks for the password only when it is seen, and once', (
        tester,
      ) async {
        await show(tester);
        final navigator = await cover(tester);
        web.pages.single.ready();
        await pumpFrames(tester);
        final password = find.byKey(const Key('goproxy-admin-password'));
        expect(password, findsNothing);
        navigator.pop();
        await pumpFrames(tester);
        expect(password, findsOneWidget);
        await tester.tap(find.text('Cancel'));
        await pumpFrames(tester);
        expect(password, findsNothing);
        expect(find.textContaining('Cancelled'), findsOneWidget);
      });
    });

    testWidgets('taken over in sight, it is not taken back', (tester) async {
      await signedIn();
      await show(tester);
      web.pages.single.ready();
      await pumpFrames(tester);
      web.pages.single
        ..opens()
        ..closes(4005);
      await pumpFrames(tester);
      expect(web.pages.single.connects, hasLength(1));
    });

    testWidgets('a password nobody gave ends its notification', (tester) async {
      await signedIn();
      await show(tester);
      web.pages.single.ready();
      await pumpFrames(tester);
      web.pages.single.opens();
      await show(tester, shown: false);
      fake.answers['POST /api/machines/m1/terminal-ticket'] = (_) =>
          throw const GoProxyException(401, 'password required');
      expect(notes, ['start']);
      web.pages.single.closes(1006);
      await tester.pump(const Duration(seconds: 1));
      await pumpFrames(tester);
      expect(find.byKey(const Key('goproxy-admin-password')), findsNothing);
      expect(notes, ['start', 'stop']);
    });

    testWidgets('a page that does not start again ends it, too', (
      tester,
    ) async {
      await signedIn();
      await show(tester);
      web.pages.single.ready();
      await pumpFrames(tester);
      web.pages.single.opens();
      web.pages.single.rendererGone();
      await tester.pump();
      expect(notes, ['start']);
      await tester.pump(const Duration(seconds: 21));
      expect(notes, ['start', 'stop']);
    });

    testWidgets('ended while it was not connected: no new shell by itself', (
      tester,
    ) async {
      await signedIn();
      fake.answers['DELETE /api/machines/m1/terminals/sh1'] = (_) => null;
      await show(tester);
      web.pages.single.ready();
      await pumpFrames(tester);
      web.pages.single.opens();
      fake.answers['POST /api/machines/m1/terminal-ticket'] = (_) =>
          throw const GoProxyException(0, 'GoProxy does not answer');
      web.pages.single.closes(1006);
      await tester.pump(const Duration(milliseconds: 600));
      await tester.tap(find.byKey(const Key('terminal-end')));
      await pumpFrames(tester, 1);
      await tester.tap(find.widgetWithText(FilledButton, 'End terminal'));
      await pumpFrames(tester, 1);
      final tried = tickets().length;
      tester.binding
        ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
        ..handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump(const Duration(seconds: 40));
      await pumpFrames(tester);
      expect(tickets(), hasLength(tried));
      expect(find.text('Closed: This terminal has ended'), findsOneWidget);
    });

    testWidgets('xterm.js did not load: that is no page that waits', (
      tester,
    ) async {
      await show(tester);
      final page = tester.state<TerminalPageState>(find.byType(TerminalPage));
      expect(page.waitingForServer, isTrue);
      web.pages.single.say('cvStatus', ['failed', 0, 'xterm.js did not load']);
      expect(page.waitingForServer, isFalse);
      // A new page waits again.
      page.vpnMended();
      await tester.pump();
      expect(page.waitingForServer, isTrue);
    });
  });

  testWidgets('"Show as server" waits for a shell GoProxy keeps', (
    tester,
  ) async {
    await gp.withWeb(
      () async => const GoProxyPassword('adminpw'),
      (web, _) async => true,
    );
    final handed = <String>[];
    await pumpOnPhone(
      tester,
      TerminalPage(
        controller: gp,
        machineId: 'm1',
        label: 'Office',
        onShowAsServer: handed.add,
      ),
    );
    final button = find.byKey(const Key('terminal-as-server'));
    web.pages.single.ready();
    await pumpFrames(tester);
    // Also with an older GoProxy, which never says one.
    web.pages.single.opens(id: '');
    await tester.pump();
    await tester.tap(button);
    expect(handed, isEmpty);
    web.pages.single.opens(id: 'x');
    await tester.pump();
    await tester.tap(button);
    expect(handed, ['x']);
  });
}
