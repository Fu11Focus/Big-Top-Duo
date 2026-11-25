#!/usr/bin/env bash
# Запускає гру на N кадрів і зберігає останній кадр у build/screenshot.png.
# Використання: tools/screenshot.sh [кадрів=90]
# Movie Maker не використовуємо: у Compatibility з HDR 2D він вицвітає кольори (див. tools/screenshot.gd).
set -euo pipefail
cd "$(dirname "$0")/.."

GODOT="${GODOT:-godot}"
FRAMES="${1:-90}"
mkdir -p build
rm -f build/screenshot.png
"$GODOT" --path . --fixed-fps 60 --script res://tools/screenshot.gd -- "$FRAMES" build/screenshot.png >/dev/null 2>&1
[ -f build/screenshot.png ] || { echo "Кадр не збережено" >&2; exit 1; }
echo "build/screenshot.png"
