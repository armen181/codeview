# Launcher Icon Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Replace the stock Flutter launcher icon with an opencode-style "C" mark (adaptive + monochrome + legacy PNGs).

**Architecture:** Hand-written VectorDrawables for the adaptive icon (API 26+); one SVG (in a render script) rasterized by `rsvg-convert` into the five legacy mipmap PNGs (API 24–25). A file-level Dart test guards the wiring, like `test/android/network_security_config_test.dart`.

**Tech Stack:** Android resources (adaptive-icon, VectorDrawable), librsvg (`rsvg-convert`, dev machine only), flutter_test.

**Spec:** `docs/superpowers/specs/2026-12-13-launcher-icon-design.md`

## Global Constraints

- No new dependencies (AGENTS.md).
- Manifest keeps `android:icon="@mipmap/ic_launcher"`.
- Palette: tile `#262626`–`#333333`, blocks `#F8F8F8`, inner shades `#2A2A2A`–`#41403A`.
- Glyph inside the 66 dp safe zone of the 108 dp adaptive canvas.

## Review Focus

- Circle mask (Pixel/One UI round setting): the glyph's corners must stay inside the 33 dp radius — checked on the masked preview render.
- Themed icons (Android 13+): monochrome layer must show the same "C + cursor" silhouette — `<monochrome>` asserted in the test.
- Small sizes (48 px mdpi, cover-screen launcher): bars must stay distinct — checked on the 48 px render.
- Android 7.x launchers: legacy PNGs at exact density sizes — asserted in the test.

---

### Task 1: Launcher icon

**Files:**
- Create: `android/app/src/main/res/mipmap-anydpi-v26/ic_launcher.xml`
- Create: `android/app/src/main/res/drawable/ic_launcher_foreground.xml`
- Create: `android/app/src/main/res/drawable/ic_launcher_monochrome.xml`
- Create: `android/app/src/main/res/values/ic_launcher_background.xml` (`<color name="ic_launcher_background">`)
- Create: `tool/render_launcher_icon.sh` (legacy SVG inline → 5 PNGs)
- Modify: `android/app/src/main/res/mipmap-{mdpi,hdpi,xhdpi,xxhdpi,xxxhdpi}/ic_launcher.png`
- Test: `test/android/launcher_icon_test.dart`

**Geometry (108 dp canvas):** "C" = top bar `x34–74 y30–40`, left bar `x34–44 y30–78`, bottom bar `x34–74 y68–78`; cursor block inside the opening, bottom-aligned (proportions/shade tuned on renders, per spec "left to the builder"). Legacy PNG = rounded tile over the 72 dp visible area with the same glyph.

- [ ] **Step 1: Write the failing test** `test/android/launcher_icon_test.dart`
  - `adaptive icon wires background, foreground and monochrome`: file `mipmap-anydpi-v26/ic_launcher.xml` exists and contains `<adaptive-icon`, `@color/ic_launcher_background`, `@drawable/ic_launcher_foreground`, `@drawable/ic_launcher_monochrome`.
  - `foreground and monochrome are 108dp vectors`: both drawables contain `android:viewportWidth="108"`.
  - `legacy PNGs have exact density sizes`: IHDR width/height == {mdpi:48, hdpi:72, xhdpi:96, xxhdpi:144, xxxhdpi:192}.
  - `manifest still points at the mipmap icon`: contains `android:icon="@mipmap/ic_launcher"`.
- [ ] **Step 2: Run** `flutter test test/android/launcher_icon_test.dart` — Expected: FAIL (adaptive xml missing).
- [ ] **Step 3: Create the vector resources + colour**, then write `tool/render_launcher_icon.sh` and run it to regenerate the PNGs.
- [ ] **Step 4: Render previews** (foreground over tile, circle + squircle masks, 48 px legacy) into the scratchpad and inspect; tune cursor/bars until it reads as "C" + cursor at 48 px.
- [ ] **Step 5: Run** the test — Expected: PASS; `flutter analyze` clean; Gradle `assembleRelease` succeeds; `aapt2 dump badging` shows the icon.
- [ ] **Step 6: Commit** — only if the user asks (repo rule: commits on request).
