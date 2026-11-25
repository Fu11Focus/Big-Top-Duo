# Шрифти

## Використовуються (тема `assets/theme/duo_theme.tres`, токени `scripts/ui_tokens.gd`)

| Файл | Гарнітура | Роль | Ліцензія | Джерело |
|---|---|---|---|---|
| `FixelDisplay-ExtraBold.ttf` | Fixel Display ExtraBold (800) | заголовки, тости, пункти меню («квиток») | SIL OFL 1.1, `OFL-Fixel.txt` | `github.com/MacPaw/fixel` (`fonts/ttf/`) |
| `FixelDisplay-Bold.ttf`, `FixelDisplay-SemiBold.ttf` | Fixel Display 700 / 600 | запас на майбутнє, поки не підключені | SIL OFL 1.1, `OFL-Fixel.txt` | те саме |
| `Comfortaa-Variable.ttf` | Comfortaa (змінна, 300–700) | увесь текст і HUD (600 — текст, 700 — HUD) | SIL OFL 1.1, `OFL-Comfortaa.txt` | `github.com/google/fonts` (`ofl/comfortaa`) |

Обидві гарнітури мають повну українську абетку (Ґ Є І Ї), апостроф ’, лапки « », № і тире; `tests/test_theme.gd` це перевіряє. Модифікаторного апострофа ʼ (U+02BC) у Fixel немає, його підставляє Comfortaa (запасний шрифт у темі).

## Попередні (більше не використовуються, видалення вирішимо пізніше)

| Файл | Гарнітура | Була роль | Ліцензія |
|---|---|---|---|
| `Oi-Regular.ttf` | Oi | афіша | SIL OFL 1.1, `OFL-Oi.txt` |
| `Unbounded-Variable.ttf` | Unbounded (змінна, 200–900) | меню, заголовки | SIL OFL 1.1, `OFL-Unbounded.txt` |
| `Nunito-Variable.ttf` | Nunito (змінна, 200–1000) | текст | SIL OFL 1.1, `OFL-Nunito.txt` |

Замінено, бо погано виглядали на кирилиці. OFL дозволяє вбудовувати шрифти в комерційну гру, файли ліцензій мають поставлятися разом з грою.
