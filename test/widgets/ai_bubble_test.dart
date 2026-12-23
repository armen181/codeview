import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:codeview/ai/ai_bubble_controller.dart';
import 'package:codeview/ai/ai_edit_controller.dart';
import 'package:codeview/ai/edit_risk.dart';
import 'package:codeview/ai/voice_edit_flow.dart';
import 'package:codeview/widgets/ai_bubble.dart';

const _outcome = AiEditOutcome(
  action: AiEditAction.modify,
  confidence: 0.95,
  reasoning: '',
  question: null,
  result: 'Could you repair the broken test?',
  changeType: 'rephrase',
  summary: 'Reworded the request',
);

AiEditPreview _proposal() => AiEditPreview(
  existingText: 'Please fix the failing test',
  instruction: 'make it polite',
  outcome: _outcome,
  risk: assessEdit(before: 'Please fix the failing test', outcome: _outcome),
);

AiEditPreview _question({List<String> options = const ['unit', 'device']}) =>
    AiEditPreview(
      existingText: 'Fix the test',
      instruction: 'fix it',
      outcome: AiEditOutcome(
        action: AiEditAction.clarify,
        confidence: 0.4,
        reasoning: '',
        question: 'Which test?',
        result: '',
        options: options,
      ),
    );

void main() {
  late AiBubbleController controller;
  AiEditPreview? editedManually;

  setUp(() {
    controller = AiBubbleController();
    editedManually = null;
  });

  tearDown(() => controller.dispose());

  Future<void> pump(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.bottomRight,
            child: AiBubble(
              controller: controller,
              maxWidth: 320,
              onEditManually: (p) => editedManually = p,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('hidden: nothing to see or tap', (tester) async {
    await pump(tester);
    expect(find.byKey(const Key('ai-thinking')), findsNothing);
    expect(find.byKey(const Key('ai-card-apply')), findsNothing);
  });

  testWidgets('thinking pill counts seconds and a tap cancels', (tester) async {
    await pump(tester);
    final flow = controller.beginFlow();
    controller.startThinking(flow);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byKey(const Key('ai-thinking')), findsOneWidget);
    expect(find.textContaining('Thinking'), findsOneWidget);

    await tester.tap(find.byKey(const Key('ai-thinking')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(controller.isCancelled(flow), isTrue);
    expect(find.text('Cancelled'), findsOneWidget);

    // The toast expires and the bubble collapses back into the dock.
    await tester.pump(const Duration(seconds: 6));
    await tester.pumpAndSettle();
    expect(find.text('Cancelled'), findsNothing);
  });

  testWidgets('proposal card: summary, reason, diff; Apply applies', (
    tester,
  ) async {
    await pump(tester);
    final decision = controller.present(_proposal());
    await tester.pumpAndSettle();
    expect(find.text('Reworded the request'), findsOneWidget);
    expect(find.text('Changes wording'), findsOneWidget);
    expect(find.byKey(const Key('ai-card-diff')), findsOneWidget);
    expect(find.textContaining('Hold the mic'), findsOneWidget);

    await tester.tap(find.byKey(const Key('ai-card-apply')));
    await tester.pumpAndSettle();
    final result = await decision;
    expect((result as AiEditApply).text, _outcome.result);
  });

  testWidgets('proposal card: Keep mine cancels; ⋯ offers retry and edit', (
    tester,
  ) async {
    await pump(tester);
    var decision = controller.present(_proposal());
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('ai-card-keep')));
    await tester.pumpAndSettle();
    expect(await decision, isA<AiEditCancel>());

    decision = controller.present(_proposal());
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('ai-card-more')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(await decision, isA<AiEditRetry>());

    controller.present(_proposal());
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('ai-card-more')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Edit manually'));
    await tester.pumpAndSettle();
    expect(editedManually, isNotNull);
  });

  testWidgets('question card: tapping an option answers with it', (
    tester,
  ) async {
    await pump(tester);
    final decision = controller.present(_question());
    await tester.pumpAndSettle();
    expect(find.text('Which test?'), findsOneWidget);
    expect(find.textContaining('hold the mic to answer'), findsOneWidget);

    await tester.tap(find.byKey(const Key('ai-card-option-device')));
    await tester.pumpAndSettle();
    expect(((await decision) as AiEditClarifyAnswer).answer, 'device');
  });

  testWidgets('a cancelled request offers what was said as plain text', (
    tester,
  ) async {
    await pump(tester);
    var inserted = 0;
    final flow = controller.beginFlow(insertAsText: () => inserted++);
    controller.startThinking(flow);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.byKey(const Key('ai-thinking')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(tester.takeException(), isNull); // fits in one line
    await tester.tap(find.byKey(const Key('ai-toast-insert')));
    await tester.pumpAndSettle();
    expect(inserted, 1);
    expect(find.text('Cancelled'), findsNothing);
  });

  testWidgets('toast: Undo is offered and the bubble collapses later', (
    tester,
  ) async {
    await pump(tester);
    var undone = 0;
    controller.showToast('Fixed a typo', onUndo: () => undone++);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Fixed a typo'), findsOneWidget);
    await tester.tap(find.byKey(const Key('ai-toast-undo')));
    expect(undone, 1);

    await tester.pump(const Duration(seconds: 6));
    await tester.pumpAndSettle();
    expect(find.text('Fixed a typo'), findsNothing);
  });
}
