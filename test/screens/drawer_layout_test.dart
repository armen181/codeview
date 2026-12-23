import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:codeview/data/server_store.dart';
import 'package:codeview/data/settings_store.dart';
import 'package:codeview/models/server.dart';
import 'package:codeview/screens/home_screen.dart';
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

  testWidgets('servers take the room: ~10 one-line rows on the cover screen', (
    tester,
  ) async {
    _coverScreen(tester);
    await pump(tester, _servers(12));
    await _openDrawer(tester);
    var visible = 0;
    for (var i = 0; i < 12; i++) {
      if (find.text('PC $i').hitTestable().evaluate().isNotEmpty) visible++;
    }
    expect(visible, greaterThanOrEqualTo(9));
    // One line each: name and address side by side, no edit/delete icons.
    final row = tester.getRect(find.byKey(const Key('server-row-s0')));
    expect(row.height, lessThanOrEqualTo(52));
    expect(find.text('192.168.5.100:49374'), findsOneWidget);
    expect(find.byIcon(Icons.edit_outlined), findsNothing);
    expect(find.byIcon(Icons.delete_outline), findsNothing);
  });

  testWidgets('order: header in the top band, servers, page tools, then '
      'VPN / GoProxy / Browser / Settings', (tester) async {
    await withVpnProfile();
    _coverScreen(tester);
    await pump(tester, _servers(2));
    await _openDrawer(tester);
    final header = tester.getRect(find.text('Servers'));
    // The camera band (40 dp) holds the header: no row is lost to it.
    expect(header.top, lessThan(40));
    final firstRow = tester.getRect(find.byKey(const Key('server-row-s0')));
    final reload = tester.getRect(find.byKey(const Key('reload-button')));
    final settingsBtn = tester.getRect(
      find.byKey(const Key('settings-button')),
    );
    final vpn = tester.getRect(find.byKey(const Key('vpn-enabled-switch')));
    expect(header.bottom, lessThanOrEqualTo(firstRow.top + 1));
    expect(reload.top, greaterThan(firstRow.bottom));
    expect(settingsBtn.top, greaterThanOrEqualTo(reload.bottom));
    expect(vpn.top, greaterThanOrEqualTo(reload.bottom));
    expect(find.byKey(const Key('browser-button')), findsOneWidget);
    expect(find.byTooltip('Add server'), findsOneWidget);
  });

  testWidgets('a camera hole over the header: the header moves below the '
      'band', (tester) async {
    _coverScreen(tester, holeOverHeader: true);
    await pump(tester, _servers(2));
    await _openDrawer(tester);
    expect(tester.getRect(find.text('Servers')).top, greaterThanOrEqualTo(40));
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
