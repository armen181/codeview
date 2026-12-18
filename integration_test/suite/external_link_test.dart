import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'harness.dart';
import 'steps/server_steps.dart';
import 'steps/webview_steps.dart';

/// External links clicked inside a webview must open as temporary tabs in
/// the app (browser-style), not navigate the webview or leave the app.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'clicking an external link opens a closeable temporary tab in-app',
    timeout: const Timeout(Duration(minutes: 5)),
    (tester) async {
      final h = await DeviceHarness.boot(tester);
      addTearDown(h.dispose);

      final url = h.mock.baseUrl.resolve('/externallinks').toString();
      await addServer(h, name: 'Ext Test', url: url);
      await waitForServerHit(h, h.mock, '/externallinks');
      // Wait until the page actually finished rendering (its load ping)
      // so the link is interactive before we tap it.
      await waitForServerHit(h, h.mock, '/api/loaded');
      expectNoErrorOverlay(tester);

      // Click the external link inside the webview.
      await h.tester.tapAt(const Offset(200, 345));
      await h.tester.pump(const Duration(milliseconds: 600));

      // A temporary tab for the external origin appears in the drawer
      // with a close button; nothing was actually fetched from it.
      await openDrawer(h);
      await h.pumpUntil(() => h.textVisible('10.255.255.1'));
      expect(find.byTooltip('Close tab'), findsOneWidget);
      expect(h.mock.hasRequest('GET', '/site'), isFalse);

      // Closing the tab removes it from the drawer.
      await h.tester.tap(find.byTooltip('Close tab'));
      await h.pumpUntil(() => !h.textVisible('10.255.255.1'));
      expect(h.errors, isEmpty);
    },
  );
}
