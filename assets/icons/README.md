# Іконки

Білі силуети на прозорому тлі: колір і сяйво задає гра (колір зони, героя або тексту).

| Файл | Що | Стан |
|---|---|---|
| `icon_action_throw.png` | Кидок | ✅ |
| `icon_action_dash.png` | Ривок | ✅ |
| `icon_action_grapple.png` | Гак | ✅ раунд 2 |
| `icon_action_slam.png` | Удар | ✅ раунд 2 (фігурка дрібнувата на 48 px) |
| `icon_action_glide.png` | Планування | ✅ |
| `icon_action_mega_jump.png` | Мега-стрибок | ✅ |
| `icon_action_throw_partner.png` | Кидок напарника | ✅ |
| `icon_action_pass.png` | Передати реквізит | ✅ (дрібнувато на 48 px) |
| `icon_action_rewind.png` | Перемотка | ✅ раунд 2 |
| `icon_action_pyramid.png` | Піраміда | ✅ |
| `icon_prop_clubs.png` | Булави | ✅ |
| `icon_prop_helmet.png` | Шолом | ✅ |
| `icon_prop_whip.png` | Батіг | ✅ раунд 2 |
| `icon_prop_weight.png` | Гиря | ✅ |
| `icon_prop_umbrella.png` | Парасолька | ✅ |

Джерела (ChatGPT, ТЗ `docs/art/icons-brief.md`):
- `art/source/icons/actions.png` — раунд 1, аркуш 5×3, усі 15.
- `art/source/icons/actions2.png` — раунд 2, аркуш 2×2: удар, гак, перемотка, батіг (замінюють версії з раунду 1).

Перенарізка (потрібен Pillow), у цьому порядку:
```
python3 tools/process_icons.py art/source/icons/actions.png assets/icons
python3 tools/process_icons.py art/source/icons/actions2.png assets/icons --grid 2x2 \
    --names icon_action_slam,icon_action_grapple,icon_action_rewind,icon_prop_whip
``` Скрипт також збирає `build/icons_check.png` для перевірки читабельності.
