import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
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
    timeout: const Timeout(Duration(minutes: 8)),
    skip: control.isEmpty,
    (tester) async {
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
      debugPrint('TUNNEL $tunnel');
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

      // It breaks while the page loads: the page comes all the same.
      await ask('/drop');
      await tester.pump(const Duration(milliseconds: 500));
      final page = tester.state<ServerWebViewState>(find.byType(ServerWebView));
      page.reload();
      await until(
        () async => await count('pages') > before && !page.isFailed,
        const Duration(seconds: 15),
      );
      await tester.pump(const Duration(seconds: 3));
      expect(page.isFailed, isFalse);
      final now = await count('pages');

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
      await until(
        () async => await count('pages') > now,
        const Duration(seconds: 90),
      );
      expect(await tunnelInterface(), isNotEmpty);
      expect(h.errors, isEmpty);
    },
  );
}
