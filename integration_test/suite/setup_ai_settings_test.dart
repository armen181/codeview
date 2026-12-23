import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'package:codeview/ai/ai_providers.dart';
import 'package:codeview/data/settings_store.dart';

/// The provider, endpoint, model and key for the AI editing setup. The
/// key is injected at run time via `--dart-define=AI_API_KEY=...` (see
/// tool/setup_ai.sh) so it never lands in the repo.
const String _apiKey = String.fromEnvironment('AI_API_KEY');
const String _provider = String.fromEnvironment(
  'AI_PROVIDER',
  defaultValue: 'deepseek',
);
const String _endpoint = String.fromEnvironment(
  'AI_ENDPOINT',
  defaultValue: 'https://api.deepseek.com/v1/chat/completions',
);
const String _model = String.fromEnvironment(
  'AI_MODEL',
  defaultValue: 'deepseek-flash',
);

/// "When AI changes your text": ask | smart | always (default smart).
const String _applyModeName = String.fromEnvironment(
  'AI_APPLY_MODE',
  defaultValue: 'smart',
);

AiApplyMode get _applyMode => AiApplyMode.values.firstWhere(
  (m) => m.name == _applyModeName,
  orElse: () => AiApplyMode.smart,
);

/// Writes the AI Editing settings into the device prefs WITHOUT pumping
/// the app (live webviews corrupt runs, same as setup_real_servers_test).
///
/// Apply mode Smart by default (light fixes apply silently with Undo,
/// everything else shows the card next to the dock); AI_APPLY_MODE=ask
/// makes every edit go through the card. Changeable in Settings later.
///
/// Run standalone: tool/setup_ai.sh (or flutter test ... -d `<id>`
/// --dart-define=AI_API_KEY=...).
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  test('setup AI editing settings on device', () async {
    final store = SettingsStore();
    await store.setAiEnabled(true);
    await store.setAiProvider(_provider);
    await store.setAiModel(_model);
    await store.setAiEndpoint(_endpoint);
    await store.setAiApiKey(_apiKey);
    await store.setAiTemperature(0.2);
    await store.setAiApplyMode(_applyMode);
    // Thinking mode on: on the official DeepSeek API it is fast (~1s) and
    // makes open-ended edits actually produce changes.
    await store.setAiThinking(true);
    // The mic must be visible for the assistant to be usable.
    await store.setVoiceEnabled(true);

    debugPrint(
      'AI settings on device: provider=$_provider model=$_model '
      'endpoint=$_endpoint applyMode=${_applyMode.name} '
      'key=${_apiKey.isEmpty ? '(empty)' : '(set)'}',
    );
    expect(await store.loadAiEnabled(), isTrue);
    expect(await store.loadAiProvider(), _provider);
    expect(await store.loadAiModel(), _model);
    expect(await store.loadAiEndpoint(), _endpoint);
    expect(await store.loadAiApiKey(), _apiKey);
    expect(await store.loadAiApplyMode(), _applyMode);
    expect(await store.loadAiThinking(), isTrue);
    expect(await store.loadVoiceEnabled(), isTrue);
  });
}
