import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:codeview/ai/ai_connection_check.dart';
import 'package:codeview/ai/ai_providers.dart';
import 'package:codeview/data/settings_store.dart';
import 'package:codeview/screens/settings_screen.dart';
import 'package:codeview/vpn/vpn_controller.dart';

/// Uses a tall viewport so every settings section is visible without
/// scrolling (the real screen is longer than the default test surface).
void _useTallViewport(WidgetTester tester) {
  tester.view.physicalSize = const Size(800, 2200);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
}

/// Switches to a settings tab by its label.
Future<void> _openTab(WidgetTester tester, String label) async {
  await tester.tap(find.text(label));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('toggle persists the debug overlay setting', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final store = SettingsStore();
    _useTallViewport(tester);
    await tester.pumpWidget(MaterialApp(home: SettingsScreen(store: store)));
    await tester.pumpAndSettle();

    expect(find.text('Settings'), findsOneWidget);

    // The debug toggle lives on the Debug tab.
    await _openTab(tester, 'Display');
    final toggle = find.byKey(const Key('debug-overlay-toggle'));
    expect(tester.widget<SwitchListTile>(toggle).value, isFalse);

    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(tester.widget<SwitchListTile>(toggle).value, isTrue);
    expect(await store.loadDebugOverlay(), isTrue);

    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(tester.widget<SwitchListTile>(toggle).value, isFalse);
    expect(await store.loadDebugOverlay(), isFalse);
  });

  testWidgets('shows the stored value on open', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final store = SettingsStore();
    await store.setDebugOverlay(true);
    _useTallViewport(tester);
    await tester.pumpWidget(MaterialApp(home: SettingsScreen(store: store)));
    await tester.pumpAndSettle();

    await _openTab(tester, 'Display');
    expect(
      tester
          .widget<SwitchListTile>(find.byKey(const Key('debug-overlay-toggle')))
          .value,
      isTrue,
    );
  });

  testWidgets('voice input toggles persist all four settings', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final store = SettingsStore();
    _useTallViewport(tester);
    await tester.pumpWidget(MaterialApp(home: SettingsScreen(store: store)));
    await tester.pumpAndSettle();

    // The Voice Input tab is selected by default.
    for (final key in const [
      'voice-enabled-toggle',
      'voice-autofocus-toggle',
      'voice-autosend-toggle',
    ]) {
      expect(
        tester.widget<SwitchListTile>(find.byKey(Key(key))).value,
        isFalse,
      );
    }

    await tester.tap(find.byKey(const Key('voice-enabled-toggle')));
    await tester.tap(find.byKey(const Key('voice-autofocus-toggle')));
    await tester.tap(find.byKey(const Key('voice-autosend-toggle')));
    await tester.pumpAndSettle();

    expect(await store.loadVoiceEnabled(), isTrue);
    expect(await store.loadVoiceAutoFocus(), isTrue);
    expect(await store.loadVoiceAutoSend(), isTrue);
  });

  testWidgets('gesture sliders persist their values', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final store = SettingsStore();
    _useTallViewport(tester);
    await tester.pumpWidget(MaterialApp(home: SettingsScreen(store: store)));
    await tester.pumpAndSettle();

    await _openTab(tester, 'Gestures');
    expect(await store.loadDrawerZoneTop(), 0);
    expect(await store.loadDrawerZoneHeight(), 30);
    expect(await store.loadDrawerSwipe(), 10);
    expect(await store.loadSwitchZoneBottom(), 0);
    expect(await store.loadSwitchZoneHeight(), 15);
    expect(await store.loadSwitchSwipe(), 30);

    Future<void> dragSlider(String key, double dx) async {
      await tester.drag(find.byKey(Key(key)), Offset(dx, 0));
      await tester.pumpAndSettle();
    }

    await dragSlider('drawer-zone-top-slider', 120);
    expect(await store.loadDrawerZoneTop(), greaterThan(0));

    await dragSlider('drawer-zone-height-slider', -120);
    expect(await store.loadDrawerZoneHeight(), lessThan(30));

    await dragSlider('drawer-swipe-slider', 120);
    expect(await store.loadDrawerSwipe(), greaterThan(10));

    await dragSlider('switch-zone-bottom-slider', 120);
    expect(await store.loadSwitchZoneBottom(), greaterThan(0));

    await dragSlider('switch-zone-height-slider', -120);
    expect(await store.loadSwitchZoneHeight(), lessThan(15));

    await dragSlider('switch-swipe-slider', -120);
    expect(await store.loadSwitchSwipe(), lessThan(30));
  });

  testWidgets('recognition language: one tap chooses it, persisted', (
    tester,
  ) async {
    const channel = MethodChannel('codeview/speech');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          if (call.method == 'supportedLanguages') {
            return {
              'en-US': 'English (United States)',
              'ru-RU': 'Russian',
              'hy-AM': 'Armenian',
            };
          }
          return null;
        });
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null),
    );

    SharedPreferences.setMockInitialValues({});
    final store = SettingsStore();
    _useTallViewport(tester);
    await tester.pumpWidget(MaterialApp(home: SettingsScreen(store: store)));
    await tester.pumpAndSettle();

    // Default: system default.
    expect(find.text('Recognition language'), findsOneWidget);
    expect(find.text('Phone language'), findsOneWidget);

    await tester.tap(find.byKey(const Key('voice-languages-tile')));
    await tester.pumpAndSettle();
    expect(find.text('English (United States)'), findsOneWidget);
    expect(find.text('Russian'), findsOneWidget);
    expect(find.text('Armenian'), findsOneWidget);

    await tester.tap(find.byKey(const Key('lang-hy-AM')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('lang-en-US')), findsNothing); // closed

    expect(await store.loadVoiceLanguages(), ['hy-AM']);
    expect(find.text('Armenian'), findsOneWidget);
  });

  testWidgets('recognition languages: system default clears the selection', (
    tester,
  ) async {
    const channel = MethodChannel('codeview/speech');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          if (call.method == 'supportedLanguages') {
            return {'en-US': 'English (United States)'};
          }
          return null;
        });
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null),
    );

    SharedPreferences.setMockInitialValues({});
    final store = SettingsStore();
    // An older codeview let several be ticked, but only used the first.
    await store.setVoiceLanguages(const ['en-US', 'ru-RU']);
    _useTallViewport(tester);
    await tester.pumpWidget(MaterialApp(home: SettingsScreen(store: store)));
    await tester.pumpAndSettle();
    expect(find.text('English (United States)'), findsOneWidget);

    await tester.tap(find.byKey(const Key('voice-languages-tile')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('lang-system-default')));
    await tester.pumpAndSettle();

    expect(await store.loadVoiceLanguages(), isEmpty);
    expect(find.text('Phone language'), findsOneWidget);
  });

  testWidgets('recognition languages: curated fallback when the device '
      'does not answer', (tester) async {
    const channel = MethodChannel('codeview/speech');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          if (call.method == 'supportedLanguages') return <String, String>{};
          return null;
        });
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null),
    );

    SharedPreferences.setMockInitialValues({});
    final store = SettingsStore();
    _useTallViewport(tester);
    await tester.pumpWidget(MaterialApp(home: SettingsScreen(store: store)));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('voice-languages-tile')));
    await tester.pumpAndSettle();

    expect(find.text('English'), findsOneWidget);
    expect(find.text('Russian'), findsOneWidget);
    expect(find.text('Armenian'), findsOneWidget);

    await tester.tap(find.byKey(const Key('lang-ru-RU')));
    await tester.pumpAndSettle();
    expect(await store.loadVoiceLanguages(), ['ru-RU']);
  });

  testWidgets('sliders say what they set and with which unit', (tester) async {
    final handle = tester.ensureSemantics();
    SharedPreferences.setMockInitialValues({});
    _useTallViewport(tester);
    await tester.pumpWidget(
      MaterialApp(home: SettingsScreen(store: SettingsStore())),
    );
    await tester.pumpAndSettle();
    await _openTab(tester, 'Gestures');
    expect(
      find.semantics.byPredicate(
        (n) =>
            n.getSemanticsData().label.contains('position from top') &&
            n.getSemanticsData().value == '0% of screen height',
      ),
      findsOne,
    );
    handle.dispose();
  });

  testWidgets('vpn tab shows status and controls with a controller', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final store = SettingsStore();
    await store.setVpnConfig('client\nremote 192.0.2.1');
    _useTallViewport(tester);
    await tester.pumpWidget(
      MaterialApp(
        home: SettingsScreen(store: store, vpnController: VpnController()),
      ),
    );
    await tester.pumpAndSettle();

    await _openTab(tester, 'VPN');
    expect(find.byKey(const Key('vpn-settings-row')), findsOneWidget);
    expect(find.text('Disconnected'), findsOneWidget);
    expect(find.byKey(const Key('vpn-import')), findsOneWidget);
    expect(find.byKey(const Key('vpn-toggle')), findsOneWidget);

    // Without a controller the controls row is hidden.
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(MaterialApp(home: SettingsScreen(store: store)));
    await tester.pumpAndSettle();
    await _openTab(tester, 'VPN');
    expect(find.byKey(const Key('vpn-settings-row')), findsNothing);
    expect(find.byKey(const Key('vpn-reload-delay-slider')), findsOneWidget);
  });

  testWidgets('vpn reload delay slider persists', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final store = SettingsStore();
    _useTallViewport(tester);
    await tester.pumpWidget(MaterialApp(home: SettingsScreen(store: store)));
    await tester.pumpAndSettle();

    await _openTab(tester, 'VPN');
    final slider = find.byKey(const Key('vpn-reload-delay-slider'));
    expect(slider, findsOneWidget);
    expect(await store.loadVpnReloadDelay(), 2);

    await tester.drag(slider, const Offset(120, 0));
    await tester.pumpAndSettle();
    expect(await store.loadVpnReloadDelay(), greaterThan(2));
  });

  testWidgets('ptt feedback selector and preview toggle persist', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final store = SettingsStore();
    _useTallViewport(tester);
    await tester.pumpWidget(MaterialApp(home: SettingsScreen(store: store)));
    await tester.pumpAndSettle();

    expect(find.text('PTT button feedback'), findsOneWidget);

    await tester.tap(find.byKey(const Key('ptt-preview-toggle')));
    await tester.pumpAndSettle();
    expect(await store.loadPttPreview(), isTrue);

    await tester.tap(
      find.descendant(
        of: find.byKey(const Key('ptt-feedback-selector')),
        matching: find.text('Vibrate'),
      ),
    );
    await tester.pumpAndSettle();
    expect(await store.loadPttFeedback(), 'vibrate');

    await tester.tap(
      find.descendant(
        of: find.byKey(const Key('ptt-feedback-selector')),
        matching: find.text('Sound'),
      ),
    );
    await tester.pumpAndSettle();
    expect(await store.loadPttFeedback(), 'sound');
    expect(find.byKey(const Key('ptt-sound-volume-slider')), findsOneWidget);

    await tester.drag(
      find.byKey(const Key('ptt-sound-volume-slider')),
      const Offset(-80, 0),
    );
    await tester.pumpAndSettle();
    expect(await store.loadPttSoundVolume(), lessThan(70));
  });

  testWidgets('ai editing tab: fields appear only after enabling', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final store = SettingsStore();
    _useTallViewport(tester);
    await tester.pumpWidget(MaterialApp(home: SettingsScreen(store: store)));
    await tester.pumpAndSettle();

    await _openTab(tester, 'AI Editing');
    expect(find.byKey(const Key('ai-enabled-toggle')), findsOneWidget);
    // Disabled by default: no configuration fields.
    expect(find.byKey(const Key('ai-provider-dropdown')), findsNothing);
    expect(find.byKey(const Key('ai-model-field')), findsNothing);

    await tester.tap(find.byKey(const Key('ai-enabled-toggle')));
    await tester.pumpAndSettle();
    expect(await store.loadAiEnabled(), isTrue);
    expect(find.byKey(const Key('ai-provider-dropdown')), findsOneWidget);
    expect(find.byKey(const Key('ai-model-field')), findsOneWidget);
    expect(find.byKey(const Key('ai-api-key-field')), findsOneWidget);
    expect(find.byKey(const Key('ai-temperature-slider')), findsOneWidget);

    // One apply-mode choice, Smart by default (the two old switches are
    // gone).
    expect(
      tester
          .widget<SegmentedButton<AiApplyMode>>(
            find.byKey(const Key('ai-apply-mode')),
          )
          .selected,
      {AiApplyMode.smart},
    );
    expect(find.byKey(const Key('ai-ask-before-apply-toggle')), findsNothing);
    expect(find.byKey(const Key('ai-auto-apply-toggle')), findsNothing);

    // The default provider (DeepSeek) has a fixed endpoint: hidden.
    expect(find.byKey(const Key('ai-endpoint-field')), findsNothing);
  });

  testWidgets('ai editing tab: thinking toggle shows for supported '
      'providers and persists', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final store = SettingsStore();
    _useTallViewport(tester);
    await tester.pumpWidget(MaterialApp(home: SettingsScreen(store: store)));
    await tester.pumpAndSettle();

    await _openTab(tester, 'AI Editing');
    await tester.tap(find.byKey(const Key('ai-enabled-toggle')));
    await tester.pumpAndSettle();

    // DeepSeek (the default) supports thinking control: toggle visible,
    // default on (thinking makes open-ended edits actually change text).
    final toggle = find.byKey(const Key('ai-thinking-toggle'));
    expect(toggle, findsOneWidget);
    expect(tester.widget<SwitchListTile>(toggle).value, isTrue);

    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(await store.loadAiThinking(), isFalse);

    // Providers without a thinking knob hide the toggle.
    await tester.tap(find.byKey(const Key('ai-provider-dropdown')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('OpenAI').last);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('ai-thinking-toggle')), findsNothing);

    // Custom Endpoint (vLLM-style knob) shows it again.
    await tester.tap(find.byKey(const Key('ai-provider-dropdown')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Custom Endpoint').last);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('ai-thinking-toggle')), findsOneWidget);
    expect(await store.loadAiThinking(), isFalse);
  });

  testWidgets('ai editing tab: provider switch prefills model/endpoint and '
      'persists', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final store = SettingsStore();
    _useTallViewport(tester);
    await tester.pumpWidget(MaterialApp(home: SettingsScreen(store: store)));
    await tester.pumpAndSettle();

    await _openTab(tester, 'AI Editing');
    await tester.tap(find.byKey(const Key('ai-enabled-toggle')));
    await tester.pumpAndSettle();

    // Switch to OpenAI: model + fixed endpoint are prefilled.
    await tester.tap(find.byKey(const Key('ai-provider-dropdown')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('OpenAI').last);
    await tester.pumpAndSettle();

    expect(await store.loadAiProvider(), 'openai');
    expect(await store.loadAiModel(), 'gpt-6.2-sol');
    expect(
      await store.loadAiEndpoint(),
      'https://api.openai.com/v1/chat/completions',
    );
    expect(find.byKey(const Key('ai-endpoint-field')), findsNothing);

    // A local provider shows the endpoint field.
    await tester.tap(find.byKey(const Key('ai-provider-dropdown')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ollama').last);
    await tester.pumpAndSettle();
    expect(await store.loadAiProvider(), 'ollama');
    expect(find.byKey(const Key('ai-endpoint-field')), findsOneWidget);
    expect(
      await store.loadAiEndpoint(),
      'http://localhost:11434/v1/chat/completions',
    );
  });

  testWidgets('ai editing tab: model, endpoint, key, temperature and '
      'toggles persist', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final store = SettingsStore();
    _useTallViewport(tester);
    await tester.pumpWidget(MaterialApp(home: SettingsScreen(store: store)));
    await tester.pumpAndSettle();

    await _openTab(tester, 'AI Editing');
    await tester.tap(find.byKey(const Key('ai-enabled-toggle')));
    await tester.pumpAndSettle();

    await tester.enterText(find.byKey(const Key('ai-model-field')), 'my-model');
    await tester.enterText(
      find.byKey(const Key('ai-api-key-field')),
      'sk-secret',
    );
    await tester.pumpAndSettle();
    expect(await store.loadAiModel(), 'my-model');
    expect(await store.loadAiApiKey(), 'sk-secret');

    await tester.drag(
      find.byKey(const Key('ai-temperature-slider')),
      const Offset(120, 0),
    );
    await tester.pumpAndSettle();
    expect(await store.loadAiTemperature(), greaterThan(0.2));

    await tester.ensureVisible(find.byKey(const Key('ai-apply-mode-ask')));
    await tester.tap(find.byKey(const Key('ai-apply-mode-ask')));
    await tester.pumpAndSettle();
    expect(await store.loadAiApplyMode(), AiApplyMode.ask);
  });

  testWidgets('ai editing tab: shows stored values on open', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final store = SettingsStore();
    await store.setAiEnabled(true);
    await store.setAiProvider('custom');
    await store.setAiModel('deepseek-v4-flash');
    await store.setAiEndpoint('https://opencode.ai/zen/go/v1/chat/completions');
    await store.setAiApiKey('sk-test');
    await store.setAiTemperature(0.6);
    await store.setAiAskBeforeApply(false);
    _useTallViewport(tester);
    await tester.pumpWidget(MaterialApp(home: SettingsScreen(store: store)));
    await tester.pumpAndSettle();

    await _openTab(tester, 'AI Editing');
    // Custom provider: the endpoint field is visible and prefilled.
    expect(find.byKey(const Key('ai-endpoint-field')), findsOneWidget);
    expect(find.text('deepseek-v4-flash'), findsOneWidget);
    expect(
      tester
          .widget<TextField>(find.byKey(const Key('ai-api-key-field')))
          .controller
          ?.text,
      'sk-test',
    );
    expect(
      tester
          .widget<Slider>(find.byKey(const Key('ai-temperature-slider')))
          .value,
      0.6,
    );
    // Legacy "ask before applying" off migrates to Always apply.
    expect(
      tester
          .widget<SegmentedButton<AiApplyMode>>(
            find.byKey(const Key('ai-apply-mode')),
          )
          .selected,
      {AiApplyMode.always},
    );
  });

  testWidgets('display tab: keep screen awake persists', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final store = SettingsStore();
    await tester.pumpWidget(MaterialApp(home: SettingsScreen(store: store)));
    await tester.pumpAndSettle();
    await _openTab(tester, 'Display');

    final toggle = find.byKey(const Key('keep-screen-on-toggle'));
    expect(tester.widget<SwitchListTile>(toggle).value, isFalse);
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(await store.loadKeepScreenOn(), isTrue);
  });

  testWidgets('ai editing tab: Test connection runs the check with the '
      'current settings and shows the result', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final store = SettingsStore();
    await store.setAiEnabled(true);
    await store.setAiModel('deepseek-flash');
    await store.setAiApiKey('sk-test');
    AiSettings? checked;
    _useTallViewport(tester);
    await tester.pumpWidget(
      MaterialApp(
        home: SettingsScreen(
          store: store,
          aiConnectionCheck: (settings) async {
            checked = settings;
            return const AiConnectionResult(
              ok: true,
              message: 'Works · 1.2s · "Please fix the bug"',
            );
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    await _openTab(tester, 'AI Editing');

    final button = find.byKey(const Key('ai-test-button'));
    await tester.ensureVisible(button);
    await tester.tap(button);
    await tester.pumpAndSettle();

    expect(checked!.model, 'deepseek-flash');
    expect(checked!.apiKey, 'sk-test');
    expect(find.textContaining('Works · 1.2s'), findsOneWidget);
  });

  testWidgets('ai editing tab: a base endpoint shows the URL actually '
      'called', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final store = SettingsStore();
    await store.setAiEnabled(true);
    await store.setAiProvider('custom');
    _useTallViewport(tester);
    await tester.pumpWidget(MaterialApp(home: SettingsScreen(store: store)));
    await tester.pumpAndSettle();
    await _openTab(tester, 'AI Editing');

    await tester.enterText(
      find.byKey(const Key('ai-endpoint-field')),
      'http://192.168.1.50:8000/v1',
    );
    await tester.pumpAndSettle();
    expect(
      find.text('Calls: http://192.168.1.50:8000/v1/chat/completions'),
      findsOneWidget,
    );

    // A full URL needs no explanation.
    await tester.enterText(
      find.byKey(const Key('ai-endpoint-field')),
      'http://192.168.1.50:8000/v1/chat/completions',
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('Calls:'), findsNothing);
  });

  testWidgets('vpn tab: the profile name is editable (the VPN '
      "notification's title)", (tester) async {
    SharedPreferences.setMockInitialValues({});
    final store = SettingsStore();
    await store.setVpnConfig('client\nremote 1.2.3.4');
    await store.setVpnName('mfs:65');
    _useTallViewport(tester);
    await tester.pumpWidget(
      MaterialApp(
        home: SettingsScreen(store: store, vpnController: VpnController()),
      ),
    );
    await tester.pumpAndSettle();
    await _openTab(tester, 'VPN');

    final field = find.byKey(const Key('vpn-name-field'));
    expect(tester.widget<TextField>(field).controller!.text, 'mfs:65');
    await tester.enterText(field, 'Office VPN');
    await tester.pumpAndSettle();
    expect(await store.loadVpnName(), 'Office VPN');
    expect(find.text('VPN — Office VPN'), findsOneWidget);
  });
}
