# Codeview — Deep Analysis & Improvement Plan

_Analyzed: Aug 19, 2026 · Flutter 3.44.x · flutter_inappwebview 6.1.5 · axevpn_flutter 3.0.3_

## Implementation status (Aug 19, 2026)

- [x] **P0-1** Server-switch animation rework — transparent-until-captured
      faces, JPEG captures, 1:1 finger tracking, velocity commit + momentum
      settle, snapshot cache (no re-capture flash on reversal), flicker-free
      2-frame commit hold, haptic on commit, animated drawer switches.
- [x] **P0-2** VPN — credentials UI (Settings > VPN), single unified connect
      path for all entry points, auto-reconnect with backoff (1/2/5/15/30 s,
      5 attempts, respects deliberate disconnects), 45 s connect timeout that
      frees the pages, remove-profile button, retry state in pill/drawer.
- [x] **P0-3** Gesture-zone direction lock (vertical scrolls never trigger
      drawer/switch).
- [x] **P1-4** All 10 bug-table fixes (pcMode reset, mic pulse + dispose-mid-
      hold, mailto/tel mangling, store parse isolation + save guards,
      settings write guards + clamps, zoom float drift, polyfill byte range +
      algorithm reject, ERR_ABORTED false-failure, double credential loads).
- [x] **P1-5** Thin top loading bar driven by the active webview's progress.
- [x] Debug overlay: CPU clamp, background pause, overlap guard.
- [x] P2: server reorder, AI-edit cancel button, theme choice, launcher
      icon, release signing. (The start screen is a plain light or dark
      background; Android 12+ shows the icon on it.)

## Second round (Dec 2026)

- [x] Switching pages: the next page is a picture that slides over the live
      one; nothing is captured while a finger is down. (Replaces P0-1's
      two-snapshot transition; the text about it below is history.)
- [x] Memory: only the shown page and its two neighbours are loaded ahead.
- [x] VPN: a running connect is not cut by the app itself, a refused
      permission is reported, late "disconnected" events are ignored.
- [x] Dictation: one session at a time, the text goes to the server it was
      spoken to and is never lost, hands-free, recent dictations.
- [x] AI editing: one key per provider, Claude and DeepSeek work as their
      providers document it.
- [x] Servers: online dots, address check, order, launcher shortcuts.
- [x] Frame times of the page switch measured on the phone (AGENTS.md, "Frame
      times").
- [ ] Two cookie-login servers on one host share cookies (needs
      inappwebview 7.x).

The rest of this file is the analysis of August 2026, kept for its reasons.

**Current health:** `flutter analyze` clean, 229/229 unit tests pass, on-device
integration suite exists. The foundations are solid — the problems below are
mostly UX/feel, animation architecture, VPN robustness gaps, and a handful of
real bugs.

**Priorities:** P0 = the user-visible pain points (do first) · P1 = real bugs ·
P2 = polish/features · P3 = hardening.

---

## P0-1 · Server-switch gesture animation (the "not good" transition)

### Root-cause analysis (why it feels bad today)

Flow: drag in bottom zone → `_onSwitchStart` captures a screenshot of the
current page (async) → `ServerSwitchTransition` overlay shows two snapshot
faces sliding → on release, either settles back or commits and swaps the
`IndexedStack` beneath.

1. **Capture-latency flash (biggest artifact).**
   `takeScreenshot()` is a platform round-trip + PNG encode of a full-screen
   image — typically 80–300 ms. But the overlay shows up on the *first*
   pointer move, and until the bytes arrive both faces are plain
   `ColoredBox`es (`server_switch_transition.dart:85-89`). Result: you drag 10
   px and the live page is replaced by a blank solid-color screen, then the
   image "pops" in 100–300 ms later. That flash IS the jank.
   (`home_screen.dart:271-332`, `server_webview.dart:169-177`)

2. **Progress lag & release snap-back.**
   During the drag, displayed progress eases toward the finger with
   `alpha = 1 - exp(-dt/60)` (`home_screen.dart:329-331`) — a ~60 ms time
   constant (~4 frames). On a fast flick the overlay visibly trails the
   finger; worse, on release the settle starts from the *lagged* value while
   the commit test used the *raw* finger value — the page snaps backward,
   then animates forward. "Rubber-band lag then jump" reads as broken.

3. **No velocity commit.**
   Commit is purely `rawProgress >= switchCommitFraction`
   (`home_screen.dart:341`). Android convention (ViewPager/PageView) commits
   a fast flick regardless of distance. Today a quick flick that ends at 25 %
   snaps back, which feels like the gesture ate the input.

4. **Direction reversal mid-drag is jarring.**
   Reversing past the start point nulls the target snapshot
   (`home_screen.dart:302-306`) → plain-color flash again, and the face jumps
   to the opposite side with no re-anchoring of progress.

5. **Commit hand-off can flicker.**
   On settle-complete the overlay is removed and `_activeIndex` swaps in the
   *same frame* (`home_screen.dart:362-370`). If the target platform view was
   occluded/rotated/low-on-memory, its first visible frame can be stale or
   a beat behind → visible snap. The snapshot and the live page also
   inevitably differ if the page changed since capture.

6. **Minor:** first 12 px of slop are not subtracted, so progress jumps from
   0 → ~3 % when the slop is crossed; the `AnimatedSwitcher` keyed by
   `ValueKey(snapshot)` re-crossfades 150 ms every time a capture lands or is
   re-captured; the docs call it a "cube" but it is a flat 2-face slide.

### Recommended redesign (Option B — snapshot, but fixed; safe)

Keep snapshots (platform views can't be moved cheaply on all devices), fix
every artifact:

- **Keep the live page visible until its capture lands.** Render the current
  face **transparent** while `currentSnapshot == null` — the real webview
  shows through the overlay, so the transition only begins once pixels exist.
  No solid-color flash, ever. (Target face: show a blurred/dimmed
  placeholder tile until its capture lands.)
- **JPEG captures.** `takeScreenshot(ScreenshotConfiguration(compressFormat:
  CompressFormat.JPEG, quality: 85))` — roughly 3–5× faster encode than PNG.
  Measure on device; drop quality if still > 60 ms.
- **1:1 finger tracking.** Drop the exponential smoothing; progress =
  `(|dx| - slop) / width`, clamped. If any easing is wanted, keep the time
  constant ≤ 16 ms (one frame) so it never visibly trails.
- **Physics on release.** Use `AnimationController.fling`/`animateWith` with a
  friction simulation: commit when raw progress ≥ threshold **or** release
  velocity > ~700 px/s toward the target; the settle starts from the *last
  displayed* value with the release velocity — no snap-back, fast flicks fly
  in, slow drags under threshold slide back with momentum. (Or
  `curvedAnimation` with duration scaled by remaining distance — the
  controller already scales `animateTo` by distance in this Flutter version,
  so the main fix is seeding the settle with the finger's velocity.)
- **Haptic on commit** — `HapticFeedback.selectionClick()` when the switch
  locks in.
- **Commit hand-off without flicker.** Keep the overlay mounted for one extra
  frame after the `IndexedStack` swap (pump a 2-frame fade-out of the overlay
  instead of removing it instantly), so the platform-view reveal overlaps the
  snapshot instead of flashing.
- **Direction reversal:** keep both candidate snapshots cached
  (`next`/`prev`) so reversing never re-captures and never flashes; re-anchor
  progress from the reversal point instead of jumping.
- **Horizontal-dominance lock** (see P0-3): the switch overlay must never
  fire during a page scroll.

### Option A (bigger win, more risk) — slide the LIVE webviews

Both servers are already mounted in an `IndexedStack`; with Hybrid
Composition platform views, wrapping the active + neighbor webviews in
`Transform.translate`/`FractionalTranslation` driven by drag progress gives a
true live slide (no screenshots at all). Needs real-device perf validation
(platform-view repositioning can jank on weak GPUs); keep Option B as the
default and treat A as an experiment behind a debug flag.

### Also: make the drawer server list switch use the same transition

Tapping a server in the drawer hard-swaps `IndexedStack` with no animation
(`home_screen.dart:1133-1138`). Reuse the fixed transition (direction =
index delta, animated commit) for programmatic switches too.

---

## P0-2 · VPN — make it rock solid

### Bugs / gaps found

1. **No credentials UI — and the Settings connect ignores stored ones.**
   `SettingsStore.setVpnUsername/setVpnPassword` exist
   (`settings_store.dart:137-143`) but **no screen ever calls them**, and
   `_VpnSettingsRow._import` / `_connect` call `vpn.connect(config, name)`
   **without** username/password (`settings_screen.dart:851,864`) — while the
   home screen's `_connectVpn` does pass them (`home_screen.dart:717-728`).
   Profiles with `auth-user-pass` cannot connect from Settings, and there is
   nowhere to type credentials at all.

2. **No auto-reconnect.** If the tunnel drops while the app is open
   (network switch, server restart), state goes to `disconnected`, the pill
   shows "VPN off", and nothing reconnects — pages quietly run outside the
   tunnel. (`home_screen.dart:742-776`)

3. **No connect timeout.** `_vpnPauseServerLoading` holds all server pages
   until the tunnel settles; if the engine hangs in `connecting…` (some
   profiles/networks), pages are blocked forever with no escape
   (`home_screen.dart:810-814`).

4. **Error visibility is weak.** The pill says "VPN error" but the message
   (`vpn.error`) only appears in Settings; the drawer shows a one-line state.

### Plan

- **Credentials UI:** add username/password fields to Settings > VPN tab
  (persisted via the existing store keys), and route ALL connect paths
  (drawer toggle, settings connect, profile import, auto-connect at launch)
  through ONE `_connectVpn()` helper that reads config+name+creds
  (it already exists — just use it everywhere; also stop loading the
  username/password twice, `home_screen.dart:721-726`).
- **Auto-reconnect with backoff:** while `_vpnEnabled` + profile configured,
  if state drops to `disconnected`/`error` for a reason other than the user's
  own disconnect → retry after 1 s → 2 s → 5 s → … capped at 30 s, up to
  ~5 attempts, with the pill showing "Reconnecting…". Track
  `_userInitiatedDisconnect` in `VpnController.disconnect()`.
- **Connect timeout (45 s):** if no `connected` stage arrives, force the
  error state and LET PAGES LOAD (don't hold the UI hostage); snackbar +
  pill explain. Keep the existing post-connect settle delay (configurable
  0–10 s, already there).
- **Better status surface:** drawer VPN row shows state + last error; pill
  tooltip/subtitle carries `vpn.error`; reconnection attempts visible.
- **Remove-profile button** in the VPN tab (clear config/name/creds).
- **Optional:** "Per-app routing" note — axevpn/OpenVPN routes all traffic;
  document that the tunnel applies to the whole device.

---

## P0-3 · Gesture zones — precision & conflict fixes

- **Horizontal-dominance lock (both zones).** Today any drag accumulates
  `dx`; a vertical page scroll near the bottom edge can trigger the switch
  overlay mid-scroll. Require `|dx| > 2·|dy|` before a horizontal gesture
  arms, and vice versa lock it out (`home_screen.dart:1601-1702`).
- **Keep zones configurable** (they already are) but add sensible defaults
  and a live "zone preview" in Settings > Gestures so users can see what
  they're configuring.
- **Switch zone & mic button overlap:** the PTT buttons are positioned at
  `bottom: 20%` fixed (`home_screen.dart:1352-1382`) — on short screens they
  can sit inside a user-configured switch zone; position them relative to the
  switch-zone geometry instead.

---

## P1-4 · Confirmed bugs (code level)

| # | File:line | Bug | Fix |
|---|-----------|-----|-----|
| 1 | `server_form_sheet.dart:_save` | Editing a server resets **pcMode** to false (new `Server(...)` omits it; `_editServer` replaces wholesale) | Pass `pcMode: existing.pcMode` (and keep `temporary`) |
| 2 | `voice_input_button.dart` | The listening **pulse ring never animates**: `_syncPulse()` only runs in `initState`/`didUpdateWidget`, and the parent never rebuilds on controller state changes | Listen to the controller inside the State (or sync from the builder); start/stop `_pulse` on listening transitions |
| 3 | `voice_input_button.dart` | Disposed mid-hold → session orphaned (no `onPressCancel`) | In `dispose()`, if `_pointer != null` call cancel |
| 4 | `urls.dart:normalizeUrl` | `mailto:x@y`, `tel:…` become `http://mailto:x@y` instead of being rejected (doc says they're rejected) | Regex `^[a-zA-Z][a-zA-Z0-9+.-]*:` check before the http special-case |
| 5 | `server_store.dart` / `bookmarks_store.dart` | One corrupt JSON record wipes the **whole list** (blanket catch) | Per-item parse isolation (skip bad entries) |
| 6 | `settings_store.dart` setters | Writes are uncaught while reads are all defensive | Wrap saves; clamp values to documented ranges |
| 7 | `webview_controls.dart` | 0.05-step float drift (0.95000…2) | Store integer percent internally, expose double |
| 8 | `crypto_subtle_polyfill.dart` | `digest()` ignores the `algorithm` arg; `input.buffer` hashes the wrong slice for offset/`DataView` inputs | Reject non-SHA-256 (Promise reject); honor `byteOffset`/`byteLength` |
| 9 | `server_webview.dart:416-417` | `onReceivedError` marks failure for benign codes (e.g. `ERR_ABORTED` from cancelled navs) → false error overlay | Filter transient/aborted error types |
| 10 | `home_screen.dart:721-726` | `_connectVpn` reads username/password from store twice each | Load once into locals |

---

## P1-5 · First-load experience

- **No load progress indicator.** First page load of each server is a blank
  webview until content appears (1–10 s on LAN/VPN). Add a thin top progress
  bar driven by `onProgressChanged` (per-server, only while active) and/or a
  subtle skeleton. Big perceived-speed win.
- **Retry UX:** the error view has Retry; also add long-press URL copy, and
  auto-retry once after 2 s on first-load network errors when VPN just came
  up.

---

## P2-6 · Polish & completeness

- **Launcher icon & splash:** still the stock Flutter icon
  (`mipmap-*/ic_launcher.png`). Design a simple mark (eye/terminal glyph);
  adapt all densities; themed splash.
- **Release signing:** `build.gradle.kts` signs release with the debug key —
  set up a real keystore before shipping.
- **Server list:** drag-to-reorder (persist order), active-server indicator
  dot, favicon-ish type icon (opencode/DSH/web), temp-tab badge.
- **Banner:** shrink to ~1.5 s hold; skip entirely when switching back to the
  previous server repeatedly.
- **Theme:** follow system only; consider an in-app override (light/dark) —
  one `SettingsStore` key.
- **Landscape drawer:** works, but the browser URL row + controls bar
  overflow-check on narrow heights.
- **Empty state:** offer "Import example server" / QR hint.

## P2-7 · Performance & memory

- **Many live webviews.** `IndexedStack` keeps every server's webview alive
  (10 servers = 10 Chromium instances). Cap live views at active ±1
  (dispose the rest, recreate on demand; state survives via cookies/URL);
  or at minimum add a developer-facing warning. (Trade-off: state loss in
  the disposed views — acceptable for the ones far from active.)
- **Debug overlay** polls every second even in background
  (`debug_overlay.dart`) — pause on `AppLifecycleState` change; guard
  overlapping ticks; clamp `cpuPercent` to 0–100.
- **`HomeScreen` full rebuilds** on every VPN notify (`setState(() {})`,
  `home_screen.dart:775`) — narrow to the indicator subtree via
  `ListenableBuilder`.

## P2-8 · AI editing assistant

- **No cancel during analysis.** 90 s timeout with only the button's
  "processing" spinner; a second press (or release-tap) should abort the
  `HttpClient` request (`llm_client.dart:182-183`).
- Show elapsed seconds while the LLM thinks (gateways can take 40 s+).
- Remember last N instructions per session for multi-turn (currently 1).
- Redact instruction previews in `debugPrint` when they exceed N chars —
  already truncated, fine; ensure never logs the key (verified OK).

## P3-9 · Hardening

- Save-path try/catch + toast on persistence failure (currently silent
  swallow, `home_screen.dart:972-978`).
- `ServerStore` → `const` ctor; reuse `Server.create` id logic in
  `server_form_sheet.dart` and `_openUrl`.
- Bookmarks: dedupe on save; stable ids instead of URL-keyed rows.
- `main.dart`: global `FlutterError.onError` → silent log (no crash dialog
  differences on release).
- Consider `compileSdk/targetSdk` bump tracking + Android 16 edge-to-edge
  re-check for the gesture zones.

---

## Suggested implementation order

1. **P0-1** switch animation fixes (transparent-until-captured faces, JPEG
   captures, 1:1 tracking, velocity commit, flicker-free hand-off, haptic)
   + extend `integration_test/suite/server_switch_test.dart` for the new
   behavior.
2. **P0-2** VPN: credentials UI, single connect path, auto-reconnect,
   connect timeout, remove-profile.
3. **P0-3** gesture-zone dominance lock.
4. **P1-4** bug table (1–10) — most are 1–10 line fixes; add regression
   tests for #1, #2, #4, #5.
5. **P1-5** load progress bar.
6. **P2** items in any order (icon/splash first if shipping soon).

### Verification checklist per change

- `flutter analyze` && `flutter test` && `dart format --set-exit-if-changed .`
- On-device: `tool/run_device_suite.sh` (full integration suite)
- For animation work: record slow-mo on the real device, and sanity-check CPU
  with the debug overlay during 20 consecutive switches.
