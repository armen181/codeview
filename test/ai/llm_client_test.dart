import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:codeview/ai/ai_providers.dart';
import 'package:codeview/ai/llm_client.dart';

LlmRequest _request() => LlmRequest(
  endpoint: 'https://example.test/v1/chat/completions',
  model: 'deepseek-v4-flash',
  apiKey: 'secret-key',
  temperature: 0.2,
  messages: const [
    LlmMessage('system', 'You are an assistant.'),
    LlmMessage('user', 'Existing Text:\nhello\n\nVoice Instruction:\nedit'),
  ],
);

Matcher _failure(String part) =>
    isA<LlmFailure>().having((e) => e.message, 'message', contains(part));

void main() {
  group('buildOpenAiChatBody', () {
    test('maps messages, model, temperature', () {
      final body = buildOpenAiChatBody(_request());
      expect(body['model'], 'deepseek-v4-flash');
      expect(body['temperature'], 0.2);
      final messages = body['messages'] as List;
      expect(messages, hasLength(2));
      expect((messages.first as Map)['role'], 'system');
      expect((messages.last as Map)['content'], contains('Voice Instruction:'));
    });

    test('omits thinking params for providers without a knob', () {
      final body = buildOpenAiChatBody(_request());
      expect(body.containsKey('enable_thinking'), isFalse);
      expect(body.containsKey('chat_template_kwargs'), isFalse);
    });

    test('switches thinking off the way DeepSeek documents it', () {
      Map<String, Object?> body({required bool thinking}) =>
          buildOpenAiChatBody(
            LlmRequest(
              endpoint: 'https://example.test',
              model: 'm',
              apiKey: '',
              temperature: 0.2,
              thinkingStyle: aiProviderById('deepseek').thinkingStyle,
              thinking: thinking,
              messages: const [LlmMessage('user', 'hi')],
            ),
          );
      // Left out, or unknown to it: DeepSeek thinks.
      expect(body(thinking: false)['thinking'], {'type': 'disabled'});
      expect(body(thinking: true)['thinking'], {'type': 'enabled'});
    });

    test('sends chat_template_kwargs for vLLM-style providers', () {
      final body = buildOpenAiChatBody(
        LlmRequest(
          endpoint: 'https://example.test',
          model: 'm',
          apiKey: '',
          temperature: 0.2,
          thinkingStyle: AiThinkingStyle.chatTemplateKwargs,
          thinking: true,
          messages: const [LlmMessage('user', 'hi')],
        ),
      );
      final kwargs = body['chat_template_kwargs'] as Map;
      expect(kwargs['enable_thinking'], isTrue);
      expect(body.containsKey('enable_thinking'), isFalse);
    });
  });

  group('parseOpenAiChatContent', () {
    test('extracts the assistant text', () {
      final text = parseOpenAiChatContent(
        '{"choices":[{"message":{"role":"assistant","content":"updated '
        'text"}}]}',
      );
      expect(text, 'updated text');
    });

    test('a cut-off or declined answer says so', () {
      String body(String reason) =>
          '{"choices":[{"finish_reason":"$reason",'
          '"message":{"content":"half an ans"}}]}';
      expect(
        () => parseOpenAiChatContent(body('length')),
        throwsA(_failure('cut off')),
      );
      expect(
        () => parseOpenAiChatContent(body('content_filter')),
        throwsA(_failure('declined')),
      );
      expect(parseOpenAiChatContent(body('stop')), 'half an ans');
    });

    test('throws on missing choices', () {
      expect(
        () => parseOpenAiChatContent('{"choices":[]}'),
        throwsA(isA<LlmFailure>()),
      );
    });

    test('throws on empty content', () {
      expect(
        () => parseOpenAiChatContent('{"choices":[{"message":{}}]}'),
        throwsA(isA<LlmFailure>()),
      );
    });

    test('throws on non-JSON', () {
      expect(
        () => parseOpenAiChatContent('not json'),
        throwsA(isA<LlmFailure>()),
      );
    });
  });

  group('buildAnthropicMessagesBody', () {
    test('splits system into its own field', () {
      final body = buildAnthropicMessagesBody(_request());
      expect(body['model'], 'deepseek-v4-flash');
      // The current Claude models refuse a temperature, and their thinking
      // counts towards the limit.
      expect(body, isNot(contains('temperature')));
      expect(body['max_tokens'], kAnthropicMaxTokens);
      expect(body['system'], 'You are an assistant.');
      final messages = body['messages'] as List;
      expect(messages, hasLength(1));
      expect((messages.first as Map)['role'], 'user');
    });
  });

  group('parseAnthropicContent', () {
    test('extracts the first text block', () {
      final text = parseAnthropicContent(
        '{"content":[{"type":"text","text":"updated text"}]}',
      );
      expect(text, 'updated text');
    });

    test('a thinking block before the text is skipped', () {
      expect(
        parseAnthropicContent(
          '{"stop_reason":"end_turn","content":['
          '{"type":"thinking","thinking":""},{"type":"text","text":"done"}]}',
        ),
        'done',
      );
    });

    test('a cut-off or declined answer says so', () {
      expect(
        () => parseAnthropicContent(
          '{"stop_reason":"max_tokens",'
          '"content":[{"type":"text","text":"half an ans"}]}',
        ),
        throwsA(_failure('cut off')),
      );
      expect(
        () => parseAnthropicContent('{"stop_reason":"refusal","content":[]}'),
        throwsA(_failure('declined')),
      );
    });

    test('throws when no text block exists', () {
      expect(
        () => parseAnthropicContent('{"content":[{"type":"thinking"}]}'),
        throwsA(isA<LlmFailure>()),
      );
    });

    test('throws on non-JSON', () {
      expect(() => parseAnthropicContent('nope'), throwsA(isA<LlmFailure>()));
    });
  });

  test('the default models are ids the providers list', () {
    // Each checked against the provider's documentation (December 2026).
    expect(
      {
        for (final p in kAiProviders)
          if (p.defaultModel.isNotEmpty) p.id: p.defaultModel,
      },
      {
        'openai': 'gpt-6.2-sol',
        'anthropic': 'claude-sonnet-5-6',
        'gemini': 'gemini-3.8-flash',
        'deepseek': 'deepseek-flash',
        'openrouter': 'qwen/qwen3-32b',
      },
    );
  });

  group('HTTP transport (local server)', () {
    test(
      'OpenAI-compatible client sends the request and parses the reply',
      () async {
        final server = await _startServer((request, body) async {
          final decoded = jsonDecode(body) as Map<String, Object?>;
          // Echo back a chat-completions response built from the request.
          final messages = decoded['messages'] as List;
          return (
            200,
            jsonEncode({
              'choices': [
                {
                  'message': {
                    'role': 'assistant',
                    'content': 'Echo: ${(messages.last as Map)['content']}',
                  },
                },
              ],
            }),
          );
        });
        addTearDown(server.close);
        final client = OpenAiCompatibleLlmClient();
        final text = await client.complete(
          LlmRequest(
            endpoint: _endpoint(server),
            model: 'm',
            apiKey: '',
            temperature: 0.1,
            messages: const [LlmMessage('user', 'hi')],
          ),
        );
        expect(text, 'Echo: hi');
      },
    );

    test('Anthropic client parses a /v1/messages response', () async {
      HttpHeaders? sent;
      final server = await _startServer((request, body) async {
        sent = request.headers;
        final decoded = jsonDecode(body) as Map<String, Object?>;
        expect(decoded['system'], isA<String>());
        return (
          200,
          jsonEncode({
            'content': [
              {'type': 'text', 'text': 'anthropic says hi'},
            ],
          }),
        );
      });
      addTearDown(server.close);
      final client = AnthropicLlmClient();
      final text = await client.complete(
        LlmRequest(
          endpoint: _endpoint(server),
          model: 'm',
          apiKey: 'sk-test',
          temperature: 0.1,
          messages: const [
            LlmMessage('system', 'sys'),
            LlmMessage('user', 'hi'),
          ],
        ),
      );
      expect(text, 'anthropic says hi');
      expect(sent!.value('x-api-key'), 'sk-test');
      expect(sent!.value('authorization'), isNull);
      expect(sent!.value('anthropic-version'), '2023-06-01');
    });

    test('a model that refuses the temperature is asked without it', () async {
      final temperatures = <Object?>[];
      final keys = <String?>[];
      final server = await _startServer((request, body) async {
        final decoded = jsonDecode(body) as Map<String, Object?>;
        temperatures.add(decoded['temperature']);
        keys.add(request.headers.value('authorization'));
        return decoded.containsKey('temperature')
            ? (
                400,
                '{"error":{"message":"Unsupported value: temperature does '
                    'not support 0.1 with this model."}}',
              )
            : (200, '{"choices":[{"message":{"content":"ok"}}]}');
      });
      addTearDown(server.close);
      final client = OpenAiCompatibleLlmClient();
      final request = LlmRequest(
        endpoint: _endpoint(server),
        model: 'm',
        apiKey: 'sk-test',
        temperature: 0.1,
        messages: const [LlmMessage('user', 'hi')],
      );
      expect(await client.complete(request), 'ok');
      expect(await client.complete(request), 'ok');
      // Learned with the first request.
      expect(temperatures, [0.1, null, null]);
      expect(keys.toSet(), {'Bearer sk-test'});
    });

    test('another bad request is not repeated', () async {
      var requests = 0;
      final server = await _startServer((request, body) async {
        requests++;
        return (400, '{"error":{"message":"Unknown model"}}');
      });
      addTearDown(server.close);
      await expectLater(
        OpenAiCompatibleLlmClient().complete(
          LlmRequest(
            endpoint: _endpoint(server),
            model: 'm',
            apiKey: '',
            temperature: 0.1,
            messages: const [LlmMessage('user', 'hi')],
          ),
        ),
        throwsA(_failure('Unknown model')),
      );
      expect(requests, 1);
    });

    test(
      'non-2xx responses surface as an LlmFailure with the status',
      () async {
        final server = await _startServer(
          (request, body) async => (401, jsonEncode({'error': 'bad key'})),
        );
        addTearDown(server.close);
        final client = OpenAiCompatibleLlmClient();
        await expectLater(
          client.complete(
            LlmRequest(
              endpoint: _endpoint(server),
              model: 'm',
              apiKey: 'wrong',
              temperature: 0.1,
              messages: const [LlmMessage('user', 'hi')],
            ),
          ),
          throwsA(
            isA<LlmFailure>().having(
              (e) => e.message,
              'message',
              contains('401'),
            ),
          ),
        );
      },
    );

    test('unreachable endpoints surface as an LlmFailure', () async {
      final client = OpenAiCompatibleLlmClient();
      await expectLater(
        client.complete(
          LlmRequest(
            endpoint: 'http://127.0.0.1:1/v1/chat/completions',
            model: 'm',
            apiKey: '',
            temperature: 0.1,
            messages: const [LlmMessage('user', 'hi')],
          ),
        ),
        throwsA(isA<LlmFailure>()),
      );
    });

    test('retries once when the keep-alive connection is stale', () async {
      var attempts = 0;
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((request) async {
        await request.drain<void>();
        attempts++;
        if (attempts == 1) {
          // Kill the connection without a response — like a pooled
          // keep-alive socket the server closed while idle.
          final socket = await request.response.detachSocket();
          socket.destroy();
        } else {
          request.response
            ..headers.contentType = ContentType.json
            ..write(
              jsonEncode({
                'choices': [
                  {
                    'message': {'role': 'assistant', 'content': 'retried ok'},
                  },
                ],
              }),
            );
          await request.response.close();
        }
      });
      addTearDown(server.close);

      final client = OpenAiCompatibleLlmClient();
      final text = await client.complete(
        LlmRequest(
          endpoint: _endpoint(server),
          model: 'm',
          apiKey: '',
          temperature: 0.1,
          messages: const [LlmMessage('user', 'hi')],
        ),
      );
      expect(text, 'retried ok');
      expect(attempts, 2);
    });
  });

  test('an HTTP error names the URL that was called', () async {
    final server = await _startServer(
      (request, body) async => (404, '{"detail":"Not Found"}'),
    );
    addTearDown(() => server.close(force: true));
    final endpoint = '${_endpoint(server)}/v1/chat/completions';
    try {
      await OpenAiCompatibleLlmClient().complete(
        LlmRequest(
          endpoint: endpoint,
          model: 'm',
          apiKey: 'sk-secret',
          temperature: 0.1,
          messages: const [LlmMessage('user', 'hi')],
        ),
      );
      fail('expected an LlmFailure');
    } on LlmFailure catch (e) {
      expect(e.message, contains('HTTP 404'));
      expect(e.message, contains(endpoint));
      expect(e.message, contains('Not Found'));
      expect(e.message, isNot(contains('sk-secret')));
    }
  });

  group('self-signed HTTPS (LAN servers)', () {
    test('cloud providers keep full certificate checks; only LAN hosts may '
        'present untrusted certificates', () {
      // Capture the certificate policy the client factory installs.
      final capture = _CapturingHttpClient();
      HttpOverrides.runZoned(
        createLanTolerantHttpClient,
        createHttpClient: (_) => capture,
      );
      final allow = capture.badCertificateCallback!;
      bool allows(String host) => allow(_FakeCert(), host, 443);

      // The API key travels in these requests: a MITM cert must fail.
      expect(allows('api.openai.com'), isFalse);
      expect(allows('api.anthropic.com'), isFalse);
      expect(allows('api.deepseek.com'), isFalse);
      // Ollama / LM Studio / vLLM on the LAN commonly self-sign.
      expect(allows('192.168.1.20'), isTrue);
      expect(allows('localhost'), isTrue);
    });

    test('client accepts the self-signed certificate', () async {
      final certDir = await Directory.systemTemp.createTemp('llm-cert');
      try {
        final result = await Process.run('openssl', [
          'req',
          '-x509',
          '-newkey',
          'rsa:2048',
          '-nodes',
          '-keyout',
          '${certDir.path}/key.pem',
          '-out',
          '${certDir.path}/cert.pem',
          '-days',
          '2',
          '-subj',
          '/CN=127.0.0.1',
          '-addext',
          'subjectAltName=IP:127.0.0.1',
        ]);
        if (result.exitCode != 0) {
          fail('openssl unavailable: ${result.stderr}');
        }
        final context = SecurityContext()
          ..useCertificateChain('${certDir.path}/cert.pem')
          ..usePrivateKey('${certDir.path}/key.pem');
        final server = await HttpServer.bindSecure('127.0.0.1', 0, context);
        server.listen((request) async {
          await request.drain<void>();
          request.response
            ..headers.contentType = ContentType.json
            ..write(
              jsonEncode({
                'choices': [
                  {
                    'message': {
                      'role': 'assistant',
                      'content': 'hello from self-signed',
                    },
                  },
                ],
              }),
            );
          await request.response.close();
        });
        addTearDown(() => server.close(force: true));

        final text = await OpenAiCompatibleLlmClient().complete(
          LlmRequest(
            endpoint: 'https://${server.address.host}:${server.port}/v1/chat',
            model: 'm',
            apiKey: '',
            temperature: 0.1,
            messages: const [LlmMessage('user', 'hi')],
          ),
        );
        expect(text, 'hello from self-signed');
      } finally {
        await certDir.delete(recursive: true);
      }
    });
  });
}

typedef _ServerHandler =
    Future<(int, String)> Function(HttpRequest request, String body);

String _endpoint(HttpServer server) =>
    'http://${server.address.address}:${server.port}';

Future<HttpServer> _startServer(_ServerHandler handler) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  server.listen((request) async {
    final body = await utf8.decoder.bind(request).join();
    try {
      final (status, responseBody) = await handler(request, body);
      request.response
        ..statusCode = status
        ..headers.contentType = ContentType.json
        ..write(responseBody);
    } catch (_) {
      request.response.statusCode = 500;
      request.response.write('{}');
    } finally {
      await request.response.close();
    }
  });
  return server;
}

/// Records the certificate policy set on a client (everything else unused).
class _CapturingHttpClient implements HttpClient {
  @override
  bool Function(X509Certificate cert, String host, int port)?
  badCertificateCallback;

  @override
  Duration? connectionTimeout;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeCert implements X509Certificate {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
