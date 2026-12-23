import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'package:codeview/ai/ai_providers.dart';
import 'package:codeview/goproxy/goproxy_connection.dart';

/// Persists app settings (not per-server) in SharedPreferences.
///
/// Follows the same pattern as [ServerStore]. New settings are added as
/// their own getter/setter pairs.
class SettingsStore {
  const SettingsStore();

  static const String _debugOverlayKey = 'debugOverlay';
  static const String _gestureHintSeenKey = 'gestureHintSeen';
  static const String _themeModeKey = 'themeMode';
  static const String _voiceEnabledKey = 'voiceInputEnabled';
  static const String _voiceAutoFocusKey = 'voiceInputAutoFocus';
  static const String _voiceAutoSendKey = 'voiceInputAutoSend';
  static const String _voiceLanguagesKey = 'voiceInputLanguages';
  static const String _pttFeedbackKey = 'pttFeedback';
  static const String _pttPreviewKey = 'pttPreview';
  static const String _pttSoundVolumeKey = 'pttSoundVolume';
  static const String _vpnConfigKey = 'vpnConfig';
  static const String _vpnNameKey = 'vpnName';
  static const String _vpnUsernameKey = 'vpnUsername';
  static const String _vpnPasswordKey = 'vpnPassword';
  static const String _vpnEnabledKey = 'vpnEnabled';
  static const String _stuckRestartAtKey = 'vpnStuckRestartAt';
  static const String _vpnReloadDelayKey = 'vpnReloadDelay';
  static const String _drawerZoneTopKey = 'gestureDrawerZoneTop';
  static const String _drawerZoneHeightKey = 'gestureDrawerZoneHeight';
  static const String _drawerSwipeKey = 'gestureDrawerSwipe';
  static const String _switchZoneBottomKey = 'gestureSwitchZoneBottom';
  static const String _switchZoneHeightKey = 'gestureSwitchZoneHeight';
  static const String _switchSwipeKey = 'gestureSwitchSwipe';
  static const String _aiEnabledKey = 'aiAssistantEnabled';
  static const String _aiProviderKey = 'aiProvider';
  static const String _aiSetupPrefix = 'aiSetup.';
  static const String _aiModelKey = 'aiModel';
  static const String _aiEndpointKey = 'aiEndpoint';
  static const String _aiApiKeyKey = 'aiApiKey';
  static const String _aiTemperatureKey = 'aiTemperature';
  static const String _aiAskBeforeApplyKey = 'aiAskBeforeApply';
  static const String _aiAutoApplySimpleKey = 'aiAutoApplySimple';
  static const String _aiApplyModeKey = 'aiApplyMode';
  static const String _aiThinkingKey = 'aiThinking';
  static const String _aiSecondButtonKey = 'aiSecondButton';
  static const String _keepScreenOnKey = 'keepScreenOn';
  static const String _notificationsAskedKey = 'notificationsAsked';
  static const String _goProxyAdminUrlKey = 'goproxyAdminUrl';
  static const String _goProxyProxyUrlKey = 'goproxyProxyUrl';
  static const String _goProxyDeviceTokenKey = 'goproxyDeviceToken';
  static const String _goProxyDeviceTokenIdKey = 'goproxyDeviceTokenId';
  static const String _goProxyUsernameKey = 'goproxyUsername';
  static const String _goProxyPasswordSealedKey = 'goproxyAdminPasswordSealed';

  // ---- Debug overlay ------------------------------------------------------

  /// Whether the live CPU/RAM debug overlay is enabled. Defaults to false.
  Future<bool> loadDebugOverlay() => _loadBool(_debugOverlayKey);

  Future<void> setDebugOverlay(bool value) =>
      _saveBool(_debugOverlayKey, value);

  // ---- Voice input (push-to-talk) ----------------------------------------

  /// Master switch: shows the floating microphone button.
  Future<bool> loadVoiceEnabled() => _loadBool(_voiceEnabledKey);

  Future<void> setVoiceEnabled(bool value) =>
      _saveBool(_voiceEnabledKey, value);

  /// Keep the chat input focused after inserting recognized text.
  Future<bool> loadVoiceAutoFocus() => _loadBool(_voiceAutoFocusKey);

  Future<void> setVoiceAutoFocus(bool value) =>
      _saveBool(_voiceAutoFocusKey, value);

  /// Send the message automatically after inserting recognized text.
  Future<bool> loadVoiceAutoSend() => _loadBool(_voiceAutoSendKey);

  Future<void> setVoiceAutoSend(bool value) =>
      _saveBool(_voiceAutoSendKey, value);

  /// BCP-47 codes recognized in parallel by the push-to-talk recognizer.
  /// Empty = the device's system default language.
  Future<List<String>> loadVoiceLanguages() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getStringList(_voiceLanguagesKey) ?? const [];
    } catch (_) {
      // A corrupt/foreign value must never kill the settings load.
      return const [];
    }
  }

  Future<void> setVoiceLanguages(List<String> values) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(_voiceLanguagesKey, values);
    } catch (_) {}
  }

  // ---- PTT button feedback & preview --------------------------------------

  /// Press/release feedback: 'none', 'vibrate' or 'sound'.
  Future<String> loadPttFeedback() => _loadString(_pttFeedbackKey, 'none');

  Future<void> setPttFeedback(String value) =>
      _saveString(_pttFeedbackKey, value);

  /// Show a live text preview window next to the mic button while
  /// dictating (the server input only receives the text after release).
  Future<bool> loadPttPreview() => _loadBool(_pttPreviewKey);

  Future<void> setPttPreview(bool value) => _saveBool(_pttPreviewKey, value);

  /// Volume of the press/release click (percent, 10-100). Default 50.
  Future<int> loadPttSoundVolume() => _loadInt(_pttSoundVolumeKey, 50);

  Future<void> setPttSoundVolume(int value) =>
      _saveInt(_pttSoundVolumeKey, value.clamp(10, 100));

  // ---- VPN ---------------------------------------------------------------

  /// The imported .ovpn config content ('' = none imported yet).
  Future<String> loadVpnConfig() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getString(_vpnConfigKey) ?? '';
    } catch (_) {
      return '';
    }
  }

  Future<void> setVpnConfig(String value) => _saveString(_vpnConfigKey, value);

  Future<String> loadVpnName() => _loadString(_vpnNameKey, '');

  Future<void> setVpnName(String value) => _saveString(_vpnNameKey, value);

  Future<String> loadVpnUsername() => _loadString(_vpnUsernameKey, '');

  Future<void> setVpnUsername(String value) =>
      _saveString(_vpnUsernameKey, value);

  Future<String> loadVpnPassword() => _loadString(_vpnPasswordKey, '');

  Future<void> setVpnPassword(String value) =>
      _saveString(_vpnPasswordKey, value);

  /// Master switch for the VPN: when on, the app connects at launch and
  /// pauses server loading until the tunnel is up. Default true.
  Future<bool> loadVpnEnabled() => _loadBool(_vpnEnabledKey, true);

  Future<void> setVpnEnabled(bool value) => _saveBool(_vpnEnabledKey, value);

  /// Seconds to wait AFTER the VPN connects before the server pages load
  /// (lets the tunnel's routes settle). 0-10, default 2.
  Future<int> loadVpnReloadDelay() => _loadInt(_vpnReloadDelayKey, 2);

  Future<void> setVpnReloadDelay(int value) =>
      _saveInt(_vpnReloadDelayKey, value.clamp(0, 10));

  /// When codeview last restarted itself to clear webview connections
  /// stuck after a VPN connect (`lib/vpn/stuck_pages.dart`) — so it never
  /// does that in a loop. Null: never.
  Future<DateTime?> loadStuckRestartAt() async {
    final ms = await _loadInt(_stuckRestartAtKey, 0);
    return ms == 0 ? null : DateTime.fromMillisecondsSinceEpoch(ms);
  }

  Future<void> setStuckRestartAt(DateTime at) =>
      _saveInt(_stuckRestartAtKey, at.millisecondsSinceEpoch);

  Future<String> _loadString(String key, String defaultValue) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getString(key) ?? defaultValue;
    } catch (_) {
      return defaultValue;
    }
  }

  Future<void> _saveString(String key, String value) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(key, value);
    } catch (_) {
      // A failing write must never crash the UI (parity with the loads).
    }
  }

  // ---- Gesture zones -----------------------------------------------------

  /// Where the drawer swipe strip starts (percent of screen height from
  /// the top). Default 0.
  Future<int> loadDrawerZoneTop() => _loadInt(_drawerZoneTopKey, 0);

  Future<void> setDrawerZoneTop(int value) =>
      _saveInt(_drawerZoneTopKey, value.clamp(0, 60));

  /// Height of the drawer swipe strip (percent of screen height).
  /// Default 30 (the historical top-30% zone).
  Future<int> loadDrawerZoneHeight() => _loadInt(_drawerZoneHeightKey, 30);

  Future<void> setDrawerZoneHeight(int value) =>
      _saveInt(_drawerZoneHeightKey, value.clamp(10, 50));

  /// Rightward swipe distance needed to open the drawer (percent of
  /// screen width). Default 10 (~40dp on a typical phone).
  Future<int> loadDrawerSwipe() => _loadInt(_drawerSwipeKey, 10);

  Future<void> setDrawerSwipe(int value) =>
      _saveInt(_drawerSwipeKey, value.clamp(5, 25));

  /// Where the server-switch strip starts (percent of screen height from
  /// the bottom). Default 0.
  Future<int> loadSwitchZoneBottom() => _loadInt(_switchZoneBottomKey, 0);

  Future<void> setSwitchZoneBottom(int value) =>
      _saveInt(_switchZoneBottomKey, value.clamp(0, 60));

  /// Height of the server-switch strip (percent of screen height).
  /// Default 15.
  Future<int> loadSwitchZoneHeight() => _loadInt(_switchZoneHeightKey, 15);

  Future<void> setSwitchZoneHeight(int value) =>
      _saveInt(_switchZoneHeightKey, value.clamp(5, 30));

  /// Horizontal swipe distance needed to commit a server switch (percent
  /// of screen width). Default 30.
  Future<int> loadSwitchSwipe() => _loadInt(_switchSwipeKey, 30);

  Future<void> setSwitchSwipe(int value) =>
      _saveInt(_switchSwipeKey, value.clamp(10, 60));

  /// Forgets all gesture settings: their defaults apply again.
  Future<void> resetGestures() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      for (final key in const [
        _drawerZoneTopKey,
        _drawerZoneHeightKey,
        _drawerSwipeKey,
        _switchZoneBottomKey,
        _switchZoneHeightKey,
        _switchSwipeKey,
      ]) {
        await prefs.remove(key);
      }
    } catch (_) {}
  }

  // ---- AI editing assistant ---------------------------------------------

  /// Master switch: routes dictated text through the LLM when the
  /// composer already contains text.
  Future<bool> loadAiEnabled() => _loadBool(_aiEnabledKey);

  Future<void> setAiEnabled(bool value) => _saveBool(_aiEnabledKey, value);

  /// Id of the selected provider (see [kAiProviders]).
  Future<String> loadAiProvider() =>
      _loadString(_aiProviderKey, kDefaultAiProviderId);

  Future<void> setAiProvider(String value) =>
      _saveString(_aiProviderKey, value);

  /// Model name sent to the provider ('' = the provider default or a
  /// user entry).
  Future<String> loadAiModel() async => currentAiModel(
    providerId: await loadAiProvider(),
    endpoint: await loadAiEndpoint(),
    model: await _loadString(_aiModelKey, ''),
  );

  Future<void> setAiModel(String value) => _saveString(_aiModelKey, value);

  /// Endpoint override; meaningful for local/custom providers.
  Future<String> loadAiEndpoint() => _loadString(_aiEndpointKey, '');

  Future<void> setAiEndpoint(String value) =>
      _saveString(_aiEndpointKey, value);

  /// Provider API key. Stored in plaintext, like the VPN credentials.
  Future<String> loadAiApiKey() => _loadString(_aiApiKeyKey, '');

  Future<void> setAiApiKey(String value) => _saveString(_aiApiKeyKey, value);

  /// Puts the provider in use aside with its model, endpoint and key, for
  /// [loadAiSetup]. Called before another provider takes the fields: a key
  /// must never be sent to a provider it does not belong to.
  Future<void> rememberAiSetup() async => _saveString(
    '$_aiSetupPrefix${await loadAiProvider()}',
    jsonEncode({
      'model': await loadAiModel(),
      'endpoint': await loadAiEndpoint(),
      'apiKey': await loadAiApiKey(),
    }),
  );

  /// What was set the last time [providerId] was in use; null: never.
  Future<({String model, String endpoint, String apiKey})?> loadAiSetup(
    String providerId,
  ) async {
    try {
      final json = jsonDecode(
        await _loadString('$_aiSetupPrefix$providerId', ''),
      );
      return (
        model: currentAiModel(
          providerId: providerId,
          endpoint: json['endpoint'] as String,
          model: json['model'] as String,
        ),
        endpoint: json['endpoint'] as String,
        apiKey: json['apiKey'] as String,
      );
    } catch (_) {
      return null;
    }
  }

  /// Sampling temperature, 0.0-1.0. Default 0.2.
  Future<double> loadAiTemperature() => _loadDouble(_aiTemperatureKey, 0.2);

  Future<void> setAiTemperature(double value) =>
      _saveDouble(_aiTemperatureKey, value);

  /// Always show the confirmation popup before applying. Default true.
  /// "When AI changes your text" — an explicit choice wins; otherwise the
  /// mode is migrated from the two legacy switches (default Smart).
  Future<AiApplyMode> loadAiApplyMode() async {
    final stored = await _loadString(_aiApplyModeKey, '');
    for (final mode in AiApplyMode.values) {
      if (mode.name == stored) return mode;
    }
    return legacyApplyMode(
      askBeforeApply: await loadAiAskBeforeApply(),
      autoApplySimple: await loadAiAutoApplySimple(),
    );
  }

  Future<void> setAiApplyMode(AiApplyMode mode) =>
      _saveString(_aiApplyModeKey, mode.name);

  Future<bool> loadAiAskBeforeApply() => _loadBool(_aiAskBeforeApplyKey, true);

  Future<void> setAiAskBeforeApply(bool value) =>
      _saveBool(_aiAskBeforeApplyKey, value);

  /// Skip the popup for "simple" edits (high confidence append/modify).
  /// Default true.
  Future<bool> loadAiAutoApplySimple() =>
      _loadBool(_aiAutoApplySimpleKey, true);

  Future<void> setAiAutoApplySimple(bool value) =>
      _saveBool(_aiAutoApplySimpleKey, value);

  /// Whether the model should reason before answering ("thinking mode").
  /// Default true: on the official DeepSeek API thinking is fast (~1s)
  /// and makes open-ended edits ("improve this", "fix the grammar")
  /// actually produce changes instead of silently returning the text
  /// unchanged.
  Future<bool> loadAiThinking() => _loadBool(_aiThinkingKey, true);

  Future<void> setAiThinking(bool value) => _saveBool(_aiThinkingKey, value);

  /// Show a SECOND PTT button (AI edits) next to the normal mic while the
  /// AI assistant is enabled; off = one button with the smart behavior.
  /// Default true.
  Future<bool> loadAiSecondButton() => _loadBool(_aiSecondButtonKey, true);

  Future<void> setAiSecondButton(bool value) =>
      _saveBool(_aiSecondButtonKey, value);

  /// Keep the screen awake while the app is open (Settings > Display).
  /// Default false (the device's own sleep timeout).
  Future<bool> loadKeepScreenOn() => _loadBool(_keepScreenOnKey);

  Future<void> setKeepScreenOn(bool value) =>
      _saveBool(_keepScreenOnKey, value);

  /// 'system', 'light' or 'dark' (see platform/app_theme.dart).
  Future<String> loadThemeMode() => _loadString(_themeModeKey, 'system');

  Future<void> setThemeMode(String value) => _saveString(_themeModeKey, value);

  /// The swipes were explained once (after the first server).
  Future<bool> loadGestureHintSeen() => _loadBool(_gestureHintSeenKey);

  Future<void> setGestureHintSeen() => _saveBool(_gestureHintSeenKey, true);

  /// Android's question about notifications was put (whatever the answer).
  Future<bool> loadNotificationsAsked() => _loadBool(_notificationsAskedKey);

  Future<void> setNotificationsAsked() =>
      _saveBool(_notificationsAskedKey, true);

  /// The GoProxy connection (Settings > GoProxy). The device token is
  /// stored in plaintext like the AI key and VPN credentials — never log it.
  Future<GoProxyConnection> loadGoProxy() async => GoProxyConnection(
    adminUrl: await _loadString(_goProxyAdminUrlKey, ''),
    proxyUrl: await _loadString(_goProxyProxyUrlKey, ''),
    deviceToken: await _loadString(_goProxyDeviceTokenKey, ''),
    deviceTokenId: await _loadString(_goProxyDeviceTokenIdKey, ''),
    username: await _loadString(_goProxyUsernameKey, 'admin'),
  );

  Future<void> setGoProxy(GoProxyConnection connection) async {
    await _saveString(_goProxyAdminUrlKey, connection.adminUrl);
    await _saveString(_goProxyProxyUrlKey, connection.proxyUrl);
    await _saveString(_goProxyDeviceTokenKey, connection.deviceToken);
    await _saveString(_goProxyDeviceTokenIdKey, connection.deviceTokenId);
    await _saveString(_goProxyUsernameKey, connection.username);
  }

  static String _terminalShellKey(String pc) => 'goproxyTerminalShell.$pc';

  /// The shell the terminal of GoProxy's PC [pc] in the server list had last
  /// ('' = none).
  Future<String> loadTerminalShell(String pc) =>
      _loadString(_terminalShellKey(pc), '');

  Future<void> setTerminalShell(String pc, String shell) =>
      _saveString(_terminalShellKey(pc), shell);

  static const String _goProxyStatsOpenKey = 'goproxyStatsOpen';

  /// The Statistics sections the user opened.
  Future<Set<String>> loadGoProxyStatsOpen() async => (await _loadString(
    _goProxyStatsOpenKey,
    '',
  )).split(',').where((k) => k.isNotEmpty).toSet();

  Future<void> setGoProxyStatsOpen(Set<String> keys) =>
      _saveString(_goProxyStatsOpenKey, keys.join(','));

  /// GoProxy's admin password ENCRYPTED with the Android Keystore (see
  /// `goproxy_password_vault.dart`) — this store never sees it in clear.
  Future<String?> loadGoProxyPasswordSealed() async {
    final value = await _loadString(_goProxyPasswordSealedKey, '');
    return value.isEmpty ? null : value;
  }

  Future<void> setGoProxyPasswordSealed(String? sealed) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (sealed == null || sealed.isEmpty) {
        await prefs.remove(_goProxyPasswordSealedKey);
      } else {
        await prefs.setString(_goProxyPasswordSealedKey, sealed);
      }
    } catch (_) {
      // Storage unavailable: nothing is kept, the password is asked again.
    }
  }

  Future<bool> _loadBool(String key, [bool defaultValue = false]) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getBool(key) ?? defaultValue;
    } catch (_) {
      return defaultValue;
    }
  }

  Future<void> _saveBool(String key, bool value) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(key, value);
    } catch (_) {
      // A failing write must never crash the UI (parity with the loads).
    }
  }

  Future<double> _loadDouble(String key, double defaultValue) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getDouble(key) ?? defaultValue;
    } catch (_) {
      return defaultValue;
    }
  }

  Future<void> _saveDouble(String key, double value) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setDouble(key, value);
    } catch (_) {
      // A failing write must never crash the UI (parity with the loads).
    }
  }

  Future<int> _loadInt(String key, int defaultValue) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getInt(key) ?? defaultValue;
    } catch (_) {
      return defaultValue;
    }
  }

  Future<void> _saveInt(String key, int value) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(key, value);
    } catch (_) {
      // A failing write must never crash the UI (parity with the loads).
    }
  }
}
