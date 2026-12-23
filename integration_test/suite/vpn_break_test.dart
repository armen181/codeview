import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'package:codeview/data/settings_store.dart';
import 'package:codeview/models/server.dart';
import 'package:codeview/vpn/vpn_controller.dart';
import 'package:codeview/widgets/server_webview.dart';

import 'harness.dart';

/// Breaks of the VPN's connection with the real engine, against a TEST VPN
/// server behind a relay that cuts connections when told to
/// (`tool/vpn_test/run.sh <device_id>` starts both and this test).
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  const control = String.fromEnvironment('VPN_TEST_CONTROL');

  Future<String> ask(String path) async {
    final client = HttpClient();
    try {
      final request = await client.getUrl(Uri.parse('$control$path'));
      return await utf8.decodeStream(await request.close());
    } finally {
      client.close(force: true);
    }
  }

  testWidgets(
    'a short break keeps the tunnel and the page; a silent server is dialed '
    'anew',
    timeout: const Timeout(Duration(minutes: 10)),
    skip: control.isEmpty,
    (tester) async {
      var restarts = 0;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('codeview/app'),
        (call) async {
          if (call.method == 'restart') restarts++;
          return null;
        },
      );
      await ask('/open');
      final config = await ask('/config');
      final h = await DeviceHarness.boot(
        tester,
        seedServers: (_) => const [
          Server(
            id: 'p',
            name: 'Page',
            url: 'http://10.99.7.1:8080/page', // behind the tunnel only
            type: ServerType.web,
          ),
        ],
        seedSettings: () async {
          const settings = SettingsStore();
          await settings.setVpnConfig(config);
          await settings.setVpnName('test');
          await settings.setVpnEnabled(true);
          // Android's question would lie over the page.
          await settings.setNotificationsAsked();
        },
      );
      addTearDown(h.dispose);
      Future<int> count(String what) async => int.parse(await ask('/$what'));
      String pill() => switch (find
          .byKey(const Key('vpn-indicator'))
          .evaluate()
          .firstOrNull
          ?.widget) {
        Text(:final data) => data ?? '',
        _ => '',
      };

      Future<void> until(
        Future<bool> Function() condition,
        Duration timeout,
      ) async {
        final deadline = DateTime.now().add(timeout);
        while (!await condition()) {
          if (DateTime.now().isAfter(deadline)) fail('Timed out: $timeout');
          await tester.pump(const Duration(milliseconds: 300));
        }
      }

      await until(
        () async => await count('ticks') > 1,
        const Duration(seconds: 60),
      );
      final tunnel = await tunnelInterface();
      debugPrint('TUNNEL $tunnel, online ${await phoneIsOnline()}');
      expect(tunnel, isNotEmpty);
      await tester.pump(const Duration(seconds: 4));
      final before = await count('pages');

      // The connection breaks; dialing again works at once.
      final watch = Stopwatch()..start();
      await ask('/drop');
      final seen = <String>{};
      Duration? back;
      while (watch.elapsed < const Duration(seconds: 15) && back == null) {
        await tester.pump(const Duration(milliseconds: 100));
        if (seen.add(pill())) debugPrint('${watch.elapsed} pill "${pill()}"');
        expect(await tunnelInterface(), tunnel, reason: 'at ${watch.elapsed}');
        if (seen.contains('VPN reconnects…') && pill() == 'VPN on') {
          back = watch.elapsed;
        }
      }
      debugPrint('BACK after $back');
      expect(back, isNotNull);
      final ticks = await count('ticks');
      await tester.pump(const Duration(seconds: 6));
      expect(await count('pages'), before, reason: 'not loaded anew');
      expect(await count('ticks'), greaterThan(ticks + 2), reason: 'it works');

      // It breaks while the page loads: the page comes all the same. On
      // Wi-Fi the engine replaces the tunnel after a break; depending on the
      // moment, the page's connection ends with it or is made beside it.
      final page = tester.state<ServerWebViewState>(find.byType(ServerWebView));
      for (final ms in [200, 500, 750, 900, 1050]) {
        final had = await count('pages');
        await ask('/drop');
        await tester.pump(Duration(milliseconds: ms));
        page.reload();
        final loading = Stopwatch()..start();
        await until(
          () async => await count('pages') > had && !page.isFailed,
          const Duration(seconds: 12),
        );
        debugPrint('ASKED ${ms}ms INTO A BREAK, loaded ${loading.elapsed}');
        await tester.pump(const Duration(seconds: 4));
        expect(page.isFailed, isFalse);
      }
      final now = await count('pages');

      // A longer one, like a phone call without mobile data: the page asks
      // on every second, and must not hang on that when it is over.
      await ask('/close');
      await tester.pump(const Duration(seconds: 45));
      expect(pill(), 'VPN reconnects…');
      final silent = await count('ticks');
      await ask('/open');
      final open = Stopwatch()..start();
      await until(
        () async => await count('ticks') > silent + 1,
        const Duration(seconds: 40),
      );
      debugPrint('TICKS AGAIN after ${open.elapsed}');
      expect(await tunnelInterface(), tunnel);
      expect(await count('pages'), now, reason: 'not loaded anew');
      expect(restarts, 0);

      // The server does not answer any more: 2 min later a new session.
      await ask('/close');
      await tester.pump(const Duration(seconds: 30));
      expect(pill(), 'VPN reconnects…');
      expect(await tunnelInterface(), tunnel);
      await h.pumpUntil(
        () => pill() != 'VPN reconnects…',
        timeout: const Duration(seconds: 110),
      );
      expect(find.byType(ServerWebView), findsNothing);
      await ask('/open');
      // What the page asked before may hang in the webview; codeview then
      // starts itself again (lib/vpn/stuck_pages.dart).
      await until(
        () async => await count('pages') > now || restarts > 0,
        const Duration(seconds: 90),
      );
      debugPrint('NEW SESSION, restarts: $restarts');
      expect(await tunnelInterface(), isNotEmpty);
      expect(h.errors, isEmpty);
    },
  );
}
