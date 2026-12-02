#!/usr/bin/env bash
# Stack rendered label PNGs into one preview image to show before printing.
# Grey gaps separate labels that print (and tear off) one by one.
# Usage: preview.sh <output.png> <label.png>...
set -euo pipefail
out=${1:?usage: preview.sh <output.png> <label.png>...}; shift
(( $# )) || { echo "no labels given" >&2; exit 64; }
items=$(printf '"%s",' "$(cd "$(dirname "$1")" && pwd)/$(basename "$1")")
for f in "${@:2}"; do items+=$(printf '"%s",' "$(cd "$(dirname "$f")" && pwd)/$(basename "$f")"); done
typst compile --root / --format png --ppi 203.2 - "$out" <<TYP
#set page(width: 54mm, height: auto, margin: 3mm, fill: rgb("#9a9a9a"))
#stack(spacing: 3mm, ..(${items}).map(p => box(fill: white, image(p, width: 48mm))))
TYP
echo "$out"
