#!/usr/bin/env bash
# Render a Typst label file to print-ready PNGs, one per page, 384 dots wide.
# Usage: render.sh <labels.typ> <output-dir>
# Prints the PNG paths, in page order. Downloads any "ms:<icon>" the file names.
set -euo pipefail

src=${1:?usage: render.sh <labels.typ> <output-dir>}
out=${2:?usage: render.sh <labels.typ> <output-dir>}
skill=$(cd "$(dirname "$0")/.." && pwd)
icons=${PHOMEMO_ICON_CACHE:-$HOME/Library/Caches/phomemo-print/icons}

command -v typst >/dev/null || { echo "typst is not installed: brew install typst" >&2; exit 69; }
mkdir -p "$icons" "$out"

# Material Symbols Rounded, filled, weight 700. Names come from fonts.google.com/icons.
# Only the icons this file uses, plus the badges `food(` adds.
needed=$( (grep -ohE '"ms:[a-z0-9_]+"' "$src" || true) | tr -d '"' | cut -c4-)
grep -q 'food(' "$src" && needed+=$'\nac_unit\nkitchen'
for name in $(sort -u <<<"$needed"); do
  [[ -s "$icons/$name.svg" ]] && continue
  url="https://fonts.gstatic.com/s/i/short-term/release/materialsymbolsrounded/$name/wght700fill1/48px.svg"
  curl -sfL -o "$icons/$name.svg.part" "$url" || { echo "unknown Material Symbol: $name (see fonts.google.com/icons)" >&2; exit 65; }
  mv "$icons/$name.svg.part" "$icons/$name.svg"
done

rm -f "$out"/label-*.png
typst compile --root / --font-path "$skill/fonts" --ignore-system-fonts \
  --input icons="$icons" --format png --ppi 203.2 "$src" "$out/label-{0p}.png"
ls -1 "$out"/label-*.png
