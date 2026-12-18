import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:codeview/ai/ai_edit_controller.dart';
import 'package:codeview/ai/voice_edit_flow.dart';
import 'package:codeview/widgets/ai_edit_popup.dart';

AiEditOutcome _outcome({
  AiEditAction action = AiEditAction.modify,
  double confidence = 0.92,
  String result = 'Please create a report about sales in Asia.',
  String? question,
  List<String> options = const [],
}) => AiEditOutcome(
  action: action,
  confidence: confidence,
  reasoning: '',
  question: question,
  result: result,
  options: options,
);

AiEditPreview _preview({AiEditOutcome? outcome}) => AiEditPreview(
  existingText: 'Please create a report about sales in Europe.',
  instruction: 'Change Europe to Asia.',
  outcome: outcome ?? _outcome(),
);

AiEditPopupResult? lastResult;

/// Pumps the popup inside a bottom sheet and returns after it is shown.
Future<void> _openPopup(WidgetTester tester, AiEditPreview preview) async {
  lastResult = null;
  await tester.pumpWidget(
    MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: ElevatedButton(
              onPressed: () async {
                lastResult = await showModalBottomSheet<AiEditPopupResult>(
                  context: context,
                  isScrollControlled: true,
                  builder: (context) => AiEditPopup(preview: preview),
                );
              },
              child: const Text('open'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('shows text, instruction, understanding and confidence', (
    tester,
  ) async {
    await _openPopup(tester, _preview());
    expect(find.byKey(const Key('ai-popup-title')), findsOneWidget);
    expect(
      find.text('Please create a report about sales in Europe.'),
      findsOneWidget,
    );
    expect(find.text('Change Europe to Asia.'), findsOneWidget);
    expect(
      find.text('AI believes you want to modify the existing text.'),
      findsOneWidget,
    );
    expect(
      tester.widget<Text>(find.byKey(const Key('ai-popup-confidence'))).data,
      '92%',
    );
    expect(find.byKey(const Key('ai-popup-result-field')), findsOneWidget);
    expect(
      find.text('Please create a report about sales in Asia.'),
      findsOneWidget,
    );
    expect(find.byKey(const Key('ai-popup-question')), findsNothing);
  });

  testWidgets('apply pops with the (possibly edited) result text', (
    tester,
  ) async {
    await _openPopup(tester, _preview());
    await tester.enterText(
      find.byKey(const Key('ai-popup-result-field')),
      'hand-edited result',
    );
    await tester.tap(find.byKey(const Key('ai-popup-apply')));
    await tester.pumpAndSettle();
    expect(lastResult, isA<AiEditApply>());
    expect((lastResult as AiEditApply).text, 'hand-edited result');
  });

  testWidgets('retry and cancel pop their results', (tester) async {
    await _openPopup(tester, _preview());
    await tester.tap(find.byKey(const Key('ai-popup-retry')));
    await tester.pumpAndSettle();
    expect(lastResult, isA<AiEditRetry>());

    await _openPopup(tester, _preview());
    await tester.tap(find.byKey(const Key('ai-popup-cancel')));
    await tester.pumpAndSettle();
    expect(lastResult, isA<AiEditCancel>());
  });

  testWidgets('edit manually focuses the result field', (tester) async {
    await _openPopup(tester, _preview());
    final field = tester.widget<TextField>(
      find.byKey(const Key('ai-popup-result-field')),
    );
    expect(field.focusNode?.hasFocus, isFalse);
    await tester.tap(find.byKey(const Key('ai-popup-edit-manual')));
    await tester.pumpAndSettle();
    expect(field.focusNode?.hasFocus, isTrue);
  });

  testWidgets('apply is disabled while the result is empty', (tester) async {
    await _openPopup(tester, _preview(outcome: _outcome(result: '')));
    final button = tester.widget<FilledButton>(
      find.byKey(const Key('ai-popup-apply')),
    );
    expect(button.onPressed, isNull);
  });

  testWidgets('flags a proposal that changes nothing', (tester) async {
    // The model returned the existing text unchanged — the popup must say
    // so instead of pretending an edit happened.
    final existing = 'Please create a report about sales in Europe.';
    final preview = AiEditPreview(
      existingText: existing,
      instruction: 'Make it better.',
      outcome: _outcome(result: existing, confidence: 0.95),
    );
    await _openPopup(tester, preview);
    expect(find.byKey(const Key('ai-popup-no-changes')), findsOneWidget);
    expect(find.textContaining('The AI made no changes'), findsOneWidget);
  });

  testWidgets('no-changes banner is absent when the result differs', (
    tester,
  ) async {
    await _openPopup(tester, _preview());
    expect(find.byKey(const Key('ai-popup-no-changes')), findsNothing);
  });

  group('clarification mode', () {
    AiEditPreview clarifyPreview() => _preview(
      outcome: _outcome(
        action: AiEditAction.clarify,
        confidence: 0.45,
        result: '',
        question: 'Do you want a more luxurious hotel or a cheaper one?',
      ),
    );

    testWidgets('shows the question and an answer field instead of a result', (
      tester,
    ) async {
      await _openPopup(tester, clarifyPreview());
      expect(
        find.text('Do you want a more luxurious hotel or a cheaper one?'),
        findsOneWidget,
      );
      expect(find.byKey(const Key('ai-popup-question')), findsOneWidget);
      expect(find.byKey(const Key('ai-popup-answer-field')), findsOneWidget);
      expect(find.byKey(const Key('ai-popup-result-field')), findsNothing);
      expect(
        find.textContaining('could not determine the intent'),
        findsOneWidget,
      );
    });

    testWidgets('submit answer is disabled until an answer is typed', (
      tester,
    ) async {
      await _openPopup(tester, clarifyPreview());
      expect(
        tester
            .widget<FilledButton>(
              find.byKey(const Key('ai-popup-submit-answer')),
            )
            .onPressed,
        isNull,
      );
      await tester.enterText(
        find.byKey(const Key('ai-popup-answer-field')),
        'cheaper',
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('ai-popup-submit-answer')));
      await tester.pumpAndSettle();
      expect(lastResult, isA<AiEditClarifyAnswer>());
      expect((lastResult as AiEditClarifyAnswer).answer, 'cheaper');
    });

    testWidgets('retry and cancel still work in clarify mode', (tester) async {
      await _openPopup(tester, clarifyPreview());
      await tester.tap(find.byKey(const Key('ai-popup-retry')));
      await tester.pumpAndSettle();
      expect(lastResult, isA<AiEditRetry>());
    });

    testWidgets('tapping a suggested option answers with that option', (
      tester,
    ) async {
      await _openPopup(
        tester,
        _preview(
          outcome: _outcome(
            action: AiEditAction.clarify,
            confidence: 0.45,
            result: '',
            question: 'Which part should change?',
            options: [
              'modify only the last paragraph',
              'modify all paragraphs',
            ],
          ),
        ),
      );
      // Both options are tappable buttons.
      expect(
        find.byKey(const Key('ai-popup-option-modify only the last paragraph')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('ai-popup-option-modify all paragraphs')),
        findsOneWidget,
      );
      await tester.tap(
        find.byKey(const Key('ai-popup-option-modify only the last paragraph')),
      );
      await tester.pumpAndSettle();
      expect(lastResult, isA<AiEditClarifyAnswer>());
      expect(
        (lastResult as AiEditClarifyAnswer).answer,
        'modify only the last paragraph',
      );
    });

    testWidgets('no option buttons when the model gave none', (tester) async {
      await _openPopup(tester, clarifyPreview());
      expect(
        find.byWidgetPredicate(
          (w) =>
              w.key is ValueKey<String> &&
              (w.key as ValueKey<String>).value.startsWith('ai-popup-option-'),
        ),
        findsNothing,
      );
    });
  });
}
