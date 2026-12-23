import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:codeview/data/server_store.dart';
import 'package:codeview/data/settings_store.dart';
import 'package:codeview/models/server.dart';
import 'package:codeview/screens/home_screen.dart';
import 'package:codeview/widgets/server_icon.dart';
import 'package:codeview/widgets/webview_controls.dart';

Widget _fakeWebView(Server server, WebViewControls? controls) =>
    ColoredBox(key: ValueKey('webview-${server.id}'), color: Colors.black);

/// The cover screen of the user's Fold: ~416 x 657 dp, camera hole in the
/// middle of a 40 dp band at the top (the app runs immersive).
void _coverScreen(WidgetTester tester, {bool holeOverHeader = false}) {
  tester.view.devicePixelRatio = 3.0;
  tester.view.physicalSize = const Size(1248, 1972);
  tester.view.padding = const FakeViewPadding(top: 120);
  tester.view.viewPadding = const FakeViewPadding(top: 120);
  tester.view.displayFeatures = [
    DisplayFeature(
      // dp 194..222 (centre) — or over the header title when asked.
      bounds: holeOverHeader
          ? const Rect.fromLTWH(60, 0, 120, 120)
          : const Rect.fromLTWH(582, 0, 84, 120),
      type: DisplayFeatureType.cutout,
      state: DisplayFeatureState.unknown,
    ),
  ];
  addTearDown(tester.view.reset);
}

Future<void> _openDrawer(WidgetTester tester) async {
  await tester.timedDragFrom(
    const Offset(120, 150),
    const Offset(250, 0),
    const Duration(milliseconds: 300),
  );
  await tester.pumpAndSettle();
}

List<Server> _servers(int n) => [
  for (var i = 0; i < n; i++)
    Server(id: 's$i', name: 'PC $i', url: 'http://192.168.5.${100 + i}:49374'),
];

void main() {
  late ServerStore store;
  late SettingsStore settings;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    store = ServerStore();
    settings = SettingsStore();
  });

  Future<void> pump(WidgetTester tester, List<Server> servers) async {
    await store.save(servers);
    await tester.pumpWidget(
      MaterialApp(
        home: HomeScreen(
          store: store,
          settingsStore: settings,
          webViewBuilder: _fakeWebView,
          serverProbe: (_) async => true, // nothing leaves the test
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  /// A VPN profile, switched off: the menu has its switch.
  Future<void> withVpnProfile() async {
    await settings.setVpnConfig('client\nremote 1.2.3.4');
    await settings.setVpnEnabled(false);
  }

  Rect row(WidgetTester tester, String id) =>
      tester.getRect(find.byKey(Key('server-row-$id')));

  testWidgets('servers are tall rows at the bottom, the first one nearest to '
      'the thumb', (tester) async {
    await withVpnProfile();
    _coverScreen(tester);
    await pump(tester, _servers(3));
    await _openDrawer(tester);

    // Easy to hit, with the whole address under the name.
    expect(row(tester, 's0').height, greaterThanOrEqualTo(72));
    final name = tester.getRect(find.text('PC 0'));
    final address = tester.getRect(find.text('192.168.5.100:49374'));
    expect(address.top, greaterThanOrEqualTo(name.bottom - 1));

    // From the bottom up: page tools and strip, then PC 0, 1, 2, the title.
    final reload = tester.getRect(find.byKey(const Key('reload-button')));
    expect(reload.top - row(tester, 's0').bottom, inInclusiveRange(0, 32));
    expect(row(tester, 's1').bottom, lessThanOrEqualTo(row(tester, 's0').top));
    expect(row(tester, 's2').bottom, lessThanOrEqualTo(row(tester, 's1').top));
    final title = tester.getRect(find.text('Servers'));
    expect(row(tester, 's2').top - title.bottom, inInclusiveRange(0, 24));
    expect(find.byTooltip('Add server'), findsOneWidget);
    expect(find.text('Browser pages'), findsNothing);

    // Below them, as before.
    for (final key in ['settings-button', 'vpn-enabled-switch']) {
      expect(
        tester.getRect(find.byKey(Key(key))).top,
        greaterThanOrEqualTo(reload.bottom),
      );
    }
    expect(find.byKey(const Key('browser-button')), findsOneWidget);
  });

  testWidgets('landscape: pages and servers share the little height', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(760, 390);
    addTearDown(tester.view.reset);
    await pump(tester, [
      ..._servers(4),
      const Server(
        id: 't',
        name: 'Page',
        url: 'http://example.test/',
        type: ServerType.web,
        temporary: true,
      ),
    ]);
    await tester.timedDragFrom(
      const Offset(120, 60),
      const Offset(250, 0),
      const Duration(milliseconds: 300),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('Page').hitTestable(), findsOneWidget);
    expect(find.text('PC 0').hitTestable(), findsOneWidget);
    await tester.drag(find.text('PC 0'), const Offset(0, 300));
    await tester.pumpAndSettle();
    expect(find.text('PC 3').hitTestable(), findsOneWidget);
  });

  testWidgets('each server shows what it is by the logo of its web UI', (
    tester,
  ) async {
    _coverScreen(tester);
    await pump(tester, const [
      Server(id: 'o', name: 'HP', url: 'http://192.0.2.44:49374'),
      Server(
        id: 'd',
        name: 'HP · DSH',
        url: 'http://192.0.2.44:3080',
        type: ServerType.dsh,
      ),
    ]);
    await _openDrawer(tester);
    for (final (id, label) in [('o', 'opencode'), ('d', 'DeepSeek Harness')]) {
      final icon = find.descendant(
        of: find.byKey(Key('server-row-$id')),
        matching: find.byType(ServerIcon),
      );
      expect(tester.getSize(icon).height, greaterThanOrEqualTo(36));
      expect(
        find.descendant(
          of: icon,
          matching: find.byWidgetPredicate(
            (w) => w is Semantics && w.properties.label == label,
          ),
        ),
        findsOneWidget,
      );
    }
  });

  testWidgets('many servers: the list scrolls under its title, and nothing is '
      'under the camera', (tester) async {
    _coverScreen(tester);
    await pump(tester, _servers(12));
    await _openDrawer(tester);
    expect(tester.takeException(), isNull);
    expect(find.text('PC 0').hitTestable(), findsOneWidget);
    expect(find.text('PC 11').hitTestable(), findsNothing);
    expect(tester.getRect(find.text('Servers')).top, greaterThanOrEqualTo(40));

    await tester.drag(find.text('PC 2'), const Offset(0, 900));
    await tester.pumpAndSettle();
    expect(find.text('PC 11').hitTestable(), findsOneWidget);
    expect(find.text('Servers').hitTestable(), findsOneWidget);
  });

  testWidgets('browser pages are at the top, apart from the servers', (
    tester,
  ) async {
    _coverScreen(tester);
    final [a, b, c] = _servers(3);
    await pump(tester, [
      a,
      for (final n in [1, 2])
        Server(
          id: 't$n',
          name: 'Page $n',
          url: 'http://example.test/$n',
          type: ServerType.web,
          temporary: true,
        ),
      b,
      c,
    ]);
    await _openDrawer(tester);
    final title = tester.getRect(find.text('Browser pages'));
    expect(title.top, inInclusiveRange(40, 60));
    expect(row(tester, 't1').top, greaterThanOrEqualTo(title.bottom - 1));
    expect(row(tester, 't2').top, greaterThanOrEqualTo(row(tester, 't1').top));
    final servers = tester.getRect(find.text('Servers'));
    expect(servers.top, greaterThan(row(tester, 't2').bottom));
    expect(row(tester, 's1').top, greaterThan(servers.bottom - 1));

    // A tap shows the page, a server is still the one that is tapped.
    await tester.tap(find.text('Page 2'));
    await tester.pumpAndSettle();
    await _openDrawer(tester);
    bool selected(String id) => tester
        .widget<ListTile>(
          find.descendant(
            of: find.byKey(Key('server-row-$id')),
            matching: find.byType(ListTile),
          ),
        )
        .selected;
    expect(selected('t2'), isTrue);
    await tester.tap(find.text('PC 1'));
    await tester.pumpAndSettle();
    await _openDrawer(tester);
    expect(selected('s1'), isTrue);

    // The last page closed: the section is gone.
    for (final id in ['t1', 't2']) {
      await tester.tap(find.byKey(Key('close-tab-$id')));
      await tester.pumpAndSettle();
    }
    expect(find.text('Browser pages'), findsNothing);
    expect(row(tester, 's0').height, greaterThanOrEqualTo(72));
  });

  testWidgets('browser pages never push a server out of sight that has room', (
    tester,
  ) async {
    await withVpnProfile();
    _coverScreen(tester);
    await pump(tester, [
      ..._servers(4),
      for (final n in [1, 2])
        Server(
          id: 't$n',
          name: 'Page $n',
          url: 'http://example.test/$n',
          type: ServerType.web,
          temporary: true,
        ),
    ]);
    await _openDrawer(tester);
    final title = tester.getRect(find.text('Servers'));
    for (var i = 0; i < 4; i++) {
      expect(row(tester, 's$i').top, greaterThanOrEqualTo(title.bottom));
    }
    expect(row(tester, 't1').height, lessThanOrEqualTo(56));
    expect(find.text('Page 1').hitTestable(), findsOneWidget);
    // The top of the next one says that the list goes on.
    final divider = title.top - 14;
    expect(row(tester, 't2').top, lessThan(divider - 16));
    await tester.drag(find.text('Page 1'), const Offset(0, -200));
    await tester.pumpAndSettle();
    expect(find.text('Page 2').hitTestable(), findsOneWidget);
  });

  testWidgets('many browser pages leave room for the servers; the keyboard '
      'does not break the menu', (tester) async {
    _coverScreen(tester);
    await pump(tester, [
      ..._servers(3),
      for (var n = 0; n < 9; n++)
        Server(
          id: 't$n',
          name: 'Page $n',
          url: 'http://example.test/$n',
          type: ServerType.web,
          temporary: true,
        ),
    ]);
    await _openDrawer(tester);
    expect(tester.takeException(), isNull);
    for (var i = 0; i < 3; i++) {
      expect(find.text('PC $i').hitTestable(), findsOneWidget);
    }
    await tester.tap(find.byKey(const Key('browser-button')));
    tester.view.viewInsets = const FakeViewPadding(bottom: 900);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.byType(TextField).hitTestable(), findsOneWidget);
  });

  testWidgets('the ⋮ menu (or a long-press) edits, copies and deletes', (
    tester,
  ) async {
    _coverScreen(tester);
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String?;
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    await pump(tester, _servers(2));
    await _openDrawer(tester);

    await tester.tap(find.byKey(const Key('server-menu-s1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('server-copy')));
    await tester.pumpAndSettle();
    expect(copied, 'http://192.168.5.101:49374');

    await tester.longPress(find.byKey(const Key('server-row-s1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('server-edit')));
    await tester.pumpAndSettle();
    expect(find.text('Edit server'), findsOneWidget);
    await tester.tapAt(const Offset(5, 5)); // dismiss the sheet
    await tester.pumpAndSettle();

    await _openDrawer(tester);
    await tester.tap(find.byKey(const Key('server-menu-s1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('server-delete')));
    await tester.pumpAndSettle();
    expect(find.text('Delete server?'), findsOneWidget);
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    expect((await store.load()).map((s) => s.id), ['s0']);
  });

  testWidgets('the active server is highlighted; a tap switches to it', (
    tester,
  ) async {
    _coverScreen(tester);
    await pump(tester, _servers(3));
    await _openDrawer(tester);
    ListTile tile(String id) => tester.widget<ListTile>(
      find.descendant(
        of: find.byKey(Key('server-row-$id')),
        matching: find.byType(ListTile),
      ),
    );
    expect(tile('s0').selected, isTrue);
    expect(tile('s2').selected, isFalse);
    await tester.tap(find.text('PC 2'));
    await tester.pumpAndSettle();
    await _openDrawer(tester);
    expect(tile('s2').selected, isTrue);
  });

  testWidgets('VPN is just its icon and the switch (state in the tooltip)', (
    tester,
  ) async {
    await withVpnProfile();
    _coverScreen(tester);
    await settings.setVpnEnabled(false);
    await pump(tester, _servers(1));
    await _openDrawer(tester);
    final strip = find.byKey(const Key('vpn-enabled-toggle'));
    expect(
      find.descendant(of: strip, matching: find.byType(Text)),
      findsNothing,
    );
    expect(find.byKey(const Key('vpn-enabled-switch')), findsOneWidget);
    expect(find.byTooltip('VPN: off'), findsOneWidget);
  });

  testWidgets('the address gets all the room the name leaves (no early '
      'cut-off)', (tester) async {
    _coverScreen(tester);
    await pump(tester, const [
      Server(id: 'a', name: 'HP', url: 'http://192.168.5.144:49374'),
    ]);
    await _openDrawer(tester);
    final address = tester.getRect(find.text('192.168.5.144:49374'));
    final menu = tester.getRect(find.byKey(const Key('server-menu-a')));
    // Up to the ⋮ button (12 dp gap + the icon's 12 dp padding), not half
    // the row.
    expect(address.right, greaterThanOrEqualTo(menu.left - 24));
  });

  testWidgets('a screen reader hears what the two switches are for', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    _coverScreen(tester);
    await withVpnProfile();
    await pump(tester, _servers(1));
    await _openDrawer(tester);
    for (final label in ['PC mode', 'VPN, off']) {
      expect(
        find.semantics.byPredicate(
          (n) =>
              n.label.contains(label) &&
              n.flagsCollection.isToggled != Tristate.none,
        ),
        findsOne,
        reason: label,
      );
    }
    handle.dispose();
  });
}
