import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'harness.dart';
import 'steps/server_steps.dart';
import 'steps/webview_steps.dart';

/// System-back behavior with a REAL webview: back must navigate the page
/// history (browser-style) instead of closing the app.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'system back navigates the webview history, not the app',
    timeout: const Timeout(Duration(minutes: 5)),
    (tester) async {
      final h = await DeviceHarness.boot(tester);
      addTearDown(h.dispose);

      final url = h.mock.baseUrl.resolve('/backtest').toString();
      await addServer(h, name: 'Back Test', url: url);
      await waitForServerHit(h, h.mock, '/backtest');
      // Wait until the page actually finished rendering (its load ping)
      // so the link is interactive before we tap it.
      await waitForServerHit(h, h.mock, '/api/loaded');
      expectNoErrorOverlay(tester);

      // Navigate inside the page: tap the fixed-position GO link.
      await h.tester.tapAt(const Offset(200, 345));
      await waitForServerHit(h, h.mock, '/page2');
      expectNoErrorOverlay(tester);

      // System back -> the webview goes back to /backtest (second GET).
      await h.tester.binding.handlePopRoute();
      await waitForServerHit(h, h.mock, '/backtest', minCount: 2);
      expectNoErrorOverlay(tester);

      // The app is still alive afterwards.
      await h.tester.pump(const Duration(milliseconds: 500));
      expect(find.text('Press back again to exit'), findsNothing);
      expect(h.errors, isEmpty);
    },
  );
}
