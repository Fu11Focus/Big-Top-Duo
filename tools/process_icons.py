#!/usr/bin/env python3
"""Ріже аркуш іконок (білі силуети на чорному, сітка COLS×ROWS) на окремі PNG з прозорістю.

Використання:
  python3 tools/process_icons.py art/source/icons/actions.png assets/icons
Потрібен Pillow (pip install pillow).

Що робить:
  1. Ділить аркуш на ряди й іконки по найширших порожніх проміжках (ChatGPT не тримає точну сітку).
  2. Яскравість → прозорість: чорне тло стає прозорим, білий силует лишається з м'якими краями.
  3. Обрізає порожні поля й кладе іконку по центру квадратного полотна з однаковим відступом.
  4. Збирає контрольний аркуш build/icons_check.png: кожна іконка на тлі гри у 96, 64 і 48 px.
"""
import sys
from pathlib import Path
from PIL import Image, ImageDraw

COLS, ROWS = 5, 3
NAMES = [
    "icon_action_throw", "icon_action_dash", "icon_action_grapple", "icon_action_slam", "icon_action_glide",
    "icon_action_mega_jump", "icon_action_throw_partner", "icon_action_pass", "icon_action_rewind", "icon_action_pyramid",
    "icon_prop_clubs", "icon_prop_helmet", "icon_prop_whip", "icon_prop_weight", "icon_prop_umbrella",
]
BLACK_POINT = 24     # усе темніше вважаємо тлом (артефакти стиснення)
WHITE_POINT = 225    # усе світліше — повністю непрозорий силует
PAD = 0.08           # відступ навколо іконки, частка розміру
CHECK_BG = (13, 11, 30)        # bg-000 з дизайн-системи
CHECK_TINTS = [(255, 79, 163), (232, 255, 107), (79, 195, 255), (185, 140, 255), (255, 154, 90),
               (255, 211, 110), (255, 211, 110), (247, 236, 220), (247, 236, 220), (255, 211, 110)] + [(247, 236, 220)] * 5


def to_alpha(gray: Image.Image) -> Image.Image:
    scale = 255 / (WHITE_POINT - BLACK_POINT)
    return gray.point(lambda v: 0 if v <= BLACK_POINT else 255 if v >= WHITE_POINT else int((v - BLACK_POINT) * scale))


def split_by_gaps(alpha: Image.Image, axis: str, parts: int, span: tuple) -> list:
    """Ділить смугу на `parts` частин по найширших порожніх проміжках (рядах/стовпцях без пікселів)."""
    w, h = alpha.size
    if axis == "x":
        length = w
        filled = [alpha.crop((x, span[0], x + 1, span[1])).getbbox() is not None for x in range(w)]
    else:
        length = h
        filled = [alpha.crop((0, y, w, y + 1)).getbbox() is not None for y in range(h)]
    # Порожні проміжки між першим і останнім заповненим пікселем
    first = filled.index(True)
    last = length - 1 - filled[::-1].index(True)
    gaps, start = [], None
    for i in range(first, last + 1):
        if not filled[i] and start is None:
            start = i
        elif filled[i] and start is not None:
            gaps.append((i - start, start, i))
            start = None
    cuts = sorted(sorted(gaps, reverse=True)[:parts - 1], key=lambda g: g[1])
    if len(cuts) < parts - 1:
        raise SystemExit(f"Не вдалося розділити на {parts} частин по осі {axis}: замало проміжків")
    edges = [0] + [(g[1] + g[2]) // 2 for g in cuts] + [length]
    return [(edges[i], edges[i + 1]) for i in range(parts)]


def main(src: str, out_dir: str) -> int:
    sheet = Image.open(src).convert("L")
    w, h = sheet.size
    alpha = to_alpha(sheet)
    out = Path(out_dir)
    out.mkdir(parents=True, exist_ok=True)

    # 1. Межі між іконками: ChatGPT не тримає ідеальну сітку, тож шукаємо порожні проміжки
    rows = split_by_gaps(alpha, axis="y", parts=ROWS, span=(0, w))
    boxes = []
    for (y0, y1) in rows:
        for (x0, x1) in split_by_gaps(alpha, axis="x", parts=COLS, span=(y0, y1)):
            boxes.append((x0, y0, x1, y1))

    icons = []
    for i, name in enumerate(NAMES):
        cell = alpha.crop(boxes[i])
        bbox = cell.getbbox()
        if not bbox:
            print(f"ПОМИЛКА: клітинка {i + 1} ({name}) порожня")
            return 1
        cell = cell.crop(bbox)
        side = int(max(cell.size) * (1 + 2 * PAD))
        canvas = Image.new("L", (side, side), 0)
        canvas.paste(cell, ((side - cell.width) // 2, (side - cell.height) // 2))
        icon = Image.new("RGBA", (side, side), (255, 255, 255, 0))
        icon.putalpha(canvas)
        icon.save(out / f"{name}.png", optimize=True)
        icons.append(icon)
        print(f"{i + 1:2d}. {name}.png  {side}×{side}")

    # 4. Контрольний аркуш читабельності
    sizes = [96, 64, 48]
    cell_w, cell_h = 260, 130
    check = Image.new("RGB", (cell_w * COLS, cell_h * ROWS), CHECK_BG)
    for i, icon in enumerate(icons):
        r, c = divmod(i, COLS)
        x0, y0 = c * cell_w + 12, r * cell_h + 16
        for s in sizes:
            tinted = Image.new("RGBA", icon.size, CHECK_TINTS[i] + (0,))
            tinted.putalpha(icon.getchannel("A"))
            small = tinted.resize((s, s), Image.LANCZOS)
            check.paste(small, (x0, y0 + (96 - s) // 2), small)
            x0 += s + 14
    ImageDraw.Draw(check)
    Path("build").mkdir(exist_ok=True)
    check.save("build/icons_check.png")
    print("Контрольний аркуш: build/icons_check.png")
    return 0


if __name__ == "__main__":
    if len(sys.argv) != 3:
        print(__doc__)
        sys.exit(2)
    sys.exit(main(sys.argv[1], sys.argv[2]))
