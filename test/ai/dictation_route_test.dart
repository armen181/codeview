import 'package:flutter_test/flutter_test.dart';

import 'package:codeview/ai/voice_edit_flow.dart';

void main() {
  test('an open card takes any dictation as its answer / refinement', () {
    for (final toAi in [true, false]) {
      expect(
        routeDictation(awaitingVoice: true, aiThinking: false, routeToAi: toAi),
        DictationRoute.replyToCard,
      );
    }
  });

  test('while the AI is still thinking, a new AI dictation waits', () {
    expect(
      routeDictation(awaitingVoice: false, aiThinking: true, routeToAi: true),
      DictationRoute.busy,
    );
    // Plain dictation (the dictate-only mic) still inserts.
    expect(
      routeDictation(awaitingVoice: false, aiThinking: true, routeToAi: false),
      DictationRoute.insert,
    );
  });

  test('otherwise: AI when routed there, else a plain insert', () {
    expect(
      routeDictation(awaitingVoice: false, aiThinking: false, routeToAi: true),
      DictationRoute.ai,
    );
    expect(
      routeDictation(awaitingVoice: false, aiThinking: false, routeToAi: false),
      DictationRoute.insert,
    );
  });
}
