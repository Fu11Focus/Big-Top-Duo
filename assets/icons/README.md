# Іконки

Білі силуети на прозорому тлі: колір і сяйво задає гра (колір зони, героя або тексту).

| Файл | Що | Стан |
|---|---|---|
| `icon_action_seesaw.png` | Підкидна дошка | ✅ раунд 3 (на 48 px дрібні фігурки, на межі) |
| `icon_action_throw_partner.png` | Кидок напарника | ✅ раунд 3 |
| `icon_action_belly_bump.png` | Удар пузом | ✅ раунд 3 (на 48 px легкий стає крапкою, на межі) |
| `icon_action_pyramid.png` | Піраміда | ✅ раунд 3 |
| `icon_action_pass.png` | Передати реквізит | ✅ раунд 3 |
| `icon_ability_kettlebell.png` | Гиря (здібність важкого) | ✅ раунд 3 |
| `icon_ability_whip.png` | Батіг (здібність легкого) | ✅ раунд 3 |
| `icon_ability_dash.png` | Ривок у повітрі (здібність легкого) | ✅ раунд 3 |
| `icon_action_rewind.png` | Перемотка | ✅ раунд 3 |
| `icon_action_throw.png` | Кидок предмета | ✅ раунд 3 |
| `icon_action_power_dash.png` | Посилений ривок (шолом) | ✅ раунд 3 (на 48 px рвана афіша шумить) |
| `icon_action_glide.png` | Планування | ✅ раунд 3 |
| `icon_prop_clubs.png` | Булави | ✅ раунд 3 |
| `icon_prop_helmet.png` | Шолом | ✅ раунд 3 |
| `icon_prop_umbrella.png` | Парасолька | ✅ раунд 3 |
| `icon_action_mega_jump.png`, `icon_action_grapple.png`, `icon_action_slam.png`, `icon_action_dash.png` (старий), `icon_prop_whip.png`, `icon_prop_weight.png` | старі раунди 1–2 | застарілі, не використовуються; видалення чекає рішення користувача |

В грі (~72 px) усі читаються.

Джерела (ChatGPT, ТЗ `docs/art/icons-brief.md`):
- `art/source/icons/actions.png` — раунд 1, аркуш 5×3, усі 15.
- `art/source/icons/actions2.png` — раунд 2, аркуш 2×2: удар, гак, перемотка, батіг (замінюють версії з раунду 1).
- `art/source/icons/actions3.png` — раунд 3 (фінальний), аркуш 5×3, усі 15 іконок (замінив раунди 1–2).

Перенарізка (потрібен Pillow) актуального набору, порядок імен як у промпті:
```
python3 tools/process_icons.py art/source/icons/actions3.png assets/icons --grid 5x3 \
    --names icon_action_seesaw,icon_action_throw_partner,icon_action_belly_bump,icon_action_pyramid,icon_action_pass,icon_ability_kettlebell,icon_ability_whip,icon_ability_dash,icon_action_rewind,icon_action_throw,icon_action_power_dash,icon_action_glide,icon_prop_clubs,icon_prop_helmet,icon_prop_umbrella
```
Скрипт також збирає `build/icons_check.png` для перевірки читабельності. Раунди 1–2 (`actions.png`, `actions2.png`) історичні.
