import 'dart:async';

import 'package:flutter_test/flutter_test.dart';

import 'package:codeview/ai/ai_edit_controller.dart';
import 'package:codeview/ai/ai_providers.dart';
import 'package:codeview/ai/llm_client.dart';

AiSettings settings({
  String model = 'deepseek-v4-flash',
  bool thinking = false,
}) => AiSettings(
  enabled: true,
  providerId: 'custom',
  model: model,
  endpoint: 'https://example.test/v1/chat/completions',
  apiKey: 'key',
  temperature: 0.2,
  askBeforeApply: true,
  autoApplySimple: true,
  thinking: thinking,
);

void main() {
  group('buildAiEditUserInput', () {
    test('formats the existing text and instruction', () {
      final input = buildAiEditUserInput(
        existingText: 'Please create a report about sales in Europe.',
        instruction: 'Change Europe to Asia.',
      );
      expect(input, contains('Existing Text:'));
      expect(input, contains('Please create a report about sales in Europe.'));
      expect(input, contains('Voice Instruction:'));
      expect(input, contains('Change Europe to Asia.'));
    });

    test('fences the draft and the speech, and ends with a reminder not to '
        'answer them', () {
      final input = buildAiEditUserInput(
        existingText: 'hello please fix the',
        instruction: 'what else you can do while fixing the bug',
      );
      expect(input, contains('<draft>\nhello please fix the\n</draft>'));
      expect(
        input,
        contains(
          '<speech>\nwhat else you can do while fixing the bug\n</speech>',
        ),
      );
      expect(input.trim(), endsWith('Return JSON only.'));
      expect(input, contains('NEVER answer'));
    });

    test('appends a clarification round when a question and answer exist', () {
      final input = buildAiEditUserInput(
        existingText: 'Book a hotel in Paris.',
        instruction: 'Make it better.',
        question: 'Luxurious, cheaper, or better description?',
        answer: 'Cheaper',
      );
      expect(input, contains('Clarification question from the assistant:'));
      expect(input, contains('Luxurious, cheaper, or better description?'));
      expect(input, contains("User's answer:"));
      expect(input, contains('Cheaper'));
    });

    test('includes the previous instruction as multi-turn context', () {
      final input = buildAiEditUserInput(
        existingText: 'Please create a report about sales in Europe.',
        instruction: 'not all only last',
        previousInstruction: 'Modify all paragraphs and do grammar fix',
      );
      expect(input, contains('earlier in this session the user asked'));
      expect(input, contains('"Modify all paragraphs and do grammar fix"'));
      expect(
        input,
        contains('The new instruction may refine, correct or follow up'),
      );
    });

    test('system prompt contains the action list and JSON-only rule', () {
      final prompt = buildAiSystemPrompt();
      expect(prompt, contains('append'));
      expect(prompt, contains('clarify'));
      expect(prompt, contains('Return JSON only'));
      expect(prompt, contains('If confidence is below 0.7'));
    });

    test('system prompt spells out the JSON shape incl. change_type and '
        'summary', () {
      final prompt = buildAiSystemPrompt();
      for (final key in [
        '"action"',
        '"change_type"',
        '"summary"',
        '"confidence"',
        '"reasoning"',
        '"question"',
        '"options"',
        '"result"',
      ]) {
        expect(prompt, contains(key));
      }
      expect(prompt, contains('spelling'));
      expect(prompt, contains('rephrase'));
      // The risk gate needs the most significant change, not the narrowest.
      expect(prompt, contains('MOST SIGNIFICANT'));
      expect(prompt, isNot(contains('NARROWEST')));
    });

    test('system prompt: the draft is a message to a coding agent — edit '
        'or extend it, never answer it', () {
      final prompt = buildAiSystemPrompt();
      expect(prompt, contains('coding agent'));
      expect(prompt, contains('NEVER answer'));
      expect(prompt, contains('more content'));
      // The exact case from the device log, as a worked example.
      expect(prompt, contains('what else you can do while fixing the bug'));
    });

    test('system prompt forbids returning the text unchanged', () {
      final prompt = buildAiSystemPrompt();
      expect(prompt, contains('Never return the existing text unchanged'));
      expect(
        prompt,
        contains('action=clarify with a question instead of guessing'),
      );
      expect(prompt, contains('"options" field'));
    });
  });

  group('parseAiEditOutcome', () {
    test('parses change_type and summary', () {
      final outcome = parseAiEditOutcome(
        '{"action":"modify","change_type":"spelling","summary":"Fixed 2 '
        'typos","confidence":0.95,"reasoning":"","question":"","options":[],'
        '"result":"Fix the bug."}',
      );
      expect(outcome.changeType, 'spelling');
      expect(outcome.summary, 'Fixed 2 typos');
    });

    test('missing change_type / summary default to empty strings', () {
      final outcome = parseAiEditOutcome(
        '{"action":"modify","confidence":0.9,"result":"x"}',
      );
      expect(outcome.changeType, '');
      expect(outcome.summary, '');
    });

    test('parses a full valid outcome', () {
      final outcome = parseAiEditOutcome(
        '{"action":"modify","confidence":0.92,"reasoning":"targeted '
        'change","question":null,"result":"Please create a report about '
        'sales in Asia."}',
      );
      expect(outcome.action, AiEditAction.modify);
      expect(outcome.confidence, closeTo(0.92, 1e-9));
      expect(outcome.reasoning, 'targeted change');
      expect(outcome.result, contains('Asia'));
      expect(outcome.question, isNull);
      expect(outcome.needsClarification, isFalse);
      expect(outcome.isSimple, isTrue);
    });

    test('accepts markdown-fenced JSON', () {
      final outcome = parseAiEditOutcome(
        '```json\n{"action":"append","confidence":0.95,"reasoning":"",'
        '"result":"new text"}\n```',
      );
      expect(outcome.action, AiEditAction.append);
      expect(outcome.result, 'new text');
    });

    test('clamps confidence into 0..1', () {
      final outcome = parseAiEditOutcome(
        '{"action":"append","confidence":1.7,"result":"x"}',
      );
      expect(outcome.confidence, 1.0);
      expect(outcome.isSimple, isTrue);
    });

    test('parses a clarify outcome with a question', () {
      final outcome = parseAiEditOutcome(
        '{"action":"clarify","confidence":0.45,"reasoning":"ambiguous",'
        '"question":"Do you want it more luxurious?","result":""}',
      );
      expect(outcome.needsClarification, isTrue);
      expect(outcome.question, 'Do you want it more luxurious?');
      expect(outcome.isSimple, isFalse);
    });

    test('parses tap-to-choose options for a clarify outcome', () {
      final outcome = parseAiEditOutcome(
        '{"action":"clarify","confidence":0.45,"question":"Which part?",'
        '"options":["modify only the last paragraph","modify all paragraphs",'
        '"  delete it  ", 42, ""],"result":""}',
      );
      expect(outcome.options, [
        'modify only the last paragraph',
        'modify all paragraphs',
        'delete it',
      ]);
    });

    test('caps clarify options at four and drops empty entries', () {
      final outcome = parseAiEditOutcome(
        '{"action":"clarify","confidence":0.45,"question":"Q?",'
        '"options":["a","b","c","d","e"],"result":""}',
      );
      expect(outcome.options, ['a', 'b', 'c', 'd']);
    });

    test('de-duplicates identical options (widget keys must be unique)', () {
      final outcome = parseAiEditOutcome(
        '{"action":"clarify","confidence":0.45,"question":"Q?",'
        '"options":["same","same","other","same"],"result":""}',
      );
      expect(outcome.options, ['same', 'other']);
    });

    test('clarify without options yields an empty list', () {
      final outcome = parseAiEditOutcome(
        '{"action":"clarify","confidence":0.45,"question":"Q?","result":""}',
      );
      expect(outcome.options, isEmpty);
    });

    test('rejects clarify without a question', () {
      expect(
        () => parseAiEditOutcome('{"action":"clarify","confidence":0.4}'),
        throwsA(isA<LlmFailure>()),
      );
    });

    test('rejects an unknown action', () {
      expect(
        () => parseAiEditOutcome('{"action":"explode","confidence":0.9}'),
        throwsA(isA<LlmFailure>()),
      );
    });

    test('rejects a missing/empty result for non-clarify actions', () {
      expect(
        () => parseAiEditOutcome('{"action":"rewrite","confidence":0.9}'),
        throwsA(isA<LlmFailure>()),
      );
    });

    test('rejects non-JSON output', () {
      expect(
        () => parseAiEditOutcome('Sure, here is the text'),
        throwsA(isA<LlmFailure>()),
      );
    });

    test('rejects a non-object JSON output', () {
      expect(() => parseAiEditOutcome('[1,2,3]'), throwsA(isA<LlmFailure>()));
    });
  });

  group('aiConfigError', () {
    test('returns null when everything is configured', () {
      expect(aiConfigError(settings()), isNull);
    });

    test('flags a missing model', () {
      expect(aiConfigError(settings(model: '')), isNotNull);
    });

    test('flags a missing endpoint', () {
      final s = settings();
      expect(
        aiConfigError(
          AiSettings(
            enabled: true,
            providerId: 'custom',
            model: s.model,
            endpoint: '',
            apiKey: s.apiKey,
            temperature: 0.2,
            askBeforeApply: true,
            autoApplySimple: true,
          ),
        ),
        isNotNull,
      );
    });

    test('flags a missing key for providers that need one', () {
      final s = settings();
      expect(
        aiConfigError(
          AiSettings(
            enabled: true,
            providerId: 'openai',
            model: s.model,
            endpoint: s.endpoint,
            apiKey: '',
            temperature: 0.2,
            askBeforeApply: true,
            autoApplySimple: true,
          ),
        ),
        isNotNull,
      );
    });

    test('does not require a key for local providers', () {
      final s = settings();
      expect(
        aiConfigError(
          AiSettings(
            enabled: true,
            providerId: 'ollama',
            model: s.model,
            endpoint: s.endpoint,
            apiKey: '',
            temperature: 0.2,
            askBeforeApply: true,
            autoApplySimple: true,
          ),
        ),
        isNull,
      );
    });
  });

  group('AiEditController', () {
    test('throws a config error before calling the client', () async {
      final controller = AiEditController(client: _FakeLlmClient());
      await expectLater(
        controller.analyze(
          existingText: 'x',
          instruction: 'y',
          settings: settings(model: ''),
        ),
        throwsA(isA<LlmFailure>()),
      );
    });

    test('sends the prompt and parses the client response', () async {
      late LlmRequest captured;
      final client = _FakeLlmClient(
        onComplete: (request) {
          captured = request;
          return '{"action":"modify","confidence":0.8,"reasoning":"r",'
              '"result":"updated"}';
        },
      );
      final controller = AiEditController(client: client);
      final outcome = await controller.analyze(
        existingText: 'existing',
        instruction: 'instruction',
        settings: settings(),
      );
      expect(outcome.action, AiEditAction.modify);
      expect(outcome.result, 'updated');
      expect(captured.endpoint, 'https://example.test/v1/chat/completions');
      expect(captured.model, 'deepseek-v4-flash');
      expect(captured.apiKey, 'key');
      expect(captured.temperature, 0.2);
      expect(captured.messages, hasLength(2));
      expect(captured.messages.first.role, 'system');
      expect(captured.messages.last.content, contains('existing'));
      expect(captured.messages.last.content, contains('instruction'));
    });

    test('passes thinking mode through for supported providers', () async {
      late LlmRequest captured;
      final client = _FakeLlmClient(
        onComplete: (request) {
          captured = request;
          return '{"action":"modify","confidence":0.8,"reasoning":"r",'
              '"result":"updated"}';
        },
      );
      final controller = AiEditController(client: client);
      await controller.analyze(
        existingText: 'existing',
        instruction: 'instruction',
        settings: settings(thinking: true),
      );
      // The test helper uses the 'custom' provider -> vLLM-style knob.
      expect(captured.thinkingStyle, AiThinkingStyle.chatTemplateKwargs);
      expect(captured.thinking, isTrue);
    });

    test('does not pass thinking for providers without a knob', () async {
      late LlmRequest captured;
      final client = _FakeLlmClient(
        onComplete: (request) {
          captured = request;
          return '{"action":"modify","confidence":0.8,"reasoning":"r",'
              '"result":"updated"}';
        },
      );
      final controller = AiEditController(client: client);
      final s = settings(thinking: true);
      await controller.analyze(
        existingText: 'existing',
        instruction: 'instruction',
        settings: AiSettings(
          enabled: true,
          providerId: 'openai',
          model: s.model,
          endpoint: s.endpoint,
          apiKey: s.apiKey,
          temperature: 0.2,
          askBeforeApply: true,
          autoApplySimple: true,
          thinking: true,
        ),
      );
      expect(captured.thinkingStyle, AiThinkingStyle.none);
    });

    test('passes the clarification question and answer through', () async {
      late LlmRequest captured;
      final client = _FakeLlmClient(
        onComplete: (request) {
          captured = request;
          return '{"action":"rewrite","confidence":0.9,"reasoning":"r",'
              '"result":"updated"}';
        },
      );
      final controller = AiEditController(client: client);
      await controller.analyze(
        existingText: 'existing',
        instruction: 'instruction',
        settings: settings(),
        question: 'Q?',
        answer: 'A',
      );
      expect(captured.messages.last.content, contains('Q?'));
      expect(captured.messages.last.content, contains('A'));
    });

    test('passes the previous instruction as context', () async {
      late LlmRequest captured;
      final client = _FakeLlmClient(
        onComplete: (request) {
          captured = request;
          return '{"action":"modify","confidence":0.9,"reasoning":"r",'
              '"result":"updated"}';
        },
      );
      final controller = AiEditController(client: client);
      await controller.analyze(
        existingText: 'existing',
        instruction: 'not all only last',
        settings: settings(),
        previousInstruction: 'Modify all paragraphs and do grammar fix',
      );
      expect(
        captured.messages.last.content,
        contains('Modify all paragraphs and do grammar fix'),
      );
    });
  });
}

class _FakeLlmClient implements LlmClient {
  _FakeLlmClient({this.onComplete});

  final FutureOr<String> Function(LlmRequest request)? onComplete;

  @override
  Future<String> complete(LlmRequest request) async {
    if (onComplete == null) return '';
    return onComplete!(request);
  }
}
