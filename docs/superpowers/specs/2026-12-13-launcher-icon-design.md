# Launcher icon — opencode-style "C" mark

_2026-12-13 · approved in conversation ("yes make it")_

## Intent

Replace the stock Flutter launcher icon with one that belongs next to the
dark, blocky opencode UI the app mostly shows — same visual family as
opencode's icon, but codeview's own mark.

## Goals / non-goals / anti-goals

- **Goals:** opencode's visual language (dark rounded tile, thick
  near-white square blocks); a proper adaptive icon that fills the
  launcher shape (no shrunken icon in a white tile on One UI); crisp on
  the Fold cover and inner screens; themed-icon (monochrome) support.
- **Non-goals:** app name change (stays "codeview"); launch-screen /
  splash colour (separate, offered as a follow-up).
- **Anti-goals:** a copy of opencode's logo (must be distinguishable from
  opencode's own icon on the same home screen); new packages.

## Approaches

1. **Own mark in opencode's style — PICKED.** Same tile, palette and block
   weight; the frame is open on the right, forming a "C" (codeview), with a
   small block cursor inside. Family resemblance without reusing their mark.
2. Near-copy of opencode's icon — rejected: indistinguishable from
   opencode's own icon, reuses their brand mark.

## Design

- Palette sampled from opencode's served icon: tile `#262626`–`#333333`,
  blocks `#F8F8F8`, inner shades `#2A2A2A`–`#41403A`.
- Glyph: a blocky "C" built from thick square bars (opencode's frame
  weight), opening on the right; a small block cursor inside the opening.
- Adaptive icon (API 26+): colour background + vector foreground + vector
  monochrome layer, glyph inside the 66 dp safe zone of the 108 dp canvas.
- Legacy PNG icons (API 24–25, minSdk 24) for every density, rendered
  from one SVG source with librsvg/ImageMagick (build-time tooling only).

## Constraints

- AGENTS.md: no new dependencies (so no icon-generator package).
- Manifest keeps `@mipmap/ic_launcher`.

## Left to the builder

Exact bar/cursor proportions and cursor shade — iterate on rendered
previews until it reads as a "C" with a cursor at 48 px.
