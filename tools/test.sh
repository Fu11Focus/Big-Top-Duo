#!/usr/bin/env bash
# Запускає всі тести tests/test_*.gd у headless-режимі. Код виходу = кількість невдалих наборів.
# Набір вважається успішним, лише якщо: код виходу 0, у виводі є рядок "OK:",
# немає помилок скрипту (Godot не завжди змінює код виходу на них) і тест не завис.
set -uo pipefail
cd "$(dirname "$0")/.."

GODOT="${GODOT:-godot}"
HANG_GUARD_FRAMES=600  # якщо тест не викликав quit(), Godot вийде сам після стількох кадрів
[ -d .godot ] || "$GODOT" --headless --path . --import >/dev/null 2>&1

failed=0
for t in tests/test_*.gd; do
  echo "== $t"
  output=$("$GODOT" --headless --path . --quit-after "$HANG_GUARD_FRAMES" --script "res://$t" 2>&1)
  code=$?
  printf '%s\n' "$output" | grep -v -E '^Godot Engine|^[[:space:]]*$'
  if [ "$code" -ne 0 ] \
    || printf '%s\n' "$output" | grep -qE 'SCRIPT ERROR|Parse Error|Compile Error' \
    || ! printf '%s\n' "$output" | grep -q '^OK:'; then
    echo "  ✗ набір провалено (код $code, помилка скрипту або немає рядка OK)"
    failed=$((failed + 1))
  fi
done

[ "$failed" -eq 0 ] && echo "Усі набори тестів пройшли" || echo "Невдалих наборів: $failed"
exit "$failed"
