#!/usr/bin/env python3
"""Ріже кольоровий аркуш частин персонажа (сітка 4×4 на рівному сірому тлі) на окремі PNG з прозорістю.

Використання:
  python3 tools/process_parts.py art/source/characters/heavy/parts.png assets/characters/heavy
Потрібен Pillow (pip install pillow).

Що робить із кожною клітинкою:
  1. Колір тла береться з рамки клітинки (медіана): AI-генератор дає «майже» #808080, а не точний.
  2. Хромакей: пікселі, близькі до тла й досяжні від краю клітинки, стають прозорими. Дірки всередині
     частини (сіруваті тіні) не вибиваються, бо тло заливаємо лише від країв.
  3. Лишає найбільшу суцільну пляму (відкидає дрібні цятки шуму на тлі).
  4. Дефрінжинг: маска звужується на ERODE пікселів (зрізає сіру облямівку змішаних з тлом пікселів),
     потім ледь розмивається — м'який край без сірого ореолу. Колір напівпрозорих пікселів
     «відмішується» від тла.
  5. Гомілки (намальовані цілими чоботами) зрізаються по щиколотці: стопа — окремі клітинки ряду 4.
  6. Обрізка по вмісту і зменшення в OUTPUT_SCALE (у грі персонаж ≈80 px при 1080p, запас ×2 під 4K).
  7. Контрольний аркуш build/parts_check.png: усі частини на темному тлі гри.

Точки суглобів (pivot/end/socket) задані в частках розміру частини в scripts/heavy_rig.gd (BONES),
тож OUTPUT_SCALE їх не ламає. Нові PNG Godot імпортує без mip-рівнів: у *.png.import увімкни
mipmaps/generate=true (риг зменшує частини у 2–3 рази, tests/test_heavy_rig.gd це перевіряє).
"""
import argparse
import sys
from collections import deque
from pathlib import Path
from PIL import Image, ImageFilter

COLS, ROWS = 4, 4
# Назви клітинок ряд за рядом, як на аркуші
NAMES = [
    "head", "torso", "hips", "hand_open",
    "upper_arm_near", "forearm_near", "upper_arm_far", "forearm_far",
    "thigh_near", "shin_near", "thigh_far", "shin_far",
    "foot_near", "foot_far", "fist_near", "fist_far",
]
# Де різати гомілку-чобіт: частка висоти обрізаної частини (лінія щиколотки, нижче — стопа)
SHIN_CUT = {"shin_near": 0.74, "shin_far": 0.74}
BG_TOLERANCE = 16    # макс. відхилення каналу від тла, щоб піксель вважався тлом
SOFT_RANGE = 40      # від BG_TOLERANCE до BG_TOLERANCE+SOFT_RANGE — перехід до повної непрозорості
ERODE = 1            # на скільки пікселів (у джерелі) звузити маску, щоб зрізати сіру облямівку
FEATHER = 0.8        # радіус розмиття краю маски, px джерела
OUTPUT_SCALE = 0.25  # у скільки разів зменшити частини: важкий ≈200 px заввишки — запас під 4K, у 1080p ≈80 px
CHECK_BG = (13, 11, 30)  # bg-000 з дизайн-системи


def median_border(cell: Image.Image) -> tuple:
    w, h = cell.size
    px = cell.load()
    samples = [px[x, y] for x in range(0, w, 2) for y in (0, 1, h - 2, h - 1)]
    samples += [px[x, y] for y in range(0, h, 2) for x in (0, 1, w - 2, w - 1)]
    return tuple(sorted(s[c] for s in samples)[len(samples) // 2] for c in range(3))


def key_cell(cell: Image.Image, cut: float = 0.0) -> Image.Image:
    w, h = cell.size
    bg = median_border(cell)
    px = cell.load()
    dist = [[max(abs(px[x, y][c] - bg[c]) for c in range(3)) for x in range(w)] for y in range(h)]

    # Тло, досяжне від країв (заливка 4-зв'язна)
    outside = [[False] * w for _ in range(h)]
    q = deque()
    for x in range(w):
        q.extend([(x, 0), (x, h - 1)])
    for y in range(h):
        q.extend([(0, y), (w - 1, y)])
    while q:
        x, y = q.popleft()
        if outside[y][x] or dist[y][x] > BG_TOLERANCE:
            continue
        outside[y][x] = True
        for nx, ny in ((x + 1, y), (x - 1, y), (x, y + 1), (x, y - 1)):
            if 0 <= nx < w and 0 <= ny < h and not outside[ny][nx]:
                q.append((nx, ny))

    # Найбільша суцільна пляма (8-зв'язна)
    label = [[0] * w for _ in range(h)]
    best, best_size, n = 0, 0, 0
    for sy in range(h):
        for sx in range(w):
            if outside[sy][sx] or label[sy][sx]:
                continue
            n += 1
            size = 0
            q.append((sx, sy))
            label[sy][sx] = n
            while q:
                x, y = q.popleft()
                size += 1
                for dy in (-1, 0, 1):
                    for dx in (-1, 0, 1):
                        nx, ny = x + dx, y + dy
                        if 0 <= nx < w and 0 <= ny < h and not outside[ny][nx] and not label[ny][nx]:
                            label[ny][nx] = n
                            q.append((nx, ny))
            if size > best_size:
                best, best_size = n, size

    mask = Image.new("L", (w, h), 0)
    mp = mask.load()
    for y in range(h):
        for x in range(w):
            if label[y][x] == best:
                # Край м'який: ледь відмінні від тла пікселі напівпрозорі
                a = (dist[y][x] - BG_TOLERANCE) / SOFT_RANGE
                mp[x, y] = int(255 * min(1.0, max(0.0, a))) if dist[y][x] < BG_TOLERANCE + SOFT_RANGE else 255
                # Усередині плями (не на межі з тлом) — завжди непрозоре
                if 0 < x < w - 1 and 0 < y < h - 1 and not any(
                        outside[y + dy][x + dx] for dx, dy in ((1, 0), (-1, 0), (0, 1), (0, -1))):
                    mp[x, y] = 255
    if ERODE > 0:
        mask = mask.filter(ImageFilter.MinFilter(ERODE * 2 + 1))
    if FEATHER > 0:
        mask = mask.filter(ImageFilter.GaussianBlur(FEATHER))

    # Відмішування кольору від тла на напівпрозорому краї: F = (C - (1 - a) * B) / a
    out = Image.new("RGBA", (w, h))
    op = out.load()
    for y in range(h):
        for x in range(w):
            a = mp[x, y] / 255.0
            if a <= 0.0:
                op[x, y] = (0, 0, 0, 0)
                continue
            r, g, b = px[x, y]
            if a < 1.0 and dist[y][x] < BG_TOLERANCE + SOFT_RANGE:
                r, g, b = (int(min(255, max(0, (v - (1 - a) * bv) / a))) for v, bv in zip((r, g, b), bg))
            op[x, y] = (r, g, b, mp[x, y])

    box = out.getbbox()
    out = out.crop(box)
    if cut > 0.0:
        cw, ch = out.size
        out = out.crop((0, 0, cw, int(ch * cut)))
        out = out.crop(out.getbbox())
    return out


def main(src: str, out_dir: str) -> int:
    sheet = Image.open(src).convert("RGB")
    w, h = sheet.size
    cw, ch = w // COLS, h // ROWS
    out = Path(out_dir)
    out.mkdir(parents=True, exist_ok=True)
    parts = []
    for i, name in enumerate(NAMES):
        col, row = i % COLS, i // COLS
        cell = sheet.crop((col * cw, row * ch, (col + 1) * cw, (row + 1) * ch))
        part = key_cell(cell, SHIN_CUT.get(name, 0.0))
        size = (max(1, round(part.width * OUTPUT_SCALE)), max(1, round(part.height * OUTPUT_SCALE)))
        part = part.resize(size, Image.LANCZOS)
        part.save(out / f"{name}.png")
        parts.append((name, part))
        print(f"{name}: {part.width}×{part.height}")

    # Контрольний аркуш: частини на темному тлі гри
    check_w = sum(p.width for _, p in parts) + 10 * (len(parts) + 1)
    check_h = max(p.height for _, p in parts) + 20
    check = Image.new("RGBA", (check_w, check_h), CHECK_BG + (255,))
    x = 10
    for _, p in parts:
        check.alpha_composite(p, (x, 10))
        x += p.width + 10
    Path("build").mkdir(exist_ok=True)
    check.save("build/parts_check.png")
    return 0


if __name__ == "__main__":
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("src")
    ap.add_argument("out_dir")
    args = ap.parse_args()
    sys.exit(main(args.src, args.out_dir))
