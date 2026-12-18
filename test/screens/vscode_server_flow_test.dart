import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:codeview/data/server_store.dart';
import 'package:codeview/models/server.dart';
import 'package:codeview/screens/home_screen.dart';
import 'package:codeview/screens/server_form_sheet.dart';
import 'package:codeview/widgets/webview_controls.dart';

Widget fakeWebView(Server server, WebViewControls? controls) =>
    Container(key: ValueKey('webview-${server.id}'), color: Colors.blue);

Future<void> openDrawer(WidgetTester tester) async {
  // No hamburger button — the drawer opens by a rightward swipe in the
  // TOP gesture zone (top 30% of the screen).
  await tester.timedDragFrom(
    const Offset(180, 100),
    const Offset(130, 0),
    const Duration(milliseconds: 300),
  );
  await tester.pumpAndSettle();
}

/// End-to-end flow for a VS Code server: add it through the real form,
/// see it live in a webview, find it in the drawer, and prove the
/// password survives an app restart (the basis of the auto-reconnect).
void main() {
  testWidgets('add VS Code server -> webview, drawer entry, persisted', (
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
    await tester.tap(find.text('VS Code'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(serverNameFieldKey), 'VS Code');
    await tester.enterText(
      find.byKey(serverUrlFieldKey),
      'https://192.168.5.100:8080/',
    );
    await tester.enterText(find.byKey(serverPasswordFieldKey), 'Test-pass-12');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    // A webview spins up for the new server.
    final webviews = find.byWidgetPredicate(
      (w) =>
          w.key is ValueKey<String> &&
          (w.key as ValueKey<String>).value.startsWith('webview-'),
    );
    expect(webviews, findsOneWidget);

    // The drawer lists it with its URL.
    await openDrawer(tester);
    expect(find.text('VS Code'), findsOneWidget);
    // Drawer rows show the address without the scheme.
    expect(find.text('192.168.5.100:8080'), findsOneWidget);

    // The store persisted type + password (auto-login on next launch).
    final saved = await store.load();
    expect(saved, hasLength(1));
    expect(saved.first.type, ServerType.vscode);
    expect(saved.first.password, 'Test-pass-12');
    expect(saved.first.token, isNull);
  });

  testWidgets('VS Code server survives an app restart with its password', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final store = ServerStore();
    await store.save([
      Server.create(
        name: 'VS Code',
        url: 'https://192.168.5.100:8080/',
        type: ServerType.vscode,
        password: 'Test-pass-12',
      ),
    ]);

    // Fresh HomeScreen, same store — simulates relaunching the app.
    await tester.pumpWidget(
      MaterialApp(
        home: HomeScreen(store: store, webViewBuilder: fakeWebView),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('No servers yet'), findsNothing);
    final webviews = find.byWidgetPredicate(
      (w) =>
          w.key is ValueKey<String> &&
          (w.key as ValueKey<String>).value.startsWith('webview-'),
    );
    expect(webviews, findsOneWidget);

    await openDrawer(tester);
    expect(find.text('VS Code'), findsOneWidget);

    final saved = await store.load();
    expect(saved.first.type, ServerType.vscode);
    expect(saved.first.password, 'Test-pass-12');
  });

  testWidgets('editing a VS Code server keeps type and password', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final store = ServerStore();
    await store.save([
      Server(
        id: 'v1',
        name: 'VS Code',
        url: 'https://192.168.5.100:8080/',
        type: ServerType.vscode,
        password: 'Test-pass-12',
      ),
    ]);
    await tester.pumpWidget(
      MaterialApp(
        home: HomeScreen(store: store, webViewBuilder: fakeWebView),
      ),
    );
    await tester.pumpAndSettle();

    await openDrawer(tester);
    await tester.tap(find.byIcon(Icons.more_vert).first);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('server-edit')));
    await tester.pumpAndSettle();

    // Password is prefilled, VS Code segment selected (no token field).
    expect(find.byKey(serverPasswordFieldKey), findsOneWidget);
    expect(find.byKey(serverTokenFieldKey), findsNothing);
    expect(
      tester
          .widget<TextFormField>(find.byKey(serverPasswordFieldKey))
          .controller!
          .text,
      'Test-pass-12',
    );

    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    final saved = await store.load();
    expect(saved.first.type, ServerType.vscode);
    expect(saved.first.password, 'Test-pass-12');
  });
}
