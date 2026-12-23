import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:codeview/data/server_store.dart';
import 'package:codeview/data/settings_store.dart';
import 'package:codeview/main.dart';
import 'package:codeview/models/server.dart';
import 'package:codeview/platform/app_theme.dart';
import 'package:codeview/screens/home_screen.dart';
import 'package:codeview/screens/settings_screen.dart';

/// The server list in the menu: which PCs answer, and the order.
void main() {
  late List<Uri> probed;
  late Map<String, bool> answers;

  Future<void> home(WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({});
    probed = [];
    await const ServerStore().save([
      for (final id in ['a', 't', 'b', 'c'])
        Server(
          id: id,
          name: 'Server $id',
          url: 'http://$id:1',
          type: id == 't' ? ServerType.web : ServerType.opencode,
          temporary: id == 't',
        ),
    ]);
    await tester.pumpWidget(
      MaterialApp(
        home: HomeScreen(
          store: const ServerStore(),
          webViewBuilder: (s, _) => Container(key: ValueKey('webview-${s.id}')),
          serverProbe: (url) async {
            probed.add(url);
            return answers[url.host] ?? false;
          },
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

  Finder dot(String id, String state) =>
      find.byKey(Key('server-dot-$id-$state'));

  testWidgets('a dot says which PCs answer, asked when the menu opens', (
    tester,
  ) async {
    answers = {'a': true, 'b': false, 'c': true};
    await home(tester);
    expect(probed, isEmpty);
    await openDrawer(tester);
    expect(probed.map((u) => u.host), ['a', 'b', 'c']); // not the tab
    expect(dot('a', 'on'), findsOneWidget);
    expect(dot('b', 'off'), findsOneWidget);
    expect(find.byTooltip('Server b does not answer'), findsOneWidget);

    // It comes on while the menu is open.
    answers['b'] = true;
    await tester.pump(const Duration(seconds: 10));
    await tester.pumpAndSettle();
    expect(dot('b', 'on'), findsOneWidget);

    // Closed: nothing is asked any more.
    await tester.tapAt(const Offset(780, 300));
    await tester.pumpAndSettle();
    probed.clear();
    await tester.pump(const Duration(minutes: 1));
    expect(probed, isEmpty);
  });

  testWidgets('the order can be changed, and the shown page stays', (
    tester,
  ) async {
    answers = {};
    await home(tester);
    await openDrawer(tester);
    await tester.tap(find.byKey(const Key('server-menu-a')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('server-reorder')));
    await tester.pumpAndSettle();

    final handle = find.byKey(const Key('server-handle-a'));
    final finger = await tester.startGesture(tester.getCenter(handle));
    await tester.pump(const Duration(milliseconds: 50));
    for (var i = 0; i < 10; i++) {
      await finger.moveBy(const Offset(0, -9)); // the first is the lowest
      await tester.pump(const Duration(milliseconds: 20));
    }
    await finger.up();
    await tester.pumpAndSettle();
    final ids = (await const ServerStore().load()).map((s) => s.id).toList();
    // Past b; the browser page is not one of them and stays second.
    expect(ids, ['b', 't', 'a', 'c']);

    await tester.tap(find.byKey(const Key('reorder-done')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('server-handle-a')), findsNothing);
    expect(find.byKey(const ValueKey('webview-a')), findsOneWidget);
  });

  group('settings', () {
    Future<void> settings(WidgetTester tester, SettingsTab tab) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(800, 1400);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          home: SettingsScreen(store: const SettingsStore(), initialTab: tab),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('gestures go back to their defaults', (tester) async {
      SharedPreferences.setMockInitialValues({});
      const store = SettingsStore();
      await store.setDrawerZoneHeight(45);
      await store.setSwitchSwipe(60);
      await settings(tester, SettingsTab.gestures);
      await tester.tap(find.byKey(const Key('gestures-reset')));
      await tester.pumpAndSettle();
      expect(await store.loadDrawerZoneHeight(), 30);
      expect(await store.loadSwitchSwipe(), 30);
      expect(find.text('45% of screen height'), findsNothing);
    });

    testWidgets('light or dark by choice, at once and after a restart', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({});
      const store = SettingsStore();
      await loadAppTheme(store);
      addTearDown(() => appTheme.value = ThemeMode.system);
      await tester.pumpWidget(
        CodeviewApp(
          home: const SettingsScreen(
            store: store,
            initialTab: SettingsTab.display,
          ),
        ),
      );
      await tester.pumpAndSettle();
      Brightness shown() =>
          Theme.of(tester.element(find.byType(SettingsScreen))).brightness;
      expect(shown(), Brightness.light);
      await tester.tap(find.text('Dark'));
      await tester.pumpAndSettle();
      expect(shown(), Brightness.dark);

      appTheme.value = ThemeMode.system;
      await loadAppTheme(store);
      expect(appTheme.value, ThemeMode.dark);
    });
  });
}
