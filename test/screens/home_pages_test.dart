import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:codeview/data/server_store.dart';
import 'package:codeview/data/settings_store.dart';
import 'package:codeview/models/server.dart';
import 'package:codeview/screens/home_screen.dart';
import 'package:codeview/widgets/http_auth_dialog.dart';
import 'package:codeview/screens/server_form_sheet.dart';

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

  Future<void> home(WidgetTester tester, List<Server> servers) async {
    stillScreen(tester);
    SharedPreferences.setMockInitialValues({});
    store = ServerStore();
    await store.save(servers);
    await tester.pumpWidget(
      MaterialApp(
        home: HomeScreen(
          store: store,
          settingsStore: SettingsStore(),
          serverProbe: (_) async => true,
          restartApp: () async {},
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
