// Single entry point for the on-device suite — one APK build for all
// tests. Run via: flutter test integration_test/suite/all_tests.dart -d <id>
//
// setup_real_servers_test.dart is deliberately NOT included: it writes
// the user's real servers into device prefs and must run standalone via
// tool/setup_device.sh (suite tests boot with cleared prefs anyway).
import 'auth_auto_login_test.dart' as auth_auto_login;
import 'drawer_controls_test.dart' as drawer_controls;
import 'drawer_gesture_test.dart' as drawer_gesture;
import 'dsh_sign_in_test.dart' as dsh_sign_in;
import 'external_link_test.dart' as external_link;
import 'redirect_test.dart' as redirect;
import 'server_edit_delete_test.dart' as edit_delete;
import 'server_flow_test.dart' as flow;
import 'server_switch_test.dart' as server_switch;
import 'smoke_test.dart' as smoke;
import 'voice_input_test.dart' as voice_input;
import 'vscode_form_login_test.dart' as vscode_form_login;
import 'webview_back_test.dart' as webview_back;

void main() {
  auth_auto_login.main();
  smoke.main();
  drawer_gesture.main();
  drawer_controls.main();
  flow.main();
  server_switch.main();
  edit_delete.main();
  voice_input.main();
  vscode_form_login.main();
  webview_back.main();
  external_link.main();
  redirect.main();
  dsh_sign_in.main();
}
