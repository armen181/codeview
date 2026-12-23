import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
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

  /// The bubble as the home screen places it, on a screen of [size].
  Future<void> pumpPlaced(
    WidgetTester tester,
    Size size, {
    double textScale = 1,
    bool reader = false,
    bool still = false,
  }) async {
    tester.view
      ..physicalSize = size
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: TextScaler.linear(textScale),
            accessibleNavigation: reader,
            disableAnimations: still,
          ),
          child: child!,
        ),
        home: Scaffold(
          body: Stack(
            children: [
              Positioned(
                right: 74,
                top: 8,
                bottom: size.height * 0.2,
                child: AiBubble(
                  controller: controller,
                  maxWidth: math.min(size.width - 86, 360),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  testWidgets('a card fits a low screen: the text scrolls, the buttons stay', (
    tester,
  ) async {
    for (final (size, scale) in const [
      (Size(700, 320), 1.0),
      (Size(700, 210), 1.0), // landscape with the keyboard
      (Size(360, 640), 2.0),
    ]) {
      await pumpPlaced(tester, size, textScale: scale);
      final long = List.filled(60, 'some more words').join(' ');
      final decision = controller.present(
        AiEditPreview(
          existingText: 'Please fix the failing test',
          instruction: 'make it longer',
          outcome: AiEditOutcome(
            action: AiEditAction.modify,
            confidence: 0.9,
            reasoning: '',
            question: null,
            result: long,
            summary: 'Added a lot of text',
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: '$size x$scale');
      final screen = Offset.zero & size;
      for (final key in ['ai-card-keep', 'ai-card-more', 'ai-card-apply']) {
        final box = tester.getRect(find.byKey(Key(key)));
        expect(screen.contains(box.topLeft), isTrue, reason: '$key $size');
        expect(screen.contains(box.bottomRight), isTrue, reason: '$key $size');
      }
      await tester.drag(
        find.byKey(const Key('ai-card-scroll')),
        const Offset(0, -40),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('ai-card-apply')));
      await tester.pumpAndSettle();
      expect(((await decision) as AiEditApply).text, long);
    }
  });

  testWidgets('without a height from outside it stays on the screen', (
    tester,
  ) async {
    tester.view
      ..physicalSize = const Size(700, 320)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Stack(
            children: [
              Positioned(
                right: 74,
                bottom: 64,
                child: AiBubble(controller: controller, maxWidth: 320),
              ),
            ],
          ),
        ),
      ),
    );
    controller.present(
      _question(options: [for (var i = 0; i < 12; i++) 'a longer answer $i']),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(
      tester.getRect(find.byKey(const Key('ai-card-scroll'))).top,
      greaterThanOrEqualTo(0),
    );
    controller.dismiss();
    await tester.pumpAndSettle();
  });

  testWidgets('touches beside the bubble reach the page', (tester) async {
    var taps = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Stack(
            children: [
              Positioned.fill(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => taps++,
                ),
              ),
              Positioned(
                right: 74,
                top: 8,
                bottom: 100,
                child: AiBubble(controller: controller, maxWidth: 320),
              ),
            ],
          ),
        ),
      ),
    );
    controller.present(_question());
    await tester.pumpAndSettle();
    await tester.tapAt(const Offset(600, 40)); // above the card
    expect(taps, 1);
    controller.dismiss();
    await tester.pumpAndSettle();
  });

  testWidgets('a long option is shown in full', (tester) async {
    await pump(tester);
    const option =
        'the integration test that starts the whole app and then waits';
    controller.present(_question(options: const [option]));
    await tester.pumpAndSettle();
    final text = tester.renderObject<RenderParagraph>(find.text(option));
    expect(
      text.size.height,
      greaterThan(
        text.getFullHeightForCaret(const TextPosition(offset: 0)) * 1.5,
      ),
    );
    expect(text.didExceedMaxLines, isFalse);
    controller.dismiss();
    await tester.pumpAndSettle();
  });

  testWidgets('with a screen reader the Undo toast waits longer and is read', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await pumpPlaced(tester, const Size(400, 800), reader: true);
    controller.showToast('Fixed a typo', onUndo: () {});
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(
      tester.getSemantics(find.text('Fixed a typo')),
      isSemantics(isLiveRegion: true),
    );
    await tester.pump(const Duration(seconds: 20));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byKey(const Key('ai-toast-undo')), findsOneWidget);
    await tester.pump(const Duration(seconds: 11));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('ai-toast-undo')), findsNothing);
    semantics.dispose();
  });

  testWidgets('"Remove animations": the thinking pill stands still', (
    tester,
  ) async {
    await pumpPlaced(tester, const Size(400, 800), still: true);
    controller.startThinking(controller.beginFlow());
    await tester.pump();
    await tester.pump();
    expect(find.text('Thinking'), findsOneWidget);
    expect(tester.hasRunningAnimations, isFalse);
    controller.dismiss();
    await tester.pumpAndSettle();
  });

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
