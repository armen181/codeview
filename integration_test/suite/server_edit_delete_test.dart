import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'harness.dart';
import 'steps/server_steps.dart';
import 'steps/webview_steps.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'edit server URL reloads webview; delete returns to empty state',
    timeout: const Timeout(Duration(minutes: 5)),
    (tester) async {
      final h = await DeviceHarness.boot(tester);
      addTearDown(h.dispose);

      final pageA = h.mock.baseUrl.resolve('/page').toString();
      final pageB = h.mock.baseUrl.resolve('/page2').toString();

      await addServer(h, name: 'Mock A', url: pageA);
      await waitForServerHit(h, h.mock, '/page');
      expectNoErrorOverlay(tester);

      // Edit the URL to page2 — the live webview must re-navigate there.
      await editServerUrl(h, 'Mock A', pageB);
      await waitForServerHit(h, h.mock, '/page2');
      expectNoErrorOverlay(tester);

      await deleteServer(h, 'Mock A');
      await expectEmptyState(h);
      expect(h.errors, isEmpty);
    },
  );
}
