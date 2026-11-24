# Duo

Кооперативний платформер на двох: геймпади, процедурні рівні, гра на одному екрані (згодом і онлайн).
macOS · Windows · Linux. Рушій Godot 4.7.

> Робоча назва. Остаточну назву ще не обрано (див. `docs/ideas.md`).

## Запуск

Потрібен [Godot 4.7](https://godotengine.org/download) (на macOS: `brew install --cask godot`).

```bash
godot --path .          # грати
godot -e --path .       # відкрити в редакторі
tools/test.sh           # автотести
tools/screenshot.sh     # кадр гри → build/screenshot.png
```

## Керування

| | Геймпад | Клавіатура P1 | Клавіатура P2 |
|---|---|---|---|
| Приєднатися / стрибок | A | W / Space | ↑ / Enter |
| Рух | лівий стік / хрестовина | A / D | ← / → |
| Вийти з гри | Back / Select | — | — |
| Скинути гравців | — | Esc | Esc |

## Документація

Усе про задум, дизайн, архітектуру й плани лежить у [`docs/`](docs/README.md).
