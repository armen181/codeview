import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:codeview/data/server_store.dart';
import 'package:codeview/data/settings_store.dart';
import 'package:codeview/models/server.dart';
import 'package:codeview/screens/home_screen.dart';
import 'package:codeview/vpn/vpn_controller.dart';
import 'package:codeview/widgets/http_auth_dialog.dart';
import 'package:codeview/widgets/server_webview.dart';
import 'package:codeview/screens/server_form_sheet.dart';

import '../support/fake_vpn_engine.dart';
import '../support/fake_web_pages.dart';
import '../support/still_screen.dart';

/// The home screen with its real pages, on webviews the test plays.
void main() {
  late FakeWebPages web;
  late ServerStore store;

  setUp(() {
    web = FakeWebPages();
    InAppWebViewPlatform.instance = web;
  });

  const a = Server(id: 'a', name: 'Alpha', url: 'http://192.0.2.1:4096');
  const b = Server(id: 'b', name: 'Beta', url: 'http://192.0.2.2:4096');

  Future<void> home(
    WidgetTester tester,
    List<Server> servers, {
    VpnController? vpn,
  }) async {
    stillScreen(tester);
    SharedPreferences.setMockInitialValues({});
    store = ServerStore();
    await store.save(servers);
    if (vpn != null) {
      await const SettingsStore().setVpnConfig('client\nremote 1.2.3.4');
      await const SettingsStore().setVpnEnabled(true);
      await const SettingsStore().setVpnReloadDelay(0);
    }
    await tester.pumpWidget(
      MaterialApp(
        home: HomeScreen(
          store: store,
          settingsStore: SettingsStore(),
          serverProbe: (_) async => true,
          restartApp: () async {},
          vpnController: vpn,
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

  /// All pages are there, the shown one and the ones made ahead.
  Future<void> preload(WidgetTester tester) async {
    for (var i = 0; i < 4; i++) {
      for (final p in web.pages) {
        p.loads();
      }
      await tester.pump(const Duration(seconds: 5));
    }
    await tester.pumpAndSettle();
  }

  Future<void> edit(WidgetTester tester, Future<void> Function() change) async {
    await openMenu(tester);
    await tester.tap(find.byKey(const Key('server-menu-a')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('server-edit')));
    await tester.pumpAndSettle();
    await change();
    await tester.ensureVisible(find.text('Save'));
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
  }

  group('a server is corrected:', () {
    testWidgets('another password makes the page anew', (tester) async {
      await home(tester, [a.copyWith(password: 'typo')]);
      final before = web.live(a.url).single;
      await edit(
        tester,
        () => tester.enterText(find.byKey(serverPasswordFieldKey), 'right'),
      );
      expect((await store.load()).single.password, 'right');
      expect(before.gone, isTrue);
      expect(web.live(a.url), hasLength(1));
    });

    testWidgets('another name leaves it alone', (tester) async {
      await home(tester, [a]);
      final before = web.live(a.url).single;
      await edit(
        tester,
        () => tester.enterText(find.byKey(serverNameFieldKey), 'Office'),
      );
      expect((await store.load()).single.name, 'Office');
      expect(before.gone, isFalse);
    });
  });

  testWidgets('every page has its own text size, shown or not', (tester) async {
    await home(tester, [
      a.copyWith(zoomPortrait: 80, zoomLandscape: 80),
      b.copyWith(zoomPortrait: 120, zoomLandscape: 120),
    ]);
    await preload(tester);
    final first = web.live(a.url).single;
    final second = web.live(b.url).single;
    expect((first.textZoom, second.textZoom), (80, 120));

    await goTo(tester, 'b');
    await goTo(tester, 'a');
    expect((first.textZoom, second.textZoom), (80, 120));
    expect(first.textZooms.toSet().difference({80}), isEmpty);
    expect(second.textZooms.toSet().difference({120}), isEmpty);

    await openMenu(tester);
    await tester.tap(find.byKey(const Key('zoom-in')));
    await tester.pumpAndSettle();
    expect((first.textZoom, second.textZoom), (85, 120));
  });

  group('a login', () {
    final dialog = find.byType(HttpAuthDialog);

    Future<void> signIn(WidgetTester tester, String password) async {
      await tester.enterText(
        find.descendant(of: dialog, matching: find.byType(TextField)).last,
        password,
      );
      await tester.tap(find.text('Sign in'));
      await tester.pumpAndSettle();
    }

    testWidgets('is not asked for a page nobody looks at', (tester) async {
      await home(tester, [a, b]);
      await preload(tester);
      final answer = web.live(b.url).single.asksForLogin(host: '192.0.2.2');
      await tester.pumpAndSettle();
      expect(dialog, findsNothing);

      await goTo(tester, 'b');
      expect(dialog, findsOneWidget);
      await signIn(tester, 'pw-b');
      expect((await answer)!.password, 'pw-b');
      expect((await store.load()).last.password, 'pw-b');
    });

    testWidgets('is asked once for a burst of requests', (tester) async {
      await home(tester, [a]);
      final page = web.live(a.url).single;
      final answers = [
        for (var i = 0; i < 4; i++) page.asksForLogin(host: '192.0.2.1'),
      ];
      await tester.pumpAndSettle();
      expect(dialog, findsOneWidget);
      await signIn(tester, 'pw');
      expect(dialog, findsNothing);
      expect(
        [for (final r in await Future.wait(answers)) r!.password],
        ['pw', 'pw', 'pw', 'pw'],
      );
    });

    testWidgets('of another host is not saved as the server\'s', (
      tester,
    ) async {
      await home(tester, [a.copyWith(password: 'mine')]);
      final page = web.live(a.url).single;
      final answer = page.asksForLogin(host: 'pictures.example');
      await tester.pumpAndSettle();
      await signIn(tester, 'theirs');
      expect((await answer)!.password, 'theirs');
      expect((await store.load()).single.password, 'mine');

      // It was the wrong one: asked again, not answered with it for ever.
      final again = page.asksForLogin(host: 'pictures.example');
      await tester.pumpAndSettle();
      expect(dialog, findsOneWidget);
      await signIn(tester, 'better');
      expect((await again)!.password, 'better');
    });

    testWidgets('left open ends with its page', (tester) async {
      await home(tester, [a, b]);
      await preload(tester);
      final answer = web.live(b.url).single.asksForLogin(host: '192.0.2.2');
      await tester.pump();
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(minutes: 1));
      expect((await answer)?.action, HttpAuthResponseAction.CANCEL);
    });
  });

  testWidgets('a public page opened in codeview gets no stand-in for the '
      'browser\'s crypto', (tester) async {
    await home(tester, [
      a,
      const Server(
        id: 'w',
        name: 'Site',
        url: 'http://site.example/',
        type: ServerType.web,
      ),
    ]);
    await preload(tester);
    bool crypto(String url) =>
        web.live(url).single.scripts.any((s) => s.contains('subtle'));
    expect(crypto(a.url), isTrue);
    expect(crypto('http://site.example/'), isFalse);
  });

  group('after a break the VPN mended', () {
    late VpnController vpn;

    /// Both pages are there; then the connection under the tunnel breaks.
    Future<void> connected(WidgetTester tester) async {
      vpn = VpnController(
        vpn: FakeVpnEngine(),
        readTunnel: () async => {'10.8.0.2'},
        isOnline: () async => true,
      );
      await home(tester, [a, b], vpn: vpn);
      vpn.engineConnected();
      await tester.pump(const Duration(seconds: 1));
      await preload(tester);
    }

    Future<void> mended(WidgetTester tester) async {
      vpn.engineReconnects();
      await tester.pump(const Duration(seconds: 5));
    }

    Future<void> close(WidgetTester tester) async {
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(minutes: 3));
    }

    testWidgets(
      'a page that broke off is loaded again, also behind the shown one; '
      'the others stay',
      (tester) async {
        await connected(tester);
        final (first, second) = (
          web.live(a.url).single,
          web.live(b.url).single,
        );
        vpn.engineLosesConnection();
        await tester.pump(const Duration(seconds: 1));
        // The tunnel is replaced: its connections end.
        second.breaksOff();
        await tester.pump();
        expect(second.reloads, 0, reason: 'there is no VPN yet');
        await mended(tester);
        expect((first.reloads, second.reloads), (0, 1));
        expect(web.live(a.url).single, first);
        await close(tester);
      },
    );

    testWidgets('one that was asked for in it, too: its connection may have '
        'gone out beside the VPN', (tester) async {
      await connected(tester);
      final (first, second) = (web.live(a.url).single, web.live(b.url).single);
      vpn.engineLosesConnection();
      await tester.pump(const Duration(seconds: 1));
      tester
          .stateList<ServerWebViewState>(find.byType(ServerWebView))
          .first
          .reload();
      expect(first.reloads, 1);
      await mended(tester);
      expect((first.reloads, second.reloads), (2, 0));

      // It has come: the next break leaves it alone.
      first.loads();
      vpn.engineLosesConnection();
      await tester.pump(const Duration(seconds: 1));
      await mended(tester);
      expect(first.reloads, 2);
      await close(tester);
    });

    testWidgets('one that never had an answer starts anew', (tester) async {
      await connected(tester);
      final silent = web.live(b.url).single;
      await edit(tester, () async {
        await tester.enterText(find.byKey(serverPasswordFieldKey), 'new');
      });
      final first = web.live(a.url).single; // not answered yet
      vpn.engineLosesConnection();
      await tester.pump(const Duration(seconds: 1));
      await mended(tester);
      expect(first.gone, isTrue);
      expect(web.live(a.url), hasLength(1));
      expect(silent.gone, isFalse);
      await close(tester);
    });

    testWidgets('nothing is asked when it breaks again at once', (
      tester,
    ) async {
      await connected(tester);
      final first = web.live(a.url).single;
      vpn.engineLosesConnection();
      await tester.pump(const Duration(seconds: 1));
      first.breaksOff();
      vpn.engineReconnects();
      await tester.pump(const Duration(milliseconds: 300));
      vpn.engineLosesConnection();
      await tester.pump(const Duration(seconds: 5));
      expect(first.reloads, 0);
      await mended(tester);
      expect(first.reloads, 1);
      await close(tester);
    });
  });

  // A finger catches the closing menu again, which makes its second tap
  // harmless; TalkBack taps without one.
  testWidgets('a second tap with TalkBack leaves codeview on the screen', (
    tester,
  ) async {
    await home(tester, [a, b]);
    tester.platformDispatcher.clearAccessibilityFeaturesTestValue();
    await openMenu(tester);
    final row = find.semantics.byLabel(RegExp('Beta'));
    tester.semantics.tap(row);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    tester.semantics.tap(row);
    await tester.pumpAndSettle();
    expect(find.byType(HomeScreen), findsOneWidget);
  });
}
