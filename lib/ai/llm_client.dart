import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:codeview/ai/ai_providers.dart';
import 'package:codeview/utils/tls_trust.dart';

/// Minimal chat-completions message.
class LlmMessage {
  const LlmMessage(this.role, this.content);

  final String role;
  final String content;
}

/// What a provider call needs: endpoint, model, optional key,
/// temperature and the messages (system + user).
class LlmRequest {
  const LlmRequest({
    required this.endpoint,
    required this.model,
    required this.apiKey,
    required this.temperature,
    required this.messages,
    this.thinkingStyle = AiThinkingStyle.none,
    this.thinking = false,
  });

  final String endpoint;
  final String model;
  final String apiKey;
  final double temperature;
  final List<LlmMessage> messages;

  /// How (if at all) to pass [thinking] to the provider; when
  /// [AiThinkingStyle.none] nothing is sent.
  final AiThinkingStyle thinkingStyle;

  /// Whether thinking mode should be ON. Only sent when
  /// [thinkingStyle] is set.
  final bool thinking;
}

/// A user-presentable failure from an LLM call (configuration, network,
/// HTTP status or malformed response). Never contains the API key.
class LlmFailure implements Exception {
  const LlmFailure(this.message, {this.status});

  final String message;

  /// The HTTP status, when the provider answered with an error.
  final int? status;

  @override
  String toString() => message;
}

/// Completion client for one wire format. Implementations only depend on
/// `dart:io` — no extra packages (AGENTS.md constraint).
abstract class LlmClient {
  /// Sends [request] and returns the model's raw text content.
  /// Throws [LlmFailure] on any error.
  Future<String> complete(LlmRequest request);
}

/// OpenAI chat-completions wire format. Used by OpenAI, DeepSeek,
/// OpenRouter, Gemini (official OpenAI-compatible endpoint), Ollama,
/// LM Studio, vLLM and custom/local endpoints.
class OpenAiCompatibleLlmClient extends _HttpLlmClient {
  OpenAiCompatibleLlmClient();

  /// "endpoint model" pairs that take no temperature (reasoning models).
  final Set<String> _fixedTemperature = {};

  @override
  Future<String> complete(LlmRequest request) async {
    final target = '${request.endpoint} ${request.model}';
    Future<String> send({required bool temperature}) async =>
        parseOpenAiChatContent(
          await _postJson(
            endpoint: request.endpoint,
            headers: {
              if (request.apiKey.isNotEmpty)
                'Authorization': 'Bearer ${request.apiKey}',
            },
            body: buildOpenAiChatBody(request, temperature: temperature),
          ),
        );
    if (_fixedTemperature.contains(target)) return send(temperature: false);
    try {
      return await send(temperature: true);
    } on LlmFailure catch (e) {
      // Some models refuse the setting instead of ignoring it: leave it
      // out, now and from now on.
      if (e.status != 400 || !e.message.contains('temperature')) rethrow;
    }
    final answer = await send(temperature: false);
    _fixedTemperature.add(target);
    return answer;
  }
}

/// Anthropic's native `/v1/messages` wire format.
class AnthropicLlmClient extends _HttpLlmClient {
  AnthropicLlmClient();

  @override
  Future<String> complete(LlmRequest request) async {
    final text = await _postJson(
      endpoint: request.endpoint,
      headers: {
        // Not Authorization: Bearer, which is for OAuth tokens only.
        if (request.apiKey.isNotEmpty) 'x-api-key': request.apiKey,
        'anthropic-version': '2023-06-01',
      },
      body: buildAnthropicMessagesBody(request),
    );
    return parseAnthropicContent(text);
  }
}

// ---- Request builders (pure, unit-tested) --------------------------------

Map<String, Object?> buildOpenAiChatBody(
  LlmRequest request, {
  bool temperature = true,
}) => {
  'model': request.model,
  if (temperature) 'temperature': request.temperature,
  'messages': [
    for (final message in request.messages)
      {'role': message.role, 'content': message.content},
  ],
  // Thinking-mode control, only for providers with a knob for it.
  ...switch (request.thinkingStyle) {
    AiThinkingStyle.none => const <String, Object?>{},
    AiThinkingStyle.deepSeek => {
      'thinking': {'type': request.thinking ? 'enabled' : 'disabled'},
    },
    AiThinkingStyle.chatTemplateKwargs => {
      'chat_template_kwargs': {'enable_thinking': request.thinking},
    },
  },
};

/// Room for the whole edited text AND the model's thinking, which counts
/// too (the current models always think).
const int kAnthropicMaxTokens = 16000;

/// No temperature: the current Claude models answer HTTP 400 to one.
Map<String, Object?> buildAnthropicMessagesBody(LlmRequest request) => {
  'model': request.model,
  'max_tokens': kAnthropicMaxTokens,
  'system': request.messages
      .where((m) => m.role == 'system')
      .map((m) => m.content)
      .join('\n\n'),
  'messages': [
    for (final message in request.messages.where((m) => m.role != 'system'))
      {'role': message.role, 'content': message.content},
  ],
};

// ---- Response parsers (pure, unit-tested) --------------------------------

/// Half an answer must never replace the user's text.
const LlmFailure _cutOff = LlmFailure(
  "The AI's answer was cut off: the text is too long for this model.",
);
const LlmFailure _declined = LlmFailure('The AI declined this request.');

/// Extracts the assistant text from an OpenAI chat-completions response.
String parseOpenAiChatContent(String body) {
  final decoded = _decodeJsonObject(body, 'provider response');
  final choices = decoded['choices'];
  if (choices is! List || choices.isEmpty) {
    throw const LlmFailure('Malformed response: no "choices" array.');
  }
  final first = choices.first;
  if (first is! Map) {
    throw const LlmFailure('Malformed response: empty choice.');
  }
  switch (first['finish_reason']) {
    case 'length':
      throw _cutOff;
    case 'content_filter':
      throw _declined;
  }
  final message = first['message'];
  if (message is! Map) {
    throw const LlmFailure('Malformed response: missing message.');
  }
  final content = message['content'];
  if (content is String && content.trim().isNotEmpty) return content;
  throw const LlmFailure('Malformed response: empty message content.');
}

/// Extracts the assistant text from an Anthropic /v1/messages response.
String parseAnthropicContent(String body) {
  final decoded = _decodeJsonObject(body, 'provider response');
  switch (decoded['stop_reason']) {
    case 'max_tokens' || 'model_context_window_exceeded':
      throw _cutOff;
    case 'refusal':
      throw _declined;
  }
  final blocks = decoded['content'];
  if (blocks is! List) {
    throw const LlmFailure('Malformed response: missing content blocks.');
  }
  for (final block in blocks) {
    if (block is Map && block['type'] == 'text' && block['text'] is String) {
      final text = block['text'] as String;
      if (text.trim().isNotEmpty) return text;
    }
  }
  throw const LlmFailure('Malformed response: no text content.');
}

Map<String, Object?> _decodeJsonObject(String body, String what) {
  try {
    final decoded = jsonDecode(body);
    if (decoded is Map<String, Object?>) return decoded;
  } on FormatException {
    throw LlmFailure('Malformed $what: not valid JSON.');
  }
  throw LlmFailure('Malformed $what: not an object.');
}

// ---- Shared HTTP plumbing ------------------------------------------------

/// Creates the [HttpClient] for LLM calls. Untrusted HTTPS certificates
/// (self-signed, expired, unknown CA) are accepted ONLY for private-network
/// hosts — LAN endpoints (Ollama, LM Studio, vLLM over HTTPS) commonly
/// self-sign. Cloud providers (OpenAI, Anthropic, Gemini, DeepSeek,
/// OpenRouter, …) keep full validation: the API key travels in every
/// request, so a certificate that fails there means interception.
HttpClient createLanTolerantHttpClient() {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
  client.badCertificateCallback = (_, host, _) => isPrivateNetworkHost(host);
  return client;
}

abstract class _HttpLlmClient implements LlmClient {
  // The gateway responses observed here reach 40s+ when the model is in
  // thinking mode — a shorter timeout would kill legitimate calls.
  static const Duration _timeout = Duration(seconds: 90);

  // One client per instance, KEPT ALIVE across calls: the connection and
  // TLS session are reused, so a second dictation skips the fresh
  // handshake (hundreds of ms on a phone). Per-call clients would pay
  // that cost on every single voice edit.
  final HttpClient _client = createLanTolerantHttpClient();

  /// POSTs a JSON body, returns the raw response text. Throws [LlmFailure]
  /// on transport errors and non-2xx statuses.
  Future<String> _postJson({
    required String endpoint,
    required Map<String, String> headers,
    required Map<String, Object?> body,
  }) async {
    if (endpoint.trim().isEmpty) {
      throw const LlmFailure('No endpoint configured — set it in Settings.');
    }
    try {
      return await _postWithRetry(
        endpoint: endpoint,
        headers: headers,
        body: body,
      );
    } on LlmFailure {
      rethrow;
    } on SocketException catch (e) {
      throw LlmFailure('Could not reach the LLM provider (${e.message}).');
    } on TimeoutException {
      throw const LlmFailure('The LLM provider did not respond in time.');
    } on HttpException catch (e) {
      throw LlmFailure('LLM request failed (${e.message}).');
    } on FormatException {
      throw LlmFailure('Invalid LLM endpoint: $endpoint');
    } catch (e) {
      throw LlmFailure('LLM request failed ($e).');
    }
    // NOTE: the shared HttpClient is deliberately NOT closed per call —
    // closing it would drop the keep-alive connection and forfeit the
    // reuse win. The process tears the sockets down on exit.
  }

  /// Sends the request, retrying ONCE on a fresh connection when the
  /// shared keep-alive socket was closed by the server while idle (a
  /// stale pooled connection otherwise surfaces as a spurious network
  /// error on an otherwise healthy endpoint).
  Future<String> _postWithRetry({
    required String endpoint,
    required Map<String, String> headers,
    required Map<String, Object?> body,
  }) async {
    try {
      return await _sendOnce(
        _client,
        endpoint: endpoint,
        headers: headers,
        body: body,
      );
    } on SocketException {
      return _sendOnFresh(endpoint: endpoint, headers: headers, body: body);
    } on HttpException {
      return _sendOnFresh(endpoint: endpoint, headers: headers, body: body);
    }
  }

  Future<String> _sendOnFresh({
    required String endpoint,
    required Map<String, String> headers,
    required Map<String, Object?> body,
  }) async {
    final fresh = createLanTolerantHttpClient();
    try {
      return await _sendOnce(
        fresh,
        endpoint: endpoint,
        headers: headers,
        body: body,
      );
    } finally {
      fresh.close(force: true);
    }
  }

  /// One raw POST attempt: throws [LlmFailure] for non-2xx statuses and
  /// lets transport exceptions (SocketException, TimeoutException,
  /// HttpException, FormatException) propagate for the retry/conversion
  /// layers to handle.
  Future<String> _sendOnce(
    HttpClient client, {
    required String endpoint,
    required Map<String, String> headers,
    required Map<String, Object?> body,
  }) async {
    final request = await client.postUrl(Uri.parse(endpoint));
    request.headers.contentType = ContentType.json;
    headers.forEach(request.headers.set);
    request.add(utf8.encode(jsonEncode(body)));
    final response = await request.close().timeout(_timeout);
    final text = await response
        .transform(utf8.decoder)
        .join()
        .timeout(_timeout);
    final status = response.statusCode;
    if (status < 200 || status >= 300) {
      throw LlmFailure(
        'The LLM provider returned HTTP $status at $endpoint'
        '${text.trim().isEmpty ? '' : ': ${_excerpt(text)}'}',
        status: status,
      );
    }
    return text;
  }

  static String _excerpt(String text) {
    final trimmed = text.trim();
    return trimmed.length <= 300 ? trimmed : '${trimmed.substring(0, 300)}…';
  }
}
