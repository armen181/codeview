# codeview On-Device Integration Suite Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Build an on-device integration test suite for codeview (Android webview app) — `integration_test` + in-process shelf mock server + `DeviceHarness` + step helpers + 4 test files + `tool/` runner scripts — ported from codesync's proven suite pattern.

**Architecture:** Tests run on a real Android device (`flutter test integration_test/... -d <id>`). The harness clears device prefs, starts an in-process `MockWebServer` on `127.0.0.1` (the webview loads its pages — cleartext already allowed), pumps the real `CodeviewApp`, and waits with wall-clock `pumpUntil` loops (never `pumpAndSettle` — a live webview never settles). The mock's request log is the navigation proof. Every device run ends with `tool/install_clean.sh` (the instrumented-APK black-screen trap).

**Tech Stack:** Flutter 3.44.8 at `~/Documents/flutter/bin/flutter` (NOT on PATH — export it). Dev deps added: `integration_test` (sdk: flutter), `shelf ^1.4.2`. Everything else untouched.

**Spec:** `docs/superpowers/specs/2026-08-13-codeview-integration-tests-design.md` — the plan argues from the spec; executors read both.

## Global Constraints

- **App must not be modified** — the suite is purely additive: `integration_test/`, `tool/`, dev deps, AGENTS.md. No changes to `lib/`.
- **Dev deps only:** `integration_test` (sdk: flutter) + `shelf ^1.4.2`. No patrol, no shelf_web_socket, no runtime deps.
- **Never `pumpAndSettle` in device tests** — only wall-clock `pumpUntil` loops (default timeout 15s; webview navigation 30s).
- **Real webview, mock pages:** webview loads `http://127.0.0.1:<port>/page`; the mock's `requests` log proves navigation. No app instrumentation, no `evaluateJavascript`.
- **Boot clears real device prefs** (`SharedPreferences.getInstance().clear()`) unless `clearPrefs:false`.
- **`setup_real_servers_test.dart` must NOT pump the app** (live webviews outlive the test) and must NOT be included in `all_tests.dart` (it configures the device for manual use; run standalone via `tool/setup_device.sh`).
- **Every test asserts `h.errors` is empty at the end** (`FlutterError.onError` capture).
- **Device default `20d3e710`**, overrideable by script argument. **No device is connected at plan time** — Tasks 2–7 verify with `flutter analyze`; the on-device run happens in Task 7 only if a device appears, otherwise the exact commands are reported.
- **Flutter not on PATH:** every shell command uses `export PATH="$HOME/Documents/flutter/bin:$PATH"` first.
- **Per-task commits** continue the user-approved convention (`git -c user.name=armen -c user.email=armen@local commit -m "..."`). No push, no history mutation.
- Keep `flutter analyze` and `dart format` clean (flutter_lints defaults, 80 cols).

---

### Task 1: Dev deps + MockWebServer (+ unit test)

**Files:**
- Modify: `pubspec.yaml` (dev_dependencies)
- Create: `integration_test/suite/mock_web_server.dart`
- Test: `test/mock_web_server_test.dart`

**Interfaces:**
- Consumes: nothing.
- Produces: `class MockWebServer` with `static Future<MockWebServer> start()`, `Uri get baseUrl`, `List<String> requests` (`'GET /page'`-style entries), `int requestCount(String method, String path)`, `bool hasRequest(String method, String path)`, `Future<void> close()`; serves `/page` (marker `MOCK-PAGE-1`, `<img src="/pixel.png">`), `/page2` (marker `MOCK-PAGE-2`), `/pixel.png` (1×1 placeholder bytes); anything else → 404.

- [ ] **Step 1: Add dev dependencies**

Edit `pubspec.yaml` dev_dependencies (keep existing entries):

```yaml
dev_dependencies:
  flutter_test:
    sdk: flutter
  flutter_lints: ^6.0.0
  integration_test:
    sdk: flutter
  shelf: ^1.4.2
```

Run: `export PATH="$HOME/Documents/flutter/bin:$PATH" && cd /home/armen/StudioProjects/codeview && flutter pub get`
Expected: resolves cleanly (shelf pulls `http_parser`, `path`, `stack_trace` etc. as transitive deps).

- [ ] **Step 2: Write the failing unit test**

Create `test/mock_web_server_test.dart`:

```dart
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:codeview/integration_test/suite/mock_web_server.dart';

void main() {
  // flutter_test installs a mock HttpOverrides that answers every HTTP
  // request with 400 without touching the network. The server under test
  // is real (shelf_io), so the CLIENT side must bypass the mock for the
  // test to reach it.
  HttpOverrides? previous;

  setUp(() {
    previous = HttpOverrides.current;
    HttpOverrides.global = null;
  });

  tearDown(() {
    HttpOverrides.global = previous;
  });

  test('serves /page and /page2 and records every request', () async {
    final mock = await MockWebServer.start();
    addTearDown(mock.close);

    final client = HttpClient();
    addTearDown(client.close);

    final page1 = await client.getUrl(mock.baseUrl.resolve('/page'));
    final res1 = await page1.close();
    expect(res1.statusCode, 200);
    final body1 = await res1.transform(utf8.decoder).join();
    expect(body1, contains('MOCK-PAGE-1'));
    expect(body1, contains('src="/pixel.png"'));

    final page2 = await client.getUrl(mock.baseUrl.resolve('/page2'));
    final res2 = await page2.close();
    expect(res2.statusCode, 200);
    final body2 = await res2.transform(utf8.decoder).join();
    expect(body2, contains('MOCK-PAGE-2'));

    final pixel = await client.getUrl(mock.baseUrl.resolve('/pixel.png'));
    final res3 = await pixel.close();
    expect(res3.statusCode, 200);
    await res3.drain<void>();

    expect(mock.hasRequest('GET', '/page'), isTrue);
    expect(mock.hasRequest('GET', '/page2'), isTrue);
    expect(mock.hasRequest('GET', '/pixel.png'), isTrue);
    expect(mock.requestCount('GET', '/page'), 1);
    expect(mock.requestCount('GET', '/page2'), 1);

    final missing = await client.getUrl(mock.baseUrl.resolve('/nope'));
    final res4 = await missing.close();
    expect(res4.statusCode, 404);
    await res4.drain<void>();
  });
}
```

Note: `utf8` needs `dart:convert` — add that import. The test as written is the contract; fix imports as the analyzer demands.

- [ ] **Step 3: Run test to verify it fails**

```bash
export PATH="$HOME/Documents/flutter/bin:$PATH"
cd /home/armen/StudioProjects/codeview
flutter test test/mock_web_server_test.dart
```

Expected: FAIL — `mock_web_server.dart` doesn't exist.

- [ ] **Step 4: Implement MockWebServer**

Create `integration_test/suite/mock_web_server.dart`:

```dart
import 'dart:io';

import 'package:shelf/shelf.dart';
import 'package:shelf/shelf_io.dart' as shelf_io;

/// In-process HTTP server that stands in for a kimi/opencode web UI.
///
/// Runs inside the test process ON the device; the app's webview loads
/// its pages over 127.0.0.1 loopback (cleartext HTTP is enabled in the
/// manifest). The request log is the navigation proof: if the webview
/// navigated to a path, the server recorded it.
class MockWebServer {
  MockWebServer._(this._server, this.requests);

  final HttpServer _server;
  final List<String> requests;

  static const String page1Marker = 'MOCK-PAGE-1';
  static const String page2Marker = 'MOCK-PAGE-2';

  /// Base URL (http://127.0.0.1:<port>). Resolve paths off this:
  /// `mock.baseUrl.resolve('/page')`.
  Uri get baseUrl => Uri.parse('http://127.0.0.1:${_server.port}');

  static Future<MockWebServer> start() async {
    final requests = <String>[];

    Response handle(Request request) {
      requests.add('${request.method} ${request.url.path}');
      switch (request.url.path) {
        case '/page':
          return Response.ok(
            '<!DOCTYPE html><html><head><title>Mock page</title></head>'
            '<body><h1>$page1Marker</h1><img src="/pixel.png"></body></html>',
            headers: {'content-type': 'text/html; charset=utf-8'},
          );
        case '/page2':
          return Response.ok(
            '<!DOCTYPE html><html><head><title>Mock page 2</title></head>'
            '<body><h1>$page2Marker</h1></body></html>',
            headers: {'content-type': 'text/html; charset=utf-8'},
          );
        case '/pixel.png':
          // 1x1 placeholder; the webview never decodes it, it only
          // exercises the subresource request path.
          return Response.ok(
            List<int>.filled(43, 0),
            headers: {'content-type': 'image/png'},
          );
        default:
          return Response.notFound('not found');
      }
    }

    final server = await shelf_io.serve(handle, '127.0.0.1', 0);
    return MockWebServer._(server, requests);
  }

  /// True if a request with this method+path was recorded at least once.
  bool hasRequest(String method, String path) =>
      requestCount(method, path) > 0;

  /// How many times this method+path was requested (use for reload
  /// assertions — presence alone can't prove a second navigation).
  int requestCount(String method, String path) =>
      requests.where((r) => r == '$method $path').length;

  Future<void> close() => _server.close(force: true);
}
```

- [ ] **Step 5: Run test to verify it passes**

Run: `flutter test test/mock_web_server_test.dart`.
Expected: PASS, 1 test.

- [ ] **Step 6: Verify no regressions**

```bash
export PATH="$HOME/Documents/flutter/bin:$PATH"
cd /home/armen/StudioProjects/codeview
flutter analyze
flutter test
```

Expected: analyze 0 issues; full unit suite green (16 tests: 15 existing + 1 new).

- [ ] **Step 7: Commit**

```bash
cd /home/armen/StudioProjects/codeview
git add pubspec.yaml pubspec.lock integration_test/suite/mock_web_server.dart test/mock_web_server_test.dart
git -c user.name=armen -c user.email=armen@local commit -m "feat: add in-process mock web server for integration tests"
```

---

### Task 2: DeviceHarness

**Files:**
- Create: `integration_test/suite/harness.dart`

**Interfaces:**
- Consumes: `MockWebServer.start()` (Task 1); `CodeviewApp({required ServerStore store})` from `lib/main.dart`; `ServerStore` from `lib/data/server_store.dart`.
- Produces: `class DeviceHarness` — `static Future<DeviceHarness> boot(WidgetTester tester, {bool clearPrefs = true})`; `final MockWebServer mock`; `final List<FlutterErrorDetails> errors`; `Future<void> pumpUntil(bool Function() condition, {Duration timeout = const Duration(seconds: 15)})`; `bool textVisible(String text)`; `Future<void> dispose()`.
- Note: device-only (cannot run under plain `flutter test`); verification is `flutter analyze` + the on-device run.

- [ ] **Step 1: Implement the harness**

Create `integration_test/suite/harness.dart`:

```dart
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:codeview/data/server_store.dart';
import 'package:codeview/main.dart';

import 'mock_web_server.dart';

/// Boots the real app on a real device, isolated from other runs, with an
/// in-process mock web server and FlutterError capture.
class DeviceHarness {
  DeviceHarness._(this.tester, this.mock, this._previousOnError);

  final WidgetTester tester;
  final MockWebServer mock;
  final FlutterErrorDetails Function(FlutterErrorDetails) _previousOnError;

  /// Flutter errors raised while the harness is live. Assert empty at the
  /// end of every test.
  final List<FlutterErrorDetails> errors = [];

  static Future<DeviceHarness> boot(
    WidgetTester tester, {
    bool clearPrefs = true,
  }) async {
    IntegrationTestWidgetsFlutterBinding.ensureInitialized();
    if (clearPrefs) {
      final prefs = await SharedPreferences.getInstance();
      await prefs.clear();
    }
    final mock = await MockWebServer.start();
    final previousOnError = FlutterError.onError;
    final harness = DeviceHarness._(tester, mock, previousOnError);
    FlutterError.onError = (details) => harness.errors.add(details);

    await tester.pumpWidget(CodeviewApp(store: ServerStore()));
    // Wait out the app's initial load (spinner) — the hamburger is always
    // present once the home screen has loaded.
    await harness.pumpUntil(
      () => find.byIcon(Icons.menu).evaluate().isNotEmpty,
      timeout: const Duration(seconds: 30),
    );
    return harness;
  }

  /// Pumps 200ms frames until [condition] is true or the wall-clock
  /// [timeout] elapses. Never use pumpAndSettle on device — a live
  /// webview never settles.
  Future<void> pumpUntil(
    bool Function() condition, {
    Duration timeout = const Duration(seconds: 15),
  }) async {
    final deadline = DateTime.now().add(timeout);
    while (!condition()) {
      if (DateTime.now().isAfter(deadline)) {
        fail('Timed out after $timeout waiting for condition');
      }
      await tester.pump(const Duration(milliseconds: 200));
    }
  }

  /// True if any visible `Text` widget contains [text] as a substring.
  bool textVisible(String text) {
    return find
        .byWidgetPredicate(
          (w) => w is Text && w.data != null && w.data!.contains(text),
        )
        .evaluate()
        .isNotEmpty;
  }

  Future<void> dispose() async {
    FlutterError.onError = _previousOnError;
    await mock.close();
  }
}
```

- [ ] **Step 2: Verify it compiles**

```bash
export PATH="$HOME/Documents/flutter/bin:$PATH"
cd /home/armen/StudioProjects/codeview
flutter analyze
```

Expected: 0 issues.

- [ ] **Step 3: Commit**

```bash
cd /home/armen/StudioProjects/codeview
git add integration_test/suite/harness.dart
git -c user.name=armen -c user.email=armen@local commit -m "feat: add DeviceHarness for on-device integration tests"
```

---

### Task 3: Step helpers (server UI + webview assertions)

**Files:**
- Create: `integration_test/suite/steps/server_steps.dart`
- Create: `integration_test/suite/steps/webview_steps.dart`

**Interfaces:**
- Consumes: `DeviceHarness` (Task 2); `MockWebServer` (Task 1). UI facts it drives (do not re-verify, they are the committed app): empty state button `Add server`; form sheet titles `Add server`/`Edit server`, two `TextFormField`s (index 0 = Name, 1 = URL), buttons `Cancel`/`Save`; hamburger `Icons.menu`; drawer header `Servers`; drawer rows are `ListTile`s whose title `Text` is the server name, with `Icons.edit_outlined` / `Icons.delete_outline` trailing; delete dialog `Delete server?` with `Delete` confirm; empty state text `No servers yet`.
- Produces:
  - `Future<void> addServer(DeviceHarness h, {required String name, required String url})`
  - `Future<void> openDrawer(DeviceHarness h)`
  - `Future<void> selectServer(DeviceHarness h, String name)`
  - `Future<void> editServerUrl(DeviceHarness h, String name, String newUrl)`
  - `Future<void> deleteServer(DeviceHarness h, String name)`
  - `Future<void> expectEmptyState(DeviceHarness h)`
  - `Future<void> waitForServerHit(DeviceHarness h, MockWebServer mock, String path, {int minCount = 1, Duration timeout = const Duration(seconds: 30)})`
  - `void expectNoErrorOverlay(WidgetTester tester)`

- [ ] **Step 1: Implement server_steps.dart**

Create `integration_test/suite/steps/server_steps.dart`:

```dart
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../harness.dart';

/// Drives the app's real server-management UI on device.

Future<void> addServer(
  DeviceHarness h, {
  required String name,
  required String url,
}) async {
  await h.pumpUntil(() => h.textVisible('Add server'));
  await h.tester.tap(find.text('Add server'));
  await h.tester.pump(const Duration(milliseconds: 300));
  await h.pumpUntil(
    () => find.byType(TextFormField).evaluate().length == 2,
  );

  await h.tester.enterText(find.byType(TextFormField).at(0), name);
  await h.tester.pump(const Duration(milliseconds: 100));
  await h.tester.enterText(find.byType(TextFormField).at(1), url);
  await h.tester.pump(const Duration(milliseconds: 100));

  await h.tester.tap(find.text('Save'));
  // Sheet is dismissed when its Save button is gone.
  await h.pumpUntil(
    () => find.text('Save').evaluate().isEmpty,
  );
}

Future<void> openDrawer(DeviceHarness h) async {
  await h.pumpUntil(() => find.byIcon(Icons.menu).evaluate().isNotEmpty);
  await h.tester.tap(find.byIcon(Icons.menu));
  await h.tester.pump(const Duration(milliseconds: 400));
  await h.pumpUntil(() => h.textVisible('Servers'));
}

Future<void> selectServer(DeviceHarness h, String name) async {
  await openDrawer(h);
  await h.pumpUntil(() => h.textVisible(name));
  await h.tester.tap(find.text(name).first);
  await h.tester.pump(const Duration(milliseconds: 400));
  await h.pumpUntil(() => !h.textVisible('Servers'));
}

Future<void> editServerUrl(
  DeviceHarness h,
  String name,
  String newUrl,
) async {
  await openDrawer(h);
  await h.pumpUntil(() => h.textVisible(name));
  final row = find.ancestor(
    of: find.text(name),
    matching: find.byType(ListTile),
  );
  await h.tester.tap(
    find.descendant(of: row, matching: find.byIcon(Icons.edit_outlined)),
  );
  await h.tester.pump(const Duration(milliseconds: 300));
  await h.pumpUntil(
    () => find.byType(TextFormField).evaluate().length == 2,
  );

  // enterText replaces the whole field value (no need to clear first).
  await h.tester.enterText(find.byType(TextFormField).at(1), newUrl);
  await h.tester.pump(const Duration(milliseconds: 100));

  await h.tester.tap(find.text('Save'));
  await h.pumpUntil(() => find.text('Save').evaluate().isEmpty);
}

Future<void> deleteServer(DeviceHarness h, String name) async {
  await openDrawer(h);
  await h.pumpUntil(() => h.textVisible(name));
  final row = find.ancestor(
    of: find.text(name),
    matching: find.byType(ListTile),
  );
  await h.tester.tap(
    find.descendant(of: row, matching: find.byIcon(Icons.delete_outline)),
  );
  await h.tester.pump(const Duration(milliseconds: 300));
  await h.pumpUntil(() => h.textVisible('Delete server?'));
  await h.tester.tap(find.text('Delete'));
  await h.pumpUntil(() => !h.textVisible('Delete server?'));
}

Future<void> expectEmptyState(DeviceHarness h) async {
  await h.pumpUntil(() => h.textVisible('No servers yet'));
}
```

- [ ] **Step 2: Implement webview_steps.dart**

Create `integration_test/suite/steps/webview_steps.dart`:

```dart
import 'package:flutter_test/flutter_test.dart';

import '../harness.dart';
import '../mock_web_server.dart';

/// Waits until the webview navigated to [path] (proven by the mock's
/// request log — the test process IS the server process). Use [minCount]
/// > 1 to prove a RE-navigation (e.g. after a server switch or URL edit),
/// since presence alone can't distinguish first load from reload.
Future<void> waitForServerHit(
  DeviceHarness h,
  MockWebServer mock,
  String path, {
  int minCount = 1,
  Duration timeout = const Duration(seconds: 30),
}) async {
  await h.pumpUntil(
    () => mock.requestCount('GET', path) >= minCount,
    timeout: timeout,
  );
}

/// The app's webview error overlay must not be visible.
void expectNoErrorOverlay(WidgetTester tester) {
  expect(find.text('Failed to load page'), findsNothing);
}
```

- [ ] **Step 3: Verify it compiles**

```bash
export PATH="$HOME/Documents/flutter/bin:$PATH"
cd /home/armen/StudioProjects/codeview
flutter analyze
```

Expected: 0 issues.

- [ ] **Step 4: Commit**

```bash
cd /home/armen/StudioProjects/codeview
git add integration_test/suite/steps/
git -c user.name=armen -c user.email=armen@local commit -m "feat: add server and webview step helpers"
```

---

### Task 4: Test files + all_tests entry

**Files:**
- Create: `integration_test/suite/smoke_test.dart`
- Create: `integration_test/suite/server_flow_test.dart`
- Create: `integration_test/suite/server_edit_delete_test.dart`
- Create: `integration_test/suite/all_tests.dart`

**Interfaces:**
- Consumes: `DeviceHarness` (Task 2), all steps (Task 3), `MockWebServer` (Task 1).
- Produces: three runnable `main()`s (each calls `IntegrationTestWidgetsFlutterBinding.ensureInitialized()` first) + `all_tests.dart` that calls them in sequence.

- [ ] **Step 1: Implement smoke_test.dart**

Create `integration_test/suite/smoke_test.dart`:

```dart
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'harness.dart';
import 'steps/server_steps.dart';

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

      await openDrawer(h);
      expect(h.textVisible('Servers'), isTrue);

      // Close the drawer by tapping the scrim (left edge, outside the
      // drawer panel).
      await h.tester.tapAt(const Offset(10, 300));
      await h.pumpUntil(() => !h.textVisible('Servers'));

      expect(h.errors, isEmpty);
    },
  );
}
```

- [ ] **Step 2: Implement server_flow_test.dart**

Create `integration_test/suite/server_flow_test.dart`:

```dart
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'harness.dart';
import 'steps/server_steps.dart';
import 'steps/webview_steps.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'add two mock servers, webview loads each page, drawer switches',
    timeout: const Timeout(Duration(minutes: 5)),
    (tester) async {
      final h = await DeviceHarness.boot(tester);
      addTearDown(h.dispose);

      final pageA = h.mock.baseUrl.resolve('/page').toString();
      final pageB = h.mock.baseUrl.resolve('/page2').toString();

      await addServer(h, name: 'Mock A', url: pageA);
      await waitForServerHit(h, h.mock, '/page');
      expectNoErrorOverlay(tester);

      // Adding a second server makes it active; its page must load.
      await addServer(h, name: 'Mock B', url: pageB);
      await waitForServerHit(h, h.mock, '/page2');
      expectNoErrorOverlay(tester);

      // Switching back to A must reload A's page (count 2 = re-navigation).
      await selectServer(h, 'Mock A');
      await waitForServerHit(h, h.mock, '/page', minCount: 2);
      expectNoErrorOverlay(tester);

      await selectServer(h, 'Mock B');
      await waitForServerHit(h, h.mock, '/page2', minCount: 2);
      expectNoErrorOverlay(tester);

      expect(h.errors, isEmpty);
    },
  );
}
```

- [ ] **Step 3: Implement server_edit_delete_test.dart**

Create `integration_test/suite/server_edit_delete_test.dart`:

```dart
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'harness.dart';
import 'steps/server_steps.dart';
import 'steps/webview_steps.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'edit server URL reloads webview; delete returns to empty state',
    timeout: const Timeout(Duration(minutes: 5)),
    (tester) async {
      final h = await DeviceHarness.boot(tester);
      addTearDown(h.dispose);

      final pageA = h.mock.baseUrl.resolve('/page').toString();
      final pageB = h.mock.baseUrl.resolve('/page2').toString();

      await addServer(h, name: 'Mock A', url: pageA);
      await waitForServerHit(h, h.mock, '/page');
      expectNoErrorOverlay(tester);

      // Edit the URL to page2 — the live webview must re-navigate there.
      await editServerUrl(h, 'Mock A', pageB);
      await waitForServerHit(h, h.mock, '/page2');
      expectNoErrorOverlay(tester);

      await deleteServer(h, 'Mock A');
      await expectEmptyState(h);
      expect(h.errors, isEmpty);
    },
  );
}
```

- [ ] **Step 4: Implement all_tests.dart**

Create `integration_test/suite/all_tests.dart`:

```dart
// Single entry point for the on-device suite — one APK build for all
// tests. Run via: flutter test integration_test/suite/all_tests.dart -d <id>
//
// setup_real_servers_test.dart is deliberately NOT included: it writes
// the user's real servers into device prefs and must run standalone via
// tool/setup_device.sh (suite tests boot with cleared prefs anyway).
import 'server_edit_delete_test.dart' as edit_delete;
import 'server_flow_test.dart' as flow;
import 'smoke_test.dart' as smoke;

void main() {
  smoke.main();
  flow.main();
  edit_delete.main();
}
```

- [ ] **Step 5: Verify everything compiles**

```bash
export PATH="$HOME/Documents/flutter/bin:$PATH"
cd /home/armen/StudioProjects/codeview
flutter analyze
```

Expected: 0 issues.

- [ ] **Step 6: Commit**

```bash
cd /home/armen/StudioProjects/codeview
git add integration_test/suite/smoke_test.dart integration_test/suite/server_flow_test.dart integration_test/suite/server_edit_delete_test.dart integration_test/suite/all_tests.dart
git -c user.name=armen -c user.email=armen@local commit -m "feat: add on-device integration tests and suite entry"
```

---

### Task 5: Real-server setup test

**Files:**
- Create: `integration_test/suite/setup_real_servers_test.dart`

**Interfaces:**
- Consumes: `ServerStore` (`load()`/`save(List<Server>)`), `Server.create({name, url})` from `lib/`.
- Produces: a `main()` that writes **Kimi Real** `http://192.168.5.137:58627` and **OpenCode Real** `http://192.168.5.137:4096` into the REAL device prefs idempotently, without pumping the app.

- [ ] **Step 1: Implement the test**

Create `integration_test/suite/setup_real_servers_test.dart`:

```dart
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'package:codeview/data/server_store.dart';
import 'package:codeview/models/server.dart';

/// Writes the real kimi/opencode servers into the device prefs WITHOUT
/// pumping the app — pumping starts live webviews that outlive the test
/// and corrupt the run. Idempotent: existing servers with the same name
/// are kept, not duplicated.
///
/// Run standalone: tool/setup_device.sh (or flutter test ... -d <id>).
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  test('setup real servers on device', () async {
    final store = ServerStore();
    final existing = await store.load();
    final names = {for (final s in existing) s.name};

    final kimi = Server.create(
      name: 'Kimi Real',
      url: 'http://192.168.5.137:58627',
    );
    final opencode = Server.create(
      name: 'OpenCode Real',
      url: 'http://192.168.5.137:4096',
    );

    final toAdd = [
      if (!names.contains(kimi.name)) kimi,
      if (!names.contains(opencode.name)) opencode,
    ];
    await store.save([...existing, ...toAdd]);

    final after = await store.load();
    debugPrint('Servers on device: '
        '${after.map((s) => '${s.name} -> ${s.url}').toList()}');
  });
}
```

- [ ] **Step 2: Verify it compiles**

```bash
export PATH="$HOME/Documents/flutter/bin:$PATH"
cd /home/armen/StudioProjects/codeview
flutter analyze
```

Expected: 0 issues.

- [ ] **Step 3: Commit**

```bash
cd /home/armen/StudioProjects/codeview
git add integration_test/suite/setup_real_servers_test.dart
git -c user.name=armen -c user.email=armen@local commit -m "feat: add real-server setup helper test"
```

---

### Task 6: Runner scripts + AGENTS.md

**Files:**
- Create: `tool/run_device_suite.sh`
- Create: `tool/install_clean.sh`
- Create: `tool/setup_device.sh`
- Modify: `AGENTS.md` (add Integration Tests section)

**Interfaces:**
- Consumes: the suite from Tasks 4–5; package id `com.codeview.codeview`.
- Produces: three executable scripts defaulting to device `20d3e710`.

- [ ] **Step 1: Implement install_clean.sh**

Create `tool/install_clean.sh`:

```bash
#!/usr/bin/env bash
# Builds a clean debug APK and reinstalls it on the device, preserving app
# data. MUST run after every `flutter test -d` run: the test-instrumented
# APK shows a black screen from the launcher (its entry point is the test
# harness). Without this, the phone holds an un-launchable app.
set -euo pipefail
cd "$(dirname "$0")/.."
DEVICE_ID="${1:-20d3e710}"
export PATH="$HOME/Documents/flutter/bin:$PATH"

flutter build apk --debug
adb -s "$DEVICE_ID" install -r build/app/outputs/flutter-apk/app-debug.apk
adb -s "$DEVICE_ID" shell am force-stop com.codeview.codeview
echo "Clean app installed on $DEVICE_ID"
```

- [ ] **Step 2: Implement run_device_suite.sh**

Create `tool/run_device_suite.sh`:

```bash
#!/usr/bin/env bash
# Runs the full on-device integration suite (one APK build), then leaves a
# launchable app on the device.
set -euo pipefail
cd "$(dirname "$0")/.."
DEVICE_ID="${1:-20d3e710}"
export PATH="$HOME/Documents/flutter/bin:$PATH"

flutter test integration_test/suite/all_tests.dart -d "$DEVICE_ID" --no-uninstall
"$PWD/tool/install_clean.sh" "$DEVICE_ID"
```

- [ ] **Step 3: Implement setup_device.sh**

Create `tool/setup_device.sh`:

```bash
#!/usr/bin/env bash
# Writes the real kimi/opencode servers into the device prefs (for manual
# testing), then leaves a launchable app on the device.
set -euo pipefail
cd "$(dirname "$0")/.."
DEVICE_ID="${1:-20d3e710}"
export PATH="$HOME/Documents/flutter/bin:$PATH"

flutter test integration_test/suite/setup_real_servers_test.dart -d "$DEVICE_ID" --no-uninstall
"$PWD/tool/install_clean.sh" "$DEVICE_ID"
```

- [ ] **Step 4: Make scripts executable and syntax-check them**

```bash
cd /home/armen/StudioProjects/codeview
chmod +x tool/*.sh
bash -n tool/run_device_suite.sh && bash -n tool/install_clean.sh && bash -n tool/setup_device.sh && echo "syntax OK"
```

Expected: `syntax OK`.

- [ ] **Step 5: Update AGENTS.md**

Add a section after the Commands block (keep existing content, append):

```markdown
## Integration tests (on-device)

Suite: `integration_test/suite/` — real app pumped on a real device with an
in-process shelf mock server (`MockWebServer` on 127.0.0.1; the webview
loads its pages, the request log proves navigation). Harness: `harness.dart`
(`DeviceHarness.boot` clears device prefs, captures FlutterErrors — assert
`h.errors` empty at test end). Never `pumpAndSettle` on device — use
`h.pumpUntil`.

Run (device id defaults to 20d3e710):

```bash
export PATH="$HOME/Documents/flutter/bin:$PATH"
tool/run_device_suite.sh [device_id]   # all tests + clean APK reinstall
tool/setup_device.sh [device_id]       # write real kimi/opencode servers into prefs + clean reinstall
tool/install_clean.sh [device_id]      # just reinstall a launchable debug APK
```

> The instrumented-APK trap: `flutter test -d` installs a test-instrumented
> APK whose launcher shows a black screen. Every script ends with
> `install_clean.sh`; run it manually after any bare `flutter test -d`.

`setup_real_servers_test.dart` is standalone (not in `all_tests.dart`) —
it writes the real servers (Kimi Real :58627, OpenCode Real :4096) into
the device prefs without pumping the app (live webviews corrupt runs).
```

- [ ] **Step 6: Verify analyze still clean (markdown ignored, but run the gates)**

```bash
export PATH="$HOME/Documents/flutter/bin:$PATH"
cd /home/armen/StudioProjects/codeview
flutter analyze
dart format --output=none --set-exit-if-changed lib test integration_test
```

Expected: analyze 0 issues; format clean.

- [ ] **Step 7: Commit**

```bash
cd /home/armen/StudioProjects/codeview
git add tool/ AGENTS.md
git -c user.name=armen -c user.email=armen@local commit -m "feat: add device runner scripts and AGENTS.md docs"
```

---

### Task 7: Final gates + device run

**Files:**
- None (verification only).

- [ ] **Step 1: Run all local gates**

```bash
export PATH="$HOME/Documents/flutter/bin:$PATH"
cd /home/armen/StudioProjects/codeview
dart format --output=none --set-exit-if-changed lib test integration_test
flutter analyze
flutter test
```

Expected: format clean, analyze 0 issues, all unit tests pass (16).

- [ ] **Step 2: Check for a connected device**

```bash
export PATH="$HOME/Documents/flutter/bin:$PATH"
cd /home/armen/StudioProjects/codeview
flutter devices
```

- If an Android device is listed: run `tool/run_device_suite.sh <id>` and
  iterate on any failures (webview timing is the expected risk area;
  adjust the wait timeouts in `webview_steps.dart` if needed).
- If none (expected at plan time): report that the on-device run is
  pending and give the exact commands:
  - `tool/run_device_suite.sh` — full suite
  - `tool/setup_device.sh` — write real servers for manual testing

- [ ] **Step 3: Commit any test adjustments made in Step 2**

(Only if Step 2 found issues that required changes; otherwise skip.)

---

## Self-Review Notes (run at plan end, before handoff)

- [ ] Spec coverage: deps + mock → Task 1; harness → Task 2; steps → Task 3; smoke/flow/edit-delete/all_tests → Task 4; setup_real_servers → Task 5; scripts + AGENTS.md → Task 6; gates → Task 7. Spec's "no app modification" constraint → no `lib/` file appears in any task.
- [ ] No placeholders: every step contains final code or exact commands.
- [ ] Type consistency: `MockWebServer.start()/baseUrl/requests/requestCount/hasRequest/close`, `DeviceHarness.boot/pumpUntil/textVisible/errors/mock/dispose`, and all step function names are referenced identically across tasks.
