# AI editing — Smart apply + animated assistant bubble

_2026-12-13 · approved in conversation ("implement AI improvements, make it
nice animated, use the microphone buttons… AI icon animation while
thinking"). Visual details delegated to the builder (recorded below)._

## Intent

AI edits must stop being both annoying and risky: light fixes (spelling,
grammar, punctuation…) apply silently with Undo; anything that needs
attention asks — in a compact, animated card that opens from the mic dock,
not a full-screen sheet. While the AI works, its icon visibly "thinks".

## Findings that motivate it

- Since 7894004 "Auto apply changes" (default on) applies EVERY result
  (rewrites, deletes, low confidence) and auto-answers clarify questions
  with option #1; "Ask before applying" is ignored when it is on.
- No undo; the ask path is a heavy modal sheet; the only risk signal is the
  model's self-reported confidence; no progress/cancel while waiting.

## Goals

- Apply mode (one setting, "When AI changes your text"): **Always ask ·
  Smart (default) · Always apply**. Migration from the two old switches:
  ask off → Always apply; ask on + auto off → Always ask; else Smart.
- Smart: silent apply + Undo toast only for LIGHT edits; otherwise a
  confirm card. Clarify questions are NEVER auto-answered (all modes).
- Light = ALL of: action append/modify/insert · model `change_type` in
  {spelling, grammar, punctuation, capitalization, formatting, append} ·
  confidence ≥ 0.8 · local word diff: removed words ≤ max(2, 15 % of the
  original) (append/insert: nothing removed) · no changed token that is a
  path/URL/number/code/@mention or a negation (not, never, don't, …).
  Meaning-preserving rewording (shorten/clearer/polite) → card (user's
  "requires attention"; builder's call on the open boundary).
- Model returns two new fields: `change_type` and `summary` (≤ 8 words,
  e.g. "Fixed 2 typos"); missing fields → treated as attention.
- Unchanged result → "No changes needed" toast, nothing applied.
- Undo after every apply (silent or confirmed) restores the exact previous
  text without an AI call.
- Voice: while a card is open, holding any mic answers the question /
  refines the proposal (refinement = new instruction with the original as
  multi-turn context). The AI flow runs detached from the PTT session so
  the mic is free.
- Thinking: the dock's AI icon animates (sweeping gradient + pulse + glow);
  in single-button mode the mic morphs into the animated sparkles. A
  "Thinking · Ns" pill shows next to the dock; tap = cancel (result
  ignored).

## Visual design (builder's calls)

- ONE bubble surface left of the dock (right 12+60+10, bottom aligned with
  the dock — where the live preview already sits), dark translucent like
  the dock, radius 20, thin border, soft shadow, small tail pointing at
  the dock. It is born from the dock: scale 0.6→1 from bottom-right with
  an overshoot curve + fade; then MORPHS between states (AnimatedSize from
  bottom-right + cross-fade/scale): thinking pill → card → toast → gone.
- Confirm card: animated sparkles + summary (bold) + reason chip (e.g.
  "Changes wording"); compact word diff (removed red strikethrough, added
  green, unchanged runs collapsed to "…"), scrollable; actions Keep mine ·
  Apply (filled) · ⋯ (Edit manually = the old sheet, Retry); hint "Hold 🎙
  to refine".
- Question card: sparkles + question; option chips fade/slide in
  staggered; hint "or hold 🎙 to answer"; Cancel.
- Toast: ✓ + summary + Undo; a thin bar shrinks over 5 s, then the bubble
  collapses back into the dock.

## Non-goals

Streaming, true HTTP abort on cancel, learning per-category preferences,
local "plain append" shortcut (later phases).

## Constraints

No new dependencies. The on-device live AI test and setup script move to
the new keys/mode (cannot be run here: the device suite wipes app data).
