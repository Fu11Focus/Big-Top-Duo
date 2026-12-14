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

## Назви API плагіна, якими користується гра

Звірено з ClassDB релізу 4.24 (`ClassDB.class_get_method_list("Steam")` / `class_get_signal_list`), а не з пам'яті чи
документації. `tests/test_steam_lobby.gd` (`_test_plugin_names`) щоразу, коли плагін поставлено, звіряє кожен метод і
сигнал підставного `tests/fake_steam.gd` з ClassDB (назва й кількість аргументів). Виклики — лише в `SteamService`.

| Для чого | Метод / сигнал плагіна | У `SteamService` |
|---|---|---|
| Ініціалізація | `steamInitEx(app_id, embed_callbacks) -> Dictionary{status, verbal}`, `run_callbacks()`, `steamShutdown()`, `get_godotsteam_version()` | `start`, `poll`, `shutdown`, `plugin_version` |
| Гравець | `getSteamID()`, `getPersonaName()`, `getFriendPersonaName(steam_id)`, `isOverlayEnabled()`, `getLaunchCommandLine()` | `my_id`, `my_name`, `name_of`, `overlay_enabled`, `launch_command_line` |
| Друзі (крок 3) | `getFriendCount(friend_flags)`, `getFriendByIndex(friend_number, friend_flags) -> int`, `getFriendPersonaState(steam_id) -> int`, `getFriendGamePlayed(steam_id) -> Dictionary{id, lobby, …}`; сигнал `persona_state_change(steam_id, flags)` | `friends`, сигнал `friend_changed` |
| Запрошення без оверлея (крок 3) | `inviteUserToLobby(steam_lobby_id, steam_id_invitee) -> bool`; сигнал `lobby_invite(inviter, lobby, game)` | `invite_to_lobby`, сигнал `lobby_invited` |
| Запрошення через оверлей | `activateGameOverlayInviteDialog(lobby_id)`; сигнали `overlay_toggled(active, user_initiated, app_id)`, `join_requested(lobby_id, steam_id)` | `open_invite_dialog`, сигнали `overlay_toggled`, `join_requested` |
| Лобі | `createLobby(lobby_type, max_members)`, `joinLobby(lobby_id)`, `leaveLobby(lobby_id)`, `setLobbyData(lobby_id, key, value) -> bool`, `getLobbyData(lobby_id, key)`, `getLobbyOwner(lobby_id)`, `getNumLobbyMembers(lobby_id)`, `getLobbyMemberByIndex(lobby_id, index)`; сигнали `lobby_created(connect, lobby_id)`, `lobby_joined(lobby, permissions, locked, response)`, `lobby_chat_update(lobby_id, changed_id, making_change_id, chat_state)`, `lobby_data_update(success, lobby_id, member_id)` | `create_lobby`, `join_lobby`, `leave_lobby`, `set_lobby_data`, `lobby_data`, `lobby_owner`, `lobby_members`, сигнали `lobby_created`, `lobby_joined`, `lobby_members_changed`, `lobby_data_updated` |
| Networking Messages | `sendMessageToUser(remote_steam_id, data, flags, channel) -> int`, `receiveMessagesOnChannel(channel, max_messages) -> Array[Dictionary{payload, identity, …}]`, `acceptSessionWithUser(remote_steam_id)`, `closeSessionWithUser(remote_steam_id)`, `getSessionConnectionInfo(remote_steam_id, get_connection, get_status) -> Dictionary`; сигнали `network_messages_session_request(remote_steam_id)`, `network_messages_session_failed(reason, remote_steam_id, connection_state, debug_message)` | `send`, `receive`, `accept_session`, `close_session` / `close_session_later`, `session_info`, сигнали `session_requested`, `session_failed` |

Ключі словників: `getFriendGamePlayed` — `id` (AppID гри; порожній словник — друг ні в що не грає) і `lobby`;
`getSessionConnectionInfo` — `connection_state`, `info_flags`, `ping`, `pending_reliable`,
`sent_unacknowledged_reliable` (за двома останніми `close_session_later` чекає, доки піде прощальний пакет). Назви ключів
узято з рядків бібліотеки плагіна; **наживо `pending_reliable` / `sent_unacknowledged_reliable` і ключі
`getFriendGamePlayed` ще не перевірено** (якщо ключа немає, код поводиться безпечно: сесію закриває одразу, друга
вважає таким, що не грає).

Константи, які код дублює числами (без плагіна посилання на `Steam.*` не скомпілюється): `FRIEND_FLAG_IMMEDIATE = 4`,
`PERSONA_STATE_OFFLINE = 0`, `LOBBY_TYPE_FRIENDS_ONLY = 1`, `CHAT_ROOM_ENTER_RESPONSE_SUCCESS = 1`,
`_DOESNT_EXIST = 2`, `_FULL = 4`, `CONNECTION_STATE_CONNECTED = 3`.

## Відкриті питання

- **Експорт.** Коли плагін поставлено, основні пресети гри (`macOS`, `Windows`, `Linux` в `export_presets.cfg`)
  самі тягнуть GDExtension у збірку: `godotsteam.gdextension` потрапляє в пакет, а бібліотеки мають лягти поруч із
  виконуваним файлом (на Windows — `libgodotsteam.windows.template_*.x86_64.dll` і **`steam_api64.dll` поруч з
  exe**; на macOS — у `Frameworks` застосунку). Це ще не перевірено жодною справжньою збіркою (на машині розробки
  немає шаблонів експорту) — перевірити при першій збірці кожної платформи. Вирішити також, чи має плагін
  потрапляти в збірки, які Steam не використовують (якщо збирати без поставленого плагіна — не потрапить).
- Підпис і нотаризація macOS-збірки з `libsteam_api.dylib` — не перевірялись.
