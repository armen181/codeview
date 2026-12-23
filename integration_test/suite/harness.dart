import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:codeview/data/server_store.dart';
import 'package:codeview/data/settings_store.dart';
import 'package:codeview/main.dart';
import 'package:codeview/models/server.dart';

import 'mock_web_server.dart';

/// Boots the real app on a real device, isolated from other runs, with an
/// in-process mock web server and FlutterError capture.
class DeviceHarness {
  DeviceHarness._(this.tester, this.mock, this._previousOnError);

  final WidgetTester tester;
  final MockWebServer mock;
  final FlutterExceptionHandler? _previousOnError;

  /// Flutter errors raised while the harness is live. Assert empty at the
  /// end of every test.
  final List<FlutterErrorDetails> errors = [];

  static Future<DeviceHarness> boot(
    WidgetTester tester, {
    bool clearPrefs = true,

    /// Optional servers to pre-write into prefs before the app pumps —
    /// the app boots with them already active (used by the auth test to
    /// point the webview at a server carrying stored credentials).
    /// The callback receives the mock's base URL so routes can be built
    /// before the app starts.
    List<Server> Function(Uri mockBaseUrl)? seedServers,

    /// Enables the mock's Basic-auth `/authpage` route (see
    /// [MockWebServer.start]).
    String? authPassword,

    /// Fixed username the mock's `/authpage` route expects ('vscode' for
    /// VS Code servers, 'opencode' otherwise).
    String authUsername = 'opencode',

    /// Optional prefs seed (called after the clear, before the app pumps)
    /// — e.g. enabling voice input so the PTT button is visible at boot.
    Future<void> Function()? seedSettings,
  }) async {
    IntegrationTestWidgetsFlutterBinding.ensureInitialized();
    // The tests clear and fill the app's settings: never in the app in use.
    final app = File('/proc/self/cmdline').readAsStringSync();
    if (!app.startsWith('com.codeview.codeview.test')) {
      fail('Device tests run only in the copy: tool/device_test.sh');
    }
    if (clearPrefs) {
      final prefs = await SharedPreferences.getInstance();
      await prefs.clear();
      // The hint about the swipes would cover the page the tests tap.
      await const SettingsStore().setGestureHintSeen();
    }
    await seedSettings?.call();
    final mock = await MockWebServer.start(
      authPassword: authPassword,
      authUsername: authUsername,
    );
    final store = ServerStore();
    if (seedServers != null) {
      await store.save(seedServers(mock.baseUrl));
    }
    final previousOnError = FlutterError.onError;
    final harness = DeviceHarness._(tester, mock, previousOnError);
    // Capture errors for the suite's end-of-test assertion, but MUST also
    // forward to the binding's handler: it records _pendingExceptionDetails,
    // which the test framework needs to report the error properly. Without
    // the forward, an uncaught error in the test zone trips
    // binding.dart's `_pendingExceptionDetails != null` assert and the real
    // error is replaced by a cascade (observed on device: test 3 of the
    // suite ended as "did not complete").
    FlutterError.onError = (details) {
      harness.errors.add(details);
      previousOnError?.call(details);
    };

    await tester.pumpWidget(CodeviewApp(store: store));
    // Wait out the app's initial load (spinner). The home screen is loaded
    // once the empty state shows OR the webview swipe detector exists
    // (there is no hamburger button anymore).
    await harness.pumpUntil(
      () =>
          harness.textVisible('No servers yet') ||
          find.byKey(const Key('drawer-swipe-detector')).evaluate().isNotEmpty,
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
