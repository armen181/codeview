import 'package:flutter_test/flutter_test.dart';

/// Android's "remove animations" for this test: views that show progress
/// stand still, so `pumpAndSettle` ends while the app waits for something.
void stillScreen(WidgetTester tester) {
  tester.platformDispatcher.accessibilityFeaturesTestValue =
      const FakeAccessibilityFeatures(disableAnimations: true);
  addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
}
