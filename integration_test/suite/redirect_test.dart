import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'harness.dart';
import 'steps/server_steps.dart';
import 'steps/webview_steps.dart';

/// Regression: opening a URL that redirects (like http://google.com ->
/// https://google.com) must follow the redirect IN THE SAME TAB instead
/// of opening a new temporary tab per redirect step.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'a redirecting URL stays in one temporary tab',
    timeout: const Timeout(Duration(minutes: 5)),
    (tester) async {
      final h = await DeviceHarness.boot(tester);
      addTearDown(h.dispose);

      final redirectUrl = h.mock.baseUrl.resolve('/redirect').toString();

      // The drawer gesture zone exists only when servers do — seed one.
      await addServer(
        h,
        name: 'Seed',
        url: h.mock.baseUrl.resolve('/page').toString(),
      );
      await waitForServerHit(h, h.mock, '/page');

      // Type the URL in the browser panel and open it.
      await openDrawer(h);
      await h.tester.tap(find.byKey(const Key('browser-button')));
      await h.pumpUntil(
        () => find.byKey(const Key('browser-url-field')).evaluate().isNotEmpty,
      );
      await h.tester.enterText(
        find.byKey(const Key('browser-url-field')),
        redirectUrl,
      );
      await h.tester.tap(find.byKey(const Key('browser-go')));
      await h.tester.pump(const Duration(milliseconds: 300));

      // The redirect is followed in place: /redirect AND /page2 hit.
      await waitForServerHit(h, h.mock, '/redirect');
      await waitForServerHit(h, h.mock, '/page2');
      expectNoErrorOverlay(tester);

      // Exactly ONE temporary tab exists — the redirect did not spawn
      // more, and the drawer shows just the one tab.
      await openDrawer(h);
      await h.pumpUntil(() => h.textVisible(drawerAddress(redirectUrl)));
      expect(find.byTooltip('Close tab'), findsOneWidget);
      expect(h.errors, isEmpty);
    },
  );
}
