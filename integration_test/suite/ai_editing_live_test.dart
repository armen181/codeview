import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'package:codeview/ai/ai_providers.dart';
import 'package:codeview/data/settings_store.dart';

import 'harness.dart';
import 'steps/server_steps.dart';
import 'steps/webview_steps.dart';

const _speechChannel = MethodChannel('codeview/speech');

/// The live AI editing test talks to a REAL LLM endpoint from the device.
///
/// Everything except the API key has a sensible default (the official
/// DeepSeek API — fast and stable). The key is injected at run time with
/// `--dart-define=AI_TEST_API_KEY=...` so it never lands in the repo;
/// without it the test is skipped. Provider/endpoint/model can be
/// overridden (e.g. AI_TEST_PROVIDER=custom + the gateway endpoint).
const String _testApiKey = String.fromEnvironment('AI_TEST_API_KEY');
const String _testProvider = String.fromEnvironment(
  'AI_TEST_PROVIDER',
  defaultValue: 'deepseek',
);
const String _testEndpoint = String.fromEnvironment(
  'AI_TEST_ENDPOINT',
  defaultValue: 'https://api.deepseek.com/v1/chat/completions',
);
const String _testModel = String.fromEnvironment(
  'AI_TEST_MODEL',
  defaultValue: 'deepseek-flash',
);

/// Live end-to-end: existing composer text + dictated instruction ->
/// LLM analysis -> confirmation popup -> Apply replaces the composer.
///
/// Settings are written via [SettingsStore] (like setup_ai_settings_test)
/// and the home screen is forced to reload them by opening/closing
/// Settings — driving the settings UI here would add IME/dropdown flake
/// without testing anything the widget tests don't already cover.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'ai editing: dictated instruction edits existing composer text via the '
    'real LLM',
    timeout: const Timeout(Duration(minutes: 10)),
    (tester) async {
      if (_testApiKey.isEmpty) {
        // The integration_test equivalent of a skipped test.
        // ignore: avoid_print
        print(
          'SKIP: set --dart-define=AI_TEST_API_KEY=... to run the '
          'live LLM editing test.',
        );
        return;
      }

      final h = await DeviceHarness.boot(tester);
      addTearDown(h.dispose);

      // Fake the native speech recognizer at the method-channel boundary
      // (same as voice_input_test.dart): the dictated text is chosen per
      // press by the test.
      var nextDictation = '';
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(_speechChannel, (call) async {
        switch (call.method) {
          case 'isAvailable':
            return true;
          case 'requestPermission':
            return true;
          case 'start':
            Future.delayed(const Duration(milliseconds: 300), () async {
              final codec = const StandardMethodCodec();
              await messenger.handlePlatformMessage(
                _speechChannel.name,
                codec.encodeMethodCall(const MethodCall('onListening')),
                (_) {},
              );
              await messenger.handlePlatformMessage(
                _speechChannel.name,
                codec.encodeMethodCall(MethodCall('onResult', nextDictation)),
                (_) {},
              );
            });
            return {'ok': true};
          case 'stop':
          case 'done':
            return null;
        }
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(_speechChannel, null),
      );

      Future<void> dictate(String text) async {
        nextDictation = text;
        final gesture = await h.tester.startGesture(
          h.tester.getCenter(find.byKey(const Key('voice-input-button'))),
        );
        await h.tester.pump(const Duration(milliseconds: 700));
        await gesture.up();
        await h.tester.pump(const Duration(milliseconds: 300));
      }

      // Write the settings the flow needs, then force the home screen to
      // reload its cache by opening/closing Settings.
      final store = SettingsStore();
      await store.setVoiceEnabled(true);
      await store.setAiEnabled(true);
      await store.setAiProvider(_testProvider);
      await store.setAiModel(_testModel);
      await store.setAiEndpoint(_testEndpoint);
      await store.setAiApiKey(_testApiKey);
      // Apply mode "Always ask": every edit goes through the card next to
      // the dock (deterministic test). Thinking mode on: fast on the
      // official API and required for open-ended edits to produce changes.
      await store.setAiApplyMode(AiApplyMode.ask);
      await store.setAiThinking(true);

      // An opencode-type server whose page has the real composer element.
      final chatUrl = h.mock.baseUrl.resolve('/chat').toString();
      await addServer(h, name: 'Voice Chat', url: chatUrl);
      await waitForServerHit(h, h.mock, '/chat');
      expectNoErrorOverlay(tester);

      await _refreshHomeSettings(h);

      // Dictation 1: seed the composer with the "existing text".
      // Let the freshly loaded webview settle so the read script finds a
      // ready JS context (the first bare run once read before the page
      // was interactive).
      await h.tester.pump(const Duration(seconds: 1));
      await dictate('Please create a report about sales in Europe.');
      await h.pumpUntil(
        () => h.mock.composerTexts.isNotEmpty,
        timeout: const Duration(seconds: 15),
      );
      expect(h.mock.composerTexts.last, contains('sales in Europe'));

      // Dictation 2: the editing instruction. The existing composer text
      // routes the result through the LLM.
      await dictate('Change Europe to Asia.');
      await h.pumpUntil(
        () => find.byKey(const Key('ai-card-apply')).evaluate().isNotEmpty,
        timeout: const Duration(seconds: 120),
      );

      // The card shows the proposed change as a word diff.
      expect(find.byKey(const Key('ai-card-diff')), findsOneWidget);

      // Apply: the composer is replaced with the model's result.
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.byKey(const Key('ai-card-apply')));
      final previousCount = h.mock.composerTexts.length;
      await h.pumpUntil(
        () =>
            h.mock.composerTexts.length > previousCount &&
            !h.mock.composerTexts.last.contains('Europe'),
        timeout: const Duration(seconds: 30),
      );
      expect(h.mock.composerTexts.last, contains('Asia'));

      expect(h.errors, isEmpty);
    },
  );

  testWidgets(
    'ai editing: auto-apply replaces the composer directly without a popup',
    timeout: const Timeout(Duration(minutes: 10)),
    (tester) async {
      if (_testApiKey.isEmpty) {
        // ignore: avoid_print
        print(
          'SKIP: set --dart-define=AI_TEST_API_KEY=... to run the '
          'live LLM editing test.',
        );
        return;
      }

      final h = await DeviceHarness.boot(tester);
      addTearDown(h.dispose);

      var nextDictation = '';
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(_speechChannel, (call) async {
        switch (call.method) {
          case 'isAvailable':
          case 'requestPermission':
            return true;
          case 'start':
            Future.delayed(const Duration(milliseconds: 300), () async {
              final codec = const StandardMethodCodec();
              await messenger.handlePlatformMessage(
                _speechChannel.name,
                codec.encodeMethodCall(const MethodCall('onListening')),
                (_) {},
              );
              await messenger.handlePlatformMessage(
                _speechChannel.name,
                codec.encodeMethodCall(MethodCall('onResult', nextDictation)),
                (_) {},
              );
            });
            return {'ok': true};
          case 'stop':
          case 'done':
            return null;
        }
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(_speechChannel, null),
      );

      Future<void> dictate(String text) async {
        nextDictation = text;
        final gesture = await h.tester.startGesture(
          h.tester.getCenter(find.byKey(const Key('voice-input-button'))),
        );
        await h.tester.pump(const Duration(milliseconds: 700));
        await gesture.up();
        await h.tester.pump(const Duration(milliseconds: 300));
      }

      // Apply mode "Always": edits must land directly, no card.
      final store = SettingsStore();
      await store.setVoiceEnabled(true);
      await store.setAiEnabled(true);
      await store.setAiProvider(_testProvider);
      await store.setAiModel(_testModel);
      await store.setAiEndpoint(_testEndpoint);
      await store.setAiApiKey(_testApiKey);
      await store.setAiApplyMode(AiApplyMode.always);
      await store.setAiThinking(true);

      final chatUrl = h.mock.baseUrl.resolve('/chat').toString();
      await addServer(h, name: 'Voice Chat', url: chatUrl);
      await waitForServerHit(h, h.mock, '/chat');
      expectNoErrorOverlay(tester);

      await _refreshHomeSettings(h);
      await h.tester.pump(const Duration(seconds: 1));

      // Seed the composer.
      await dictate('Please create a report about sales in Europe.');
      await h.pumpUntil(() => h.mock.composerTexts.isNotEmpty);
      expect(h.mock.composerTexts.last, contains('sales in Europe'));

      // Dictate the edit: must be applied directly — the composer changes
      // and no confirmation popup ever appears.
      final before = h.mock.composerTexts.length;
      await dictate('Change Europe to Asia.');
      await h.pumpUntil(
        () =>
            h.mock.composerTexts.length > before &&
            h.mock.composerTexts.last.contains('Asia') &&
            !h.mock.composerTexts.last.contains('Europe'),
        timeout: const Duration(seconds: 120),
      );
      expect(
        find.byKey(const Key('ai-card-apply')).evaluate(),
        isEmpty,
        reason: 'Always apply must not show the confirm card',
      );

      expect(h.errors, isEmpty);
    },
  );
}

/// Opens and closes Settings so the home screen re-reads its settings
/// cache (it only reloads after the Settings route pops).
Future<void> _refreshHomeSettings(DeviceHarness h) async {
  await openDrawer(h);
  await h.pumpUntil(
    () => find.byKey(const Key('settings-button')).evaluate().isNotEmpty,
  );
  await h.tester.tap(find.byKey(const Key('settings-button')));
  await h.pumpUntil(
    () => find.byKey(const Key('voice-enabled-toggle')).evaluate().isNotEmpty,
  );
  await h.tester.pageBack();
  await h.pumpUntil(
    () => find.byKey(const Key('voice-input-button')).evaluate().isNotEmpty,
  );
}
