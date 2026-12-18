import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'harness.dart';
import 'steps/server_steps.dart';
import 'steps/webview_steps.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'drawer controls: zoom updates the label, reload keeps the page alive',
    timeout: const Timeout(Duration(minutes: 5)),
    (tester) async {
      final h = await DeviceHarness.boot(tester);
      addTearDown(h.dispose);

      final page = h.mock.baseUrl.resolve('/page').toString();
      await addServer(h, name: 'Mock', url: page);
      await waitForServerHit(h, h.mock, '/page');

      await openDrawer(h);
      expect(find.text('100%'), findsOneWidget);

      // Zoom in twice -> the label follows the applied zoom.
      await h.tester.tap(find.byKey(const Key('zoom-in')));
      await h.pumpUntil(() => h.textVisible('105%'));
      await h.tester.tap(find.byKey(const Key('zoom-in')));
      await h.pumpUntil(() => h.textVisible('110%'));

      // Reload the page: the mock sees a second request for /page.
      await h.tester.tap(find.byKey(const Key('reload-button')));
      await waitForServerHit(h, h.mock, '/page', minCount: 2);

      // Zoom back out to 100%.
      await h.tester.tap(find.byKey(const Key('zoom-out')));
      await h.tester.tap(find.byKey(const Key('zoom-out')));
      await h.pumpUntil(() => h.textVisible('100%'));

      // PC mode: the toggle recreates the webview with a DESKTOP
      // user-agent — wait for a request BEYOND the current count (the
      // earlier reload already reached minCount 2), then check its UA.
      final before = h.mock.requestCount('GET', '/page');
      await h.tester.tap(find.byKey(const Key('pc-mode-switch')));
      await waitForServerHit(h, h.mock, '/page', minCount: before + 1);
      final desktopUa = h.mock.userAgents
          .skip(before)
          .where((ua) => ua.contains('Windows NT'))
          .isNotEmpty;
      expect(desktopUa, isTrue, reason: 'PC mode must send a desktop UA');

      // Toggle back off — the webview is recreated with the mobile UA.
      final beforeOff = h.mock.requestCount('GET', '/page');
      await h.tester.tap(find.byKey(const Key('pc-mode-switch')));
      await waitForServerHit(h, h.mock, '/page', minCount: beforeOff + 1);
      final mobileUa = h.mock.userAgents
          .skip(before)
          .where((ua) => !ua.contains('Windows NT') && ua.isNotEmpty)
          .isNotEmpty;
      expect(
        mobileUa,
        isTrue,
        reason: 'leaving PC mode restores the mobile UA',
      );

      expect(h.errors, isEmpty);
    },
  );
}
