import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:codeview/ai/ai_providers.dart';
import 'package:codeview/data/settings_store.dart';

/// DeepSeek ended two model names; who saved one keeps working.
void main() {
  const store = SettingsStore();

  Future<String> loaded(
    String model, {
    String provider = 'deepseek',
    String endpoint = '',
  }) async {
    SharedPreferences.setMockInitialValues({});
    await store.setAiProvider(provider);
    await store.setAiModel(model);
    await store.setAiEndpoint(endpoint);
    return store.loadAiModel();
  }

  test('an ended DeepSeek name becomes the current one', () async {
    expect(await loaded('deepseek-chat'), 'deepseek-flash');
    expect(await loaded('deepseek-reasoner'), 'deepseek-flash');
    expect(await loaded('deepseek-v4-pro'), 'deepseek-v4-pro');
    // What Settings saves when DeepSeek is chosen.
    expect(
      await loaded(
        'deepseek-chat',
        endpoint: aiProviderById('deepseek').defaultEndpoint,
      ),
      'deepseek-flash',
    );
  });

  test('elsewhere the name means what that server says', () async {
    expect(await loaded('deepseek-chat', provider: 'custom'), 'deepseek-chat');
    expect(
      await loaded('deepseek-chat', endpoint: 'http://pc:4000/v1'),
      'deepseek-chat',
    );
  });
}
