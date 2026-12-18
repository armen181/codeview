# codeview — On-Device Integration Test Suite (Design Spec)

Date: 2026-08-13
Status: Approved (design presented in chat, 2026-08-13)

## Goal

An on-device integration test suite for the codeview Android app, ported
from the proven pattern in `/home/armen/StudioProjects/codesync`
(`integration_test/suite/` + `tool/` scripts): real app pumped on a real
device, an in-process shelf mock server, wall-clock wait helpers, one
`all_tests.dart` entry, and cleanup scripts that dodge the
instrumented-APK black-screen trap.

## Scope (v1)

- **Core flows:** boot/smoke; add server via the real UI; webview loads a
  mock page; drawer switch between two servers; edit URL; delete with
  confirm.
- **Real-server setup helper:** writes the user's real kimi/opencode
  servers into the device's prefs via `ServerStore` directly (no app
  pumping), so the user can manually test against real backends right
  after a run.
- Persistence-across-restart tests: NOT in v1 (deferred; `clearPrefs:false`
  harness mode is the hook when wanted).

## Key decisions

- **Dependencies (dev only):** `integration_test` (sdk: flutter),
  `shelf ^1.4.2`. No shelf_web_socket, no patrol, no new runtime deps.
- **Real webview, mock pages:** the shelf server runs in the test process
  ON the device at `127.0.0.1:<random-port>` (loopback works in-process;
  cleartext HTTP already enabled in the manifest). The webview renders
  the mock HTML unmodified. The mock's **request log is the navigation
  proof** — the test process IS the server process, so a recorded GET for
  `/page` means the webview navigated there. No app instrumentation.
- **Never `pumpAndSettle`** on device — a live webview never settles.
  All waits are wall-clock `pumpUntil` loops (default 15s; webview
  navigation 30s).
- **Isolation:** `boot()` clears real device prefs (`SharedPreferences
  .getInstance().clear()`); each test boots fresh. The real-server setup
  test writes via `ServerStore` WITHOUT pumping the app (live webviews
  outlive the test and corrupt runs — same rule as codesync).
- **Error capture:** `FlutterError.onError` → in-memory list; every test
  asserts it is empty at the end (codeview has no logging core; do not
  build one).
- **Device:** default `20d3e710` (codesync's phone), overrideable by
  script argument.
- **Black-screen trap:** every device run ends by reinstalling a clean
  debug APK (`tool/install_clean.sh`), exactly like codesync.

## Architecture

```
integration_test/suite/
  harness.dart               — DeviceHarness
  mock_web_server.dart       — MockWebServer (shelf)
  steps/
    server_steps.dart        — UI drivers for server management
    webview_steps.dart       — webview-load assertions
  smoke_test.dart
  server_flow_test.dart
  server_edit_delete_test.dart
  setup_real_servers_test.dart
  all_tests.dart             — runs every main() in sequence (one APK build)
tool/
  run_device_suite.sh [id]   — all_tests on device, then install_clean.sh
  install_clean.sh [id]      — clean debug APK, adb install -r, force-stop
  setup_device.sh [id]       — setup_real_servers_test, then install_clean.sh
```

- **MockWebServer** — `Future<MockWebServer> start()`; binds
  `shelf_io.serve(handler, '127.0.0.1', 0)`; `baseUrl` exposes the URL;
  routes: `/page` (HTML with `<title>Mock page</title>`, marker text
  `MOCK-PAGE-1`, one `<img src="/pixel.png">` subresource), `/page2`
  (marker `MOCK-PAGE-2`), `/pixel.png` (1×1). Every request is appended to
  `List<String> requests` (method + path). `close()` stops the server.
- **DeviceHarness** — `static Future<DeviceHarness> boot(WidgetTester,
  {bool clearPrefs = true})`: clears prefs (unless `clearPrefs:false`),
  starts `MockWebServer`, installs `FlutterError.onError` capture,
  `tester.pumpWidget(CodeviewApp(store: ServerStore()))`, then
  `pumpUntil('No servers yet' is visible)` (the app's initial
  `CircularProgressIndicator` resolves on its own). Members: `mock`
  (server), `errors` (captured errors), `pumpUntil(bool Function(),
  {Duration timeout = 15s})` (pump 200ms loop with wall-clock deadline),
  `textVisible(String)` (any text widget containing the substring),
  `dispose()` (restore onError, stop server).
- **server_steps.dart** — drive the real UI:
  - `addServer(h, {name, url})` — from empty state: tap `Add server`,
    enter name + url in the sheet's two `TextFormField`s (pump before
    entering text; ensure visible above the keyboard), tap `Save`, wait
    for the sheet to close and the webview to appear.
  - `openDrawer(h)` — tap the hamburger (`Icons.menu`), wait for the
    drawer (`Servers` header).
  - `selectServer(h, name)` — openDrawer, tap the named `ListTile`, wait
    for drawer close.
  - `editServerUrl(h, name, newUrl)` — openDrawer, tap the row's
    `Icons.edit_outlined`, replace the URL field, `Save`, wait for sheet
    close.
  - `deleteServer(h, name)` — openDrawer, tap the row's
    `Icons.delete_outline`, confirm `Delete`, wait for the dialog to close.
  - `expectEmptyState(h)` — `No servers yet` visible.
- **webview_steps.dart** —
  - `waitForServerHit(h, path, {timeout = 30s})` — `pumpUntil` the mock's
    `requests` contains a GET for `path` (the webview navigation proof).
  - `expectNoErrorOverlay(h)` — `find.text('Failed to load page')` finds
    nothing.
- **smoke_test.dart** — boot → empty state visible → hamburger opens
  drawer → `Servers` header visible → close drawer → `errors` empty.
- **server_flow_test.dart** — boot → `addServer('Mock A', mock /page)` →
  `waitForServerHit('/page')` + no error overlay → `addServer('Mock B',
  mock /page2)` → drawer shows both → `selectServer('Mock A')` →
  `waitForServerHit('/page')` (server B's page stays requested) →
  `selectServer('Mock B')` → `waitForServerHit('/page2')` → errors empty.
- **server_edit_delete_test.dart** — boot → add 'Mock A' (`/page`) → hit
  → `editServerUrl` to `/page2` → `waitForServerHit('/page2')` → drawer →
  delete 'Mock A' → confirm → `expectEmptyState` → errors empty.
- **setup_real_servers_test.dart** — NO app pumping. Uses `ServerStore()`
  directly (real device prefs): KEEPS existing servers and appends any of
  **Kimi Real** `http://192.168.5.137:58627` and **OpenCode Real**
  `http://192.168.5.137:4096` that are missing (no credentials stored —
  manual login in the webview by design). Idempotent: re-runs never
  duplicate. Asserts the expected names are present after the save. The
  user then opens the app and logs in manually per server.
- **all_tests.dart** — imports smoke, server_flow, server_edit_delete and
  runs their `main()`s in sequence (one APK build, codesync pattern).
  `setup_real_servers_test.dart` is deliberately EXCLUDED from the suite:
  it writes the user's real servers into device prefs and must run
  standalone via `tool/setup_device.sh` (every suite test boots with
  `clearPrefs: true`, so an included setup run would be wiped anyway).

## Runner scripts

- `tool/run_device_suite.sh [DEVICE_ID]` — `DEVICE_ID="${1:-20d3e710}"`;
  `flutter test integration_test/suite/all_tests.dart -d $DEVICE_ID
  --no-uninstall`; then `tool/install_clean.sh $DEVICE_ID`.
- `tool/install_clean.sh [DEVICE_ID]` — `flutter build apk --debug`;
  `adb -s $DEVICE_ID install -r` the fresh APK (preserves data);
  `adb -s $DEVICE_ID shell am force-stop com.codeview.codeview`.
- `tool/setup_device.sh [DEVICE_ID]` — `flutter test
  integration_test/suite/setup_real_servers_test.dart -d $DEVICE_ID
  --no-uninstall`; then `tool/install_clean.sh $DEVICE_ID`.

## Error handling

- Webview load failure in a test → `waitForServerHit` times out (test
  fails with the recorded requests in the message); `expectNoErrorOverlay`
  additionally fails fast on the app's own error UI.
- Mock server bind failure → harness boot fails loudly.
- `errors` non-empty at test end → test fails (FlutterError capture).

## Verification

- Unit: a small `test/` test for `MockWebServer` request recording
  (pure Dart, no device needed) — `flutter test`.
- On-device: `tool/run_device_suite.sh` on device `20d3e710` — verified
  green on device (3/3 consecutive full-suite runs, 3/3 tests each,
  clean APK reinstalled after every run).
- `flutter analyze` + `dart format` clean.

## Out of scope (future)

Persistence-across-restart tests, patrol, webview DOM assertions via
`evaluateJavascript`, CI wiring (GitHub Actions with a device/emulator),
multiple mock scenarios (auth pages, redirects, TLS).
