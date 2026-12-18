import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'package:codeview/models/server.dart';
import 'package:codeview/widgets/http_auth_dialog.dart';

import 'harness.dart';
import 'steps/webview_steps.dart';

/// On-device regression for the VS Code (code-server) sign-in path.
///
/// code-server has no HTTP Basic auth: `/` bounces to a login FORM and the
/// stored password must be POSTed before the first page load, with the
/// session cookie landing in the webview jar — the IDE then opens directly
/// (the `/api/loaded` fetch on the IDE page proves it rendered, and the
/// mock's login POST counter proves the app signed in by itself).
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'vscode servers sign into the login form before first load',
    timeout: const Timeout(Duration(minutes: 3)),
    (tester) async {
      const password = 'Test-pass-12';
      final h = await DeviceHarness.boot(
        tester,
        authPassword: password,
        seedServers: (baseUrl) => [
          Server.create(
            name: 'VS Code',
            url: baseUrl.toString(),
            type: ServerType.vscode,
            password: password,
          ),
        ],
      );
      addTearDown(h.dispose);

      await waitForServerHit(h, h.mock, '/api/loaded');

      // The app POSTed the stored password to the login form exactly once
      // (no retry loop), the IDE page rendered, and no manual auth UI
      // ever appeared.
      expect(h.mock.vscodeLoginPosts, 1);
      expect(h.mock.vscodeLoginOk, 1);
      expect(find.byType(HttpAuthDialog), findsNothing);
      expectNoErrorOverlay(tester);
      expect(h.errors, isEmpty);
    },
  );
}
