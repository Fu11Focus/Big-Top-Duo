#!/usr/bin/env bash
# Запускає гру на N кадрів і зберігає останній кадр у build/screenshot.png.
# Використання: tools/screenshot.sh [кадрів=90]
set -euo pipefail
cd "$(dirname "$0")/.."

GODOT="${GODOT:-godot}"
FRAMES="${1:-90}"
OUT=build/frames
rm -rf "$OUT" && mkdir -p "$OUT"
"$GODOT" --path . --write-movie "$OUT/f.png" --fixed-fps 60 --quit-after "$FRAMES" >/dev/null 2>&1
last=$(ls "$OUT"/f*.png | tail -1)
cp "$last" build/screenshot.png
rm -rf "$OUT"
echo "build/screenshot.png"
