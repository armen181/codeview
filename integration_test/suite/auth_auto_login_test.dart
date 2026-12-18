import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'package:codeview/models/server.dart';
import 'package:codeview/widgets/http_auth_dialog.dart';

import 'harness.dart';
import 'steps/webview_steps.dart';

/// On-device regression for the HTTP Basic auto-login path.
///
/// The opencode/VS Code server challenges the webview TWICE before accepting
/// (the mock's /authpage models a server-side session expiry). The stored
/// password must be auto-submitted across both challenges — only the
/// manual [HttpAuthDialog] may appear when the stored password is
/// genuinely wrong (after the 3-challenge cap), never when it is right.
///
/// TEST ORDER MATTERS: flutter_inappwebview keeps the HTTP-auth failure
/// count in a process-wide static that resets only on a successful page
/// load. The wrong-password test ends on the manual dialog (no page load),
/// so it must run LAST — any auto-login test after it would inherit a
/// count >= 3 and skip auto-submit.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'stored credentials auto-submit across a session-expiry re-challenge',
    timeout: const Timeout(Duration(minutes: 3)),
    (tester) async {
      const password = 'secret123';
      final h = await DeviceHarness.boot(
        tester,
        authPassword: password,
        seedServers: (baseUrl) => [
          Server.create(
            name: 'Auth Server',
            url: baseUrl.resolve('/authpage').toString(),
            password: password,
          ),
        ],
      );
      addTearDown(h.dispose);

      // The marker page's load-script fetch proves the accepted response
      // actually rendered in the webview (not just that the server sent
      // 200).
      await waitForServerHit(h, h.mock, '/api/loaded');

      // Three round-trips: 401 (no creds) -> 401 (session-expiry
      // re-challenge) -> 200.
      expect(h.mock.requestCount('GET', '/authpage'), greaterThanOrEqualTo(3));
      // The auto-submit must have carried the stored password, and the
      // manual login dialog must never have shown.
      expect(h.mock.authWithStoredPassword, greaterThanOrEqualTo(2));
      expect(h.mock.authWrongPassword, 0);
      expect(find.byType(HttpAuthDialog), findsNothing);
      expectNoErrorOverlay(tester);
      expect(h.errors, isEmpty);
    },
  );

  // Must run before the wrong-password test below (see file doc).
  testWidgets(
    'vscode servers auto-submit the stored password across re-challenges',
    timeout: const Timeout(Duration(minutes: 3)),
    (tester) async {
      const password = 'Test-pass-12';
      final h = await DeviceHarness.boot(
        tester,
        authPassword: password,
        authUsername: 'vscode',
        seedServers: (baseUrl) => [
          Server.create(
            name: 'VS Code',
            url: baseUrl.resolve('/authpage').toString(),
            type: ServerType.vscode,
            password: password,
          ),
        ],
      );
      addTearDown(h.dispose);

      await waitForServerHit(h, h.mock, '/api/loaded');

      expect(h.mock.requestCount('GET', '/authpage'), greaterThanOrEqualTo(3));
      expect(h.mock.authWithStoredPassword, greaterThanOrEqualTo(2));
      expect(h.mock.authWrongPassword, 0);
      expect(find.byType(HttpAuthDialog), findsNothing);
      expectNoErrorOverlay(tester);
      expect(h.errors, isEmpty);
    },
  );

  testWidgets(
    'wrong stored password surfaces the manual dialog (challenge cap)',
    timeout: const Timeout(Duration(minutes: 3)),
    (tester) async {
      const password = 'secret123';
      final h = await DeviceHarness.boot(
        tester,
        authPassword: password,
        seedServers: (baseUrl) => [
          Server.create(
            name: 'Auth Server',
            url: baseUrl.resolve('/authpage').toString(),
            password: 'WRONG-password',
          ),
        ],
      );
      addTearDown(h.dispose);

      // Auto-submit keeps retrying the wrong password until the 3-challenge
      // cap, THEN the manual dialog must appear (no infinite loop).
      await h.pumpUntil(
        () => find.byType(HttpAuthDialog).evaluate().isNotEmpty,
        timeout: const Duration(seconds: 30),
      );
      expect(h.mock.authWrongPassword, greaterThanOrEqualTo(1));
      expect(find.text('Sign in to ${h.mock.baseUrl.host}'), findsOneWidget);
      expect(h.errors, isEmpty);
    },
  );
}
