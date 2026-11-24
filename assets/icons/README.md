# Іконки

Білі силуети на прозорому тлі: колір і сяйво задає гра (колір зони, героя або тексту).

| Файл | Що | Стан |
|---|---|---|
| `icon_action_throw.png` | Кидок | ✅ |
| `icon_action_dash.png` | Ривок | ✅ |
| `icon_action_grapple.png` | Гак | ⚠️ тонка мотузка, дрібна фігурка на 48 px |
| `icon_action_slam.png` | Удар | ⚠️ читається як «підняти гирю», а не удар згори |
| `icon_action_glide.png` | Планування | ✅ |
| `icon_action_mega_jump.png` | Мега-стрибок | ✅ |
| `icon_action_throw_partner.png` | Кидок напарника | ✅ |
| `icon_action_pass.png` | Передати реквізит | ✅ (дрібнувато на 48 px) |
| `icon_action_rewind.png` | Перемотка | ⚠️ фігурки в колі зливаються на 48 px |
| `icon_action_pyramid.png` | Піраміда | ✅ |
| `icon_prop_clubs.png` | Булави | ✅ |
| `icon_prop_helmet.png` | Шолом | ✅ |
| `icon_prop_whip.png` | Батіг | ⚠️ тонкі лінії зникають на 48 px |
| `icon_prop_weight.png` | Гиря | ✅ |
| `icon_prop_umbrella.png` | Парасолька | ✅ |

Джерело: `art/source/icons/actions.png` (ChatGPT, ТЗ `docs/art/icons-brief.md`).
Перенарізка: `python3 tools/process_icons.py art/source/icons/actions.png assets/icons` (потрібен Pillow). Скрипт також збирає `build/icons_check.png` для перевірки читабельності.
