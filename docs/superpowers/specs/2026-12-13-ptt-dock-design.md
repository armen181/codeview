# PTT dock — bar toggle + hold-means-mic

_2026-12-13 · approved in conversation ("yes lets do it i will check manually")_

## Intent

While an opencode session runs, opencode's touch bar (`+ / @ !`, Send/Stop)
permanently takes the bottom of the screen on phones (hard-coded: shown
while composing OR while a session runs; no opencode setting). The user
wants a button above the microphone that hides/shows that bar, nicer
buttons than plain circles, and intuitive touch logic: a HOLD always means
"microphone", even when the finger lands on the other button.

## Goals / non-goals / anti-goals

- **Goals:** one rounded control panel ("dock") on the right edge where the
  mic is now: bar button (top) · AI edit (only when enabled, as today) ·
  mic (largest). Tap the bar button → hide/show opencode's touch bar;
  remembered across restarts; default shown. Hold the bar button ≥ ~0.2 s
  → becomes the mic (haptic tick; mic lights up; records until release).
  A quick mic tap (< ~0.3 s) is a mis-tap: silently ignored (no "No speech
  detected"). Finger drift while holding never aborts (as today).
- **Non-goals:** auto show/hide on typing (replaced by the manual button);
  changing opencode in any other way.
- **Anti-goals:** breaking dictation flows or test keys
  (`voice-input-button`, `ai-voice-input-button`); touching non-opencode
  pages.

## Approaches

1. **Manual toggle button in a restyled dock — PICKED** (user's request).
2. Auto: show the bar only while the keyboard is open / box has unsent
   text — superseded by the user's simpler manual design.

## Design

- Hiding = one injected `<style id="codeview-hide-touch-bar">` with
  `[data-slot="composer-touch-bar"]{display:none !important}` on OpenCode
  servers only; added/removed live on toggle, re-applied after every page
  load. Its mount (`composer-touch-bar-mount`) has no padding, so the space
  is fully reclaimed. If opencode renames the bar, the rule just matches
  nothing.
- With the bar hidden, Send/Stop are hidden too; one tap brings them back.
- Look: dark translucent panel (opencode-like), thin border, soft shadow,
  thin dividers; listening = red fill with a pulsing glow; processing =
  spinner; live preview stays to the left.
- The dock shows when the mic shows today (voice input on + OpenCode
  server).

## Constraints

- No new dependencies. Existing integration tests hold the mic 700 ms
  (> guard) and must keep working.

## Left to the builder

Icons, exact sizes/colours, threshold values within "~0.2 s" / "~0.3 s".
