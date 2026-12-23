import 'package:flutter_test/flutter_test.dart';

import 'package:codeview/ai/ai_bubble_controller.dart';
import 'package:codeview/ai/ai_edit_controller.dart';
import 'package:codeview/ai/voice_edit_flow.dart';

AiEditPreview _preview({bool question = false}) => AiEditPreview(
  existingText: 'Fix teh bug',
  instruction: 'polish',
  outcome: question
      ? const AiEditOutcome(
          action: AiEditAction.clarify,
          confidence: 0.4,
          reasoning: '',
          question: 'Which bug?',
          result: '',
        )
      : const AiEditOutcome(
          action: AiEditAction.modify,
          confidence: 0.9,
          reasoning: '',
          question: null,
          result: 'Fix the bug',
        ),
);

void main() {
  test('present shows a card and decide completes it', () async {
    final c = AiBubbleController();
    final pending = c.present(_preview());
    expect(c.kind, AiBubbleKind.proposal);
    expect(c.awaitingVoice, isTrue);
    c.decide(const AiEditApply('Fix the bug'));
    expect(await pending, isA<AiEditApply>());
    expect(c.kind, AiBubbleKind.hidden);
    expect(c.awaitingVoice, isFalse);
  });

  test('a question card is its own kind', () {
    final c = AiBubbleController()..present(_preview(question: true));
    expect(c.kind, AiBubbleKind.question);
  });

  test('voice replies answer questions and refine proposals', () async {
    final c = AiBubbleController();
    final q = c.present(_preview(question: true));
    c.voiceReply('the login bug');
    final answer = await q;
    expect((answer as AiEditClarifyAnswer).answer, 'the login bug');

    final p = c.present(_preview());
    c.voiceReply('only the last word');
    expect(((await p) as AiEditRefine).instruction, 'only the last word');
  });

  test('dismiss and dispose never leave a decision hanging', () async {
    final c = AiBubbleController();
    final first = c.present(_preview());
    c.dismiss();
    expect(await first, isA<AiEditCancel>());

    final second = c.present(_preview());
    c.dispose();
    expect(await second, isA<AiEditCancel>());
  });

  test('a new card replaces (cancels) an older pending one', () async {
    final c = AiBubbleController();
    final old = c.present(_preview());
    c.present(_preview(question: true));
    expect(await old, isA<AiEditCancel>());
    expect(c.kind, AiBubbleKind.question);
  });

  test('cancel drops only the cancelled flow, never the next one', () {
    final c = AiBubbleController();
    final first = c.beginFlow();
    c.startThinking(first);
    expect(c.isThinking, isTrue);
    expect(c.thinkingSince, isNotNull);

    c.cancel();
    expect(c.isCancelled(first), isTrue);
    expect(c.kind, AiBubbleKind.toast);
    expect(c.toast!.message, 'Cancelled');

    // The user re-dictates right away: a new flow starts...
    final second = c.beginFlow();
    expect(c.isCancelled(second), isFalse);
    // ...and the cancelled one STAYS dropped when its answer arrives late.
    expect(c.isCancelled(first), isTrue);

    // The stale flow finishing must not stop the new flow's pill.
    c.startThinking(second);
    c.stopThinking(first);
    expect(c.isThinking, isTrue);
    c.dispose();
  });

  test('cancelling the AI offers the dictation as plain text', () {
    final controller = AiBubbleController();
    addTearDown(controller.dispose);
    var inserted = 0;
    final flow = controller.beginFlow(insertAsText: () => inserted++);
    controller
      ..startThinking(flow)
      ..cancel();
    final insert = controller.toast!.onInsert!;
    insert();
    expect(inserted, 1);
    expect(controller.kind, AiBubbleKind.hidden);

    // A flow without it: only the message.
    final next = controller.beginFlow();
    controller
      ..startThinking(next)
      ..cancel();
    expect(controller.toast!.message, 'Cancelled');
    expect(controller.toast!.onInsert, isNull);
  });

  test('dismiss while thinking drops that analysis silently', () {
    final c = AiBubbleController();
    final flow = c.beginFlow();
    c.startThinking(flow);
    c.dismiss();
    expect(c.isCancelled(flow), isTrue);
    expect(c.kind, AiBubbleKind.hidden); // no "Cancelled" toast
    c.dispose();
  });

  test(
    'after dispose: flows are dropped and cards resolve immediately',
    () async {
      final c = AiBubbleController();
      final flow = c.beginFlow();
      c.dispose();
      expect(c.isCancelled(flow), isTrue);
      expect(await c.present(_preview()), isA<AiEditCancel>());
      c.showToast('late'); // must not arm a timer on a disposed controller
    },
  );

  testWidgets('a finished analysis morphs the pill straight into the '
      'toast/card (no collapse, then pop)', (tester) async {
    final c = AiBubbleController();
    final flow = c.beginFlow();
    c.startThinking(flow);
    c.stopThinking(flow);
    // The pill stays for the hand-off, but the AI is no longer busy.
    expect(c.kind, AiBubbleKind.thinking);
    expect(c.isThinking, isFalse);
    c.showToast('Fixed a typo');
    expect(c.kind, AiBubbleKind.toast);

    // Nothing follows (e.g. an error): the pill folds away on its own.
    final next = c.beginFlow();
    c.startThinking(next);
    c.stopThinking(next);
    await tester.pump(const Duration(milliseconds: 600));
    expect(c.kind, AiBubbleKind.hidden);
    c.dispose();
  });

  testWidgets('a toast hides itself after its duration', (tester) async {
    final c = AiBubbleController(toastDuration: const Duration(seconds: 5));
    var undos = 0;
    c.showToast('Fixed a typo', onUndo: () => undos++);
    expect(c.kind, AiBubbleKind.toast);
    c.toast!.onUndo!();
    expect(undos, 1);
    await tester.pump(const Duration(seconds: 4));
    expect(c.kind, AiBubbleKind.toast);
    await tester.pump(const Duration(seconds: 2));
    expect(c.kind, AiBubbleKind.hidden);
    c.dispose();
  });

  test('cancelled after a spoken refinement: that one is offered', () {
    final c = AiBubbleController();
    addTearDown(c.dispose);
    final inserted = <String>[];
    final flow = c.beginFlow(insertAsText: () => inserted.add('make it short'));
    c.present(_preview());
    c.voiceReply(
      'only the last line',
      insertAsText: () => inserted.add('only the last line'),
    );
    c
      ..startThinking(flow)
      ..cancel();
    c.toast!.onInsert!();
    expect(inserted, ['only the last line']);
  });
}
