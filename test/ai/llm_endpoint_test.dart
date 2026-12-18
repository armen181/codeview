import 'package:flutter_test/flutter_test.dart';

import 'package:codeview/ai/ai_providers.dart';

void main() {
  group('normalizeLlmEndpoint — OpenAI-compatible', () {
    String n(String s) =>
        normalizeLlmEndpoint(s, AiWireFormat.openAiCompatible);

    test('full URLs stay exactly as typed', () {
      for (final url in [
        'https://api.deepseek.com/v1/chat/completions',
        'https://generativelanguage.googleapis.com/v1beta/openai/chat/completions',
        'http://host:4000/chat/completions',
      ]) {
        expect(n(url), url);
      }
    });

    test('a base address gets the chat path', () {
      expect(
        n('http://192.168.1.50:8000'),
        'http://192.168.1.50:8000/v1/chat/completions',
      );
      expect(
        n('http://192.168.1.50:8000/'),
        'http://192.168.1.50:8000/v1/chat/completions',
      );
      expect(
        n('http://192.168.1.50:8000/v1'),
        'http://192.168.1.50:8000/v1/chat/completions',
      );
      expect(
        n('https://opencode.ai/zen/go/v1/'),
        'https://opencode.ai/zen/go/v1/chat/completions',
      );
      expect(
        n('https://openrouter.ai/api/v1'),
        'https://openrouter.ai/api/v1/chat/completions',
      );
      expect(
        n('  http://box.lan:1234/v1  '),
        'http://box.lan:1234/v1/chat/completions',
      );
    });

    test('other OpenAI paths are corrected to chat completions', () {
      expect(
        n('http://h:8000/v1/completions'),
        'http://h:8000/v1/chat/completions',
      );
      expect(n('http://h:8000/v1/models'), 'http://h:8000/v1/chat/completions');
    });

    test('empty stays empty', () => expect(n('   '), ''));
  });

  group('normalizeLlmEndpoint — Anthropic', () {
    String n(String s) => normalizeLlmEndpoint(s, AiWireFormat.anthropic);

    test('base addresses get /v1/messages; full URLs stay', () {
      expect(
        n('https://api.anthropic.com'),
        'https://api.anthropic.com/v1/messages',
      );
      expect(
        n('https://api.anthropic.com/v1'),
        'https://api.anthropic.com/v1/messages',
      );
      expect(
        n('https://api.anthropic.com/v1/messages'),
        'https://api.anthropic.com/v1/messages',
      );
    });
  });

  test('the settings use the completed endpoint', () {
    const settings = AiSettings(
      enabled: true,
      providerId: 'custom',
      model: 'm',
      endpoint: 'http://192.168.1.50:8000/v1',
      apiKey: '',
      temperature: 0.2,
    );
    expect(
      settings.effectiveEndpoint,
      'http://192.168.1.50:8000/v1/chat/completions',
    );
  });

  test('the GoProxy preset: OpenAI-compatible, needs a token, endpoint set '
      'by Connect (a base address is completed)', () {
    final goproxy = aiProviderById('goproxy');
    expect(goproxy.id, 'goproxy');
    expect(goproxy.label, 'GoProxy');
    expect(goproxy.wireFormat, AiWireFormat.openAiCompatible);
    expect(goproxy.needsKey, isTrue);
    expect(goproxy.endpointEditable, isTrue);
    const settings = AiSettings(
      enabled: true,
      providerId: 'goproxy',
      model: 'deepseek-v4.1-flash',
      endpoint: 'http://192.168.1.20:4880',
      apiKey: 'gpu_x',
      temperature: 0.2,
    );
    expect(
      settings.effectiveEndpoint,
      'http://192.168.1.20:4880/v1/chat/completions',
    );
  });
}
