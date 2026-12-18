import 'dart:async';
import 'dart:convert';

import 'package:codeview/ai/ai_edit_controller.dart';
import 'package:codeview/ai/ai_providers.dart';
import 'package:codeview/ai/llm_client.dart';

/// The sample edit the connection check sends (a typo to fix).
const String kAiCheckText = 'Please fix teh bug';
const String kAiCheckInstruction = 'fix the typo';

/// Outcome of [checkAiConnection], shown under Settings > AI Editing >
/// Test connection.
class AiConnectionResult {
  const AiConnectionResult({required this.ok, required this.message});

  final bool ok;
  final String message;
}

/// Verifies the configured LLM end to end: one real mini edit
/// ([kAiCheckText] + [kAiCheckInstruction]) through the SAME pipeline the
/// app uses — provider, endpoint, key, model, the system prompt and the
/// JSON parsing. So it catches not only an unreachable endpoint or a bad
/// key, but also a model that answers without the JSON the app needs.
///
/// On a 404 it asks the server for its model list ([listModels]) to tell
/// a wrong model name (lists the available ones) from a wrong path.
Future<AiConnectionResult> checkAiConnection(
  AiSettings settings, {
  LlmClient? client,
  Future<List<String>> Function(AiSettings settings) listModels = listLlmModels,
}) async {
  final configError = aiConfigError(settings);
  if (configError != null) {
    return AiConnectionResult(ok: false, message: configError);
  }
  final llm =
      client ??
      (settings.provider.isAnthropic
          ? AnthropicLlmClient()
          : OpenAiCompatibleLlmClient());
  final watch = Stopwatch()..start();
  String took() => '${(watch.elapsedMilliseconds / 1000).toStringAsFixed(1)}s';
  try {
    final outcome = await AiEditController(client: llm).analyze(
      existingText: kAiCheckText,
      instruction: kAiCheckInstruction,
      settings: settings,
    );
    if (outcome.needsClarification) {
      return AiConnectionResult(
        ok: true,
        message: 'Works · ${took()} · the model asked: ${outcome.question}',
      );
    }
    return AiConnectionResult(
      ok: true,
      message: 'Works · ${took()} · "${outcome.result.trim()}"',
    );
  } on LlmFailure catch (e) {
    if (e.message.contains('HTTP 404')) {
      return AiConnectionResult(
        ok: false,
        message: await _explain404(e.message, settings, listModels),
      );
    }
    // Reached the model, but its answer is unusable for editing.
    final unusable =
        e.message.contains('JSON') ||
        e.message.startsWith('Unknown action') ||
        e.message.contains('empty result') ||
        e.message.contains('without a question');
    return AiConnectionResult(
      ok: false,
      message: unusable
          ? 'Connected, but the reply is not usable (${e.message}) — try '
                'another model.'
          : e.message,
    );
  } catch (e) {
    return AiConnectionResult(ok: false, message: 'Test failed: $e');
  }
}

Future<String> _explain404(
  String error,
  AiSettings settings,
  Future<List<String>> Function(AiSettings) listModels,
) async {
  final model = settings.model.trim();
  final available = await listModels(settings);
  if (available.isEmpty) {
    return '$error — check that the endpoint is the server\'s API address '
        'and that the model name "$model" is right.';
  }
  if (!available.contains(model)) {
    final shown = available.take(8).join(', ');
    final more = available.length > 8 ? ', …' : '';
    return 'Model "$model" is not available on this server. '
        'Available: $shown$more';
  }
  return '$error — the server has the model "$model", so check the '
      'endpoint path.';
}

/// The model ids the configured server offers (`GET …/models`, the
/// OpenAI and Anthropic list format `{"data":[{"id":…}]}`); empty when
/// the server has no such list or anything fails.
Future<List<String>> listLlmModels(AiSettings settings) async {
  final endpoint = settings.effectiveEndpoint;
  final anthropic = settings.provider.isAnthropic;
  final suffix = anthropic ? '/messages' : '/chat/completions';
  final uri = Uri.tryParse(endpoint);
  if (uri == null || !uri.path.endsWith(suffix)) return const [];
  final modelsUri = uri.replace(
    path: '${uri.path.substring(0, uri.path.length - suffix.length)}/models',
  );
  final client = createLanTolerantHttpClient();
  try {
    final request = await client
        .getUrl(modelsUri)
        .timeout(const Duration(seconds: 10));
    final key = settings.apiKey.trim();
    if (key.isNotEmpty) {
      if (anthropic) {
        request.headers.set('x-api-key', key);
        request.headers.set('anthropic-version', '2023-06-01');
      } else {
        request.headers.set('Authorization', 'Bearer $key');
      }
    }
    final response = await request.close().timeout(const Duration(seconds: 10));
    final body = await response
        .transform(utf8.decoder)
        .join()
        .timeout(const Duration(seconds: 10));
    if (response.statusCode != 200) return const [];
    final decoded = jsonDecode(body);
    final data = decoded is Map ? decoded['data'] : null;
    if (data is! List) return const [];
    return [
      for (final item in data)
        if (item is Map && item['id'] is String) item['id'] as String,
    ];
  } catch (_) {
    return const [];
  } finally {
    client.close(force: true);
  }
}
