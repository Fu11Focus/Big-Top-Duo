#!/usr/bin/env bash
# Запускає всі тести tests/test_*.gd у headless-режимі. Код виходу = кількість невдалих наборів.
set -uo pipefail
cd "$(dirname "$0")/.."

GODOT="${GODOT:-godot}"
[ -d .godot ] || "$GODOT" --headless --path . --import >/dev/null 2>&1

failed=0
for t in tests/test_*.gd; do
  echo "== $t"
  output=$("$GODOT" --headless --path . --script "res://$t" 2>&1)
  code=$?
  printf '%s\n' "$output" | grep -v -E '^Godot Engine|^[[:space:]]*$'
  [ "$code" -eq 0 ] || failed=$((failed + 1))
done

[ "$failed" -eq 0 ] && echo "Усі набори тестів пройшли" || echo "Невдалих наборів: $failed"
exit "$failed"
