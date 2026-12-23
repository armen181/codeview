import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:axevpn_flutter/openvpn_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:codeview/data/bookmarks_store.dart';
import 'package:codeview/data/server_store.dart';
import 'package:codeview/data/settings_store.dart';
import 'package:codeview/models/bookmark.dart';
import 'package:codeview/models/server.dart';
import 'package:codeview/platform/screen_awake.dart';
import 'package:codeview/screens/home_screen.dart';
import 'package:codeview/screens/server_form_sheet.dart';
import 'package:codeview/vpn/vpn_controller.dart';
import 'package:codeview/vpn/vpn_notification.dart';
import 'package:codeview/widgets/debug_overlay.dart';
import 'package:codeview/widgets/webview_controls.dart';

import '../support/fake_vpn_engine.dart';
import '../support/still_screen.dart';

Widget fakeWebView(Server server, WebViewControls? controls) =>
    Container(key: ValueKey('webview-${server.id}'), color: Colors.blue);

/// Stateful fake webview: records the (id, url) each State was created
/// with — mirroring the real `ServerWebView`, whose State holds the live
/// controller. A URL edit recreates the State (HomeScreen keys by id|url),
/// so the new URL is recorded by a fresh initState, never a didUpdateWidget.
/// Also mirrors the controls listener: reload ticks and zoom levels are
/// recorded the same way the real webview applies them.
final List<(String, String)> fakeWebViewObservations = [];
final List<(int, double)> fakeWebViewControlEvents = [];
int fakeWebViewStateCount = 0;

class _FakeWebView extends StatefulWidget {
  const _FakeWebView({required this.server, this.controls});

  final Server server;
  final WebViewControls? controls;

  @override
  State<_FakeWebView> createState() => _FakeWebViewState();
}

class _FakeWebViewState extends State<_FakeWebView> {
  late String id;
  late String url;
  int _lastReloadTick = 0;
  double _lastZoom = 1.0;

  @override
  void initState() {
    super.initState();
    fakeWebViewStateCount++;
    id = widget.server.id;
    url = widget.server.url;
    fakeWebViewObservations.add((id, url));
    _lastReloadTick = widget.controls?.reloadTick ?? 0;
    _lastZoom = widget.controls?.zoom ?? 1.0;
    widget.controls?.addListener(_onControlsChanged);
  }

  @override
  void dispose() {
    widget.controls?.removeListener(_onControlsChanged);
    super.dispose();
  }

  void _onControlsChanged() {
    final controls = widget.controls;
    if (controls == null) return;
    if (controls.reloadTick != _lastReloadTick) {
      _lastReloadTick = controls.reloadTick;
      fakeWebViewControlEvents.add((controls.reloadTick, _lastZoom));
    }
    if (controls.zoom != _lastZoom) {
      _lastZoom = controls.zoom;
      fakeWebViewControlEvents.add((_lastReloadTick, controls.zoom));
    }
  }

  @override
  Widget build(BuildContext context) => Text('webview-$id-$url');
}

Widget statefulFakeWebView(Server server, WebViewControls? controls) =>
    _FakeWebView(server: server, controls: controls);

Future<void> _openDrawer(WidgetTester tester) async {
  // No hamburger button — the drawer opens by a rightward swipe in the
  // TOP gesture zone (top 30% of the screen).
  await tester.timedDragFrom(
    const Offset(180, 100),
    const Offset(130, 0),
    const Duration(milliseconds: 300),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('empty state -> add server via drawer -> webview appears', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final store = ServerStore();
    await tester.pumpWidget(
      MaterialApp(
        home: HomeScreen(store: store, webViewBuilder: fakeWebView),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('No servers yet'), findsOneWidget);

    await tester.tap(find.text('Add server'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(serverNameFieldKey), 'Alpha');
    await tester.enterText(find.byKey(serverUrlFieldKey), 'http://host:58627');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    final webviews = find.byWidgetPredicate(
      (w) =>
          w.key is ValueKey<String> &&
          (w.key as ValueKey<String>).value.startsWith('webview-'),
    );
    expect(webviews, findsOneWidget);

    // the new server appears in the drawer
    await _openDrawer(tester);
    expect(find.text('Alpha'), findsOneWidget);

    final saved = await store.load();
    expect(saved, hasLength(1));
    expect(saved.first.name, 'Alpha');
  });

  testWidgets('two servers: drawer select switches IndexedStack index', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final store = ServerStore();
    await store.save([
      Server(id: 'a', name: 'Alpha', url: 'http://a:1'),
      Server(id: 'b', name: 'OpenCode', url: 'http://b:2'),
    ]);
    await tester.pumpWidget(
      MaterialApp(
        home: HomeScreen(store: store, webViewBuilder: fakeWebView),
      ),
    );
    await tester.pumpAndSettle();

    IndexedStack stack() =>
        tester.widget<IndexedStack>(find.byType(IndexedStack));
    expect(stack().index, 0);

    await _openDrawer(tester);
    await tester.tap(find.text('OpenCode'));
    await tester.pumpAndSettle();
    expect(stack().index, 1);
  });

  testWidgets('top loading bar shows while the active page is not loaded', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final store = ServerStore();
    await store.save([Server(id: 'a', name: 'Alpha', url: 'http://a:1')]);
    await tester.pumpWidget(
      MaterialApp(
        home: HomeScreen(store: store, webViewBuilder: fakeWebView),
      ),
    );
    await tester.pumpAndSettle();

    // The fake webview never reports "loaded", so the bar stays visible
    // (progress 0 < 1). A real webview reaches 1.0 and the bar fades out.
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
  });

  testWidgets('delete asks for confirmation and removes the server', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final store = ServerStore();
    await store.save([
      Server(id: 'a', name: 'Alpha', url: 'http://a:1'),
      Server(id: 'b', name: 'OpenCode', url: 'http://b:2'),
    ]);
    await tester.pumpWidget(
      MaterialApp(
        home: HomeScreen(store: store, webViewBuilder: fakeWebView),
      ),
    );
    await tester.pumpAndSettle();

    await _openDrawer(tester);
    await tester.tap(find.byIcon(Icons.more_vert).first);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('server-delete')));
    await tester.pumpAndSettle();
    expect(find.text('Delete server?'), findsOneWidget);
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();

    final saved = await store.load();
    expect(saved, hasLength(1));
    expect(saved.first.id, 'b');
    expect(find.byKey(const ValueKey('webview-b')), findsOneWidget);
  });

  testWidgets(
    'delete keeps the surviving webview state bound to its own server '
    '(regression: children keyed by server id)',
    (tester) async {
      fakeWebViewObservations.clear();
      fakeWebViewStateCount = 0;
      SharedPreferences.setMockInitialValues({});
      final store = ServerStore();
      await store.save([
        Server(id: 'a', name: 'Alpha', url: 'http://a:1'),
        Server(id: 'b', name: 'OpenCode', url: 'http://b:2'),
      ]);
      await tester.pumpWidget(
        MaterialApp(
          home: HomeScreen(store: store, webViewBuilder: statefulFakeWebView),
        ),
      );
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 5)); // the second page

      // Inactive IndexedStack children are kept offstage — find them anyway.
      expect(
        find.text('webview-a-http://a:1', skipOffstage: false),
        findsOneWidget,
      );
      expect(
        find.text('webview-b-http://b:2', skipOffstage: false),
        findsOneWidget,
      );

      await _openDrawer(tester);
      await tester.tap(find.byIcon(Icons.more_vert).first);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('server-delete')));
      await tester.pumpAndSettle();
      expect(find.text('Delete server?'), findsOneWidget);
      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();

      // Regression: without keying, the 'a' State survived in place (showing
      // server a's page and session) while the drawer highlighted server b.
      expect(
        find.text('webview-b-http://b:2', skipOffstage: false),
        findsOneWidget,
      );
      expect(
        find.textContaining('webview-a', skipOffstage: false),
        findsNothing,
      );
      // b's State was constructed fresh with b's id — IndexedStack's internal
      // Visibility layer re-inflates children when the list shrinks, so the
      // fresh State must be bound to b (never a recycled 'a' State).
      expect(fakeWebViewStateCount, 3);
      expect(fakeWebViewObservations.last, ('b', 'http://b:2'));

      final saved = await store.load();
      expect(saved, hasLength(1));
      expect(saved.first.id, 'b');
    },
  );

  testWidgets('editing a server URL recreates the webview bound to the new '
      'URL (regression: keyed by id|url)', (tester) async {
    fakeWebViewObservations.clear();
    fakeWebViewStateCount = 0;
    SharedPreferences.setMockInitialValues({});
    final store = ServerStore();
    await store.save([Server(id: 'a', name: 'Alpha', url: 'http://old:1')]);
    await tester.pumpWidget(
      MaterialApp(
        home: HomeScreen(store: store, webViewBuilder: statefulFakeWebView),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('webview-a-http://old:1'), findsOneWidget);

    await _openDrawer(tester);
    await tester.tap(find.byIcon(Icons.more_vert).first);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('server-edit')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(serverUrlFieldKey), 'http://new:2');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    // The URL edit must recreate the webview bound to the new URL — the old
    // State (old URL) is disposed, the fresh State records the new URL.
    expect(fakeWebViewObservations, contains(('a', 'http://new:2')));
    expect(find.text('webview-a-http://new:2'), findsOneWidget);
    expect(find.text('webview-a-http://old:1'), findsNothing);
  });

  testWidgets('drawer swipe works only in the top zone', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final store = ServerStore();
    await store.save([Server(id: 'a', name: 'Alpha', url: 'http://a:1')]);
    await tester.pumpWidget(
      MaterialApp(
        home: HomeScreen(store: store, webViewBuilder: fakeWebView),
      ),
    );
    await tester.pumpAndSettle();

    // The detector exists only when servers (webviews) are shown.
    expect(find.byKey(const Key('drawer-swipe-detector')), findsOneWidget);
    expect(find.text('Servers'), findsNothing);

    // A swipe in the MIDDLE of the screen does NOT open the drawer
    // (the gesture is restricted to the top 30%).
    await tester.timedDragFrom(
      const Offset(180, 400),
      const Offset(220, 0),
      const Duration(milliseconds: 300),
    );
    await tester.pumpAndSettle();
    expect(find.text('Servers'), findsNothing);

    // A swipe in the TOP zone does.
    await tester.timedDragFrom(
      const Offset(180, 100),
      const Offset(220, 0),
      const Duration(milliseconds: 300),
    );
    await tester.pumpAndSettle();
    expect(find.text('Servers'), findsOneWidget);

    // Close via the scrim (right screen edge), like a user would.
    await tester.tapAt(const Offset(790, 400));
    await tester.pumpAndSettle();
    expect(find.text('Servers'), findsNothing);
  });

  testWidgets('configured drawer zone moves where the swipe works', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final store = ServerStore();
    final settingsStore = SettingsStore();
    // Move the drawer zone to 40%..70% of the screen height.
    await settingsStore.setDrawerZoneTop(40);
    await settingsStore.setDrawerZoneHeight(30);
    await store.save([Server(id: 'a', name: 'Alpha', url: 'http://a:1')]);
    await tester.pumpWidget(
      MaterialApp(
        home: HomeScreen(
          store: store,
          settingsStore: settingsStore,
          webViewBuilder: fakeWebView,
        ),
      ),
    );
    await tester.pumpAndSettle();

    // The OLD top zone (y=100) no longer opens the drawer.
    await tester.timedDragFrom(
      const Offset(180, 100),
      const Offset(220, 0),
      const Duration(milliseconds: 300),
    );
    await tester.pumpAndSettle();
    expect(find.text('Servers'), findsNothing);

    // The configured zone (40% of 600 = y 240..420) does.
    await tester.timedDragFrom(
      const Offset(180, 300),
      const Offset(220, 0),
      const Duration(milliseconds: 300),
    );
    await tester.pumpAndSettle();
    expect(find.text('Servers'), findsOneWidget);
  });

  testWidgets('configured swipe distance changes when the drawer opens', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final store = ServerStore();
    final settingsStore = SettingsStore();
    // A very short swipe distance: 5% of 800 width = 40px.
    await settingsStore.setDrawerSwipe(5);
    await store.save([Server(id: 'a', name: 'Alpha', url: 'http://a:1')]);
    await tester.pumpWidget(
      MaterialApp(
        home: HomeScreen(
          store: store,
          settingsStore: settingsStore,
          webViewBuilder: fakeWebView,
        ),
      ),
    );
    await tester.pumpAndSettle();

    // 60px rightward swipe in the top zone — below the default 80px (10%)
    // threshold, above the configured 40px — must open the drawer.
    await tester.timedDragFrom(
      const Offset(180, 100),
      const Offset(60, 0),
      const Duration(milliseconds: 300),
    );
    await tester.pumpAndSettle();
    expect(find.text('Servers'), findsOneWidget);
  });

  testWidgets('configured commit distance makes short swipes switch servers', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final store = ServerStore();
    final settingsStore = SettingsStore();
    // Commit at 10% of the width (80px) instead of the default 30%.
    await settingsStore.setSwitchSwipe(10);
    await store.save([
      Server(id: 'a', name: 'Alpha', url: 'http://a:1'),
      Server(id: 'b', name: 'OpenCode', url: 'http://b:2'),
    ]);
    await tester.pumpWidget(
      MaterialApp(
        home: HomeScreen(
          store: store,
          settingsStore: settingsStore,
          webViewBuilder: fakeWebView,
        ),
      ),
    );
    await tester.pumpAndSettle();

    IndexedStack stack() =>
        tester.widget<IndexedStack>(find.byType(IndexedStack));
    expect(stack().index, 0);

    // A 100px left swipe (12.5% — under the default 30% commit, over the
    // configured 10%) must switch to the next server.
    await tester.timedDragFrom(
      const Offset(600, 570),
      const Offset(-100, 0),
      const Duration(milliseconds: 300),
    );
    await tester.pumpAndSettle();
    expect(stack().index, 1);
  });

  testWidgets('drawer controls: zoom and reload act on the active webview', (
    tester,
  ) async {
    fakeWebViewObservations.clear();
    fakeWebViewStateCount = 0;
    fakeWebViewControlEvents.clear();
    SharedPreferences.setMockInitialValues({});
    final store = ServerStore();
    await store.save([Server(id: 'a', name: 'Alpha', url: 'http://a:1')]);
    await tester.pumpWidget(
      MaterialApp(
        home: HomeScreen(store: store, webViewBuilder: statefulFakeWebView),
      ),
    );
    await tester.pumpAndSettle();

    await _openDrawer(tester);
    expect(find.text('100%'), findsOneWidget);

    // Zoom in twice: 100 -> 105 -> 110, each step reaching the webview.
    await tester.tap(find.byKey(const Key('zoom-in')));
    await tester.pump();
    expect(find.text('105%'), findsOneWidget);
    expect(fakeWebViewControlEvents, contains((0, 1.05)));

    await tester.tap(find.byKey(const Key('zoom-in')));
    await tester.pump();
    expect(find.text('110%'), findsOneWidget);

    // Reload reaches the webview too.
    await tester.tap(find.byKey(const Key('reload-button')));
    await tester.pump();
    expect(fakeWebViewControlEvents, contains((1, 1.1)));

    // Zoom out to the minimum; the button then disables.
    while (true) {
      final before = tester
          .widget<Text>(find.byKey(const Key('zoom-label')))
          .data;
      await tester.tap(find.byKey(const Key('zoom-out')));
      await tester.pump();
      final after = tester
          .widget<Text>(find.byKey(const Key('zoom-label')))
          .data;
      if (before == after) break;
    }
    expect(find.text('50%'), findsOneWidget);
    final outButton = tester.widget<IconButton>(
      find.byKey(const Key('zoom-out')),
    );
    expect(outButton.onPressed, isNull);
  });

  testWidgets('drawer controls are disabled when there are no servers', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final store = ServerStore();
    await tester.pumpWidget(
      MaterialApp(
        home: HomeScreen(store: store, webViewBuilder: fakeWebView),
      ),
    );
    await tester.pumpAndSettle();

    // Empty state: no swipe detector — the Scaffold's built-in edge drag
    // opens the drawer.
    await tester.timedDragFrom(
      const Offset(5, 400),
      const Offset(250, 0),
      const Duration(milliseconds: 300),
    );
    await tester.pumpAndSettle();
    expect(find.text('Servers'), findsOneWidget);
    expect(find.text('100%'), findsOneWidget);

    await tester.tap(find.byKey(const Key('zoom-in')));
    await tester.pump();
    expect(find.text('100%'), findsOneWidget);
    final reloadButton = tester.widget<IconButton>(
      find.byKey(const Key('reload-button')),
    );
    expect(reloadButton.onPressed, isNull);
  });

  testWidgets('each server remembers its own text size', (tester) async {
    fakeWebViewControlEvents.clear();
    SharedPreferences.setMockInitialValues({});
    final store = ServerStore();
    await store.save([
      Server(
        id: 'a',
        name: 'Alpha',
        url: 'http://a:1',
        zoomPortrait: 125,
        zoomLandscape: 125,
      ),
      Server(id: 'b', name: 'OpenCode', url: 'http://b:2'),
    ]);
    await tester.pumpWidget(
      MaterialApp(
        home: HomeScreen(store: store, webViewBuilder: fakeWebView),
      ),
    );
    await tester.pumpAndSettle();

    // Active server 'a' has its own 125% — the drawer shows it.
    await _openDrawer(tester);
    expect(find.text('125%'), findsOneWidget);

    // Switch to 'b' (100%) — the controls follow the server.
    await tester.tap(find.text('OpenCode'));
    await tester.pumpAndSettle();
    await _openDrawer(tester); // selection closes the drawer
    expect(find.text('100%'), findsOneWidget);

    // Bump 'b' to 105% — persisted to its own entry.
    await tester.tap(find.byKey(const Key('zoom-in')));
    await tester.pump();
    expect(find.text('105%'), findsOneWidget);
    final saved = await store.load();
    // The default test view is landscape — bumps persist to landscape.
    expect(saved.firstWhere((s) => s.id == 'b').zoomLandscape, 105);
    expect(saved.firstWhere((s) => s.id == 'a').zoomLandscape, 125);

    // Switch back to 'a' — its 125% comes back.
    await tester.tap(find.text('Alpha'));
    await tester.pumpAndSettle();
    await _openDrawer(tester);
    expect(find.text('125%'), findsOneWidget);
  });

  testWidgets(
    'zoom is stored per orientation; rotation applies the other value',
    (tester) async {
      fakeWebViewControlEvents.clear();
      SharedPreferences.setMockInitialValues({});
      final store = ServerStore();
      await store.save([
        Server(
          id: 'a',
          name: 'OpenCode',
          url: 'http://a:1',
          zoomPortrait: 100,
          zoomLandscape: 130,
        ),
      ]);
      // Default test view is 800x600 logical (landscape, dpr 3.0). Rotations
      // below keep the logical width >= 600 so the drawer swipe still works.
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          home: HomeScreen(store: store, webViewBuilder: fakeWebView),
        ),
      );
      await tester.pumpAndSettle();

      // Landscape: the landscape 130% is active.
      await _openDrawer(tester);
      expect(find.text('130%'), findsOneWidget);

      // Zoom out in landscape — persists LANDSCAPE only.
      await tester.tap(find.byKey(const Key('zoom-out')));
      await tester.pump();
      expect(find.text('125%'), findsOneWidget);
      var saved = await store.load();
      expect(saved.single.zoomLandscape, 125);
      expect(saved.single.zoomPortrait, 100);

      // Rotate to portrait (the drawer stays open; the label follows the
      // controls, which the rotation hook re-syncs): portrait 100% applies.
      tester.view.physicalSize = const Size(
        600 * 3,
        800 * 3,
      ); // 600x800 logical
      await tester.pumpAndSettle();
      expect(find.text('100%'), findsOneWidget);
      saved = await store.load();
      expect(saved.single.zoomPortrait, 100);
      expect(saved.single.zoomLandscape, 125);

      // Zoom in portrait — persists PORTRAIT only.
      await tester.tap(find.byKey(const Key('zoom-in')));
      await tester.pump();
      expect(find.text('105%'), findsOneWidget);
      saved = await store.load();
      expect(saved.single.zoomPortrait, 105);
      expect(saved.single.zoomLandscape, 125);

      // Rotate back to landscape: 125% comes back.
      tester.view.physicalSize = const Size(
        800 * 3,
        600 * 3,
      ); // 800x600 logical
      await tester.pumpAndSettle();
      expect(find.text('125%'), findsOneWidget);
    },
  );

  testWidgets('bottom zone: left swipe past half commits the server switch '
      'and shows the name banner', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final store = ServerStore();
    await store.save([
      Server(id: 'a', name: 'Alpha', url: 'http://a:1'),
      Server(id: 'b', name: 'OpenCode', url: 'http://b:2'),
    ]);
    await tester.pumpWidget(
      MaterialApp(
        home: HomeScreen(store: store, webViewBuilder: fakeWebView),
      ),
    );
    await tester.pumpAndSettle();

    IndexedStack stack() =>
        tester.widget<IndexedStack>(find.byType(IndexedStack));
    expect(stack().index, 0);

    // Left swipe in the bottom zone (y=560, 15% zone of a 600-tall
    // surface), past 50% of the width -> commit to the next server.
    await tester.timedDragFrom(
      const Offset(600, 560),
      const Offset(-500, 0),
      const Duration(milliseconds: 300),
    );
    await tester.pumpAndSettle();
    expect(stack().index, 1);

    // The banner shows the new server's name, then fades away after 3s.
    expect(find.text('OpenCode'), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
    await tester.pump(const Duration(milliseconds: 450));
    await tester.pumpAndSettle();
    expect(find.text('OpenCode'), findsNothing);
  });

  testWidgets(
    'bottom zone: short swipe cancels, right swipe wraps cyclically',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final store = ServerStore();
      await store.save([
        Server(id: 'a', name: 'Alpha', url: 'http://a:1'),
        Server(id: 'b', name: 'OpenCode', url: 'http://b:2'),
        Server(id: 'c', name: 'Third', url: 'http://c:3'),
      ]);
      await tester.pumpWidget(
        MaterialApp(
          home: HomeScreen(store: store, webViewBuilder: fakeWebView),
        ),
      );
      await tester.pumpAndSettle();

      IndexedStack stack() =>
          tester.widget<IndexedStack>(find.byType(IndexedStack));
      expect(stack().index, 0);

      // Short left swipe (< 30%) -> cancels, stays on server 0.
      await tester.timedDragFrom(
        const Offset(600, 560),
        const Offset(-150, 0),
        const Duration(milliseconds: 300),
      );
      await tester.pumpAndSettle();
      expect(stack().index, 0);

      // Just past the 30% threshold (250px of 800) -> commits.
      await tester.timedDragFrom(
        const Offset(600, 560),
        const Offset(-250, 0),
        const Duration(milliseconds: 300),
      );
      await tester.pumpAndSettle();
      expect(stack().index, 1);

      // Back to server 0 for the wrap checks.
      await tester.timedDragFrom(
        const Offset(200, 560),
        const Offset(500, 0),
        const Duration(milliseconds: 300),
      );
      await tester.pumpAndSettle();
      expect(stack().index, 0);

      // Right swipe (previous) from the FIRST server -> wraps to the LAST.
      await tester.timedDragFrom(
        const Offset(200, 560),
        const Offset(500, 0),
        const Duration(milliseconds: 300),
      );
      await tester.pumpAndSettle();
      expect(stack().index, 2);

      // Left swipe -> next wraps to the first.
      await tester.timedDragFrom(
        const Offset(600, 560),
        const Offset(-500, 0),
        const Duration(milliseconds: 300),
      );
      await tester.pumpAndSettle();
      expect(stack().index, 0);
    },
  );

  testWidgets('pc mode toggle persists per server', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final store = ServerStore();
    await store.save([
      Server(id: 'a', name: 'Alpha', url: 'http://a:1'),
      Server(id: 'b', name: 'OpenCode', url: 'http://b:2'),
    ]);
    await tester.pumpWidget(
      MaterialApp(
        home: HomeScreen(store: store, webViewBuilder: fakeWebView),
      ),
    );
    await tester.pumpAndSettle();

    // Active server 'a' starts with pc mode off.
    await _openDrawer(tester);
    final switchA = tester.widget<Switch>(
      find.byKey(const Key('pc-mode-switch')),
    );
    expect(switchA.value, isFalse);

    // Toggle it on -> persisted to 'a' only.
    await tester.tap(find.byKey(const Key('pc-mode-switch')));
    await tester.pumpAndSettle();
    final saved = await store.load();
    expect(saved.firstWhere((s) => s.id == 'a').pcMode, isTrue);
    expect(saved.firstWhere((s) => s.id == 'b').pcMode, isFalse);

    // Switch to 'b' — its own (off) state shows.
    await tester.tap(find.text('OpenCode'));
    await tester.pumpAndSettle();
    await _openDrawer(tester);
    expect(
      tester.widget<Switch>(find.byKey(const Key('pc-mode-switch'))).value,
      isFalse,
    );

    // Back to 'a' — pc mode still on.
    await tester.tap(find.text('Alpha'));
    await tester.pumpAndSettle();
    await _openDrawer(tester);
    expect(
      tester.widget<Switch>(find.byKey(const Key('pc-mode-switch'))).value,
      isTrue,
    );
  });

  testWidgets('middle zone does not trigger the server switch', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final store = ServerStore();
    await store.save([
      Server(id: 'a', name: 'Alpha', url: 'http://a:1'),
      Server(id: 'b', name: 'OpenCode', url: 'http://b:2'),
    ]);
    await tester.pumpWidget(
      MaterialApp(
        home: HomeScreen(store: store, webViewBuilder: fakeWebView),
      ),
    );
    await tester.pumpAndSettle();

    IndexedStack stack() =>
        tester.widget<IndexedStack>(find.byType(IndexedStack));
    expect(stack().index, 0);

    // A long left swipe in the MIDDLE zone (y=350) does nothing.
    await tester.timedDragFrom(
      const Offset(600, 350),
      const Offset(-500, 0),
      const Duration(milliseconds: 300),
    );
    await tester.pumpAndSettle();
    expect(stack().index, 0);
    expect(find.text('OpenCode'), findsNothing);
  });

  testWidgets('vertical scrolls in the gesture zones are ignored '
      '(direction lock)', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final store = ServerStore();
    await store.save([
      Server(id: 'a', name: 'Alpha', url: 'http://a:1'),
      Server(id: 'b', name: 'OpenCode', url: 'http://b:2'),
    ]);
    await tester.pumpWidget(
      MaterialApp(
        home: HomeScreen(store: store, webViewBuilder: fakeWebView),
      ),
    );
    await tester.pumpAndSettle();

    IndexedStack stack() =>
        tester.widget<IndexedStack>(find.byType(IndexedStack));
    expect(stack().index, 0);

    // A VERTICAL drag in the bottom switch zone is a page scroll — it must
    // not switch servers even though it easily exceeds the swipe distance.
    await tester.timedDragFrom(
      const Offset(400, 560),
      const Offset(0, -200),
      const Duration(milliseconds: 300),
    );
    await tester.pumpAndSettle();
    expect(stack().index, 0);

    // A VERTICAL drag in the top drawer zone must not open the drawer.
    await tester.timedDragFrom(
      const Offset(400, 60),
      const Offset(0, 120),
      const Duration(milliseconds: 300),
    );
    await tester.pumpAndSettle();
    expect(find.text('Servers'), findsNothing);

    // A diagonal drag that is clearly more vertical also does nothing.
    await tester.timedDragFrom(
      const Offset(400, 560),
      const Offset(-80, -220),
      const Duration(milliseconds: 300),
    );
    await tester.pumpAndSettle();
    expect(stack().index, 0);
  });

  testWidgets('drawer bottom opens settings; debug overlay shows when on', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final store = ServerStore();
    final settingsStore = SettingsStore();
    await store.save([Server(id: 'a', name: 'Alpha', url: 'http://a:1')]);
    await tester.pumpWidget(
      MaterialApp(
        home: HomeScreen(
          store: store,
          settingsStore: settingsStore,
          webViewBuilder: fakeWebView,
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Off by default: no overlay anywhere.
    expect(find.byType(DebugOverlay), findsNothing);

    // The drawer has a Settings entry at the bottom.
    await _openDrawer(tester);
    expect(find.byKey(const Key('settings-button')), findsOneWidget);

    // Tap it -> the settings screen opens (drawer closes).
    await tester.tap(find.byKey(const Key('settings-button')));
    await tester.pumpAndSettle();
    expect(find.text('Voice Input'), findsOneWidget);

    // Enable the debug overlay (scroll down to the Debug section first).
    // From here on the overlay's periodic 1s poll schedules frames, so
    // pumpAndSettle would never settle — use bounded pumps.
    await tester.scrollUntilVisible(
      find.byKey(const Key('debug-overlay-toggle')),
      150,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pump();
    await tester.tap(find.byKey(const Key('debug-overlay-toggle')));
    await tester.pump();

    // Back to home -> the overlay is now in the tree.
    await tester.pageBack();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(DebugOverlay), findsOneWidget);

    // Disposing the tree cancels the overlay's poll timer.
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('mic button shows on DSH pages too', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final store = ServerStore();
    final settingsStore = SettingsStore();
    await store.save([
      Server(id: 'd', name: 'DSH', url: 'http://d:3080/', type: ServerType.dsh),
    ]);
    await settingsStore.setVoiceEnabled(true);
    await tester.pumpWidget(
      MaterialApp(
        home: HomeScreen(
          store: store,
          settingsStore: settingsStore,
          webViewBuilder: fakeWebView,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('voice-input-button')), findsOneWidget);
  });

  testWidgets('mic button shows only when voice enabled on an opencode '
      'server', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final store = ServerStore();
    final settingsStore = SettingsStore();
    await store.save([
      Server(
        id: 'a',
        name: 'OpenCode',
        url: 'http://a:1',
        type: ServerType.opencode,
      ),
      Server(
        id: 'b',
        name: 'VS Code',
        url: 'http://b:2',
        type: ServerType.vscode,
      ),
    ]);
    await tester.pumpWidget(
      MaterialApp(
        home: HomeScreen(
          store: store,
          settingsStore: settingsStore,
          webViewBuilder: fakeWebView,
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Disabled by default: no mic button anywhere.
    expect(find.byKey(const Key('voice-input-button')), findsNothing);

    // Enable voice input -> visible for the active opencode server.
    await settingsStore.setVoiceEnabled(true);
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(
      MaterialApp(
        home: HomeScreen(
          store: store,
          settingsStore: settingsStore,
          webViewBuilder: fakeWebView,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('voice-input-button')), findsOneWidget);

    // Switch to the VS Code server via the drawer -> the mic button
    // disappears.
    await _openDrawer(tester);
    await tester.tap(find.text('VS Code'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('voice-input-button')), findsNothing);

    // Back to opencode -> visible again.
    await _openDrawer(tester);
    await tester.tap(find.text('OpenCode'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('voice-input-button')), findsOneWidget);
  });

  testWidgets('second AI-edit button shows with AI on; hidden with AI off '
      'or the option off', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final store = ServerStore();
    final settingsStore = SettingsStore();
    await store.save([
      Server(
        id: 'a',
        name: 'OpenCode',
        url: 'http://a:1',
        type: ServerType.opencode,
      ),
    ]);

    Future<void> pump() async {
      await tester.pumpWidget(
        MaterialApp(
          home: HomeScreen(
            store: store,
            settingsStore: settingsStore,
            webViewBuilder: fakeWebView,
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    // Reload settings into a fresh HomeScreen (they load in initState).
    Future<void> repump() async {
      await tester.pumpWidget(const SizedBox());
      await pump();
    }

    await settingsStore.setVoiceEnabled(true);
    await pump();

    // AI off by default: only the mic, no AI button.
    expect(find.byKey(const Key('voice-input-button')), findsOneWidget);
    expect(find.byKey(const Key('ai-voice-input-button')), findsNothing);

    // AI enabled (second button defaults on): both buttons show.
    await settingsStore.setAiEnabled(true);
    await repump();
    expect(find.byKey(const Key('voice-input-button')), findsOneWidget);
    expect(find.byKey(const Key('ai-voice-input-button')), findsOneWidget);

    // Second-button option off -> single (smart) button again.
    await settingsStore.setAiSecondButton(false);
    await repump();
    expect(find.byKey(const Key('voice-input-button')), findsOneWidget);
    expect(find.byKey(const Key('ai-voice-input-button')), findsNothing);

    // AI disabled even with the option on -> single button.
    await settingsStore.setAiSecondButton(true);
    await settingsStore.setAiEnabled(false);
    await repump();
    expect(find.byKey(const Key('voice-input-button')), findsOneWidget);
    expect(find.byKey(const Key('ai-voice-input-button')), findsNothing);
  });

  testWidgets(
    'no bar button in the dock; an old "bar hidden" choice is ignored',
    (tester) async {
      // A choice stored by the old bar button.
      SharedPreferences.setMockInitialValues({'opencodeBarHidden': true});
      final store = ServerStore();
      final settingsStore = SettingsStore();
      await store.save([
        Server(
          id: 'a',
          name: 'OpenCode',
          url: 'http://a:1',
          type: ServerType.opencode,
        ),
      ]);
      await settingsStore.setVoiceEnabled(true);

      Future<void> pump() async {
        await tester.pumpWidget(
          MaterialApp(
            home: HomeScreen(
              store: store,
              settingsStore: settingsStore,
              webViewBuilder: fakeWebView,
            ),
          ),
        );
        await tester.pumpAndSettle();
      }

      await pump();
      // opencode's bar now follows the composer text by itself.
      expect(find.byKey(const Key('ptt-dock')), findsOneWidget);
      expect(find.byKey(const Key('opencode-bar-toggle')), findsNothing);
      expect(find.byIcon(Icons.keyboard_double_arrow_down), findsNothing);
      expect(find.byIcon(Icons.keyboard_double_arrow_up), findsNothing);
    },
  );

  testWidgets('a stored "keep screen awake" is applied when the app opens', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final calls = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      kScreenAwakeChannel,
      (call) async {
        calls.add('${call.method}(${call.arguments})');
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        kScreenAwakeChannel,
        null,
      ),
    );
    final settingsStore = SettingsStore();
    await settingsStore.setKeepScreenOn(true);
    await tester.pumpWidget(
      MaterialApp(
        home: HomeScreen(
          store: ServerStore(),
          settingsStore: settingsStore,
          webViewBuilder: fakeWebView,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(calls, contains('setKeepScreenOn(true)'));
  });

  testWidgets('back shows an exit hint; a second back within 2s exits', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final store = ServerStore();
    await store.save([Server(id: 'a', name: 'Alpha', url: 'http://a:1')]);
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    var pops = 0;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'SystemNavigator.pop') pops++;
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );

    await tester.pumpWidget(
      MaterialApp(
        home: HomeScreen(store: store, webViewBuilder: fakeWebView),
      ),
    );
    await tester.pumpAndSettle();

    // First back (no webview history in the fake): hint only, app alive.
    await tester.binding.handlePopRoute();
    await tester.pump();
    expect(find.text('Press back again to exit'), findsOneWidget);
    expect(pops, 0);

    // Second back within the 2s window: exits.
    await tester.binding.handlePopRoute();
    await tester.pump();
    expect(pops, 1);
  });

  testWidgets('back closes the open drawer instead of showing the hint', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final store = ServerStore();
    await store.save([Server(id: 'a', name: 'Alpha', url: 'http://a:1')]);

    await tester.pumpWidget(
      MaterialApp(
        home: HomeScreen(store: store, webViewBuilder: fakeWebView),
      ),
    );
    await tester.pumpAndSettle();

    await _openDrawer(tester);
    expect(find.text('Servers'), findsOneWidget);

    // Back closes the drawer (framework default), no exit hint.
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Servers'), findsNothing);
    expect(find.text('Press back again to exit'), findsNothing);
  });

  testWidgets('browser bar opens a temporary tab and closes it', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final store = ServerStore();
    final bookmarksStore = BookmarksStore();
    await store.save([Server(id: 'a', name: 'Alpha', url: 'http://a:1')]);
    await tester.pumpWidget(
      MaterialApp(
        home: HomeScreen(
          store: store,
          bookmarksStore: bookmarksStore,
          webViewBuilder: fakeWebView,
        ),
      ),
    );
    await tester.pumpAndSettle();

    await _openDrawer(tester);
    // The browser panel is hidden until the Browser button is tapped.
    expect(find.byKey(const Key('browser-url-field')), findsNothing);
    await tester.tap(find.byKey(const Key('browser-button')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('browser-back')), findsOneWidget);
    expect(find.byKey(const Key('browser-forward')), findsOneWidget);
    expect(find.byKey(const Key('browser-url-field')), findsOneWidget);

    // Enter a URL -> a temporary tab appears (the drawer closes on Go).
    await tester.enterText(
      find.byKey(const Key('browser-url-field')),
      'my.site:8080',
    );
    await tester.tap(find.byKey(const Key('browser-go')));
    await tester.pumpAndSettle();

    final saved = await store.load();
    final tab = saved.firstWhere((s) => s.name == 'my.site');
    expect(tab.temporary, isTrue);
    expect(tab.type, ServerType.web);
    expect(tab.url, 'http://my.site:8080');

    // The tab shows in the drawer and closes with its X.
    await _openDrawer(tester);
    expect(find.text('my.site'), findsOneWidget);
    await tester.tap(find.byKey(Key('close-tab-${tab.id}')));
    await tester.pumpAndSettle();
    expect(find.text('my.site'), findsNothing);
    expect((await store.load()).where((s) => s.temporary), isEmpty);
  });

  testWidgets('bookmark current page and open a bookmark as a tab', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final store = ServerStore();
    final bookmarksStore = BookmarksStore();
    await store.save([Server(id: 'a', name: 'Alpha', url: 'http://a:1')]);
    await tester.pumpWidget(
      MaterialApp(
        home: HomeScreen(
          store: store,
          bookmarksStore: bookmarksStore,
          webViewBuilder: fakeWebView,
        ),
      ),
    );
    await tester.pumpAndSettle();

    Future<void> openBookmarks() async {
      await _openDrawer(tester);
      if (find.byKey(const Key('browser-bookmarks')).evaluate().isEmpty) {
        await tester.tap(find.byKey(const Key('browser-button')));
        await tester.pumpAndSettle();
      }
      await tester.tap(find.byKey(const Key('browser-bookmarks')));
      await tester.pumpAndSettle();
    }

    await openBookmarks();
    await tester.tap(find.byKey(const Key('bookmark-current')));
    await tester.pumpAndSettle();
    final saved = await bookmarksStore.load();
    expect(saved.single.url, 'http://a:1');
    expect(saved.single.name, 'a');
    await tester.tapAt(const Offset(780, 300)); // closes the drawer
    await tester.pumpAndSettle();

    // A bookmark of a server's page opens there, any other one as a tab.
    await openBookmarks();
    await tester.tap(find.byKey(const Key('bookmark-http://a:1')));
    await tester.pumpAndSettle();
    expect(await store.load(), hasLength(1));
    await bookmarksStore.save([
      const Bookmark(name: 'Docs', url: 'http://docs:1'),
    ]);
    await openBookmarks();
    await tester.tap(find.byKey(const Key('bookmark-http://docs:1')));
    await tester.pumpAndSettle();
    final servers = await store.load();
    expect(servers.where((s) => s.temporary).single.url, 'http://docs:1');

    // Deleting the bookmark works from the sheet too.
    await openBookmarks();
    await tester.tap(find.byTooltip('Delete bookmark'));
    await tester.pumpAndSettle();
    expect(await bookmarksStore.load(), isEmpty);
  });

  testWidgets('vpn enabled + not connected holds server pages until the '
      'tunnel is up', (tester) async {
    stillScreen(tester);
    SharedPreferences.setMockInitialValues({});
    final store = ServerStore();
    final settingsStore = SettingsStore();
    await store.save([
      Server(
        id: 'a',
        name: 'OpenCode',
        url: 'http://a:1',
        type: ServerType.opencode,
      ),
    ]);
    await settingsStore.setVpnConfig('client\nremote 1.2.3.4');
    final vpn = VpnController(vpn: FakeVpnEngine());

    await tester.pumpWidget(
      MaterialApp(
        home: HomeScreen(
          store: store,
          settingsStore: settingsStore,
          webViewBuilder: fakeWebView,
          vpnController: vpn,
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Enabled (default) + a profile + not connected -> the pages are held.
    expect(find.byKey(const Key('vpn-waiting-view')), findsOneWidget);
    expect(
      find.byWidgetPredicate(
        (w) =>
            w.key is ValueKey<String> &&
            (w.key as ValueKey<String>).value.startsWith('webview-'),
      ),
      findsNothing,
    );

    // The tunnel comes up -> after the (default 2s) reload delay the
    // pages mount.
    vpn.emitStage(VPNStage.connected);
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('vpn-waiting-view')), findsOneWidget);

    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('vpn-waiting-view')), findsNothing);
    expect(
      find.byWidgetPredicate(
        (w) =>
            w.key is ValueKey<String> &&
            (w.key as ValueKey<String>).value.startsWith('webview-'),
      ),
      findsOneWidget,
    );
  });

  testWidgets("the VPN notification's Disconnect switches the VPN off like "
      'the drawer switch (no auto-reconnect)', (tester) async {
    stillScreen(tester);
    SharedPreferences.setMockInitialValues({});
    final store = ServerStore();
    final settingsStore = SettingsStore();
    await store.save([
      Server(
        id: 'a',
        name: 'OpenCode',
        url: 'http://a:1',
        type: ServerType.opencode,
      ),
    ]);
    await settingsStore.setVpnConfig('client\nremote 1.2.3.4');
    final vpn = VpnController(vpn: FakeVpnEngine());
    await tester.pumpWidget(
      MaterialApp(
        home: HomeScreen(
          store: store,
          settingsStore: settingsStore,
          webViewBuilder: fakeWebView,
          vpnController: vpn,
        ),
      ),
    );
    await tester.pumpAndSettle();
    vpn.emitStage(VPNStage.connected);
    await tester.pump();

    final connectsBefore = (vpn.engine as FakeVpnEngine).connects;

    // The user taps Disconnect on the VPN's (speed) notification.
    await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      kVpnNotificationChannel.name,
      kVpnNotificationChannel.codec.encodeMethodCall(
        const MethodCall('disconnect'),
      ),
      (_) {},
    );
    // The pages go first; the disconnect follows a moment later.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(await settingsStore.loadVpnEnabled(), isFalse);
    expect((vpn.engine as FakeVpnEngine).disconnects, 1);

    // The engine reports the drop: it must NOT be reconnected.
    vpn.emitStage(VPNStage.disconnected);
    await tester.pump(const Duration(seconds: 5));
    expect((vpn.engine as FakeVpnEngine).connects, connectsBefore);
  });

  testWidgets('vpn switch off disables the pause and disconnects', (
    tester,
  ) async {
    stillScreen(tester);
    SharedPreferences.setMockInitialValues({});
    final store = ServerStore();
    final settingsStore = SettingsStore();
    await store.save([
      Server(
        id: 'a',
        name: 'OpenCode',
        url: 'http://a:1',
        type: ServerType.opencode,
      ),
    ]);
    await settingsStore.setVpnConfig('client\nremote 1.2.3.4');
    final vpn = VpnController(vpn: FakeVpnEngine());

    await tester.pumpWidget(
      MaterialApp(
        home: HomeScreen(
          store: store,
          settingsStore: settingsStore,
          webViewBuilder: fakeWebView,
          vpnController: vpn,
          serverProbe: (_) async => true,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('vpn-waiting-view')), findsOneWidget);

    // Turn the VPN off via the drawer: the engine is told to disconnect,
    // the setting persists, and once the tunnel is gone the page of a PC
    // that answers directly loads.
    await _openDrawer(tester);
    await tester.tap(find.byKey(const Key('vpn-enabled-switch')));
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('vpn-waiting-view')), findsNothing);
    expect(
      find.byWidgetPredicate(
        (w) =>
            w.key is ValueKey<String> &&
            (w.key as ValueKey<String>).value.startsWith('webview-'),
      ),
      findsOneWidget,
    );
    expect(await settingsStore.loadVpnEnabled(), isFalse);
    expect((vpn.engine as FakeVpnEngine).disconnects, 1);
  });

  testWidgets('vpn indicator shows while connecting, hides 3s after '
      'connect, and returns on interruption', (tester) async {
    stillScreen(tester);
    SharedPreferences.setMockInitialValues({});
    final store = ServerStore();
    final settingsStore = SettingsStore();
    await store.save([
      Server(
        id: 'a',
        name: 'OpenCode',
        url: 'http://a:1',
        type: ServerType.opencode,
      ),
    ]);
    await settingsStore.setVpnConfig('client\nremote 1.2.3.4');
    final vpn = VpnController(vpn: FakeVpnEngine());
    await tester.pumpWidget(
      MaterialApp(
        home: HomeScreen(
          store: store,
          settingsStore: settingsStore,
          webViewBuilder: fakeWebView,
          vpnController: vpn,
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Enabled + profile + not connected -> the pill signals the gap.
    expect(find.byKey(const Key('vpn-indicator')), findsOneWidget);

    vpn.emitStage(VPNStage.connecting);
    await tester.pump();
    expect(find.byKey(const Key('vpn-indicator')), findsOneWidget);

    // Connected -> flashes, then hides after 3 seconds.
    vpn.emitStage(VPNStage.connected);
    await tester.pump();
    expect(find.byKey(const Key('vpn-indicator')), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
    await tester.pump();
    expect(find.byKey(const Key('vpn-indicator')), findsNothing);

    // The tunnel drops -> the pill returns (interruption).
    vpn.emitStage(VPNStage.disconnected);
    await tester.pump();
    expect(find.byKey(const Key('vpn-indicator')), findsOneWidget);

    // A reconnect flashes again and hides once more.
    vpn.emitStage(VPNStage.connected);
    await tester.pump();
    expect(find.byKey(const Key('vpn-indicator')), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
    await tester.pump();
    expect(find.byKey(const Key('vpn-indicator')), findsNothing);
  });

  testWidgets('vpn: stored credentials ride the unified connect path', (
    tester,
  ) async {
    stillScreen(tester);
    SharedPreferences.setMockInitialValues({});
    final store = ServerStore();
    final settingsStore = SettingsStore();
    await store.save([Server(id: 'a', name: 'OpenCode', url: 'http://a:1')]);
    await settingsStore.setVpnConfig('client\nremote 1.2.3.4');
    await settingsStore.setVpnUsername('alice');
    await settingsStore.setVpnPassword('secret');
    final vpn = VpnController(vpn: FakeVpnEngine());

    await tester.pumpWidget(
      MaterialApp(
        home: HomeScreen(
          store: store,
          settingsStore: settingsStore,
          webViewBuilder: fakeWebView,
          vpnController: vpn,
        ),
      ),
    );
    await tester.pumpAndSettle();

    final engine = vpn.engine as FakeVpnEngine;
    expect(engine.connects, 1);
    expect(engine.lastUsername, 'alice');
    expect(engine.lastPassword, 'secret');

    // Clean up the pending connect-timeout timer.
    vpn.emitStage(VPNStage.connected);
    await tester.pumpAndSettle();
  });

  testWidgets('vpn: an engine-caused drop auto-reconnects with backoff', (
    tester,
  ) async {
    stillScreen(tester);
    SharedPreferences.setMockInitialValues({});
    final store = ServerStore();
    final settingsStore = SettingsStore();
    await store.save([Server(id: 'a', name: 'OpenCode', url: 'http://a:1')]);
    await settingsStore.setVpnConfig('client\nremote 1.2.3.4');
    final vpn = VpnController(vpn: FakeVpnEngine());

    await tester.pumpWidget(
      MaterialApp(
        home: HomeScreen(
          store: store,
          settingsStore: settingsStore,
          webViewBuilder: fakeWebView,
          vpnController: vpn,
        ),
      ),
    );
    await tester.pumpAndSettle();
    final engine = vpn.engine as FakeVpnEngine;
    expect(engine.connects, 1); // launch auto-connect

    // Tunnel up, then an ENGINE drop (not user-initiated).
    vpn.emitStage(VPNStage.connected);
    await tester.pumpAndSettle();
    vpn.emitStage(VPNStage.disconnected);
    await tester.pump();

    // First retry fires after 1s, second after 2s more.
    await tester.pump(const Duration(seconds: 1));
    expect(engine.connects, 2);
    vpn.engineDials();
    vpn.engineEnds(); // engine fails again
    await tester.pump(const Duration(seconds: 2));
    expect(engine.connects, 3);

    // A successful reconnect settles and resets the retry cycle.
    vpn.emitStage(VPNStage.connected);
    await tester.pumpAndSettle();
    vpn.emitStage(VPNStage.disconnected);
    await tester.pump(const Duration(seconds: 1));
    expect(engine.connects, 4); // back at the first delay again

    // Clean up the pending connect-timeout timer.
    vpn.emitStage(VPNStage.connected);
    await tester.pumpAndSettle();
  });

  testWidgets('vpn: user disconnect stops the auto-reconnect cycle', (
    tester,
  ) async {
    stillScreen(tester);
    SharedPreferences.setMockInitialValues({});
    final store = ServerStore();
    final settingsStore = SettingsStore();
    await store.save([Server(id: 'a', name: 'OpenCode', url: 'http://a:1')]);
    await settingsStore.setVpnConfig('client\nremote 1.2.3.4');
    final vpn = VpnController(vpn: FakeVpnEngine());

    await tester.pumpWidget(
      MaterialApp(
        home: HomeScreen(
          store: store,
          settingsStore: settingsStore,
          webViewBuilder: fakeWebView,
          vpnController: vpn,
        ),
      ),
    );
    await tester.pumpAndSettle();
    final engine = vpn.engine as FakeVpnEngine;
    expect(engine.connects, 1);

    // Tunnel up, then the USER disconnects via the drawer toggle.
    vpn.emitStage(VPNStage.connected);
    await tester.pumpAndSettle();
    await _openDrawer(tester);
    await tester.tap(find.byKey(const Key('vpn-enabled-switch')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(engine.disconnects, 1);

    // No reconnect attempt, however long we wait.
    await tester.pump(const Duration(seconds: 10));
    expect(engine.connects, 1);
  });

  testWidgets('vpn: a hung connect times out and releases the pages', (
    tester,
  ) async {
    stillScreen(tester);
    SharedPreferences.setMockInitialValues({});
    final store = ServerStore();
    final settingsStore = SettingsStore();
    await store.save([Server(id: 'a', name: 'OpenCode', url: 'http://a:1')]);
    await settingsStore.setVpnConfig('client\nremote 1.2.3.4');
    final vpn = VpnController(vpn: FakeVpnEngine());

    await tester.pumpWidget(
      MaterialApp(
        home: HomeScreen(
          store: store,
          settingsStore: settingsStore,
          webViewBuilder: fakeWebView,
          vpnController: vpn,
          serverProbe: (_) async => false,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('vpn-waiting-view')), findsOneWidget);

    // The engine never reports connected — after 45s the app gives up on
    // HOLDING the pages and surfaces the error instead (the retry cycle
    // re-dials 1s later; check the gap in between).
    await tester.pump(const Duration(seconds: 45));
    await tester.pump();
    expect(vpn.state, VpnConnectionState.error);
    expect(vpn.error, contains('timed out'));
    expect(find.byKey(const Key('vpn-waiting-view')), findsNothing);

    // Clean up the pending retry/connect timers.
    vpn.emitStage(VPNStage.connected);
    await tester.pumpAndSettle();
  });

  // ---- pages and the tunnel: no requests while it is down; connections
  // stuck from such requests are cleared by a restart ----------------------

  Finder pages() => find.byWidgetPredicate(
    (w) =>
        w.key is ValueKey<String> &&
        (w.key as ValueKey<String>).value.startsWith('webview-'),
  );

  Future<(SettingsStore, VpnController)> vpnHome(
    WidgetTester tester, {
    required bool vpnOn,
    bool Function(Server server)? pageWaiting,
    Future<bool> Function(Uri url)? serverProbe,
    Future<void> Function()? restartApp,
  }) async {
    SharedPreferences.setMockInitialValues({});
    final store = ServerStore();
    final settingsStore = SettingsStore();
    await store.save([
      Server(
        id: 'a',
        name: 'OpenCode',
        url: 'http://192.168.5.144:49374',
        type: ServerType.opencode,
      ),
    ]);
    await settingsStore.setVpnConfig('client\nremote 1.2.3.4');
    await settingsStore.setVpnEnabled(vpnOn);
    final vpn = VpnController(vpn: FakeVpnEngine());
    await tester.pumpWidget(
      MaterialApp(
        home: HomeScreen(
          store: store,
          settingsStore: settingsStore,
          webViewBuilder: fakeWebView,
          vpnController: vpn,
          pageWaiting: pageWaiting,
          serverProbe: serverProbe ?? (_) async => true,
          restartApp: restartApp ?? () async {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    return (settingsStore, vpn);
  }

  /// The tunnel comes up and the (default 2 s) settle delay passes.
  Future<void> tunnelUp(WidgetTester tester, VpnController vpn) async {
    vpn.emitStage(VPNStage.connected);
    await tester.pump();
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
  }

  testWidgets('switching the VPN on holds the pages until it is up '
      '(no requests without the tunnel)', (tester) async {
    stillScreen(tester);
    final (_, vpn) = await vpnHome(tester, vpnOn: false);
    expect(pages(), findsOneWidget);

    await _openDrawer(tester);
    await tester.tap(find.byKey(const Key('vpn-enabled-switch')));
    await tester.pumpAndSettle();
    expect(vpn.state, VpnConnectionState.connecting);
    expect(find.byKey(const Key('vpn-waiting-view')), findsOneWidget);
    expect(pages(), findsNothing);

    await tunnelUp(tester, vpn);
    expect(find.byKey(const Key('vpn-waiting-view')), findsNothing);
    expect(pages(), findsOneWidget);
  });

  testWidgets('a VPN drop holds the pages until the tunnel is back', (
    tester,
  ) async {
    stillScreen(tester);
    final (_, vpn) = await vpnHome(tester, vpnOn: true);
    await tunnelUp(tester, vpn);
    expect(pages(), findsOneWidget);

    vpn.emitStage(VPNStage.disconnected); // engine drop, retry in 1 s
    await tester.pump();
    expect(find.byKey(const Key('vpn-waiting-view')), findsOneWidget);
    expect(pages(), findsNothing);

    await tester.pump(const Duration(seconds: 1)); // the retry dials
    expect(pages(), findsNothing);
    await tunnelUp(tester, vpn);
    expect(pages(), findsOneWidget);
  });

  /// Up, then the tunnel DROPS under the live pages (not switched off —
  /// then the pages go first), and comes back after the 1 s retry.
  Future<void> dropAndReconnect(WidgetTester tester, VpnController vpn) async {
    vpn.emitStage(VPNStage.disconnected);
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tunnelUp(tester, vpn);
  }

  testWidgets('a page still waiting after the tunnel is back from a drop, '
      'on a PC that answers, restarts codeview — once', (tester) async {
    stillScreen(tester);
    var restarts = 0;
    final probed = <Uri>[];
    final (settingsStore, vpn) = await vpnHome(
      tester,
      vpnOn: true,
      pageWaiting: (_) => true,
      serverProbe: (url) async {
        probed.add(url);
        return true;
      },
      restartApp: () async => restarts++,
    );
    await tunnelUp(tester, vpn);
    await dropAndReconnect(tester, vpn);
    expect(restarts, 0);

    await tester.pump(const Duration(seconds: 8));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 2)); // the notice, then go
    await tester.pumpAndSettle();
    expect(probed, [Uri.parse('http://192.168.5.144:49374')]);
    expect(restarts, 1);
    expect(await settingsStore.loadStuckRestartAt(), isNotNull);

    // Again within 10 minutes: no second restart (no loop).
    await dropAndReconnect(tester, vpn);
    await tester.pump(const Duration(seconds: 12));
    await tester.pumpAndSettle();
    expect(restarts, 1);
  });

  testWidgets('no restart without a drop (the pages never ran without the '
      'tunnel)', (tester) async {
    stillScreen(tester);
    var restarts = 0;
    final (_, vpn) = await vpnHome(
      tester,
      vpnOn: true, // held from launch until the tunnel is up
      pageWaiting: (_) => true,
      restartApp: () async => restarts++,
    );
    await tunnelUp(tester, vpn);
    await tester.pump(const Duration(seconds: 12));
    await tester.pumpAndSettle();
    expect(restarts, 0);
  });

  testWidgets('pages that ran directly, before the VPN was switched on, are '
      'checked for stuck connections too', (tester) async {
    stillScreen(tester);
    var restarts = 0;
    final (_, vpn) = await vpnHome(
      tester,
      vpnOn: false,
      pageWaiting: (_) => true,
      restartApp: () async => restarts++,
    );
    expect(pages(), findsOneWidget);
    await _openDrawer(tester);
    await tester.tap(find.byKey(const Key('vpn-enabled-switch')));
    await tester.pumpAndSettle();
    await tunnelUp(tester, vpn);
    await tester.pump(const Duration(seconds: 12));
    await tester.pumpAndSettle();
    expect(restarts, 1);
  });

  testWidgets('and those shown while the VPN could not connect', (
    tester,
  ) async {
    stillScreen(tester);
    var restarts = 0;
    final (_, vpn) = await vpnHome(
      tester,
      vpnOn: true,
      pageWaiting: (_) => true,
      restartApp: () async => restarts++,
    );
    await tester.pump(const Duration(seconds: 46)); // timed out
    await tester.pumpAndSettle();
    expect(pages(), findsOneWidget);
    await tunnelUp(tester, vpn);
    await tester.pump(const Duration(seconds: 12));
    await tester.pumpAndSettle();
    expect(restarts, 1);
  });

  testWidgets('no restart when the page loaded or the PC does not answer', (
    tester,
  ) async {
    stillScreen(tester);
    var restarts = 0;
    var waiting = false;
    var answers = true;
    final (_, vpn) = await vpnHome(
      tester,
      vpnOn: true,
      pageWaiting: (_) => waiting,
      serverProbe: (_) async => answers,
      restartApp: () async => restarts++,
    );
    await tunnelUp(tester, vpn);
    await dropAndReconnect(tester, vpn);
    await tester.pump(const Duration(seconds: 12));
    await tester.pumpAndSettle();
    expect(restarts, 0); // loaded

    waiting = true;
    answers = false; // still waiting, but the PC itself is unreachable
    await dropAndReconnect(tester, vpn);
    await tester.pump(const Duration(seconds: 12));
    await tester.pumpAndSettle();
    expect(restarts, 0);
  });

  testWidgets('in the background the restart waits until codeview is back', (
    tester,
  ) async {
    stillScreen(tester);
    var restarts = 0;
    final (_, vpn) = await vpnHome(
      tester,
      vpnOn: true,
      pageWaiting: (_) => true,
      restartApp: () async => restarts++,
    );
    await tunnelUp(tester, vpn);
    await dropAndReconnect(tester, vpn);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump(const Duration(seconds: 12));
    await tester.pumpAndSettle();
    expect(restarts, 0);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(restarts, 1);
  });

  testWidgets('switching the VPN off removes the pages BEFORE the tunnel '
      'goes (no retries over the other network)', (tester) async {
    stillScreen(tester);
    final (_, vpn) = await vpnHome(tester, vpnOn: true);
    await tunnelUp(tester, vpn);
    final engine = vpn.engine as FakeVpnEngine;
    expect(pages(), findsOneWidget);

    await _openDrawer(tester);
    await tester.tap(find.byKey(const Key('vpn-enabled-switch')));
    await tester.pump();
    expect(pages(), findsNothing);
    expect(engine.disconnects, 0); // the tunnel is still up

    await tester.pump(const Duration(milliseconds: 500));
    expect(engine.disconnects, 1);
    expect(pages(), findsNothing); // nothing loads until it is gone

    vpn.emitStage(VPNStage.disconnected);
    await tester.pumpAndSettle();
    expect(pages(), findsOneWidget); // its PC answers directly
  });

  testWidgets('without the tunnel, a PC that does not answer directly gets '
      'a notice instead of its page — the page loads once it answers', (
    tester,
  ) async {
    stillScreen(tester);
    var answers = false;
    await vpnHome(tester, vpnOn: false, serverProbe: (_) async => answers);
    expect(pages(), findsNothing);
    expect(find.byKey(const Key('server-unreachable-a')), findsOneWidget);
    expect(find.text('Turn VPN on'), findsOneWidget);

    answers = true; // e.g. the phone joined the PC's Wi-Fi
    await tester.pump(const Duration(seconds: 10));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('server-unreachable-a')), findsNothing);
    expect(pages(), findsOneWidget);
  });

  testWidgets("the notice's Turn VPN on connects; the page comes fresh", (
    tester,
  ) async {
    stillScreen(tester);
    final (settingsStore, vpn) = await vpnHome(
      tester,
      vpnOn: false,
      serverProbe: (_) async => false,
    );
    final engine = vpn.engine as FakeVpnEngine;
    final before = engine.connects;
    await tester.tap(find.text('Turn VPN on'));
    await tester.pumpAndSettle();
    expect(engine.connects, before + 1);
    expect(await settingsStore.loadVpnEnabled(), isTrue);
    await tunnelUp(tester, vpn);
    expect(pages(), findsOneWidget);
  });
}

/// Minimal OpenVPN stand-in for the home screen tests.
