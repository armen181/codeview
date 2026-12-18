import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'harness.dart';
import 'steps/server_steps.dart';
import 'steps/webview_steps.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'bottom zone swipe switches servers (cube) with a name banner',
    timeout: const Timeout(Duration(minutes: 5)),
    (tester) async {
      final h = await DeviceHarness.boot(tester);
      addTearDown(h.dispose);

      // Two mock servers; the second one (Mock B) becomes active.
      final pageA = h.mock.baseUrl.resolve('/page').toString();
      final pageB = h.mock.baseUrl.resolve('/page2').toString();
      await addServer(h, name: 'Mock A', url: pageA);
      await waitForServerHit(h, h.mock, '/page');
      await addServer(h, name: 'Mock B', url: pageB);
      await waitForServerHit(h, h.mock, '/page2');

      // Right swipe in the BOTTOM zone (y >= 680 on the 800dp-tall
      // device) -> previous server (Mock A). The cube overlay runs while
      // dragging; the commit shows the name banner.
      // The second addServer went through the drawer, which stays open —
      // close it so the bottom gesture zone is exposed.
      final width =
          tester.view.physicalSize.width / tester.view.devicePixelRatio;
      await h.tester.tapAt(Offset(width - 10, 400));
      await h.pumpUntil(() => !h.textVisible('Servers'));

      await h.tester.timedDragFrom(
        const Offset(250, 740),
        const Offset(200, 0),
        const Duration(milliseconds: 300),
      );
      await h.pumpUntil(() => h.textVisible('Mock A'));
      expect(h.textVisible('Mock A'), isTrue);

      // The banner fades away after ~3 seconds.
      await h.tester.pump(const Duration(seconds: 3));
      await h.tester.pump(const Duration(milliseconds: 450));
      await h.pumpUntil(() => !h.textVisible('Mock A'));

      // The active server really changed: the drawer highlights Mock A.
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
