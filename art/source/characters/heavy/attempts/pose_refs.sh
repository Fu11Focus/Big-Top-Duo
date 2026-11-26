#!/usr/bin/env bash
# Спайк: рендерить 8 кадрів циклу бігу важкого зі скелетного рига як референси пози для AI-перемальовування.
# Результат: art/source/characters/heavy/pose-refs/{pose_NN_parts.png, pose_NN_art.png, pose_sheet_parts.png}.
# Частини для «арт»-варіанта — у повній роздільності аркуша (tools/process_parts.py без зменшення),
# якщо є Pillow: PYTHON=/шлях/до/python tools/pose_refs.sh. Без Pillow — ігрові частини (розмитіші).
set -euo pipefail
cd "$(dirname "$0")/.."

GODOT="${GODOT:-godot}"
PYTHON="${PYTHON:-python3}"
export PYTHONDONTWRITEBYTECODE=1   # не смітити tools/__pycache__
OUT=art/source/characters/heavy/pose-refs
HI=build/pose_refs/parts_hi
mkdir -p "$OUT" build/pose_refs
touch build/pose_refs/.gdignore   # Godot не імпортує: скрипт читає частини напряму з диска

PARTS_ARG=()
if "$PYTHON" -c "import PIL" 2>/dev/null; then
  # Нарізка без зменшення (OUTPUT_SCALE = 1); контрольний аркуш пишемо в build/pose_refs, а не в build/
  (cd build/pose_refs && "$PYTHON" - "$OLDPWD/tools" "$OLDPWD/art/source/characters/heavy/parts.png" parts_hi <<'PY' >/dev/null
import sys
sys.path.insert(0, sys.argv[1])
import process_parts
process_parts.OUTPUT_SCALE = 1.0
process_parts.main(sys.argv[2], sys.argv[3])
PY
  )
  PARTS_ARG=(--parts "$HI")
else
  echo "Pillow не знайдено: арт-варіант з ігрових (малих) частин" >&2
fi

"$GODOT" --path . --resolution 640x400 --script res://tools/pose_refs.gd -- --out "$OUT" "${PARTS_ARG[@]}" 2>&1 \
  | grep -v "^Godot Engine\|^$\|OpenGL\|^WARNING: .*macOS" || true
ls "$OUT"/pose_sheet_parts.png
