# GodotSteam у цьому проєкті

У git лежить лише цей файл. Сам плагін (бінарники, серед них бібліотеки Steamworks SDK) у репозиторій не йде
(`.gitignore`) і ставиться скриптом. Без плагіна гра й усі тести працюють; недоступний лише Steam
(`SteamService.start()` повертає `false` з причиною `no_plugin`).

## Як поставити

З кореня проєкту, після `git checkout`:

- **macOS / Linux:** `tools/fetch_godotsteam.sh`
- **Windows:** відкрити Git Bash (ставиться разом із Git for Windows) у теці проєкту: `bash tools/fetch_godotsteam.sh`

Потім один раз: `godot --headless --path . --import` (або просто відкрити проєкт у редакторі).
Скрипт завантажує архів, звіряє SHA-256, прибирає стару теку плагіна (крім цього файла) і кладе нову.

## Версія

- **Плагін:** GodotSteam GDExtension **4.24** (Steamworks SDK 1.65), ліцензія MIT (`license.md` в архіві).
- **Джерело:** https://codeberg.org/godotsteam/godotsteam/releases/tag/v4.24-gde
  (архів `godotsteam-4.24-gdextension-plugin-4.4.zip`, 27 431 841 байт; тег `v4.24-gde`, коміт `8b03b3afb8`).
- **SHA-256 архіву:** `d4358888959a03f4df0c71aafbcdca8f34b8cb9d4522aa5c8454f0e9e3debbf7`
- **Зафіксовано:** 2026-12-14. Оновлення версії — правкою `VERSION`, `URL`, `SHA256` у `tools/fetch_godotsteam.sh` і цього файла.
- **Перевірено з:** Godot 4.7.2 stable (official), macOS arm64: розширення вантажиться, синглтон `Steam` є
  (`get_godotsteam_version()` = 4.24), помилок завантаження немає. Застереження з `readme.md` плагіна про Godot 4.7
  (`callable_mp.h`, версія 4.20), судячи з формулювання, стосується збирання з вихідників під старіші рушії; фактом
  перевірено лише те, що готовий реліз 4.24 у 4.7.2 вантажиться без змін. Windows і Linux на залізі ще не перевірено.

## Що скрипт лишає з архіву (≈30 МБ із 93 МБ)

| Тека | Платформа | Файли |
|---|---|---|
| `osx/` | macOS universal (x86_64 + arm64) | `libgodotsteam.macos.template_{debug,release}.universal.dylib`, `libsteam_api.dylib` |
| `win64/` | Windows x86_64 | `libgodotsteam.windows.template_{debug,release}.x86_64.dll`, `steam_api64.dll` |
| `linux64/` | Linux x86_64 | `libgodotsteam.linux.template_{debug,release}.x86_64.so`, `libsteam_api.so` |

Плюс `godotsteam.gdextension`, `license.md`, `readme.md`.

Скрипт видаляє:
- `androidarm64/`, `linux32/`, `linuxarm64/`, `win32/` — не наші платформи (у `godotsteam.gdextension` рядки про них
  лишаються: файл не правимо, щоб збігався з релізом; експорт під ці платформи без них не збереться);
- `plugin.cfg`, `godotsteam_plugin.gd`, `editor/` — необов'язковий редакторний «оновлювач» плагіна: він качає нові
  версії без контрольної суми й перезаписує `addons/godotsteam/` в обхід зафіксованої тут версії, а його скрипти
  потрапляли б у пакет гри. Для роботи Steam він не потрібен.

## Правила використання

- Усі звернення до Steam — лише через `scripts/net/steam_service.gd` (`SteamService`); назви API звірено з ClassDB
  цього релізу. Steam ініціалізується тільки після `SteamService.start()` (автоініціалізація плагіна вимкнена за
  замовчуванням: `steam/initialization/processes/initialize_on_startup = false`).
- `steam_appid.txt` (480, Spacewar) у корені проєкту — для запуску з редактора чи з папки; **у реліз не йде**
  (у Steam-збірці AppID дає клієнт Steam). Плагін у `steamInitEx(app_id)` і сам виставляє змінні середовища
  `SteamAppId` / `SteamGameId`, тож файл — страховка; для експортованої збірки поза Steam його кладуть поруч з exe.

## Відкриті питання

- **Експорт.** Коли плагін поставлено, основні пресети гри (`macOS`, `Windows`, `Linux` в `export_presets.cfg`)
  самі тягнуть GDExtension у збірку: `godotsteam.gdextension` потрапляє в пакет, а бібліотеки мають лягти поруч із
  виконуваним файлом (на Windows — `libgodotsteam.windows.template_*.x86_64.dll` і **`steam_api64.dll` поруч з
  exe**; на macOS — у `Frameworks` застосунку). Це ще не перевірено жодною справжньою збіркою (на машині розробки
  немає шаблонів експорту) — перевірити при першій збірці кожної платформи. Вирішити також, чи має плагін
  потрапляти в збірки, які Steam не використовують (якщо збирати без поставленого плагіна — не потрапить).
- Підпис і нотаризація macOS-збірки з `libsteam_api.dylib` — не перевірялись.
