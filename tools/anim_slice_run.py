#!/usr/bin/env python3
"""Спайк (не продакшн): ріже AI-аркуш циклу бігу важкого (сітка 4×2 на сірому тлі) на кадри
для порівняльної сцени tools/anim_compare.gd.

Використання:
  python3 tools/anim_slice_run.py art/source/characters/heavy/run-test.png build/anim_compare/frames

Тло прибирає key_cell із tools/process_parts.py (хромакей + дефрінжинг). Далі всі кадри кладуться
на однакове полотно в однаковому масштабі двома способами:
  aligned/  — спільна лінія землі (найнижча точка підошов) і спільний центр тулуба по горизонталі;
  raw/      — як на аркуші: позиція фігури в клітинці без вирівнювання (видно, як «гуляє»).
Центр тулуба — середнє x червоних пікселів костюма в смузі між шиєю і поясом (руки тілесні
й коричневі, у середнє майже не потрапляють).
Контрольні аркуші: <out>/aligned_strip.png, <out>/raw_strip.png.
"""
import argparse
import sys
from pathlib import Path
from PIL import Image

sys.path.insert(0, str(Path(__file__).parent))
from process_parts import key_cell, median_border, BG_TOLERANCE  # noqa: E402

COLS, ROWS = 4, 2
SCALE = 0.5            # кадри зменшуються вдвічі: фігура ≈180 px, у сцені показуємо ≈140 px
TORSO_BAND = (0.22, 0.5)  # смуга тулуба в частках висоти фігури (від верху)
PAD = 12               # поле навколо фігури на полотні, px після масштабу


def content_box(cell: Image.Image) -> tuple:
    """Обрис фігури в клітинці (пікселі, помітно відмінні від тла)."""
    bg = median_border(cell)
    px = cell.load()
    w, h = cell.size
    xs, ys = [], []
    for y in range(0, h):
        for x in range(0, w):
            if max(abs(px[x, y][c] - bg[c]) for c in range(3)) > BG_TOLERANCE + 20:
                xs.append(x)
                ys.append(y)
    return min(xs), min(ys), max(xs) + 1, max(ys) + 1


def torso_cx(fig: Image.Image) -> float:
    """Середнє x червоних пікселів костюма в смузі тулуба."""
    w, h = fig.size
    px = fig.load()
    total, n = 0.0, 0
    for y in range(int(h * TORSO_BAND[0]), int(h * TORSO_BAND[1])):
        for x in range(w):
            r, g, b, a = px[x, y]
            if a > 200 and r > 170 and g < 110 and b < 90:
                total += x
                n += 1
    return total / n if n else w / 2


def main(src: str, out_dir: str) -> int:
    sheet = Image.open(src).convert("RGB")
    cw, ch = sheet.width // COLS, sheet.height // ROWS
    frames = []
    for i in range(COLS * ROWS):
        col, row = i % COLS, i // COLS
        cell = sheet.crop((col * cw, row * ch, (col + 1) * cw, (row + 1) * ch))
        fig = key_cell(cell)
        box = content_box(cell)
        cx = torso_cx(fig)
        frames.append({"fig": fig, "x0": box[0], "y0": box[1], "cx": cx})
        print(f"кадр {i + 1}: {fig.width}×{fig.height}, у клітинці ({box[0]}, {box[1]}), низ {box[1] + fig.height}, "
              f"центр тулуба {box[0] + cx:.1f}")

    # Вирівняне полотно: якір — (центр тулуба, низ підошов)
    left = max(f["cx"] for f in frames)
    right = max(f["fig"].width - f["cx"] for f in frames)
    up = max(f["fig"].height for f in frames)
    aw, ah = int(left + right) + 1, up
    # Сире полотно: позиції як у клітинці; рамка охоплює всі фігури
    rx0 = min(f["x0"] for f in frames)
    ry0 = min(f["y0"] for f in frames)
    rx1 = max(f["x0"] + f["fig"].width for f in frames)
    ry1 = max(f["y0"] + f["fig"].height for f in frames)
    # Обидва полотна однакового розміру, щоб у сцені мали той самий масштаб і якір (низ-центр)
    W = max(aw, rx1 - rx0)
    H = max(ah, ry1 - ry0)
    # У сирому режимі якір теж «низ-центр полотна»: середня лінія землі й середній центр тулуба
    mean_bottom = sum(f["y0"] + f["fig"].height for f in frames) / len(frames)
    mean_cx = sum(f["x0"] + f["cx"] for f in frames) / len(frames)

    out = Path(out_dir)
    for mode in ("aligned", "raw"):
        (out / mode).mkdir(parents=True, exist_ok=True)
    tw, th = int((W + 2 * PAD / SCALE) * SCALE), int((H + 2 * PAD / SCALE) * SCALE)
    strips = {m: Image.new("RGBA", (tw * len(frames), th), (13, 11, 30, 255)) for m in ("aligned", "raw")}
    for i, f in enumerate(frames):
        fig = f["fig"]
        for mode in ("aligned", "raw"):
            canvas = Image.new("RGBA", (W, H), (0, 0, 0, 0))
            if mode == "aligned":
                x = W / 2 - f["cx"]
                y = H - fig.height
            else:
                x = W / 2 + (f["x0"] - mean_cx)
                y = H + (f["y0"] - mean_bottom)
            canvas.alpha_composite(fig, (int(round(x)), int(round(y))))
            big = Image.new("RGBA", (W + int(2 * PAD / SCALE), H + int(2 * PAD / SCALE)), (0, 0, 0, 0))
            big.alpha_composite(canvas, (int(PAD / SCALE), int(PAD / SCALE)))
            small = big.resize((tw, th), Image.LANCZOS)
            small.save(out / mode / f"run_{i + 1}.png")
            strips[mode].alpha_composite(small, (i * tw, 0))
    for mode, s in strips.items():
        s.save(out / f"{mode}_strip.png")
    print(f"полотно {tw}×{th}, якір — низ-центр мінус поле {PAD} px")
    return 0


if __name__ == "__main__":
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("src")
    ap.add_argument("out_dir")
    a = ap.parse_args()
    sys.exit(main(a.src, a.out_dir))
