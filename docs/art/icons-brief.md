# ТЗ: іконки дій і реквізиту

> Для AI-генерації (`ai-pipeline.md`). Статус: готово до генерації, 2026-11-24.

## Головне правило

**Іконка показує дію, а не предмет.** Гравець за пів секунди має зрозуміти, *що станеться*, якщо натиснути кнопку: «я кину щось по дузі», «я рвонуся вперед». Тому на кожній іконці є фігурка акробата і лінія руху (дуга, швидкісні риски, стрілка удару).

## Стиль

- **Силуети, а не сцени:** 1–2 фігурки акробатів (проста кругла голова, тіло, кінцівки) плюс предмет плюс лінія руху. Без облич і дрібних деталей.
- **Монохромні білі силуети на прозорому фоні.** Колір зони і сяйво додає рушій (ADR-0005: світло в рушії). Так одна іконка працює в будь-якому кольорі: зона, HUD, меню, недоступний стан.
- **Товсті, чисті форми:** іконка має читатися при 48 px. Перевірка: зменшити до 48 px і подивитися з відстані 2 метри.
- **Однаковий «голос» набору:** та сама товщина ліній, той самий масштаб фігурки, той самий кут огляду (збоку).
- **Динаміка:** пози з нахилом і рухом, а не статичні, як у циркового трюку на афіші.

## Набір: 15 іконок, один аркуш 5×3

| # | Файл | Що на іконці |
|---|---|---|
| **Ряд 1 — дії в зонах** | | |
| 1 | `icon_action_throw.png` | Кидок: акробат замахується, ящик летить по пунктирній дузі |
| 2 | `icon_action_dash.png` | Ривок: акробат у шоломі майже горизонтально, швидкісні риски |
| 3 | `icon_action_grapple.png` | Гак: акробат на батозі, зачепленому за кільце, дуга розгойдування |
| 4 | `icon_action_slam.png` | Удар: акробат з гирею пірнає вниз, тріщини й промені удару |
| 5 | `icon_action_glide.png` | Планування: акробат під парасолькою повільно спускається |
| **Ряд 2 — удвох** | | |
| 6 | `icon_action_mega_jump.png` | Мега-стрибок: великий підкидає маленького вгору |
| 7 | `icon_action_throw_partner.png` | Кидок напарника: великий кидає маленького по дузі |
| 8 | `icon_action_pass.png` | Передати реквізит: рука передає булаву іншій руці |
| 9 | `icon_action_rewind.png` | Перемотка: двоє акробатів у круговій стрілці проти годинникової |
| 10 | `icon_action_pyramid.png` | Піраміда: маленький стоїть на плечах великого |
| **Ряд 3 — реквізит** | | |
| 11 | `icon_prop_clubs.png` | Дві схрещені булави |
| 12 | `icon_prop_helmet.png` | Шолом каскадера із зіркою |
| 13 | `icon_prop_whip.png` | Згорнутий батіг приборкувача |
| 14 | `icon_prop_weight.png` | Гиря силача |
| 15 | `icon_prop_umbrella.png` | Розкрита парасолька канатохідця |

Капелюх фокусника додамо, коли визначимо його вміння.

## Технічні вимоги

- **Білі силуети на суцільному чорному фоні** (не прозорому). Чорне тло з білим малюнком скрипт перетворює на прозорість без втрат (яскравість → прозорість), а «прозорий фон» генератори часто підробляють шахівницею.
- Без градієнтів, тіней, кольорів і тексту.
- Аркуш 1536×1024, клітинка близько 300 px. Для гри цього достатньо: найбільша іконка на екрані близько 96 px при 1080p.
- Перевірка якості: зменшити до 48 px і подивитися з 2 метрів.
- Сирі аркуші кладемо в `art/source/icons/`, нарізані іконки підуть у `assets/icons/`.

## Промпт для ChatGPT

Вставити повністю, англійською (так модель точніше дотримується деталей):

```
Create a single game UI icon sheet: 15 icons arranged in a clean grid of
5 columns and 3 rows, evenly spaced, each icon centered in its own cell
with generous padding. Landscape image, 1536x1024.

STYLE (identical for every icon):
- Pure white flat silhouettes on a solid pure black background (#000000).
- No gradients, no shading, no colors, no textures, no glow, no outlines
  in other colors.
- Bold, chunky, simple shapes that stay readable at 48 pixels.
- Same line weight and same character scale in every icon. Side view.
- Characters are minimal circus acrobats: round head with no face,
  simple torso and limbs, dynamic poses like a circus poster.
- Two acrobat types: the BIG acrobat is broad and heavy, the SMALL
  acrobat is slim and light. Keep their proportions identical everywhere.
- Motion is shown only with simple marks: dotted arcs, speed lines,
  arrows, impact cracks.
- Absolutely no text, letters, numbers or labels anywhere in the image.

ROW 1 - actions:
1. Throw: an acrobat swinging their arm, a small box flying away along a
   dotted arc toward the upper right.
2. Dash: an acrobat in a round stunt helmet, body leaning forward almost
   horizontally, three speed lines behind.
3. Grapple: an acrobat swinging from a whip hooked onto a ring above,
   a dotted swing arc below.
4. Slam: an acrobat diving straight down holding a kettlebell, a down
   arrow, cracks and short impact rays on the ground.
5. Glide: an acrobat hanging from an open umbrella, drifting down slowly,
   gentle wavy lines on both sides.

ROW 2 - teamwork:
6. Mega jump: the BIG acrobat at the bottom with arms up, launching the
   SMALL acrobat high into the air, an upward arrow.
7. Partner throw: the BIG acrobat throwing the SMALL acrobat along a
   dotted arc to the right.
8. Pass item: two hands, one handing a juggling club to the other,
   a short curved arrow between them.
9. Rewind: the BIG and the SMALL acrobat inside a counterclockwise
   circular arrow.
10. Pyramid: the SMALL acrobat standing on the shoulders of the BIG
    acrobat, both with arms spread.

ROW 3 - circus props (objects only, no people):
11. Two crossed juggling clubs.
12. A round stunt helmet with a star on it.
13. A coiled animal tamer's whip.
14. A strongman kettlebell.
15. An open tightrope walker's umbrella.
```

### Як доводити результат у тому ж чаті

ChatGPT пам'ятає попереднє зображення в межах розмови, тож виправляємо точково, а не генеруємо заново:

- Одна іконка не вдалась: `Keep everything exactly the same, only redraw icon 7: the small acrobat must be clearly flying through the air along the arc.`
- Забагато дрібниць: `Make all icons simpler and bolder, with fewer details, same layout.`
- З'явився текст або номери: `Remove all text and numbers, change nothing else.`
- Фон не чисто чорний: `Make the background solid pure black #000000, change nothing else.`
- Сітка «попливла»: `Redraw with exactly 5 equal columns and 3 equal rows, each icon centered in its cell.`

Варто згенерувати 2–3 варіанти аркуша й обрати найкращий за загальною консистентністю. Окремі погані іконки потім можна виправити точково.

## Раунд 1 — результат (2026-11-24)

Аркуш `art/source/icons/actions.png`: стиль цілісний, 11 з 15 читаються добре навіть на 48 px. Чекають перегенерації 4 іконки (стани в `assets/icons/README.md`). Промпти для того самого чату ChatGPT, де генерувався аркуш:

**Удар (№4)** — зараз схоже на «підняти гирю»:
```
Keep the exact same style. Redraw only icon 4 as a single standalone icon:
an acrobat falling straight DOWN head-first or feet-first from above,
holding a kettlebell below them, a thick down arrow above the acrobat,
and a bold crack with short impact rays where it hits the ground.
The motion must clearly read as a powerful downward smash.
Bold, chunky, readable at 48 pixels. White on solid black, no text.
```

**Гак (№3)** — тонко й дрібно:
```
Keep the exact same style. Redraw only icon 3 as a single standalone icon:
a bigger acrobat (filling most of the icon) swinging on a thick whip that
is hooked onto a ring above. Make the whip and the ring thick and bold,
and the dotted swing arc thicker. Readable at 48 pixels.
White on solid black, no text.
```

**Перемотка (№9)** — фігурки зливаються:
```
Keep the exact same style. Redraw only icon 9 as a single standalone icon:
one thick bold counterclockwise circular arrow, and inside it only two
simple standing silhouettes (one big, one small) with clear space between
them and the arrow. Fewer details, bolder shapes, readable at 48 pixels.
White on solid black, no text.
```

**Батіг (№13)** — тонкі лінії:
```
Keep the exact same style. Redraw only icon 13 as a single standalone icon:
a coiled animal tamer's whip with a thick handle, the coil drawn with a
thick bold line (about the same weight as the other icons' shapes),
at most two loops. Readable at 48 pixels. White on solid black, no text.
```

Окремі іконки кладіть у `art/source/icons/` з назвою за файлом (`icon_action_slam.png` тощо). Я оброблю їх тим самим скриптом.

## Раунд 2 — результат (2026-11-24)

Аркуш 2×2 `art/source/icons/actions2.png` замінив чотири слабкі іконки. Тепер усі 15 читаються на 48 px. «Гак» лишився на кільці замість батога, але розгойдування читається ясно. **Набір іконок дій і реквізиту завершено.**

## Що буде далі з іконками

Покладете аркуш у `art/source/icons/`. Я його подивлюся, наріжу на 15 файлів, перетворю чорне тло на прозорість, перевірю читабельність на 48 px, підключу в гру й завантажу в дизайн-систему як групу «Icons».
