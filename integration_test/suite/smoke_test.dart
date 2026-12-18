import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'harness.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'smoke: boot, empty state, drawer opens and closes, no errors',
    timeout: const Timeout(Duration(minutes: 5)),
    (tester) async {
      final h = await DeviceHarness.boot(tester);
      addTearDown(h.dispose);

      expect(h.textVisible('No servers yet'), isTrue);
      expect(find.text('Add server'), findsOneWidget);

      // Empty state: no webview, so the full-area swipe detector isn't
      // present — the Scaffold's built-in edge drag opens the drawer here.
      await h.tester.timedDragFrom(
        const Offset(5, 400),
        const Offset(250, 0),
        const Duration(milliseconds: 300),
      );
      await h.pumpUntil(() => h.textVisible('Servers'));
      expect(h.textVisible('Servers'), isTrue);

      // Close the drawer by tapping the scrim (right edge, outside the
      // drawer panel).
      final width =
          tester.view.physicalSize.width / tester.view.devicePixelRatio;
      await h.tester.tapAt(Offset(width - 10, 300));
      await h.pumpUntil(() => !h.textVisible('Servers'));

      expect(h.errors, isEmpty);
    },
  );
}
