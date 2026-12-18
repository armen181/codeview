import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:codeview/ai/ai_providers.dart';
import 'package:codeview/data/settings_store.dart';
import 'package:codeview/goproxy/goproxy_connection.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('debug overlay defaults to false', () async {
    SharedPreferences.setMockInitialValues({});
    expect(await SettingsStore().loadDebugOverlay(), isFalse);
  });

  group('AI apply mode', () {
    Future<AiApplyMode> modeFor(Map<String, Object> prefs) async {
      SharedPreferences.setMockInitialValues(prefs);
      return SettingsStore().loadAiApplyMode();
    }

    test('migrates from the two legacy switches', () async {
      // Fresh install / defaults (ask on + auto on) -> Smart.
      expect(await modeFor({}), AiApplyMode.smart);
      expect(
        await modeFor({'aiAskBeforeApply': true, 'aiAutoApplySimple': true}),
        AiApplyMode.smart,
      );
      // Asking switched off -> apply everything.
      expect(
        await modeFor({'aiAskBeforeApply': false, 'aiAutoApplySimple': true}),
        AiApplyMode.always,
      );
      // Asking on, auto off -> always ask.
      expect(
        await modeFor({'aiAskBeforeApply': true, 'aiAutoApplySimple': false}),
        AiApplyMode.ask,
      );
    });

    test(
      'an explicit choice wins over the legacy switches and round-trips',
      () async {
        SharedPreferences.setMockInitialValues({'aiAskBeforeApply': false});
        final store = SettingsStore();
        await store.setAiApplyMode(AiApplyMode.ask);
        expect(await store.loadAiApplyMode(), AiApplyMode.ask);
        await store.setAiApplyMode(AiApplyMode.smart);
        expect(await store.loadAiApplyMode(), AiApplyMode.smart);
      },
    );
  });

  test('keep screen awake defaults to off and round-trips', () async {
    SharedPreferences.setMockInitialValues({});
    final store = SettingsStore();
    expect(await store.loadKeepScreenOn(), isFalse);
    await store.setKeepScreenOn(true);
    expect(await store.loadKeepScreenOn(), isTrue);
  });

  test('GoProxy connection: empty by default, round-trips, clears', () async {
    SharedPreferences.setMockInitialValues({});
    final store = SettingsStore();
    expect((await store.loadGoProxy()).isConfigured, isFalse);

    await store.setGoProxy(
      const GoProxyConnection(
        adminUrl: 'http://192.168.1.20:4881',
        proxyUrl: 'http://192.168.1.20:4880',
        deviceToken: 'gpx_abc',
        deviceTokenId: 't1',
        username: 'armen',
      ),
    );
    final loaded = await store.loadGoProxy();
    expect(loaded.username, 'armen');
    expect(loaded.isConfigured, isTrue);
    expect(loaded.adminUrl, 'http://192.168.1.20:4881');
    expect(loaded.proxyUrl, 'http://192.168.1.20:4880');
    expect(loaded.deviceToken, 'gpx_abc');
    expect(loaded.deviceTokenId, 't1');

    await store.setGoProxy(const GoProxyConnection.none());
    expect((await store.loadGoProxy()).isConfigured, isFalse);
  });

  test('set then load round-trips the toggle', () async {
    SharedPreferences.setMockInitialValues({});
    final store = SettingsStore();
    expect(await store.loadDebugOverlay(), isFalse);

    await store.setDebugOverlay(true);
    expect(await store.loadDebugOverlay(), isTrue);

    await store.setDebugOverlay(false);
    expect(await store.loadDebugOverlay(), isFalse);
  });

  test('gesture zone settings default to the historical values', () async {
    SharedPreferences.setMockInitialValues({});
    final store = SettingsStore();
    expect(await store.loadDrawerZoneTop(), 0);
    expect(await store.loadDrawerZoneHeight(), 30);
    expect(await store.loadDrawerSwipe(), 10);
    expect(await store.loadSwitchZoneBottom(), 0);
    expect(await store.loadSwitchZoneHeight(), 15);
    expect(await store.loadSwitchSwipe(), 30);
  });

  test('gesture zone settings round-trip', () async {
    SharedPreferences.setMockInitialValues({});
    final store = SettingsStore();

    await store.setDrawerZoneTop(40);
    await store.setDrawerZoneHeight(20);
    await store.setDrawerSwipe(15);
    await store.setSwitchZoneBottom(10);
    await store.setSwitchZoneHeight(25);
    await store.setSwitchSwipe(50);

    expect(await store.loadDrawerZoneTop(), 40);
    expect(await store.loadDrawerZoneHeight(), 20);
    expect(await store.loadDrawerSwipe(), 15);
    expect(await store.loadSwitchZoneBottom(), 10);
    expect(await store.loadSwitchZoneHeight(), 25);
    expect(await store.loadSwitchSwipe(), 50);
  });

  test('voice recognition languages default to empty and round-trip', () async {
    SharedPreferences.setMockInitialValues({});
    final store = SettingsStore();
    expect(await store.loadVoiceLanguages(), isEmpty);

    await store.setVoiceLanguages(const ['en-US', 'hy-AM', 'ru-RU']);
    expect(await store.loadVoiceLanguages(), ['en-US', 'hy-AM', 'ru-RU']);

    await store.setVoiceLanguages(const []);
    expect(await store.loadVoiceLanguages(), isEmpty);
  });

  test('vpn profile settings default and round-trip', () async {
    SharedPreferences.setMockInitialValues({});
    final store = SettingsStore();
    expect(await store.loadVpnConfig(), '');
    expect(await store.loadVpnName(), '');
    expect(await store.loadVpnReloadMode(), 'failed-stale');

    await store.setVpnConfig('client\nremote x');
    await store.setVpnName('home.ovpn');
    await store.setVpnReloadMode('failed');
    expect(await store.loadVpnConfig(), 'client\nremote x');
    expect(await store.loadVpnName(), 'home.ovpn');
    expect(await store.loadVpnReloadMode(), 'failed');

    await store.setVpnConfig('');
    expect(await store.loadVpnConfig(), '');
  });

  test('ptt feedback and preview default and round-trip', () async {
    SharedPreferences.setMockInitialValues({});
    final store = SettingsStore();
    expect(await store.loadPttFeedback(), 'none');
    expect(await store.loadPttPreview(), isFalse);

    await store.setPttFeedback('vibrate');
    await store.setPttPreview(true);
    expect(await store.loadPttFeedback(), 'vibrate');
    expect(await store.loadPttPreview(), isTrue);

    await store.setPttFeedback('sound');
    expect(await store.loadPttFeedback(), 'sound');
  });

  test('ai second button defaults to true and round-trips', () async {
    SharedPreferences.setMockInitialValues({});
    final store = SettingsStore();
    expect(await store.loadAiSecondButton(), isTrue);

    await store.setAiSecondButton(false);
    expect(await store.loadAiSecondButton(), isFalse);

    await store.setAiSecondButton(true);
    expect(await store.loadAiSecondButton(), isTrue);
  });

  test('corrupt language value must not break the other settings', () async {
    SharedPreferences.setMockInitialValues({
      // A foreign/corrupt value for the list key (e.g. a raw JSON string
      // without shared_preferences' list prefix) used to throw and kill
      // the whole settings load.
      'voiceInputLanguages': '["en-US"]',
      'voiceInputEnabled': true,
      'debugOverlay': true,
    });
    final store = SettingsStore();
    expect(await store.loadVoiceLanguages(), isEmpty);
    expect(await store.loadVoiceEnabled(), isTrue);
    expect(await store.loadDebugOverlay(), isTrue);
  });

  test('ranged setters clamp out-of-range writes', () async {
    SharedPreferences.setMockInitialValues({});
    final store = SettingsStore();

    await store.setPttSoundVolume(500);
    expect(await store.loadPttSoundVolume(), 100);
    await store.setPttSoundVolume(-5);
    expect(await store.loadPttSoundVolume(), 10);

    await store.setVpnReloadDelay(99);
    expect(await store.loadVpnReloadDelay(), 10);

    await store.setSwitchSwipe(120);
    expect(await store.loadSwitchSwipe(), 60);
    await store.setSwitchSwipe(1);
    expect(await store.loadSwitchSwipe(), 10);
  });
}
