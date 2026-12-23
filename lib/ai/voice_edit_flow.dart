import 'dart:async';

import 'package:codeview/ai/ai_edit_controller.dart';
import 'package:codeview/ai/ai_providers.dart';
import 'package:codeview/ai/edit_risk.dart';
import 'package:codeview/ai/llm_client.dart';
import 'package:codeview/speech/insert_script.dart';

/// What the user did with the confirmation popup.
sealed class AiEditPopupResult {
  const AiEditPopupResult();
}

/// Apply [text] (the proposed result, possibly edited by hand).
class AiEditApply extends AiEditPopupResult {
  const AiEditApply(this.text);

  final String text;
}

/// Re-run the analysis with the same inputs.
class AiEditRetry extends AiEditPopupResult {
  const AiEditRetry();
}

/// The user answered a clarification question; [answer] is fed back to
/// the model for a second round.
class AiEditClarifyAnswer extends AiEditPopupResult {
  const AiEditClarifyAnswer(this.answer);

  final String answer;
}

/// The user spoke a refinement while the confirm card was open ("only the
/// last sentence"): re-analyze the ORIGINAL text with [instruction], the
/// first request riding along as multi-turn context.
class AiEditRefine extends AiEditPopupResult {
  const AiEditRefine(this.instruction);

  final String instruction;
}

/// Abandon the edit; the composer is left untouched.
class AiEditCancel extends AiEditPopupResult {
  const AiEditCancel();
}

/// Everything the card (or the manual-edit sheet) needs for one proposal.
class AiEditPreview {
  const AiEditPreview({
    required this.existingText,
    required this.instruction,
    required this.outcome,
    this.risk,
  });

  final String existingText;
  final String instruction;
  final AiEditOutcome outcome;

  /// Why the edit needs attention (null for clarify questions).
  final EditRisk? risk;
}

/// An edit that landed in the composer — drives the Undo toast.
class AiAppliedEdit {
  const AiAppliedEdit({
    required this.summary,
    required this.previousText,
    required this.newText,
    required this.silent,
  });

  /// What changed ("Fixed 2 typos"); a generic line when the model gave
  /// none.
  final String summary;

  /// The composer text before the edit — what Undo restores.
  final String previousText;
  final String newText;

  /// True when applied without asking (Smart/Always).
  final bool silent;
}

/// Result of [VoiceEditFlow.process].
enum VoiceEditOutcome {
  /// The composer was empty — the caller should fall back to the direct
  /// insert path.
  empty,

  /// An edit was applied to the composer.
  applied,

  /// Nothing changed: the user cancelled, nothing needed changing, or an
  /// error was reported.
  notApplied,
}

/// Orchestrates the AI editing pipeline for one dictated instruction —
/// "Smart apply":
///
/// 1. read the composer (empty → the caller inserts the dictation as is),
/// 2. analyze (signalled via [onThinking]; [isCancelled] is honored when
///    the answer arrives),
/// 3. a question is ALWAYS put to the user ([present]) — never answered
///    automatically, in any mode,
/// 4. an edit is classified by [assessEdit]: it applies silently when the
///    mode is Always, or Smart and the edit is light; otherwise the
///    confirm card ([present]) decides — apply, keep mine, retry, edit by
///    hand, or a spoken refinement,
/// 5. every applied edit reports [onApplied] (the caller offers Undo).
///
/// Every side effect is injected so the decision loop is unit-testable
/// without widgets or a network.
class VoiceEditFlow {
  VoiceEditFlow({
    required this.readComposer,
    required this.analyze,
    required this.apply,
    required this.present,
    required this.settings,
    this.previousInstruction,
    this.onError,
    this.onFailure,
    this.onApplied,
    this.onNoChange,
    this.onThinking,
    this.isCancelled,
    this.pageTimeout = const Duration(seconds: 10),
  });

  /// Reads the composer's current text; null = the read failed.
  final Future<String?> Function() readComposer;

  /// The intent analysis (LLM call). Throws [LlmFailure] on failure.
  final Future<AiEditOutcome> Function(
    String existing,
    String instruction, {
    String? question,
    String? answer,
    String? previousInstruction,
  })
  analyze;

  /// Replaces the composer content with [text]; false = insert failed.
  final Future<bool> Function(String text) apply;

  /// Shows a proposal or question and resolves with the user's decision.
  final Future<AiEditPopupResult> Function(AiEditPreview preview) present;

  final AiSettings settings;

  /// The instruction from the previous dictation in this session — the
  /// multi-turn context that lets corrections ("not all, only last")
  /// refer back to an earlier request.
  final String? previousInstruction;

  /// Reports a user-presentable error.
  final void Function(String message)? onError;

  /// Like [onError], with the dictation the flow gave up on, so that it can
  /// be offered to the user. Called instead of [onError] when set.
  final void Function(String message, String dictation)? onFailure;

  /// Fired when an edit was actually applied (offer Undo).
  final void Function(AiAppliedEdit edit)? onApplied;

  /// Fired when the model proposed no change.
  final void Function(String message)? onNoChange;

  /// True while an analysis (LLM call) is running.
  final void Function(bool thinking)? onThinking;

  /// Checked when an analysis returns: true = the user cancelled while it
  /// was thinking, the result is dropped silently.
  final bool Function()? isCancelled;

  /// A page that does not answer counts as a failed read or insert.
  final Duration pageTimeout;

  void _fail(String message, String dictation) => onFailure != null
      ? onFailure!(message, dictation)
      : onError?.call(message);

  Future<String?> _read() async {
    try {
      return await readComposer().timeout(pageTimeout);
    } on TimeoutException {
      return null;
    }
  }

  Future<VoiceEditOutcome> process(String instruction) async {
    final existing = await _read();
    if (existing == null) {
      _fail('Could not read the chat input.', instruction);
      return VoiceEditOutcome.notApplied;
    }
    if (existing.trim().isEmpty) return VoiceEditOutcome.empty;

    var current = instruction;
    var context = previousInstruction;
    var text = existing; // the composer text the proposal is based on
    var refreshes = 0;
    var answerRetried = false;
    var outcome = await _analyze(text, current, context);
    if (outcome == null) return VoiceEditOutcome.notApplied;

    while (true) {
      final String toApply;
      final bool silent;
      if (outcome!.needsClarification) {
        final decision = await present(
          AiEditPreview(
            existingText: text,
            instruction: current,
            outcome: outcome,
          ),
        );
        final next = await _follow(decision, text, current, context, outcome);
        if (next == null) return VoiceEditOutcome.notApplied;
        (outcome, current, context) = next;
        continue;
      }
      if (outcome.result.trim() == text.trim()) {
        onNoChange?.call('No changes needed');
        return VoiceEditOutcome.notApplied;
      }
      final risk = assessEdit(
        before: text,
        outcome: outcome,
        instruction: current,
      );
      // The model answered the draft instead of editing it: ask once more
      // with an explicit reminder; a second answer goes to the card.
      if (risk.reason == kLooksLikeAnswer && !answerRetried) {
        answerRetried = true;
        outcome = await _analyze(
          text,
          '$current\n(Reminder: edit the draft or append this speech to it — '
          'do not answer it.)',
          context,
          spoken: current,
        );
        if (outcome == null) return VoiceEditOutcome.notApplied;
        continue;
      }
      final mode = settings.effectiveApplyMode;
      if (mode == AiApplyMode.always ||
          (mode == AiApplyMode.smart && risk.light)) {
        toApply = outcome.result;
        silent = true;
      } else {
        final decision = await present(
          AiEditPreview(
            existingText: text,
            instruction: current,
            outcome: outcome,
            risk: risk,
          ),
        );
        if (decision case AiEditApply(text: final chosen)) {
          toApply = chosen;
          silent = false;
        } else {
          final next = await _follow(decision, text, current, context, outcome);
          if (next == null) return VoiceEditOutcome.notApplied;
          (outcome, current, context) = next;
          continue;
        }
      }
      // Never overwrite what the user typed/dictated while the AI was
      // thinking (or while the card was open): re-read right before the
      // write; if it changed, redo the edit on the current text (once).
      final now = await _read();
      if (now == null) {
        _fail('Could not read the chat input.', current);
        return VoiceEditOutcome.notApplied;
      }
      if (now.trim() != text.trim()) {
        // Changed by hand in the card: the user's own words, not to be
        // replaced by another proposal.
        final own = !silent && toApply.trim() != outcome.result.trim();
        if (now.trim().isEmpty || own) {
          _fail(
            now.trim().isEmpty
                ? 'The message was sent meanwhile.'
                : 'Your text changed meanwhile. Your edit was not applied.',
            own ? toApply : current,
          );
          return VoiceEditOutcome.notApplied;
        }
        if (++refreshes > 1) {
          _fail(
            'Your text changed meanwhile — the AI edit was dropped.',
            current,
          );
          return VoiceEditOutcome.notApplied;
        }
        text = now;
        outcome = await _analyze(text, current, context);
        if (outcome == null) return VoiceEditOutcome.notApplied;
        continue;
      }
      // Cancelled/dismissed in the meantime: write nothing.
      if (isCancelled?.call() ?? false) return VoiceEditOutcome.notApplied;
      return _apply(text, toApply, outcome.summary, silent, current);
    }
  }

  /// Runs the follow-up a non-apply decision asks for. Returns the new
  /// (outcome, instruction, context), or null when the flow ends (cancel,
  /// or a failed/cancelled analysis).
  Future<(AiEditOutcome, String, String?)?> _follow(
    AiEditPopupResult decision,
    String text,
    String current,
    String? context,
    AiEditOutcome outcome,
  ) async {
    switch (decision) {
      case AiEditApply():
        return null; // handled by the caller
      case AiEditRetry():
        final next = await _analyze(text, current, context);
        return next == null ? null : (next, current, context);
      case AiEditClarifyAnswer(:final answer):
        final next = await _analyze(
          text,
          current,
          context,
          question: outcome.question,
          answer: answer,
        );
        return next == null ? null : (next, current, context);
      case AiEditRefine(:final instruction):
        final next = await _analyze(text, instruction, current);
        return next == null ? null : (next, instruction, current);
      case AiEditCancel():
        return null;
    }
  }

  /// One analysis, bracketed by [onThinking]. Null = failed (reported) or
  /// cancelled while thinking (silent). [spoken]: what the user said, when
  /// [instruction] has more than that.
  Future<AiEditOutcome?> _analyze(
    String existing,
    String instruction,
    String? context, {
    String? question,
    String? answer,
    String? spoken,
  }) async {
    final dictation = spoken ?? instruction;
    onThinking?.call(true);
    try {
      final outcome = await analyze(
        existing,
        instruction,
        question: question,
        answer: answer,
        previousInstruction: context,
      );
      return (isCancelled?.call() ?? false) ? null : outcome;
    } on LlmFailure catch (e) {
      if (!(isCancelled?.call() ?? false)) _fail(e.message, dictation);
      return null;
    } catch (e) {
      if (!(isCancelled?.call() ?? false)) {
        _fail('AI editing failed: $e', dictation);
      }
      return null;
    } finally {
      onThinking?.call(false);
    }
  }

  Future<VoiceEditOutcome> _apply(
    String previous,
    String text,
    String summary,
    bool silent,
    String dictation,
  ) async {
    bool applied;
    try {
      applied = await apply(text).timeout(pageTimeout);
    } on TimeoutException {
      applied = false;
    } on InsertFailure {
      applied = false;
    }
    if (!applied) {
      _fail('Could not apply the edited text.', dictation);
      return VoiceEditOutcome.notApplied;
    }
    onApplied?.call(
      AiAppliedEdit(
        summary: summary.isNotEmpty ? summary : 'Edit applied',
        previousText: previous,
        newText: text,
        silent: silent,
      ),
    );
    return VoiceEditOutcome.applied;
  }
}

/// Where a finished dictation goes.
enum DictationRoute {
  /// A card is open: the dictation answers its question / refines it.
  replyToCard,

  /// The AI is still thinking on the previous instruction: don't start a
  /// second flow (the user is told to wait).
  busy,

  /// Insert the text as is.
  insert,

  /// Run the AI editing flow.
  ai,
}

/// Routes a dictation: an open card always gets it (whichever mic was
/// used — "hold the mic to refine/answer"); a new AI instruction waits
/// while the previous one is thinking; otherwise AI or plain insert per
/// [routeToAi] (see `shouldRouteToAi`).
DictationRoute routeDictation({
  required bool awaitingVoice,
  required bool aiThinking,
  required bool routeToAi,
}) {
  if (awaitingVoice) return DictationRoute.replyToCard;
  if (!routeToAi) return DictationRoute.insert;
  return aiThinking ? DictationRoute.busy : DictationRoute.ai;
}
