import 'dart:convert';

import 'package:flutter/material.dart';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'package:codeview/data/settings_store.dart';

import 'harness.dart';
import 'steps/server_steps.dart';
import 'steps/webview_steps.dart';

/// Live VPN test: connects the in-app OpenVPN client to a REAL server
/// using a REAL .ovpn profile.
///
/// The profile is injected at run time (base64) so the private key never
/// lands in the repo:
///   --dart-define=VPN_CONFIG_B64="$(base64 -w0 client.ovpn)"
/// Without it the test is skipped. The device must have granted the VPN
/// consent (the system dialog cannot be tapped from a test) and the app
/// must not be in MIUI's idle/autostart restrictions
/// (adb shell dumpsys deviceidle whitelist +com.codeview.codeview).
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'vpn: connects with a certificate-auth .ovpn profile',
    timeout: const Timeout(Duration(minutes: 5)),
    (tester) async {
      const b64 = String.fromEnvironment('VPN_CONFIG_B64');
      if (b64.isEmpty) {
        // ignore: avoid_print
        print(
          'SKIP: set --dart-define=VPN_CONFIG_B64=... to run the '
          'live VPN test.',
        );
        return;
      }
      final config = utf8.decode(base64Decode(b64));

      final h = await DeviceHarness.boot(tester);
      addTearDown(h.dispose);

      final store = SettingsStore();
      await store.setVpnConfig(config);
      await store.setVpnName('client');

      // A server is required for the drawer (and its swipe detector) to
      // exist; the VPN settings live behind the drawer.
      final pageUrl = h.mock.baseUrl.resolve('/page').toString();
      await addServer(h, name: 'Srv', url: pageUrl);
      await waitForServerHit(h, h.mock, '/page');

      // Imported profiles live in the Settings VPN tab — drive the real
      // connect button.
      await openDrawer(h);
      await h.pumpUntil(
        () => find.byKey(const Key('settings-button')).evaluate().isNotEmpty,
      );
      await h.tester.tap(find.byKey(const Key('settings-button')));
      // The VPN controls live on the VPN tab — tap the TAB specifically
      // (the drawer now also has a 'VPN' row, and the settings row has a
      // 'VPN' title, so a bare text tap is ambiguous).
      await h.pumpUntil(() => find.byType(TabBar).evaluate().isNotEmpty);
      await h.tester.tap(
        find.descendant(of: find.byType(TabBar), matching: find.text('VPN')),
      );
      // Wait for the toggle to be ENABLED: if the home screen's
      // auto-connect raced our config write it is briefly 'connecting'.
      await h.pumpUntil(() {
        final finder = find.byKey(const Key('vpn-toggle'));
        if (finder.evaluate().isEmpty) return false;
        return h.tester.widget<IconButton>(finder).onPressed != null;
      });
      await h.tester.ensureVisible(find.byKey(const Key('vpn-toggle')));
      await h.tester.pump(const Duration(milliseconds: 200));
      await h.tester.tap(find.byKey(const Key('vpn-toggle')));
      await h.tester.pump(const Duration(milliseconds: 500));

      // The Settings VPN row shows the live state ('Connected'/'Error').
      await h.pumpUntil(
        () => h.textVisible('Connected') || h.textVisible('Error'),
        timeout: const Duration(seconds: 90),
      );
      debugPrint(
        'VPN result: connected=${h.textVisible('Connected')} '
        'error=${h.textVisible('Error')}',
      );
      expect(
        h.textVisible('Connected'),
        isTrue,
        reason: 'the in-app client must connect to the server',
      );

      // With the tunnel up, the opencode server on this PC (192.168.5.138,
      // reached via the VPN's pushed 192.168.5.0/24 route) must respond.
      final reachable = await _probeOpendocde();
      debugPrint('opencode via tunnel: $reachable');
      expect(
        reachable,
        isTrue,
        reason: 'the tunnel must route to the opencode server',
      );

      expect(h.errors, isEmpty);
    },
  );
}

/// Hits http://192.168.5.138:4096/ through the tunnel and reports whether
/// the server answered (any HTTP status, including 401 = auth prompt,
/// proves the route works).
Future<bool> _probeOpendocde() async {
  final client = HttpClient();
  try {
    final request = await client
        .getUrl(Uri.parse('http://192.168.5.138:4096/'))
        .timeout(const Duration(seconds: 15));
    final response = await request.close().timeout(const Duration(seconds: 15));
    await response.drain<void>();
    debugPrint('opencode HTTP ${response.statusCode}');
    return true;
  } catch (e) {
    debugPrint('opencode probe failed: $e');
    return false;
  } finally {
    client.close(force: true);
  }
}
