import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:codeview/screens/server_form_sheet.dart';

import '../harness.dart';

/// Drives the app's real server-management UI on device.

Future<void> addServer(
  DeviceHarness h, {
  required String name,
  required String url,
}) async {
  // Empty state: 'Add server' is a visible button. Once servers exist, the
  // only add affordance is the drawer header's IconButton, whose 'Add
  // server' tooltip is not matched by textVisible/find.text.
  if (h.textVisible('Add server')) {
    await h.pumpUntil(() => h.textVisible('Add server'));
    await h.tester.tap(find.text('Add server'));
    await h.tester.pump(const Duration(milliseconds: 300));
  } else {
    await openDrawer(h);
    await h.pumpUntil(() => find.byTooltip('Add server').evaluate().isNotEmpty);
    await h.tester.tap(find.byTooltip('Add server'));
    await h.tester.pump(const Duration(milliseconds: 300));
  }
  await h.pumpUntil(() => find.byKey(serverNameFieldKey).evaluate().isNotEmpty);

  await h.tester.enterText(find.byKey(serverNameFieldKey), name);
  await h.tester.pump(const Duration(milliseconds: 100));
  await h.tester.enterText(find.byKey(serverUrlFieldKey), url);
  await h.tester.pump(const Duration(milliseconds: 100));

  // Dismiss the keyboard so the Save tap lands on a settled sheet layout
  // (the IME window would otherwise swallow the tap).
  FocusManager.instance.primaryFocus?.unfocus();
  await h.tester.pump(const Duration(milliseconds: 100));

  await h.tester.tap(find.text('Save'));
  // Sheet is dismissed when its Save button is gone.
  await h.pumpUntil(() => find.text('Save').evaluate().isEmpty);
}

Future<void> openDrawer(DeviceHarness h) async {
  // Idempotent: drawer-initiated add/edit/delete leave the drawer open.
  if (h.textVisible('Servers')) return;
  // No hamburger button — the drawer opens by a rightward swipe in the TOP
  // gesture zone (top 30% of the screen).
  await h.tester.timedDragFrom(
    const Offset(180, 120),
    const Offset(130, 0),
    const Duration(milliseconds: 300),
  );
  await h.pumpUntil(() => h.textVisible('Servers'));
  // Let the slide animation finish — 'Servers' is in the tree as soon as
  // the drawer starts opening, and taps right after would land at stale
  // positions mid-slide.
  await h.tester.pump(const Duration(milliseconds: 400));
}

Future<void> selectServer(DeviceHarness h, String name) async {
  await openDrawer(h);
  await h.pumpUntil(() => h.textVisible(name));
  await h.tester.tap(find.text(name).first);
  await h.tester.pump(const Duration(milliseconds: 400));
  await h.pumpUntil(() => !h.textVisible('Servers'));
}

/// How a drawer row shows [url]: `host[:port][/path]`, no scheme (the
/// drawer's one-line server rows).
String drawerAddress(String url) {
  final uri = Uri.parse(url);
  final port = uri.hasPort ? ':${uri.port}' : '';
  final path = uri.path == '/' ? '' : uri.path;
  return '${uri.host}$port$path';
}

/// Opens a drawer row's ⋮ menu and picks [itemKey] (server-edit /
/// server-copy / server-delete).
Future<void> serverMenu(DeviceHarness h, String name, String itemKey) async {
  final row = find.ancestor(
    of: find.text(name),
    matching: find.byType(ListTile),
  );
  await h.tester.tap(
    find.descendant(of: row, matching: find.byIcon(Icons.more_vert)),
  );
  await h.tester.pump(const Duration(milliseconds: 300));
  await h.pumpUntil(() => find.byKey(Key(itemKey)).evaluate().isNotEmpty);
  await h.tester.tap(find.byKey(Key(itemKey)));
}

Future<void> editServerUrl(DeviceHarness h, String name, String newUrl) async {
  await openDrawer(h);
  await h.pumpUntil(() => h.textVisible(name));
  await serverMenu(h, name, 'server-edit');
  await h.tester.pump(const Duration(milliseconds: 300));
  await h.pumpUntil(() => find.byKey(serverUrlFieldKey).evaluate().isNotEmpty);

  // enterText replaces the whole field value (no need to clear first), but
  // on device it can race the real IME — verify the value actually landed
  // in the controller and retry until it does.
  final urlField = find.byKey(serverUrlFieldKey);
  for (var attempt = 0; ; attempt++) {
    await h.tester.enterText(urlField, newUrl);
    await h.tester.pump(const Duration(milliseconds: 200));
    final text = h.tester.widget<TextFormField>(urlField).controller?.text;
    if (text == newUrl) break;
    if (attempt >= 2) {
      fail('enterText did not stick in the URL field (got "$text")');
    }
  }

  // Dismiss the keyboard so the Save tap lands on a settled sheet layout
  // (the IME window would otherwise swallow the tap).
  FocusManager.instance.primaryFocus?.unfocus();
  await h.tester.pump(const Duration(milliseconds: 300));

  await h.tester.tap(find.text('Save'));
  await h.pumpUntil(() => find.text('Save').evaluate().isEmpty);
  // The drawer (still open beneath the sheet) must now show the new URL —
  // proves the store update that recreates the webview with the new URL.
  await h.pumpUntil(() => h.textVisible(drawerAddress(newUrl)));
}

Future<void> deleteServer(DeviceHarness h, String name) async {
  await openDrawer(h);
  await h.pumpUntil(() => h.textVisible(name));
  await serverMenu(h, name, 'server-delete');
  await h.tester.pump(const Duration(milliseconds: 300));
  await h.pumpUntil(() => h.textVisible('Delete server?'));
  await h.tester.tap(find.text('Delete'));
  await h.pumpUntil(() => !h.textVisible('Delete server?'));
}

Future<void> expectEmptyState(DeviceHarness h) async {
  await h.pumpUntil(() => h.textVisible('No servers yet'));
}
