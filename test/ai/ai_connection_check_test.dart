import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:codeview/ai/ai_connection_check.dart';
import 'package:codeview/ai/ai_providers.dart';
import 'package:codeview/ai/llm_client.dart';

class _FakeClient implements LlmClient {
  _FakeClient(this.reply);

  /// Returns the raw reply, or throws it when it is an exception.
  final Object reply;
  LlmRequest? request;

  @override
  Future<String> complete(LlmRequest request) async {
    this.request = request;
    final r = reply;
    if (r is Exception) throw r;
    return r as String;
  }
}

AiSettings _settings({String apiKey = 'sk-test'}) => AiSettings(
  enabled: true,
  providerId: 'deepseek',
  model: 'deepseek-flash',
  endpoint: '',
  apiKey: apiKey,
  temperature: 0.2,
);

void main() {
  test('a working model passes and shows what it did', () async {
    final client = _FakeClient(
      '{"action":"modify","change_type":"spelling","summary":"Fixed a typo",'
      '"confidence":0.97,"reasoning":"","question":"","options":[],'
      '"result":"Please fix the bug"}',
    );
    final result = await checkAiConnection(_settings(), client: client);
    expect(result.ok, isTrue);
    expect(result.message, startsWith('Works'));
    expect(result.message, contains('Please fix the bug'));
    // The real pipeline ran: the sample text and instruction were sent.
    final user = client.request!.messages.last.content;
    expect(user, contains(kAiCheckText));
    expect(user, contains(kAiCheckInstruction));
  });

  test('reachable, but the reply is not the JSON the app needs', () async {
    final result = await checkAiConnection(
      _settings(),
      client: _FakeClient('Sure! Here is the fixed text: Please fix the bug'),
    );
    expect(result.ok, isFalse);
    expect(result.message, startsWith('Connected, but'));
    expect(result.message, contains('another model'));
  });

  test('a provider error (bad key, unreachable…) is shown as is', () async {
    final result = await checkAiConnection(
      _settings(),
      client: _FakeClient(const LlmFailure('HTTP 401: invalid API key')),
    );
    expect(result.ok, isFalse);
    expect(result.message, contains('401'));
  });

  test('missing configuration is reported without any request', () async {
    final client = _FakeClient('unused');
    final result = await checkAiConnection(
      _settings(apiKey: ''),
      client: client,
    );
    expect(result.ok, isFalse);
    expect(result.message, contains('API key'));
    expect(client.request, isNull);
  });

  group('a 404 explains itself', () {
    const notFound = LlmFailure(
      'The LLM provider returned HTTP 404 at http://h/v1/chat/completions: '
      '{"error":"not found"}',
    );

    test('unknown model: lists what the server offers', () async {
      final result = await checkAiConnection(
        _settings(),
        client: _FakeClient(notFound),
        listModels: (_) async => ['qwen3-32b', 'llama3.1-8b'],
      );
      expect(result.ok, isFalse);
      expect(result.message, contains('deepseek-flash'));
      expect(result.message, contains('not available'));
      expect(result.message, contains('qwen3-32b, llama3.1-8b'));
    });

    test('model exists: the path is the problem', () async {
      final result = await checkAiConnection(
        _settings(),
        client: _FakeClient(notFound),
        listModels: (_) async => ['deepseek-flash'],
      );
      expect(result.message, contains('check the endpoint'));
    });

    test('no model list: points at both suspects', () async {
      final result = await checkAiConnection(
        _settings(),
        client: _FakeClient(notFound),
        listModels: (_) async => const [],
      );
      expect(result.message, contains('endpoint'));
      expect(result.message, contains('model'));
    });
  });

  test('listLlmModels reads the server\'s /models list', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    String? path, auth;
    server.listen((request) async {
      path = request.uri.path;
      auth = request.headers.value('authorization');
      request.response
        ..headers.contentType = ContentType.json
        ..write('{"data":[{"id":"qwen3-32b"},{"id":"llama3.1-8b"}]}');
      await request.response.close();
    });
    final ids = await listLlmModels(
      AiSettings(
        enabled: true,
        providerId: 'custom',
        model: 'x',
        endpoint: 'http://127.0.0.1:${server.port}/v1',
        apiKey: 'sk-test',
        temperature: 0.2,
      ),
    );
    expect(ids, ['qwen3-32b', 'llama3.1-8b']);
    expect(path, '/v1/models');
    expect(auth, 'Bearer sk-test');
  });
}
