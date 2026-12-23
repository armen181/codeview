import 'dart:async';

import 'package:flutter_test/flutter_test.dart';

import 'package:codeview/ai/ai_edit_controller.dart';
import 'package:codeview/ai/ai_providers.dart';
import 'package:codeview/ai/llm_client.dart';
import 'package:codeview/ai/edit_risk.dart';
import 'package:codeview/ai/voice_edit_flow.dart';

const _existing = 'Please fix teh failing test';

/// A light edit (typo fix) of [_existing].
AiEditOutcome _light() => const AiEditOutcome(
  action: AiEditAction.modify,
  confidence: 0.95,
  reasoning: '',
  question: null,
  result: 'Please fix the failing test',
  changeType: 'spelling',
  summary: 'Fixed a typo',
);

/// An edit that needs attention (rewording).
AiEditOutcome _attention() => const AiEditOutcome(
  action: AiEditAction.modify,
  confidence: 0.95,
  reasoning: '',
  question: null,
  result: 'Could you repair the broken test?',
  changeType: 'rephrase',
  summary: 'Reworded the request',
);

AiEditOutcome _clarify() => const AiEditOutcome(
  action: AiEditAction.clarify,
  confidence: 0.5,
  reasoning: '',
  question: 'Which test?',
  result: '',
  options: ['the unit test', 'the device test'],
);

class _Harness {
  _Harness({AiApplyMode mode = AiApplyMode.smart, this.previousInstruction})
    : settings = AiSettings(
        enabled: true,
        providerId: 'custom',
        model: 'm',
        endpoint: 'http://example.test',
        apiKey: '',
        temperature: 0.2,
        applyMode: mode,
      );

  final AiSettings settings;
  final String? previousInstruction;
  String? composerText = _existing;

  /// Scripted composer reads (first read first); afterwards [composerText].
  final reads = <String>[];
  int readCount = 0;

  /// Cancel the flow when the composer is read this many times.
  int? cancelOnRead;
  bool readFails = false;
  bool readHangs = false;
  bool applySucceeds = true;
  bool applyHangs = false;
  bool analyzeFails = false;
  bool cancelled = false;
  final outcomes = <AiEditOutcome Function()>[];
  final applied = <String>[];
  final errors = <String>[];

  /// The dictations given back with a failure.
  final lost = <String>[];
  final noChanges = <String>[];
  final previews = <AiEditPreview>[];
  final decisions = <AiEditPopupResult>[];
  final appliedEdits = <AiAppliedEdit>[];
  final thinking = <bool>[];
  final calls = <Map<String, String?>>[];

  late final VoiceEditFlow flow = VoiceEditFlow(
    readComposer: () async {
      if (++readCount == cancelOnRead) cancelled = true;
      if (readFails) return null;
      if (readHangs) return Completer<String?>().future;
      return reads.isNotEmpty ? reads.removeAt(0) : composerText;
    },
    analyze:
        (existing, instruction, {question, answer, previousInstruction}) async {
          calls.add({
            'existing': existing,
            'instruction': instruction,
            'question': question,
            'answer': answer,
            'previous': previousInstruction,
          });
          if (analyzeFails) throw const LlmFailure('provider exploded');
          return outcomes.removeAt(0)();
        },
    apply: (text) async {
      applied.add(text);
      if (applyHangs) return Completer<bool>().future;
      return applySucceeds;
    },
    present: (preview) async {
      previews.add(preview);
      return decisions.removeAt(0);
    },
    settings: settings,
    previousInstruction: previousInstruction,
    onFailure: (message, dictation) {
      errors.add(message);
      lost.add(dictation);
    },
    pageTimeout: const Duration(milliseconds: 20),
    onApplied: appliedEdits.add,
    onNoChange: noChanges.add,
    onThinking: thinking.add,
    isCancelled: () => cancelled,
  );
}

void main() {
  group('the dictation comes back when the flow gives up', () {
    test('no answer from the AI, no composer, no insert', () async {
      final failed = _Harness()..analyzeFails = true;
      await failed.flow.process('fix it');
      expect(failed.lost, ['fix it']);
      expect(failed.errors.single, contains('provider exploded'));

      final unreadable = _Harness()..readFails = true;
      await unreadable.flow.process('fix it');
      expect(unreadable.lost, ['fix it']);

      final refused = _Harness()
        ..outcomes.add(_light)
        ..applySucceeds = false;
      await refused.flow.process('fix it');
      expect(refused.lost, ['fix it']);
    });

    test('a page that never answers is a failure, not a hang', () async {
      final read = _Harness()..readHangs = true;
      expect(await read.flow.process('fix it'), VoiceEditOutcome.notApplied);
      expect(read.lost, ['fix it']);

      final apply = _Harness()
        ..outcomes.add(_light)
        ..applyHangs = true;
      expect(await apply.flow.process('fix it'), VoiceEditOutcome.notApplied);
      expect(apply.lost, ['fix it']);
    });

    test('after an answer, the user gets their own words back', () async {
      final h = _Harness()
        ..outcomes.addAll([
          _clarify,
          () => throw const LlmFailure('provider exploded'),
        ])
        ..decisions.add(const AiEditClarifyAnswer('the unit test'));
      await h.flow.process('fix it');
      expect(h.lost, ['fix it']);
    });

    test('a cancelled flow reports nothing', () async {
      final h = _Harness()
        ..analyzeFails = true
        ..cancelled = true;
      await h.flow.process('fix it');
      expect(h.lost, isEmpty);
      expect(h.errors, isEmpty);
    });
  });

  test('empty composer falls through to the direct insert path', () async {
    final h = _Harness()..composerText = '  ';
    expect(await h.flow.process('fix it'), VoiceEditOutcome.empty);
    expect(h.calls, isEmpty);
  });

  test('a failed composer read reports an error', () async {
    final h = _Harness()..readFails = true;
    expect(await h.flow.process('fix it'), VoiceEditOutcome.notApplied);
    expect(h.errors.single, contains('read'));
  });

  group('smart', () {
    test('a light fix applies silently and offers Undo', () async {
      final h = _Harness()..outcomes.add(_light);
      expect(await h.flow.process('fix typos'), VoiceEditOutcome.applied);
      expect(h.previews, isEmpty);
      expect(h.applied, ['Please fix the failing test']);
      final edit = h.appliedEdits.single;
      expect(edit.silent, isTrue);
      expect(edit.previousText, _existing);
      expect(edit.summary, 'Fixed a typo');
    });

    test('an edit that needs attention shows the card with its risk', () async {
      final h = _Harness()
        ..outcomes.add(_attention)
        ..decisions.add(const AiEditApply('Could you repair the broken test?'));
      expect(await h.flow.process('make it polite'), VoiceEditOutcome.applied);
      expect(h.previews.single.risk!.light, isFalse);
      expect(h.previews.single.risk!.reason, 'Changes wording');
      expect(h.appliedEdits.single.silent, isFalse);
    });
  });

  test('always: even edits that need attention apply silently', () async {
    final h = _Harness(mode: AiApplyMode.always)..outcomes.add(_attention);
    expect(await h.flow.process('make it polite'), VoiceEditOutcome.applied);
    expect(h.previews, isEmpty);
    expect(h.appliedEdits.single.silent, isTrue);
  });

  test('ask: even a light fix shows the card', () async {
    final h = _Harness(mode: AiApplyMode.ask)
      ..outcomes.add(_light)
      ..decisions.add(const AiEditApply('Please fix the failing test'));
    expect(await h.flow.process('fix typos'), VoiceEditOutcome.applied);
    expect(h.previews.single.risk!.light, isTrue);
  });

  for (final mode in AiApplyMode.values) {
    test(
      '${mode.name}: a question is always asked, never auto-answered',
      () async {
        final h = _Harness(mode: mode)
          ..outcomes.addAll([_clarify, _light])
          ..decisions.add(const AiEditClarifyAnswer('the unit test'));
        if (mode == AiApplyMode.ask) {
          h.decisions.add(const AiEditApply('Please fix the failing test'));
        }
        expect(await h.flow.process('fix it'), VoiceEditOutcome.applied);
        expect(h.previews.first.outcome.needsClarification, isTrue);
        // The user's own answer (not option #1 picked silently) went back.
        expect(h.calls[1]['question'], 'Which test?');
        expect(h.calls[1]['answer'], 'the unit test');
      },
    );
  }

  test(
    'a spoken refinement re-analyzes with the first request as context',
    () async {
      final h = _Harness()
        ..outcomes.addAll([_attention, _light])
        ..decisions.add(const AiEditRefine('only fix the typo'));
      expect(await h.flow.process('improve it'), VoiceEditOutcome.applied);
      expect(h.calls[1]['instruction'], 'only fix the typo');
      expect(h.calls[1]['previous'], 'improve it');
      expect(h.calls[1]['existing'], _existing);
      expect(h.appliedEdits.single.silent, isTrue); // the refined edit is light
    },
  );

  test('retry re-runs the analysis, then applies the new proposal', () async {
    final h = _Harness()
      ..outcomes.addAll([_attention, _attention])
      ..decisions.addAll([
        const AiEditRetry(),
        const AiEditApply('Could you repair the broken test?'),
      ]);
    expect(await h.flow.process('polish'), VoiceEditOutcome.applied);
    expect(h.calls, hasLength(2));
    expect(h.previews, hasLength(2));
  });

  test('keep mine (cancel) leaves the text untouched', () async {
    final h = _Harness()
      ..outcomes.add(_attention)
      ..decisions.add(const AiEditCancel());
    expect(await h.flow.process('polish'), VoiceEditOutcome.notApplied);
    expect(h.applied, isEmpty);
  });

  test('text edited by hand is applied as is', () async {
    final h = _Harness()
      ..outcomes.add(_attention)
      ..decisions.add(const AiEditApply('my own words'));
    await h.flow.process('polish');
    expect(h.applied, ['my own words']);
    expect(h.appliedEdits.single.newText, 'my own words');
  });

  test('an unchanged proposal says so and applies nothing', () async {
    final h = _Harness()
      ..outcomes.add(
        () => const AiEditOutcome(
          action: AiEditAction.modify,
          confidence: 0.95,
          reasoning: '',
          question: null,
          result: _existing,
          changeType: 'grammar',
        ),
      );
    expect(await h.flow.process('fix grammar'), VoiceEditOutcome.notApplied);
    expect(h.noChanges.single, 'No changes needed');
    expect(h.applied, isEmpty);
    expect(h.previews, isEmpty);
  });

  test('cancelled while thinking: nothing applied, nothing asked', () async {
    final h = _Harness()
      ..outcomes.add(() {
        return _light();
      });
    h.cancelled = true;
    expect(await h.flow.process('fix typos'), VoiceEditOutcome.notApplied);
    expect(h.applied, isEmpty);
    expect(h.previews, isEmpty);
    expect(h.errors, isEmpty);
  });

  test('a cancel right before the write still applies nothing', () async {
    final h = _Harness()
      ..outcomes.add(_light)
      ..cancelOnRead = 2; // the pre-write freshness read
    expect(await h.flow.process('fix typos'), VoiceEditOutcome.notApplied);
    expect(h.applied, isEmpty);
  });

  test('thinking is signalled around every analysis', () async {
    final h = _Harness()
      ..outcomes.addAll([_attention, _light])
      ..decisions.add(const AiEditRetry());
    await h.flow.process('polish');
    expect(h.thinking, [true, false, true, false]);
  });

  test('an analysis failure reports the error and stops thinking', () async {
    final h = _Harness()..analyzeFails = true;
    expect(await h.flow.process('fix'), VoiceEditOutcome.notApplied);
    expect(h.errors.single, 'provider exploded');
    expect(h.thinking, [true, false]);
  });

  test('a failed apply reports the error', () async {
    final h = _Harness()
      ..outcomes.add(_light)
      ..applySucceeds = false;
    expect(await h.flow.process('fix'), VoiceEditOutcome.notApplied);
    expect(h.errors.single, contains('apply'));
    expect(h.appliedEdits, isEmpty);
  });

  test('the previous instruction is passed as multi-turn context', () async {
    final h = _Harness(previousInstruction: 'fix grammar')
      ..outcomes.add(_light);
    await h.flow.process('not all, only last');
    expect(h.calls.single['previous'], 'fix grammar');
  });

  group('text typed while the AI was thinking is never overwritten', () {
    const typed = 'Please fix teh failing test and run the linter';

    test('the edit is redone on the current text, then applied', () async {
      final h = _Harness()
        ..reads.add(_existing) // the snapshot the first analysis sees
        ..composerText =
            typed // ...but the user kept typing
        ..outcomes.addAll([
          _light,
          () => const AiEditOutcome(
            action: AiEditAction.modify,
            confidence: 0.95,
            reasoning: '',
            question: null,
            result: 'Please fix the failing test and run the linter',
            changeType: 'spelling',
            summary: 'Fixed a typo',
          ),
        ]);
      expect(await h.flow.process('fix typos'), VoiceEditOutcome.applied);
      expect(h.calls[1]['existing'], typed);
      expect(h.applied, ['Please fix the failing test and run the linter']);
      // Undo would restore what the user actually had.
      expect(h.appliedEdits.single.previousText, typed);
    });

    test('the message was sent meanwhile: nothing goes into the empty box, '
        'and the AI is not asked again', () async {
      final h = _Harness(mode: AiApplyMode.always)
        ..reads.addAll([_existing, '  '])
        ..outcomes.add(_attention);
      expect(await h.flow.process('polish'), VoiceEditOutcome.notApplied);
      expect(h.calls, hasLength(1));
      expect(h.applied, isEmpty);
      expect(h.errors.single, contains('sent'));
      expect(h.lost, ['polish']);
    });

    test('a proposal changed by hand is given back, not thrown away', () async {
      final h = _Harness(mode: AiApplyMode.ask)
        ..reads.addAll([_existing, '$_existing and more'])
        ..outcomes.add(_attention)
        ..decisions.add(const AiEditApply('My own careful words'));
      expect(await h.flow.process('polish'), VoiceEditOutcome.notApplied);
      expect(h.calls, hasLength(1));
      expect(h.applied, isEmpty);
      expect(h.lost, ['My own careful words']);
    });

    test('text that keeps changing drops the edit with a message', () async {
      final h = _Harness(mode: AiApplyMode.always)
        ..reads.addAll([_existing, '$_existing v2', '$_existing v3'])
        ..composerText = '$_existing v4'
        ..outcomes.addAll([_attention, _attention]);
      expect(await h.flow.process('polish'), VoiceEditOutcome.notApplied);
      expect(h.applied, isEmpty);
      expect(h.errors.single, contains('changed'));
    });
  });

  group('an answer instead of an edit', () {
    AiEditOutcome answer() => const AiEditOutcome(
      action: AiEditAction.replace,
      confidence: 0.95,
      reasoning: '',
      question: null,
      result:
          'While fixing the bug, I can also run tests, review logs and '
          'update documentation for you.',
      changeType: 'content',
      summary: 'Answered',
    );

    test(
      'is retried once with a reminder, then the real edit applies',
      () async {
        final h = _Harness()
          ..composerText = 'hello please fix the'
          ..outcomes.addAll([
            answer,
            () => const AiEditOutcome(
              action: AiEditAction.append,
              confidence: 0.95,
              reasoning: '',
              question: null,
              result:
                  'hello please fix the bug. What else can you do while fixing '
                  'the bug?',
              changeType: 'append',
              summary: 'Added your question',
            ),
          ]);
        expect(
          await h.flow.process('what else you can do while fixing the bug'),
          VoiceEditOutcome.applied,
        );
        expect(h.calls, hasLength(2));
        expect(
          h.calls[1]['instruction'],
          contains('what else you can do while fixing the bug'),
        );
        expect(h.calls[1]['instruction'], contains('do not answer'));
        expect(h.previews, isEmpty); // the retried edit was light
      },
    );

    test('answering again shows the card with the reason', () async {
      final h = _Harness()
        ..composerText = 'hello please fix the'
        ..outcomes.addAll([answer, answer])
        ..decisions.add(const AiEditCancel());
      await h.flow.process('what else you can do while fixing the bug');
      expect(h.previews.single.risk!.reason, kLooksLikeAnswer);
      expect(h.applied, isEmpty);
    });
  });
}
