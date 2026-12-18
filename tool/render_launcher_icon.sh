#!/usr/bin/env bash
# Renders the legacy launcher PNGs (Android 7.x, minSdk 24) from the SVG
# below into android/app/src/main/res/mipmap-*/ic_launcher.png.
#
# API 26+ devices use the adaptive icon instead (mipmap-anydpi-v26 +
# drawable/ic_launcher_{foreground,monochrome}.xml). Keep the mark in sync
# with those vectors: same bars, but shifted 3 units here (vs 1.5 there)
# so that, on the 72-unit legacy canvas, every edge lands on a whole pixel
# at all five densities (crisp at 48 px).
#
# Needs rsvg-convert (librsvg) — a dev-machine tool, not an app dependency.
set -euo pipefail

command -v rsvg-convert >/dev/null || {
  echo "rsvg-convert (librsvg) is required" >&2
  exit 1
}

res="$(cd "$(dirname "$0")/.." && pwd)/android/app/src/main/res"

svg='<svg xmlns="http://www.w3.org/2000/svg" viewBox="18 18 72 72">
  <rect x="21" y="21" width="66" height="66" rx="12" fill="#2C2C2C"/>
  <g fill="#F8F8F8">
    <rect x="36" y="30" width="42" height="9"/>
    <rect x="36" y="39" width="9" height="30"/>
    <rect x="36" y="69" width="42" height="9"/>
    <rect x="54" y="60" width="12" height="6"/>
  </g>
</svg>'

for spec in mdpi:48 hdpi:72 xhdpi:96 xxhdpi:144 xxxhdpi:192; do
  density=${spec%%:*}
  size=${spec##*:}
  out="$res/mipmap-$density/ic_launcher.png"
  printf '%s' "$svg" | rsvg-convert -w "$size" -h "$size" -o "$out"
  echo "wrote $out (${size}x$size)"
done
