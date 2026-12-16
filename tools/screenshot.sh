#!/usr/bin/env bash
# Запускає гру на N кадрів і зберігає останній кадр у build/screenshot.png.
# Використання: tools/screenshot.sh [кадрів=90] [menu]
# Типово знімає гру (перша кімната, прапорець --game: повз головне меню); з другим аргументом «menu» — головне меню.
# Решта аргументів іде грі як є: tools/screenshot.sh 90 --room 12
# Movie Maker не використовуємо: у Compatibility з HDR 2D він вицвітає кольори (див. tools/screenshot.gd).
set -euo pipefail
cd "$(dirname "$0")/.."

GODOT="${GODOT:-godot}"
FRAMES="${1:-90}"
shift || true
if [ "${1:-}" = "menu" ]; then
  EXTRA=()
else
  EXTRA=(--game "$@")
fi
mkdir -p build
rm -f build/screenshot.png
# DUO_AUTO_RUN: журнал Steam гравця (user://steam_online.log) знімання кадру не чіпає, пише в *.auto.log
DUO_AUTO_RUN=1 "$GODOT" --path . --fixed-fps 60 --script res://tools/screenshot.gd -- "$FRAMES" build/screenshot.png ${EXTRA[@]+"${EXTRA[@]}"} >/dev/null 2>&1
[ -f build/screenshot.png ] || { echo "Кадр не збережено" >&2; exit 1; }
echo "build/screenshot.png"
