import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:codeview/data/bookmarks_store.dart';
import 'package:codeview/data/server_store.dart';
import 'package:codeview/data/settings_store.dart';
import 'package:codeview/models/bookmark.dart';
import 'package:codeview/models/server.dart';
import 'package:codeview/screens/home_screen.dart';

/// Which page is on the screen: after deleting, closing, opening a link,
/// going back, and starting the app again.
void main() {
  /// Lets a page "click" a link to another site.
  late Map<String, ValueChanged<String>> clickLink;

  Widget page(Server server, _) =>
      Container(key: ValueKey('webview-${server.id}'), color: Colors.blue);

  Future<void> home(
    WidgetTester tester, {
    List<String> servers = const ['a', 'b', 'c'],
    List<Bookmark> bookmarks = const [],
    bool keepPrefs = false,
    bool serverAnswers = true,
    Future<void> Function()? prepare,
  }) async {
    clickLink = {};
    if (!keepPrefs) {
      SharedPreferences.setMockInitialValues({});
      await const ServerStore().save([
        for (final id in servers)
          Server(id: id, name: 'Server $id', url: 'http://$id:1'),
      ]);
      await const BookmarksStore().save(bookmarks);
    }
    await prepare?.call();
    await tester.pumpWidget(
      MaterialApp(
        home: HomeScreen(
          key: UniqueKey(),
          store: const ServerStore(),
          settingsStore: SettingsStore(),
          webViewBuilder: page,
          serverProbe: (_) async => serverAnswers,
          onPageCreated: (server, openLink) => clickLink[server.id] = openLink,
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> openDrawer(WidgetTester tester) async {
    await tester.timedDragFrom(
      const Offset(180, 100),
      const Offset(130, 0),
      const Duration(milliseconds: 300),
    );
    await tester.pumpAndSettle();
  }

  Future<void> tapRow(WidgetTester tester, String id) async {
    await openDrawer(tester);
    await tester.tap(find.byKey(Key('server-row-$id')));
    await tester.pumpAndSettle();
  }

  /// The page on the screen (not one kept behind it).
  void expectPage(String id) =>
      expect(find.byKey(ValueKey('webview-$id')), findsOneWidget);

  Future<void> delete(WidgetTester tester, String id) async {
    await tester.tap(find.byKey(Key('server-menu-$id')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('server-delete')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete').last);
    await tester.pumpAndSettle();
  }

  Future<Server> openTab(WidgetTester tester, String from, String url) async {
    clickLink[from]!(url);
    await tester.pumpAndSettle();
    return (await const ServerStore().load()).last;
  }

  testWidgets('deleting a server above the shown one keeps the page', (
    tester,
  ) async {
    await home(tester);
    await tapRow(tester, 'b');
    expectPage('b');
    await openDrawer(tester);
    await delete(tester, 'a');
    expectPage('b');
  });

  testWidgets('deleting the shown server shows its neighbour', (tester) async {
    await home(tester);
    await tapRow(tester, 'c');
    await openDrawer(tester);
    await delete(tester, 'c');
    expectPage('b');
  });

  testWidgets('a link tab leads back to the page it came from: with the '
      'close button, and with back', (tester) async {
    await home(tester);
    await tapRow(tester, 'b');

    var tab = await openTab(tester, 'b', 'http://docs.example/x');
    expectPage(tab.id);
    await openDrawer(tester);
    await tester.tap(find.byKey(Key('close-tab-${tab.id}')));
    await tester.pumpAndSettle();
    expectPage('b');
    await tester.tapAt(const Offset(780, 300)); // closes the drawer
    await tester.pumpAndSettle();

    tab = await openTab(tester, 'b', 'http://docs.example/y');
    expectPage(tab.id);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expectPage('b');
    expect(find.text('Press back again to exit'), findsNothing);
    expect((await const ServerStore().load()).map((s) => s.id), [
      'a',
      'b',
      'c',
    ]);
  });

  testWidgets('a closed tab can be brought back', (tester) async {
    await home(tester);
    final tab = await openTab(tester, 'a', 'http://docs.example/x');
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expectPage('a');
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expectPage(tab.id);
  });

  testWidgets('the same link twice is one tab', (tester) async {
    await home(tester);
    final tab = await openTab(tester, 'a', 'http://docs.example/x');
    await tapRow(tester, 'a');
    await openTab(tester, 'a', 'http://docs.example/x');
    expectPage(tab.id);
    expect((await const ServerStore().load()).length, 4);
  });

  testWidgets('a link to a server in the list goes there', (tester) async {
    await home(tester);
    await openTab(tester, 'a', 'http://c:1/');
    expectPage('c');
    expect((await const ServerStore().load()).length, 3);
  });

  testWidgets('codeview opens where it was left', (tester) async {
    await home(tester);
    await tapRow(tester, 'b');
    await tester.pumpWidget(const SizedBox());
    await home(tester, keepPrefs: true);
    expectPage('b');

    // Deleted meanwhile (an import, an older version): the first one.
    await const ServerStore().save([
      const Server(id: 'x', name: 'X', url: 'http://x:1'),
    ]);
    await tester.pumpWidget(const SizedBox());
    await home(tester, keepPrefs: true);
    expectPage('x');
  });

  testWidgets('at the start only the shown page loads; the others follow one '
      'by one, saved tabs only when they are opened', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await const ServerStore().save([
      for (final id in ['a', 'b', 'c'])
        Server(id: id, name: id, url: 'http://$id:1'),
      const Server(
        id: 't',
        name: 'tab',
        url: 'http://t:1',
        type: ServerType.web,
        temporary: true,
      ),
    ]);
    await home(tester, keepPrefs: true);
    bool exists(String id) => find
        .byKey(ValueKey('webview-$id'), skipOffstage: false)
        .evaluate()
        .isNotEmpty;
    expect(
      [for (final id in 'abct'.split('')) exists(id)],
      [true, false, false, false],
    );
    await tester.pump(const Duration(seconds: 5));
    expect(exists('b'), isTrue);
    expect(exists('c'), isFalse);
    await tester.pump(const Duration(seconds: 3));
    expect(exists('c'), isTrue);
    await tester.pump(const Duration(minutes: 1));
    expect(exists('t'), isFalse);

    await tapRow(tester, 't');
    expect(exists('t'), isTrue);
  });

  testWidgets('only the pages a swipe leads to are loaded ahead', (
    tester,
  ) async {
    await home(tester, servers: ['a', 'b', 'c', 'd', 'e']);
    List<String> loaded() => [
      for (final id in 'abcde'.split(''))
        if (find
            .byKey(ValueKey('webview-$id'), skipOffstage: false)
            .evaluate()
            .isNotEmpty)
          id,
    ];
    await tester.pump(const Duration(seconds: 5));
    await tester.pump(const Duration(minutes: 1));
    expect(loaded(), ['a', 'b', 'e']);

    await tapRow(tester, 'c'); // its neighbours follow, the others stay
    await tester.pump(const Duration(seconds: 5));
    await tester.pump(const Duration(minutes: 1));
    expect(loaded(), ['a', 'b', 'c', 'd', 'e']);
  });

  testWidgets('the drawer opens as soon as the finger went far enough', (
    tester,
  ) async {
    await home(tester);
    final finger = await tester.startGesture(const Offset(180, 100));
    for (var i = 0; i < 13; i++) {
      await finger.moveBy(const Offset(10, 0));
      await tester.pump(const Duration(milliseconds: 10));
    }
    await tester.pumpAndSettle();
    expect(find.text('Servers'), findsOneWidget);
    await finger.up();
    await tester.pumpAndSettle();
    expect(find.text('Servers'), findsOneWidget);
  });

  testWidgets('the name of the new page fades in and out', (tester) async {
    await home(tester);
    await openDrawer(tester);
    await tester.tap(find.byKey(const Key('server-row-b')));
    double? opacity() {
      final banner = find.byKey(const Key('server-name-banner'));
      if (banner.evaluate().isEmpty) return null;
      return tester
          .widget<FadeTransition>(
            find
                .ancestor(of: banner, matching: find.byType(FadeTransition))
                .first,
          )
          .opacity
          .value;
    }

    final seen = <double>[];
    for (var i = 0; i < 60; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      if (opacity() case final o?) seen.add(o);
    }
    expect(seen.first, lessThan(0.3));
    expect(seen.last, 1);
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(opacity(), isNull);
  });

  group('browser panel', () {
    Future<void> openBrowser(WidgetTester tester) async {
      await openDrawer(tester);
      await tester.tap(find.byKey(const Key('browser-button')));
      await tester.pumpAndSettle();
    }

    testWidgets('a wrong address stays in the field, with the reason', (
      tester,
    ) async {
      await home(tester);
      await openBrowser(tester);
      final field = find.byKey(const Key('browser-url-field'));
      await tester.enterText(field, 'hello world');
      await tester.testTextInput.receiveAction(TextInputAction.go);
      await tester.pumpAndSettle();
      expect(field, findsOneWidget);
      expect(find.text('hello world'), findsOneWidget);
      expect(find.textContaining('not an address'), findsOneWidget);

      await tester.enterText(field, 'docs.example');
      await tester.testTextInput.receiveAction(TextInputAction.go);
      await tester.pumpAndSettle();
      expect(field, findsNothing);
      expect(
        (await const ServerStore().load()).last.url,
        'http://docs.example',
      );
    });

    testWidgets('a deleted bookmark stays deleted when the page is '
        'bookmarked', (tester) async {
      await home(
        tester,
        bookmarks: const [
          Bookmark(name: 'one', url: 'http://one'),
          Bookmark(name: 'two', url: 'http://two'),
        ],
      );
      await openBrowser(tester);
      await tester.tap(find.byKey(const Key('browser-bookmarks')));
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(
          of: find.byKey(const Key('bookmark-http://one')),
          matching: find.byIcon(Icons.delete_outline),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('bookmark-current')));
      await tester.pumpAndSettle();
      expect((await const BookmarksStore().load()).map((b) => b.url), [
        'http://two',
        'http://a:1',
      ]);
    });

    testWidgets('opening a bookmark closes the menu', (tester) async {
      await home(
        tester,
        bookmarks: const [Bookmark(name: 'one', url: 'http://one')],
      );
      await openBrowser(tester);
      await tester.tap(find.byKey(const Key('browser-bookmarks')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('bookmark-http://one')));
      await tester.pumpAndSettle();
      expect(find.text('Servers'), findsNothing);
    });
  });

  testWidgets('messages are not hidden behind the open menu', (tester) async {
    await home(tester);
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (_) async => null,
    );
    await openDrawer(tester);
    await tester.tap(find.byKey(const Key('server-menu-b')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('server-copy')));
    await tester.pumpAndSettle();
    expect(find.text('Servers'), findsOneWidget);
    expect(find.text('Address copied').hitTestable(), findsOneWidget);
  });

  group('first start', () {
    Future<void> empty(WidgetTester tester) => home(tester, servers: []);

    testWidgets('offers GoProxy, the VPN and Settings too', (tester) async {
      await empty(tester);
      await tester.tap(find.text('Import from GoProxy'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('goproxy-address')), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.tap(find.text('Set up a VPN'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('vpn-import')), findsOneWidget);
    });

    testWidgets('without a VPN profile the menu offers to add one, not a '
        'switch that does nothing', (tester) async {
      await home(tester);
      await openDrawer(tester);
      expect(find.byKey(const Key('vpn-enabled-switch')), findsNothing);
      await tester.tap(find.byKey(const Key('vpn-add')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('vpn-import')), findsOneWidget);
    });

    testWidgets('the explanation waits for a page: it must not cover a '
        'message about the VPN', (tester) async {
      await home(
        tester,
        servers: ['a'],
        prepare: () async {
          const settings = SettingsStore();
          await settings.setVpnConfig('client\nremote 1.2.3.4');
          await settings.setVpnEnabled(false);
        },
        serverAnswers: false,
      );
      expect(find.text('Turn VPN on').hitTestable(), findsOneWidget);
      expect(find.byKey(const Key('gesture-hint')), findsNothing);
    });

    testWidgets('the swipes are explained once, after the first server', (
      tester,
    ) async {
      await home(tester, servers: ['a']);
      expect(find.byKey(const Key('gesture-hint')), findsOneWidget);
      await tester.tap(find.text('Got it'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('gesture-hint')), findsNothing);
      await tester.pumpWidget(const SizedBox());
      await home(tester, keepPrefs: true);
      expect(find.byKey(const Key('gesture-hint')), findsNothing);
    });
  });

  test('a list that cannot be read is kept, not overwritten', () async {
    SharedPreferences.setMockInitialValues({'servers': 'not json{'});
    var lost = 0;
    expect(
      await const ServerStore().load(onUnreadable: (n) => lost = n),
      isEmpty,
    );
    expect(lost, 1);
    await const ServerStore().save([
      const Server(id: 'x', name: 'X', url: 'http://x:1'),
    ]);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('servers.backup'), 'not json{');

    // One broken entry: the others load, the whole text is kept.
    final broken = jsonEncode([
      const Server(id: 'x', name: 'X', url: 'http://x:1').toJson(),
      {'name': 'no id'},
    ]);
    SharedPreferences.setMockInitialValues({'servers': broken});
    lost = 0;
    expect(
      (await const ServerStore().load(onUnreadable: (n) => lost = n)).length,
      1,
    );
    expect(lost, 1);
    expect(
      (await SharedPreferences.getInstance()).getString('servers.backup'),
      broken,
    );
  });
}
