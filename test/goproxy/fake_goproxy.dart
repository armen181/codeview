import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:codeview/data/settings_store.dart';
import 'package:codeview/goproxy/goproxy_client.dart';
import 'package:codeview/goproxy/goproxy_connection.dart';
import 'package:codeview/goproxy/goproxy_controller.dart';

/// Answers one route; [body] is the sent JSON. Throw a [GoProxyException] for
/// a failure.
typedef FakeAnswer = FutureOr<Object?> Function(Map<String, Object?> body);

/// A GoProxy without a network: the real client's calls, answered per route
/// ("GET /api/state", without the query). A route without an answer is one an
/// older GoProxy does not know (404).
class FakeGoProxy extends GoProxyClient {
  FakeGoProxy() : super(adminUrl: 'http://gp:4881', token: 'gpx_test');

  final Map<String, FakeAnswer> answers = {
    'GET /api/state': (_) => {'version': '1.1.0'},
  };

  /// "PUT /api/settings {json}", queries included; without the reads.
  final writes = <String>[];

  /// "GET /api/state", queries included, in order.
  final reads = <String>[];

  /// The limit each route was called with (null = the client's own).
  final limits = <String, Duration?>{};

  int readsOf(String path) =>
      reads.where((r) => r.split('?').first == 'GET $path').length;

  @override
  Future<Object?> sendJson(
    String method,
    String path, [
    Object? body,
    bool raw = false,
    Duration? timeoutOverride,
  ]) async {
    final route = '$method ${path.split('?').first}';
    limits[route] = timeoutOverride;
    if (method == 'GET') {
      reads.add('$method $path');
    } else {
      writes.add('$method $path${body == null ? '' : ' ${jsonEncode(body)}'}');
    }
    final answer = answers[route];
    if (answer == null) {
      throw const GoProxyException(404, '404 page not found');
    }
    return answer(
      body is Map ? body.cast<String, Object?>() : const <String, Object?>{},
    );
  }
}

/// A controller connected to [fake]. [logins] gets every password typed.
Future<GoProxyController> fakeController(
  FakeGoProxy fake, {
  List<String>? logins,
}) async {
  SharedPreferences.setMockInitialValues({});
  final store = SettingsStore();
  await store.setGoProxy(
    const GoProxyConnection(
      adminUrl: 'http://gp:4881',
      proxyUrl: 'http://gp:4880',
      deviceToken: 'gpx_test',
      deviceTokenId: 'd1',
    ),
  );
  final gp = GoProxyController(
    store: store,
    clientFor: (_) => fake,
    webClientFor: (_, _) => fake,
    login: (url, user, password) async {
      logins?.add(password);
      return const GoProxyLogin(token: 'sess', mustChangePassword: false);
    },
  );
  await gp.load();
  return gp;
}

/// Shows [page] on a phone-sized screen, on top of a first page.
Future<void> pumpOnPhone(
  WidgetTester tester,
  Widget page, {
  ThemeData? theme,
  bool wait = true,
}) async {
  tester.view.physicalSize = const Size(1080, 2400);
  tester.view.devicePixelRatio = 2.6;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(theme: theme, home: page));
  if (wait) await settle(tester);
}

/// `pumpAndSettle` that gives up after 10 s: an endless spinner fails fast.
Future<void> settle(WidgetTester tester) => tester.pumpAndSettle(
  const Duration(milliseconds: 100),
  EnginePhase.sendSemanticsUpdate,
  const Duration(seconds: 10),
);

/// Frames for pages with a spinner, which never settle.
Future<void> pumpFrames(WidgetTester tester, [int count = 10]) async {
  for (var i = 0; i < count; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

/// Types GoProxy's admin password into its prompt.
Future<void> typeAdminPassword(WidgetTester tester) async {
  await tester.enterText(
    find.byKey(const Key('goproxy-admin-password')),
    'adminpw',
  );
  await tester.tap(find.byKey(const Key('goproxy-admin-password-ok')));
  await pumpFrames(tester);
}

/// Scrolls the page's list until [target] is in the middle of the screen.
Future<void> bringUp(WidgetTester tester, Finder target) async {
  await tester.scrollUntilVisible(
    target,
    200,
    scrollable: find.byType(Scrollable).first,
  );
  await Scrollable.ensureVisible(tester.element(target), alignment: 0.5);
  await settle(tester);
}

Future<void> tapInList(WidgetTester tester, Finder target) async {
  await bringUp(tester, target);
  await tester.tap(target);
  await settle(tester);
}
