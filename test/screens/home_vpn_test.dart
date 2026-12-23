import 'package:axevpn_flutter/openvpn_flutter.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:codeview/data/server_store.dart';
import 'package:codeview/data/settings_store.dart';
import 'package:codeview/models/server.dart';
import 'package:codeview/screens/home_screen.dart';
import 'package:codeview/vpn/vpn_controller.dart';
import 'package:codeview/vpn/vpn_notification.dart';

import '../support/fake_vpn_engine.dart';
import '../support/still_screen.dart';

/// The VPN as the home screen drives it: dialing, dialing again, giving
/// the reason of a failure, and following Settings.
void main() {
  Future<(SettingsStore, VpnController)> home(
    WidgetTester tester, {
    bool vpnOn = true,
    String config = 'client\nremote 1.2.3.4',
    VPNStage stageAtStart = VPNStage.disconnected,
  }) async {
    stillScreen(tester);
    SharedPreferences.setMockInitialValues({});
    final store = ServerStore();
    final settings = SettingsStore();
    await store.save([Server(id: 'a', name: 'OpenCode', url: 'http://a:1')]);
    await settings.setVpnConfig(config);
    await settings.setVpnEnabled(vpnOn);
    final vpn = VpnController(vpn: FakeVpnEngine(stageAtStart: stageAtStart));
    await tester.pumpWidget(
      MaterialApp(
        home: HomeScreen(
          store: store,
          settingsStore: settings,
          webViewBuilder: (server, _) =>
              Container(key: ValueKey('webview-${server.id}')),
          vpnController: vpn,
          serverProbe: (_) async => true,
          restartApp: () async {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    return (settings, vpn);
  }

  final page = find.byKey(const ValueKey('webview-a'));

  /// Ends the test without pending timers.
  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(minutes: 3));
  }

  testWidgets('a slow connect is left alone by the re-dial timer', (
    tester,
  ) async {
    final (_, vpn) = await home(tester);
    expect(vpn.fake.connects, 1);

    // Late news of an earlier session, then 40 s of dialing.
    vpn.engineEnds();
    await tester.pump(const Duration(milliseconds: 200));
    vpn.engineDials();
    await tester.pump(const Duration(seconds: 40));
    expect(vpn.fake.calls, ['connect']);
    expect(vpn.state, VpnConnectionState.connecting);
    await close(tester);
  });

  testWidgets('a connect that starts by itself cancels the planned one', (
    tester,
  ) async {
    final (_, vpn) = await home(tester);
    vpn.engineConnected();
    await tester.pump(const Duration(seconds: 5));
    vpn.engineEnds();
    await tester.pump(const Duration(milliseconds: 500)); // re-dial at 1 s

    vpn.engineDials(); // the engine is already at it
    await tester.pump(const Duration(seconds: 10));
    expect(vpn.fake.connects, 1);
    await close(tester);
  });

  testWidgets('it does not give up: after the quick tries, one a minute', (
    tester,
  ) async {
    final (_, vpn) = await home(tester);
    Future<void> failAfter(Duration wait) async {
      vpn.engineDials();
      vpn.engineEnds();
      await tester.pump(wait);
    }

    for (final seconds in [1, 2, 5, 15, 30]) {
      await failAfter(Duration(seconds: seconds));
    }
    expect(vpn.fake.connects, 6);

    await failAfter(const Duration(seconds: 59));
    expect(vpn.fake.connects, 6);
    await tester.pump(const Duration(seconds: 1));
    expect(vpn.fake.connects, 7);
    await failAfter(const Duration(seconds: 60));
    expect(vpn.fake.connects, 8);
    await close(tester);
  });

  testWidgets('back in codeview: a dropped VPN is dialed at once', (
    tester,
  ) async {
    final (_, vpn) = await home(tester);
    vpn.engineConnected();
    await tester.pump(const Duration(seconds: 5));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    for (final seconds in [1, 2, 5, 15]) {
      vpn.engineDials();
      vpn.engineEnds();
      await tester.pump(Duration(seconds: seconds));
    }
    vpn.engineDials();
    vpn.engineEnds();
    await tester.pump(const Duration(seconds: 1)); // the next: in 29 s
    final before = vpn.fake.connects;

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump(const Duration(milliseconds: 100));
    expect(vpn.fake.connects, before + 1);
    await close(tester);
  });

  testWidgets('back in codeview: a VPN that is up, dialing or switched off '
      'is left alone', (tester) async {
    Future<void> leaveAndReturn() async {
      for (final state in [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
      await tester.pump(const Duration(milliseconds: 100));
    }

    final (_, vpn) = await home(tester);
    vpn.engineDials();
    await leaveAndReturn();
    expect(vpn.fake.connects, 1);

    vpn.engineConnected();
    await tester.pump(const Duration(seconds: 5));
    await leaveAndReturn();
    expect(vpn.fake.connects, 1);

    vpn.disconnect();
    vpn.engineEnds();
    await leaveAndReturn();
    expect(vpn.fake.connects, 1);
    await close(tester);
  });

  testWidgets('a refused password: no more tries, the pages show, the reason '
      'stays', (tester) async {
    final (_, vpn) = await home(tester);
    vpn.engineRefusesLogin();
    await tester.pump(const Duration(minutes: 5));
    expect(vpn.fake.connects, 1);
    expect(vpn.state, VpnConnectionState.error);
    expect(vpn.error, contains('user name or password'));
    expect(page, findsOneWidget);
    await close(tester);
  });

  testWidgets("Android's permission question is not a timeout; refused, it "
      'is not asked again by itself', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final settings = SettingsStore();
    await settings.setVpnConfig('client\nremote 1.2.3.4');
    final engine = FakeVpnEngine()..connectResult = false;
    final vpn = VpnController(vpn: engine);
    await tester.pumpWidget(
      MaterialApp(
        home: HomeScreen(
          store: ServerStore(),
          settingsStore: settings,
          webViewBuilder: (server, _) => const SizedBox(),
          vpnController: vpn,
          serverProbe: (_) async => true,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(vpn.waitingForPermission, isTrue);
    await tester.pump(const Duration(minutes: 3));
    expect(vpn.state, VpnConnectionState.connecting);

    await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      kVpnNotificationChannel.name,
      kVpnNotificationChannel.codec.encodeMethodCall(
        const MethodCall('permissionDenied'),
      ),
      (_) {},
    );
    await tester.pump(const Duration(minutes: 3));
    expect(vpn.state, VpnConnectionState.error);
    expect(engine.connects, 1);
    await close(tester);
  });

  testWidgets('a tunnel that is up when codeview opens is kept', (
    tester,
  ) async {
    final (_, vpn) = await home(tester, stageAtStart: VPNStage.connected);
    expect(vpn.isConnected, isTrue);
    await tester.pump(const Duration(seconds: 3));
    expect(vpn.fake.calls, isEmpty);
    expect(page, findsOneWidget);
    await close(tester);
  });

  Future<void> openVpnSettings(WidgetTester tester) async {
    await tester.timedDragFrom(
      const Offset(180, 100),
      const Offset(130, 0),
      const Duration(milliseconds: 300),
    );
    // Not pumpAndSettle: a held page shows a spinner without an end.
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.byKey(const Key('settings-button')));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(
      find.descendant(of: find.byType(TabBar), matching: find.text('VPN')),
    );
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(); // the profile is loaded
  }

  testWidgets('Connect in Settings switches the VPN on, Disconnect off', (
    tester,
  ) async {
    final (settings, vpn) = await home(tester, vpnOn: false);
    expect(vpn.fake.connects, 0);
    expect(page, findsOneWidget);

    await openVpnSettings(tester);
    await tester.tap(find.byKey(const Key('vpn-toggle')));
    await tester.pump(const Duration(milliseconds: 100));
    expect(vpn.fake.connects, 1);
    expect(await settings.loadVpnEnabled(), isTrue);
    // The page must not run without the tunnel while it connects.
    expect(
      find.byKey(const ValueKey('webview-a'), skipOffstage: false),
      findsNothing,
    );

    vpn.engineConnected();
    await tester.pump(const Duration(seconds: 3));
    expect(
      find.byKey(const ValueKey('webview-a'), skipOffstage: false),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const Key('vpn-toggle')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(vpn.fake.calls.last, 'disconnect');
    expect(await settings.loadVpnEnabled(), isFalse);
    await close(tester);
  });

  testWidgets('the first profile, imported in Settings: the pages wait for '
      'its tunnel at once', (tester) async {
    final (_, vpn) = await home(tester, config: '');
    final anywhere = find.byKey(
      const ValueKey('webview-a'),
      skipOffstage: false,
    );
    expect(anywhere, findsOneWidget);
    const channel = MethodChannel('codeview/vpn');
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      channel,
      (_) async => {
        'ok': true,
        'name': 'home.ovpn',
        'config': 'client\nremote 192.0.2.1 1194\n',
      },
    );
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    await openVpnSettings(tester);
    await tester.tap(find.byKey(const Key('vpn-import')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(vpn.fake.connects, 1);
    expect(anywhere, findsNothing);
    await close(tester);
  });
}
