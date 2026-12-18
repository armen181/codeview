import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'harness.dart';
import 'steps/server_steps.dart';
import 'steps/webview_steps.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'rightward swipe opens the drawer in the TOP zone only',
    timeout: const Timeout(Duration(minutes: 5)),
    (tester) async {
      final h = await DeviceHarness.boot(tester);
      addTearDown(h.dispose);

      // One server so the webview and its zone detectors are shown. The
      // device is 800 logical dp tall: top zone = y <= 240, bottom zone =
      // y >= 680, middle = the rest.
      final page = h.mock.baseUrl.resolve('/page').toString();
      await addServer(h, name: 'Mock', url: page);
      await waitForServerHit(h, h.mock, '/page');

      Future<void> closeDrawer() async {
        final width =
            tester.view.physicalSize.width / tester.view.devicePixelRatio;
        await h.tester.tapAt(Offset(width - 10, 400));
        await h.pumpUntil(() => !h.textVisible('Servers'));
      }

      // 1) From the very left edge of the TOP zone — where the system back
      // gesture would normally claim the swipe (the MainActivity gesture
      // exclusion keeps it inside the app).
      expect(find.text('Servers'), findsNothing);
      await tester.timedDragFrom(
        const Offset(5, 120),
        const Offset(250, 0),
        const Duration(milliseconds: 300),
      );
      await h.pumpUntil(() => h.textVisible('Servers'));
      await closeDrawer();

      // 2) From the middle of the TOP zone — the drawer gesture works
      // anywhere within the top 30%.
      await tester.timedDragFrom(
        const Offset(180, 120),
        const Offset(130, 0),
        const Duration(milliseconds: 300),
      );
      await h.pumpUntil(() => h.textVisible('Servers'));
      await closeDrawer();

      // 3) A swipe in the MIDDLE of the screen must NOT open the drawer
      // (the gesture is restricted to the top 30%).
      await tester.timedDragFrom(
        const Offset(180, 400),
        const Offset(250, 0),
        const Duration(milliseconds: 300),
      );
      await h.tester.pump(const Duration(milliseconds: 400));
      expect(h.textVisible('Servers'), isFalse);

      expect(h.errors, isEmpty);
    },
  );
}
