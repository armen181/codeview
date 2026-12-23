import 'package:axevpn_flutter/openvpn_flutter.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:codeview/data/settings_store.dart';
import 'package:codeview/screens/vpn_settings_section.dart';
import 'package:codeview/vpn/vpn_controller.dart';

import '../support/fake_vpn_engine.dart';

const _pickChannel = MethodChannel('codeview/vpn');

/// Settings > VPN: the profile, its login, and the switch.
void main() {
  late SettingsStore store;
  late VpnController vpn;
  late List<bool> switched;

  Future<void> show(
    WidgetTester tester, {
    String config = '',
    String user = '',
    String password = '',
  }) async {
    SharedPreferences.setMockInitialValues({});
    store = SettingsStore();
    await store.setVpnConfig(config);
    await store.setVpnName(config.isEmpty ? '' : 'home');
    await store.setVpnUsername(user);
    await store.setVpnPassword(password);
    vpn = VpnController(vpn: FakeVpnEngine());
    switched = [];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: VpnSettingsSection(
              vpn: vpn,
              store: store,
              onSwitch: switched.add,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  void picks(WidgetTester tester, Map<String, Object?> answer) {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      _pickChannel,
      (call) async => answer,
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        _pickChannel,
        null,
      ),
    );
  }

  Future<void> import(WidgetTester tester) async {
    await tester.tap(find.byKey(const Key('vpn-import')));
    await tester.pumpAndSettle();
  }

  testWidgets('without a profile it says what to do, and offers no switch', (
    tester,
  ) async {
    await show(tester);
    expect(find.textContaining('Import'), findsWidgets);
    expect(find.byKey(const Key('vpn-toggle')), findsNothing);
    expect(find.byKey(const Key('vpn-username-field')), findsNothing);
  });

  testWidgets('an imported profile is saved, named and connected', (
    tester,
  ) async {
    await show(tester);
    picks(tester, {
      'ok': true,
      'name': 'home-router.ovpn',
      'config': 'client\nremote vpn.example.net 1194\n',
    });
    await import(tester);
    expect(await store.loadVpnConfig(), contains('vpn.example.net'));
    expect(await store.loadVpnName(), 'home-router');
    expect(switched, [true]);
    expect(find.textContaining('vpn.example.net:1194'), findsOneWidget);
  });

  testWidgets('a file that is no profile does not replace the working one', (
    tester,
  ) async {
    await show(tester, config: 'client\nremote vpn.example.net\n');
    picks(tester, {'ok': true, 'name': 'notes.txt', 'config': 'shopping list'});
    await import(tester);
    expect(await store.loadVpnConfig(), contains('vpn.example.net'));
    expect(switched, isEmpty);
    expect(find.textContaining('not an OpenVPN profile'), findsOneWidget);
  });

  testWidgets('an unreadable file is not called cancelled; cancel is silent', (
    tester,
  ) async {
    await show(tester);
    picks(tester, {'ok': false, 'error': 'unreadable'});
    await import(tester);
    expect(find.textContaining('could not be read'), findsOneWidget);
    await tester.pump(const Duration(seconds: 10));
    await tester.pumpAndSettle();
    picks(tester, {'ok': false});
    await import(tester);
    expect(find.byType(SnackBar), findsNothing);
  });

  testWidgets("another VPN's login is not sent to a new server", (
    tester,
  ) async {
    await show(
      tester,
      config: 'remote old.example.net\nauth-user-pass\n',
      user: 'alice',
      password: 'sk-test-pass',
    );
    picks(tester, {
      'ok': true,
      'name': 'new.ovpn',
      'config': 'remote new.example.net\nauth-user-pass\n',
    });
    await import(tester);
    expect(await store.loadVpnUsername(), '');
    expect(await store.loadVpnPassword(), '');
    // It needs a login first: asked for, not dialed without one.
    expect(switched, isEmpty);
    expect(find.textContaining('user name and password'), findsWidgets);
  });

  testWidgets('a new profile for the same server keeps the login', (
    tester,
  ) async {
    await show(
      tester,
      config: 'remote old.example.net 1194\nauth-user-pass\n',
      user: 'alice',
      password: 'sk-test-pass',
    );
    picks(tester, {
      'ok': true,
      'name': 'renewed.ovpn',
      'config': 'remote old.example.net 443\nauth-user-pass\n',
    });
    await import(tester);
    expect(await store.loadVpnUsername(), 'alice');
    expect(switched, [true]);
  });

  testWidgets('removing the profile asks first', (tester) async {
    await show(tester, config: 'remote a.example\n', user: 'alice');
    final remove = find.byKey(const Key('vpn-remove-profile'));
    await tester.ensureVisible(remove);
    await tester.tap(remove);
    await tester.pumpAndSettle();
    expect(await store.loadVpnConfig(), isNotEmpty);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(await store.loadVpnConfig(), isNotEmpty);
    expect(switched, isEmpty);

    await tester.tap(remove);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Remove'));
    await tester.pumpAndSettle();
    expect(await store.loadVpnConfig(), isEmpty);
    expect(await store.loadVpnUsername(), isEmpty);
    expect(switched, [false]);
  });

  testWidgets('the button follows the state: connect, stop, disconnect', (
    tester,
  ) async {
    await show(tester, config: 'remote a.example\n');
    final toggle = find.byKey(const Key('vpn-toggle'));
    Finder label(String text) =>
        find.descendant(of: toggle, matching: find.text(text));

    expect(label('Connect'), findsOneWidget);
    await tester.tap(toggle);
    expect(switched, [true]);

    await vpn.connect('remote a.example\n', 'home');
    vpn.engineDials();
    await tester.pump();
    expect(find.text('Connecting…'), findsOneWidget);
    expect(label('Stop'), findsOneWidget);
    await tester.tap(toggle);
    expect(switched, [true, false]);

    vpn.engineConnected();
    await tester.pump();
    expect(find.text('Connected'), findsOneWidget);
    expect(label('Disconnect'), findsOneWidget);

    vpn.emitStage(VPNStage.disconnecting, 'disconnecting');
    await tester.pump();
    expect(find.text('Disconnecting…'), findsOneWidget);
  });

  testWidgets('the reason of a failure is shown in full', (tester) async {
    await show(tester, config: 'remote a.example\nauth-user-pass\n');
    await vpn.connect('remote a.example\n', 'home');
    vpn.engineRefusesLogin();
    await tester.pump();
    expect(
      find.text('The VPN server refused the user name or password.'),
      findsOneWidget,
    );
  });
}
