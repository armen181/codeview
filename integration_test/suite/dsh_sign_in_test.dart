import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'package:codeview/models/server.dart';
import 'package:codeview/widgets/dsh_sign_in_view.dart';

import 'harness.dart';
import 'mock_web_server.dart';
import 'steps/webview_steps.dart';

/// On-device: a DSH server not linked to GoProxy. DSH's plain 401 (no
/// Basic challenge) must show codeview's sign-in notice; pasting DSH's
/// login link loads it once, DSH's cookie is set, and the page renders.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    "DSH's 401 shows the sign-in notice; a pasted login link signs in",
    timeout: const Timeout(Duration(minutes: 3)),
    (tester) async {
      final h = await DeviceHarness.boot(
        tester,
        seedServers: (baseUrl) => [
          Server.create(
            name: 'DSH',
            url: baseUrl.resolve('/dsh/').toString(),
            type: ServerType.dsh,
          ),
        ],
      );
      addTearDown(h.dispose);

      await h.pumpUntil(
        () => find.byType(DshSignInView).evaluate().isNotEmpty,
        timeout: const Duration(seconds: 30),
      );
      expect(h.mock.dshUnauthorized, greaterThanOrEqualTo(1));

      final link = h.mock.baseUrl
          .resolve('/dsh/?token=${MockWebServer.dshLoginToken}')
          .toString();
      await tester.enterText(find.byKey(const Key('dsh-sign-in-link')), link);
      await tester.tap(find.byKey(const Key('dsh-sign-in-submit')));
      await tester.pump();

      // The page's load script proves it rendered with DSH's cookie.
      await waitForServerHit(h, h.mock, '/api/loaded');
      expect(h.mock.dshTokenUses, 1);
      await h.pumpUntil(() => find.byType(DshSignInView).evaluate().isEmpty);
      expectNoErrorOverlay(tester);
      expect(h.errors, isEmpty);
    },
  );
}
