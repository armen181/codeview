import 'package:flutter_test/flutter_test.dart';

import '../harness.dart';
import '../mock_web_server.dart';

/// Waits until the webview navigated to [path] (proven by the mock's
/// request log — the test process IS the server process). Use [minCount]
/// > 1 to prove a RE-navigation (the URL-edit path recreates the view),
/// since presence alone can't distinguish first load from reload. Server
/// switches do NOT reload — sessions are preserved by design.
Future<void> waitForServerHit(
  DeviceHarness h,
  MockWebServer mock,
  String path, {
  int minCount = 1,
  Duration timeout = const Duration(seconds: 30),
}) async {
  try {
    await h.pumpUntil(
      () => mock.requestCount('GET', path) >= minCount,
      timeout: timeout,
    );
  } on TestFailure {
    fail(
      'No GET $path after ${timeout.inSeconds}s; '
      'mock requests: ${mock.requests}',
    );
  }
}

/// The app's webview error overlay must not be visible.
void expectNoErrorOverlay(WidgetTester tester) {
  expect(find.text('Failed to load page'), findsNothing);
}
