import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'package:codeview/data/settings_store.dart';
import 'package:codeview/goproxy/goproxy_connect.dart';
import 'package:codeview/goproxy/ui/goproxy_screen.dart';
import 'package:codeview/models/server.dart';

import 'harness.dart';
import 'steps/server_steps.dart';

/// On-device, standalone (not in `all_tests.dart`): codeview against a real
/// GoProxy — a TEST one, with accounts, requests and a PC "Laptop" whose DSH
/// answers only on the PC itself. Never the GoProxy in use: the test pins a
/// model, changes the order and opens DSH.
///
///   CODEVIEW_APP_ID_SUFFIX=.test flutter test \
///     integration_test/suite/goproxy_live_test.dart -d DEVICE \
///     --dart-define=GP_TEST_ADDRESS=http://127.0.0.1:PORT \
///     --dart-define=GP_TEST_PASSWORD=…
const _address = String.fromEnvironment('GP_TEST_ADDRESS');
const _password = String.fromEnvironment('GP_TEST_PASSWORD');

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'the GoProxy screens against a real GoProxy',
    skip: _address.isEmpty,
    timeout: const Timeout(Duration(minutes: 6)),
    (tester) async {
      // Booting clears the app's settings: only ever in the test copy.
      final app = File('/proc/self/cmdline').readAsStringSync();
      if (!app.startsWith('com.codeview.codeview.test')) {
        fail('Run it with CODEVIEW_APP_ID_SUFFIX=.test');
      }
      final h = await DeviceHarness.boot(
        tester,
        seedServers: (mock) => [
          Server.create(name: 'Mock', url: mock.toString()),
        ],
        seedSettings: () async {
          final result = await connectGoProxy(
            address: _address,
            username: 'admin',
            password: _password,
            deviceName: 'codeview device test',
          );
          await SettingsStore().setGoProxy(result.connection);
        },
      );
      addTearDown(h.dispose);

      /// Holds the page for a screenshot taken from the computer.
      Future<void> shot(String name) async {
        for (var i = 0; i < 4; i++) {
          await tester.pump(const Duration(milliseconds: 150));
        }
        debugPrint('SHOT $name');
        final end = DateTime.now().add(const Duration(seconds: 2));
        while (DateTime.now().isBefore(end)) {
          await tester.pump(const Duration(milliseconds: 100));
        }
      }

      /// Waits until [found]; a picture of the page when it does not come.
      Future<void> until(bool Function() found) async {
        try {
          await h.pumpUntil(found);
        } catch (_) {
          await shot('failed');
          rethrow;
        }
      }

      Future<void> see(String text) =>
          until(() => find.textContaining(text).evaluate().isNotEmpty);

      Future<void> tap(Finder f) async {
        await until(() => f.evaluate().isNotEmpty);
        await tester.ensureVisible(f.first);
        await tester.pump(const Duration(milliseconds: 300));
        await tester.tap(f.first);
        await tester.pump(const Duration(milliseconds: 600));
      }

      /// Scrolls the lazily built page until [f] is there.
      Future<void> scrollTo(Finder f) async {
        final size = tester.view.physicalSize / tester.view.devicePixelRatio;
        for (var i = 0; i < 40 && f.evaluate().isEmpty; i++) {
          await tester.dragFrom(
            size.center(Offset.zero),
            const Offset(0, -300),
          );
          await tester.pump(const Duration(milliseconds: 250));
        }
        await until(() => f.evaluate().isNotEmpty);
        await tester.ensureVisible(f.first);
        await tester.pump(const Duration(milliseconds: 300));
      }

      Finder key(String k) => find.byKey(Key(k));
      Future<void> back() async {
        await tester.pageBack();
        await tester.pump(const Duration(milliseconds: 600));
      }

      await openDrawer(h);
      await shot('drawer');
      await tap(key('goproxy-drawer-row'));

      // Overview: the open request of the PC's DSH, the windows.
      await see('Healthy');
      await shot('overview');
      await scrollTo(find.textContaining('Now ·'));
      await shot('overview-now');

      await tap(find.text('Stats'));
      await see('Activity');
      await shot('stats');
      for (final fold in ['totals', 'providers', 'models']) {
        await scrollTo(key('goproxy-fold-$fold'));
        await tap(key('goproxy-fold-$fold'));
      }
      await shot('stats-open');

      await tap(find.text('More'));
      await tap(key('goproxy-more-models'));
      await see('GLM');
      await shot('models');
      await tester.enterText(key('goproxy-models-search'), 'glm');
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pump(const Duration(milliseconds: 500));
      await tap(find.byIcon(Icons.star_border_rounded));
      await h.pumpUntil(
        () => find.byIcon(Icons.star_rounded).evaluate().isNotEmpty,
      );
      await tap(find.text('GLM-5.3'));
      await see('Base URL');
      await shot('model');
      await tap(find.text('Every account in order, and why'));
      await see('because');
      await shot('routing');
      await scrollTo(key('goproxy-order-exact'));
      await tap(key('goproxy-order-exact'));
      await shot('routing-order');
      await scrollTo(key('goproxy-add-rule'));
      await tap(key('goproxy-add-rule'));
      await tap(key('goproxy-rule-model'));
      await shot('model-picker');
      await tap(find.text('All other models'));
      await tap(key('goproxy-rule-pick-acc_2'));
      await shot('rule');
      await tap(key('goproxy-rule-save'));
      await until(() => key('goproxy-rule-save').evaluate().isEmpty);
      await scrollTo(find.text('All other models'));
      await shot('rule-saved');
      await scrollTo(key('goproxy-quota-wait'));
      await shot('routing-limits');
      await back();
      await back();
      await back();

      // The PC: DSH works, so a restart asks; then DSH through GoProxy.
      await tap(find.text('PCs'));
      await see('Laptop');
      await shot('pcs');
      await tap(find.text('Laptop'));
      await see('Address');

      // A terminal goes on when its connection breaks and when it is left.
      Future<void> type(String text) async {
        await Clipboard.setData(ClipboardData(text: text));
        await tap(find.text('Paste'));
      }

      await tap(key('goproxy-pc-terminal'));
      await until(() => key('goproxy-admin-password').evaluate().isNotEmpty);
      await tester.enterText(key('goproxy-admin-password'), _password);
      await tester.pump(const Duration(milliseconds: 300));
      await tap(key('goproxy-admin-password-ok'));
      await see('Connected to alice');
      await type('KEPT=same-shell\n');
      await shot('terminal');
      debugPrint('CUT the connections'); // done on the computer
      await see('Connecting again');
      await see('Connected to alice');
      await type('echo 1 \$KEPT\n');
      await shot('terminal-again');
      await back();
      await see('Back to terminal');
      await shot('pc-terminal');
      await tap(key('goproxy-pc-terminal'));
      await see('Connected to alice');
      await type('echo 2 \$KEPT\n');
      await shot('terminal-back');
      await tap(key('terminal-end'));
      await tap(key('gp-confirm-ok'));
      await until(() => find.text('Terminal').evaluate().isNotEmpty);
      await scrollTo(key('goproxy-pc-dsh-restart'));
      await shot('pc-dsh');
      await tap(key('goproxy-pc-dsh-restart'));
      await see('is working');
      await shot('pc-ask');
      await tap(key('goproxy-busy-cancel'));
      await tap(key('goproxy-pc-dsh-open'));
      await h.pumpUntil(
        () => find.byType(GoProxyScreen).evaluate().isEmpty,
        timeout: const Duration(seconds: 40),
      );
      // Its load is checked by the test GoProxy's fake DSH.
      final end = DateTime.now().add(const Duration(seconds: 6));
      while (DateTime.now().isBefore(end)) {
        await tester.pump(const Duration(milliseconds: 200));
      }
      expect(find.textContaining('Signing in'), findsNothing);
      await shot('dsh');
      await openDrawer(h);
      await shot('drawer-dsh');
      expect(h.errors, isEmpty);
    },
  );
}
