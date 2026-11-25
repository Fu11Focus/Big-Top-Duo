#!/usr/bin/env bash
# Спайк: нарізає AI-аркуш бігу важкого, записує порівняльну сцену tools/anim_compare.gd і збирає GIF.
# Результат: build/anim_compare/{compare.gif, compare_zoom_slow.gif, compare_raw.gif, still_*.png}.
# Потрібен Pillow: PYTHON=/шлях/до/python tools/anim_compare.sh
set -euo pipefail
cd "$(dirname "$0")/.."

GODOT="${GODOT:-godot}"
PYTHON="${PYTHON:-python3}"
OUT=build/anim_compare
mkdir -p "$OUT"
touch "$OUT/.gdignore"   # Godot не імпортує кадри: сцена читає їх напряму з диска
"$PYTHON" tools/anim_slice_run.py art/source/characters/heavy/run-test.png "$OUT/frames" >/dev/null

capture() { # назва, далі аргументи сцени
  local name="$1"; shift
  rm -rf "$OUT/cap_$name"
  "$GODOT" --path . --fixed-fps 60 --resolution 1920x1080 --script res://tools/anim_compare.gd -- \
    --capture "$OUT/cap_$name" "$@" >/dev/null 2>&1
}
capture normal --frames 82            # 4 цикли скелета (≈0.34 с кожен)
capture zoom_slow --frames 164 --zoom 2 --speed 0.25
capture raw --frames 82 --raw

"$PYTHON" - "$OUT" <<'PY'
import sys
from pathlib import Path
from PIL import Image
out = Path(sys.argv[1])
for name, step in (("normal", 2), ("zoom_slow", 2), ("raw", 2)):
    files = sorted((out / f"cap_{name}").glob("f_*.png"))[::step]
    frames = [Image.open(f).convert("RGB").quantize(colors=128, method=Image.Quantize.MEDIANCUT) for f in files]
    gif = out / ("compare.gif" if name == "normal" else f"compare_{name}.gif")
    frames[0].save(gif, save_all=True, append_images=frames[1:], duration=33, loop=0, optimize=True)
    print(gif)
for i, f in enumerate(sorted((out / "cap_zoom_slow").glob("f_*.png"))[::40][:3]):
    Image.open(f).save(out / f"still_{i + 1}.png")
PY
