import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'harness.dart';
import 'steps/server_steps.dart';
import 'steps/webview_steps.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'add two mock servers, webview loads each page, drawer switches',
    timeout: const Timeout(Duration(minutes: 5)),
    (tester) async {
      final h = await DeviceHarness.boot(tester);
      addTearDown(h.dispose);

      final pageA = h.mock.baseUrl.resolve('/page').toString();
      final pageB = h.mock.baseUrl.resolve('/page2').toString();

      await addServer(h, name: 'Mock A', url: pageA);
      await waitForServerHit(h, h.mock, '/page');
      expectNoErrorOverlay(tester);

      // Adding a second server makes it active; its page must load.
      await addServer(h, name: 'Mock B', url: pageB);
      await waitForServerHit(h, h.mock, '/page2');
      expectNoErrorOverlay(tester);

      // Switching keeps webviews alive (sessions preserved by design):
      // the selected server's page must NOT reload, and the drawer must
      // highlight the newly selected server.
      await selectServer(h, 'Mock A');
      // Window wide enough to catch a deferred reload.
      await h.tester.pump(const Duration(milliseconds: 1500));
      expectNoErrorOverlay(tester);
      expect(h.mock.requestCount('GET', '/page'), 1);
      expect(h.mock.requestCount('GET', '/page2'), 1);

      await openDrawer(h);
      final rowA = find.ancestor(
        of: find.text('Mock A'),
        matching: find.byType(ListTile),
      );
      final rowB = find.ancestor(
        of: find.text('Mock B'),
        matching: find.byType(ListTile),
      );
      expect(tester.widget<ListTile>(rowA).selected, isTrue);
      expect(tester.widget<ListTile>(rowB).selected, isFalse);

      expect(h.errors, isEmpty);
    },
  );
}
