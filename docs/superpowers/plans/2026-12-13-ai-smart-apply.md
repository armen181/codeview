# AI Smart Apply Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Risk-based apply policy (light edits silent + Undo, attention → card, questions never auto-answered) with an animated assistant bubble born from the PTT dock and an animated "thinking" AI icon.

**Architecture:** Pure layers first (word diff, risk assessment, schema fields, apply-mode setting), then the decision loop (`VoiceEditFlow`) against injected callbacks, then UI (`AiBubbleController` + `AiBubble`, animated sparkles in the dock), then `HomeScreen` wiring (flow detached from the PTT session; dictation while a card waits = voice reply).

**Tech Stack:** Flutter/Dart, flutter_test. No new dependencies.

**Spec:** `docs/superpowers/specs/2026-12-13-ai-smart-apply-design.md`

## Global Constraints

- Light rule exactly as the spec (actions, change types, conf ≥ 0.8, removed ≤ max(2, 15 %), critical tokens, negations).
- Apply modes `ask | smart | always`, stored under `aiApplyMode`; legacy migration as in the spec; default Smart.
- Clarify is never auto-answered in any mode.
- Keys: `ai-bubble`, `ai-thinking`, `ai-card-apply`, `ai-card-keep`, `ai-card-more`, `ai-card-diff`, `ai-card-option-<text>`, `ai-toast-undo`, `ai-apply-mode`.

## Review Focus

- Dictation while the AI is still thinking (not awaiting): must not start a second flow.
- Card open and the user switches server / leaves the page: pending decision must complete (cancel), no hung future.
- Very long texts: diff must not freeze the UI (size cap → treat as attention, show result only).
- Undo after the user typed more text: Undo restores the pre-edit text (documented; acceptable) — never crash.
- Model omits `change_type`/`summary`: attention + sensible fallback summary.

---

### Task 1: Word diff
**Files:** Create `lib/ai/text_diff.dart`; Test `test/ai/text_diff_test.dart`
**Produces:** `List<DiffOp> diffWords(String a, String b)` (`DiffOp{DiffKind kind; String text}`, kinds equal/removed/added; whitespace kept as tokens); `DiffStats diffStats(List<DiffOp>)` (`removedWords`, `addedWords`, `originalWords`, `changedTokens`); `List<DiffOp> compactDiff(List<DiffOp>, {int context = 4})` (long equal runs collapsed with an ellipsis op); size cap `kMaxDiffCells` → null-safe fallback (`diffWords` returns one removed + one added op).
- [ ] RED tests (identical → all equal; typo fix → 1 removed/1 added; append → only added; compact collapses middle; oversized input → fallback) · run FAIL · implement LCS · run PASS.

### Task 2: Schema + risk
**Files:** Modify `lib/ai/ai_edit_controller.dart`; Create `lib/ai/edit_risk.dart`; Tests `test/ai/ai_edit_controller_test.dart`, `test/ai/edit_risk_test.dart`
**Produces:** `AiEditOutcome.changeType` (String, '' when missing), `.summary` (String); prompt documents both; `EditRisk assessEdit({required String before, required AiEditOutcome outcome})` → `EditRisk{bool light; String reason; DiffStats stats}`.
- [ ] RED (parser reads/defaults the fields; prompt mentions them; risk: typo fix light; append light; rewrite/rephrase attention; low conf attention; >15 % removed attention; number/path/@mention/negation changed attention; missing change_type attention) · FAIL · implement · PASS.

### Task 3: Apply mode setting
**Files:** Modify `lib/ai/ai_providers.dart`, `lib/data/settings_store.dart`, `lib/screens/settings_screen.dart`; Tests `test/data/settings_store_test.dart`, `test/screens/settings_screen_test.dart`
**Produces:** `enum AiApplyMode { ask, smart, always }`; `AiSettings.applyMode` (optional; getter `effectiveApplyMode` falls back to the legacy mapping); `SettingsStore.loadAiApplyMode()/setAiApplyMode()` with migration; Settings: one SegmentedButton key `ai-apply-mode` replacing the two switches.
- [ ] RED (migration table; round-trip; settings UI selects + persists) · FAIL · implement · PASS.

### Task 4: Decision loop
**Files:** Modify `lib/ai/voice_edit_flow.dart`; Test `test/ai/voice_edit_flow_test.dart` (rewritten for the new policy)
**Produces:** `AiEditRefine(String text)` result; `VoiceEditFlow` callbacks `present(AiEditPreview)` (preview gains `EditRisk? risk`), `onApplied(AiAppliedEdit{summary, previousText, silent})`, `onNoChange(String summary)`, `onThinking(bool)`, `isCancelled()`.
- [ ] RED (smart: light silent + onApplied silent; attention → present; always: silent; ask: present; clarify → present in every mode, never auto-picked; refine re-analyzes with previousInstruction = original; unchanged → onNoChange; cancelled after analysis → nothing applied; thinking toggles) · FAIL · implement · PASS.

### Task 5: Animated sparkles + dock thinking
**Files:** Create `lib/widgets/ai_sparkles.dart`; Modify `lib/widgets/ptt_dock.dart`, `lib/widgets/voice_input_button.dart`; Tests `test/widgets/ai_sparkles_test.dart`, `test/widgets/ptt_dock_test.dart`
**Produces:** `AiSparkles({double size, bool animate})`; `PttDock.aiThinking` (bool): AI segment shows animated sparkles; without AI segment the mic shows them.
- [ ] RED (animate → running animations; dock thinking shows `AiSparkles(animate: true)` in AI segment / in mic when no AI segment) · FAIL · implement · PASS.

### Task 6: Bubble controller + bubble UI
**Files:** Create `lib/ai/ai_bubble_controller.dart`, `lib/widgets/ai_bubble.dart`; Tests `test/ai/ai_bubble_controller_test.dart`, `test/widgets/ai_bubble_test.dart`
**Produces:** `AiBubbleController` (ChangeNotifier): `startThinking()`, `stopThinking()`, `cancel()`, `bool get cancelled`, `Future<AiEditPopupResult> present(AiEditPreview)`, `decide(AiEditPopupResult)`, `bool get awaitingVoice`, `voiceReply(String)`, `showToast(String, {VoidCallback? onUndo})`, `dismiss()`; `AiBubble({controller, onEditManually})`.
- [ ] RED (state transitions; present/decide completes; voiceReply → ClarifyAnswer / Refine; toast auto-hides after 5 s; dismiss completes pending with Cancel; widget: thinking pill + tap cancels; card buttons complete; diff rendered; options chips; undo tapped) · FAIL · implement · PASS.

### Task 7: HomeScreen wiring + docs + device tests
**Files:** Modify `lib/screens/home_screen.dart`, `AGENTS.md`, `integration_test/suite/ai_editing_live_test.dart`, `integration_test/suite/setup_ai_settings_test.dart`, `tool/setup_ai.sh`
- [ ] Wire: AI route reads the composer (empty → plain insert), then runs the flow detached; dictation while `awaitingVoice` → `voiceReply`; while thinking → "AI is still working"; bubble positioned left of the dock (replaces the preview while visible); Undo → apply previous text; server switch → `dismiss()`. Full suite + analyze + format; release build.
