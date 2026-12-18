# Архітектура

## Огляд

```
InputManager ──{move_x, move_y, jump, bump, action, ability}──▶ Sim.step()  ──стан──▶ WorldView (_draw)
  (пристрої → слоти)             (60 Гц, чиста логіка)   Camera2D, HUD
                                       ▲
                                  LevelData (тайли, зони, зірки, вихід) ◀── Rooms (ручні кімнати)
```

Коренева сцена `scenes/app.tscn` (`app.gd`, P8): `AppFlow` (`app_flow.gd`, чиста логіка станів MENU/ONLINE/GAME, переходи відкладені) показує головне меню або створює й повністю звільняє екран гри `scenes/main.tscn` (`main.gd`, `class_name GameScreen`; сигнали `menu_requested`, `quit_requested`; `start_session(transport, host)`). Прапорці розробника в командному рядку (`--host`, `--join`, `--room`, `--game`, `--steam-*`) ведуть одразу в гру, повз меню.

`main.gd` (екран гри) зв'язує частини. `_physics_process` (рівно 60 разів/с) опитує ввід, робить крок симуляції і передає події (`sim.events`) рендеру й вібрації. `_process` (частота монітора) малює й рухає камеру.

## Мережа й потік кадрів (P6, `scripts/net/`)

`main.gd` бере кадри вводу з `FrameSource` (`LocalFrameSource` або `LockstepFrameSource` поверх `Lockstep` і `NetTransport`: ENet, Loopback). Команди сесії (пауза, продовження, перезапуск, вибір і перехід кімнати) йдуть у кадрі вводу й застосовуються `GameFlow` на кадрі F+delay на обох ПК; `main.gd` ставить їх лише через `_queue_command`. `GameFlow.pause_slot` (хто поставив паузу) входить у `state_hash`. Порядок при конфлікті: слот 0, потім слот 1, у слоті за надходженням. `CommandTracker` (без вузлів) веде свої PAUSE в дорозі, тости про дії напарника й автозакриття меню. `FrameSync` (`scripts/net/frame_sync.gd`, без вузлів) вирівнює годинники за схемою GGPO: усереднює local frame advantage обох ПК і радить `LockstepFrameSource` «поспати» N тіків без `step_frame` (впливає на момент кроку, не на стан). `InputLatch` (`scripts/net/input_latch.gd`) накопичує натиснуті кнопки між кадрами вводу в онлайн-джерелі, щоб короткі натискання під час сну й зупинки не губились. При >16 непідтверджених кадрів пакети INPUT чергують найстаріші й найновіші кадри. PING/PONG йдуть ненадійним каналом, RTT береться як медіана. `NetTransport.flush()` відправляє пакети одразу. `WorldView.hold_interpolation` не дає героям смикатися назад під час зупинки, сну й паузи. Налагоджувальний HUD мережі: F1 або L3+R3. Деталі: [design/online-p6.md](design/online-p6.md), ADR-0014.

**Rollback (P7 ✅ 2026-12-11, `scripts/net/`, кроки 1–10):** режим хоста за замовчуванням, `--lockstep` вмикає старий (START протоколу v5 несе `max_prediction`, 0 = lockstep; BYE несе причину, кадр і хеш). Деталі й числа: [design/online-p7.md](design/online-p7.md), [ADR-0015](decisions/0015-online-rollback.md).

- `RollbackSession` (`rollback_session.gd`, без вузлів): кільце знімків `Sim`/`GameFlow` (`Sim.restore`, `GameFlow.save_state/load_state`), передбачення вводу напарника (найновіший отриманий), відкат і повтор; ліміт `MAX_PREDICTION` = 12; команди сесії на кадрі F + `COMMAND_LEAD` (13), завжди на підтверджених кадрах.
- `RollbackNet` (`rollback_net.gd`): мережевий шар поруч із `Lockstep` (спільне винесено в `PacketSeq`, `packet_seq.gd`); обмін хешами підтверджених кадрів, збій → BYE(DESYNC) і повернення в локальний режим.
- `RollbackFrameSource` (`rollback_frame_source.gd`): джерело кадрів («план кроку»: відкат + повтор + новий кадр), автозатримка вводу 1–3 кадри за RTT; `FrameSync.configure_rollback` вирівнює годинники в стилі GGRS.
- `FramePresenter` (`frame_presenter.gd`): подача ефектів при повторі: косметика одразу з дедупом, важливі події (`room_complete`, `exit_open`) лише з підтверджених кадрів.
- `CorrectionSmoother` (`scripts/correction_smoother.gd`): згладжує позиції героїв після відкату, лише рендер (стан `Sim` не чіпає).
- Інструменти: `tools/bench_rollback.gd` (бенчмарк step/snapshot/rollback), `tools/net_lab.gd` і `tests/rollback_lab.gd` (лабораторія мережі зі сплесками в `LoopbackTransport`). Тести: `test_rollback_state`, `test_rollback_session`, `test_rollback_net`, `test_rollback_frames`, `test_rollback_sync`, `test_frame_presenter`, `test_correction_smoother`.
- Дамп розсинхрону (крок 9): `DesyncDump` (`desync_dump.gd`, чиста логіка: `build` / `to_text` / `parse` / `compare`) і `DesyncDumpFile` (`desync_dump_file.gd`, запис у `user://desync/`, `MAX_DUMPS` = 20). `RollbackNet` тримає історію станів підтверджених кадрів (`STATE_HISTORY` = 120); `sim.gd` має лише константи назв полів (`Player.FIELDS`, `Crate.FIELDS`, `WORLD_FIELDS`). Порівняння: `godot --headless --path . --script res://tools/desync_diff.gd -- <дамп A> <дамп B>`. Тест `test_desync_dump`. Lockstep дампу не пише.

## Головне меню й дизайн-система «Квиток» (P8 крок 2)

- `MainMenu` (`main_menu.gd`, логіка без вузлів) і `MainMenuView` (`main_menu_view.gd`, малювання); `MenuBackdrop` (`menu_backdrop.gd`, фон-арена); `MenuInput` (`menu_input.gd`, геймпад/клавіатура меню); `MenuPointer` (`menu_pointer.gd`, миша; курсор ховається під час гри).
- `TicketItem` (`ticket_item.gd`): квиток із вирізами й корінцем «№», фокус кольором гравця, нахил, сяйво, відрив корінця при натисканні, стан «вимкнено» з поясненням. `ButtonPrompt` (`button_prompt.gd`): підказки кнопок із намальованими гліфами за пристроєм, що відкрив меню. Шрифти за ADR-0008.
- Пауза (`RoomMenu`/`RoomMenuView`): «У головне меню» і «Вийти з гри» з підтвердженням; список кімнат на квитках.
- Квиток (`TicketItem`): краї гладкі (згладжена сітка по контуру, бо `gl_compatibility` не вживає MSAA 2D), світіння йде за контуром, вирізи — справжні отвори; у режимі «менше руху» без нахилу, зсуву й відриву корінця.
- `Settings` (`settings.gd`, автозавантаження): `user://settings.cfg` (мова, повний екран, «менше руху»). `UiMotion` (`ui_motion.gd`): прапорець «менше руху» для рендера. Екран налаштувань: `SettingsMenu` (логіка), `SettingsMenuView`, `SettingsScreen` (один для головного меню й паузи). Екран «Керування»: `ControlsScreen` (логіка й модель рядків; розкладка PAD або KEYBOARD, гліфи за родиною пристрою), `ControlsView`.
- `DevMode` (`dev_mode.gd`): ознака розробника. Службове на екрані й клавіші F1/F2/F3/L3+R3 лише в ньому; debug-збірка — розробник, експортована — гравець; `--dev` / `--player` (перемагає `--player`); тести підміняють `set_override`.
- Пауза (`RoomMenu`): `PauseItem { RESUME, RESTART, ROOMS, CONTROLS, SETTINGS, MAIN_MENU, QUIT }`; «Перезапустити кімнату» дає дію `restart` → команда сесії RESTART, потім RESUME; сторінки CONTROLS/SETTINGS читає екран поверх. Esc у грі — пауза, у паузі — назад.
- Фінал: `GameFlow.step_frame` віддає `finished`, `FramePresenter` повідомляє його лише після показу «номер виконано» з підтвердженого кадру; `GameScreen` показує `FinaleView` (логіка `FinaleMenu`, один пункт «У головне меню», захист від випадкового натискання). Екран локальний: кожен ПК показує його сам, протокол v5, хеш і знімки не змінено. Тести: `test_finale`, `test_app_finale`, `test_net_finale`.
- `tools/screenshot.sh [кадрів] menu` знімає меню.

## Онлайн через Steam (P8 кроки 1–4, `scripts/net/`, ADR-0016)

- Плагін GodotSteam GDE 4.24 ставиться `tools/fetch_godotsteam.sh` (SHA-256, без редакторного оновлювача); у git лише `addons/godotsteam/VERSION.md`; після встановлення `godot --headless --path . --import`. Без плагіна гра працює локально. Тестовий AppID 480 (`steam_appid.txt`, не потрапляє в реліз).
- `SteamService` (`steam_service.gd`): єдине місце викликів Steam. `SteamTransport` (`steam_transport.gd`, `extends NetTransport`): Steam Networking Messages, канал 0 ненадійний, 1 надійний, 2 службовий (стук/підтвердження з ідентичністю сесії). `NetSession` не змінено, окрім тайм-ауту рукостискання 10 с (і для ENet).
- `SteamLobby` (`steam_lobby.gd`): лобі лише для друзів на двох, метадані `game=bigtopduo`, `proto`; список друзів, пряме запрошення (`inviteUserToLobby`; оверлей на macOS поза Steam не працює), запрошення лише від друзів (відсіюються до запису); причини відмови `Fail`.
- `SteamOnline` (`steam_online.gd`): тимчасовий запуск із прапорців `--steam-host`, `--steam-invite <початок ніка>`, `--steam-join` і зі Steam із `+connect_lobby <id>`, і лишається для розробника (повз меню). `SteamLog` (`steam_log.gd`): `user://steam_online.log` (межа 2 МБ, ідентифікатори й ніки скорочені). Історія: `steam_online.1.log` (найсвіжіший) … `steam_online.8.log` (`HISTORY_DEPTH`); в історію йде лише журнал з онлайн-подіями (рядок `ACTIVITY_MARK`), порожній запуск наступний просто перезаписує. Автоматичні запуски (`--script`: тести й `tools/screenshot.sh`; headless; `DUO_AUTO_RUN=1`) пишуть у `steam_online.auto.log` без історії й журнал гравця не чіпають (`SteamLog.is_auto_run`); проба так само (`steam_probe.log`, `.1`…`.8`, `steam_probe.auto.log`).
- Екран «Грати онлайн» (крок 4): `AppFlow.Screen { MENU, ONLINE, GAME }` (стан ONLINE; старт із `+connect_lobby` без dev-прапорців теж у ньому). `SteamHub` (`net/steam_hub.gd`) володіє `SteamService`, `SteamLobby` і журналом `steam_online.log` у шляху гравця; живе при `app.gd` між меню, екраном онлайну й грою, його крок іде щокадру фізики, закривається рівно раз; повтор ініціалізації Steam (5→10→20→30 с) лише в меню. `SteamCallbackLog` (`net/steam_callback_log.gd`): сирі колбеки Steam у журнал, спільний для `SteamHub` і `SteamOnline`. `OnlineMenu` (`online_menu.gd`, логіка без вузлів) і `OnlineMenuView` (`online_menu_view.gd`, малювання на `TicketItem`/`ButtonPrompt`): сторінки ROOT, FRIENDS, WAITING, INVITED, CONNECTING, ERROR; лобі готове → `{"type":"start"}`, `app.gd` відкриває гру з транспортом лобі (`GameScreen.start_session`); кінець сесії не з волі гравця → назад на екран із причиною `menu.online.end.*`. Запрошення: `INVITE_TTL_USEC` 5 хв, `INVITE_GUARD` 30 кадрів, `REINVITE_USEC` 5 с. Вихід у меню з паузи шле BYE і закриває лобі. Тести: `test_online_menu.gd`, `test_app_online.gd`.
- Журнал (`SteamLog`, `steam_log.gd`): `user://steam_online.log` гравця; попередні сесії `steam_online.1.log` … `.8.log` (`HISTORY_DEPTH`), в історію йдуть лише запуски з рядком `ACTIVITY_MARK` (онлайн-активність); автоматичні запуски (тести, `--script`, headless, `DUO_AUTO_RUN=1`, `is_auto_run`) пишуть в окремий `steam_online.auto.log` без історії й журнал гравця не чіпають.
- Проба: `tools/steam_probe.gd` (`godot --path . -- --steam-probe`). Тести: `tests/fake_steam.gd` (підміна), `test_steam_service`, `test_steam_transport`, `test_steam_lobby`.

## Події симуляції

За крок `Sim` збирає список подій (`jump`, `grab`, `land`, `land_on_partner`, `fell`, `bump`, `throw`, `seesaw`, `seesaw_timed`, `seesaw_miss`, `whip` (лише до кілець: `hit`, `from`, `to`, `dir`), `dash`, `dash_go`, `plate_down`/`plate_up`/`plate_latch`, `door_open`/`door_close`/`door_push`, `crate_land`/`crate_return`, `fragile_crack`/`fragile_break`, `lift_start`/`lift_stop`/`lift_push`, `rope_grip`/`rope_release`/`rope_taut`/`rope_slack`, `poster_broken`, `star`, `exit_open`, `room_complete`). Рендер (squash & stretch), вібрація й трясіння камери реагують на них, але стан симуляції не змінюють. Так зворотний зв'язок не порушує детермінізм, а в онлайні кожна сторона відтворює ефекти локально.

Рівень (`LevelData.tiles`) теж частина стану симуляції: афіші розриваються під час гри, тому змінювати тайли може лише `Sim`, а тест детермінізму порівнює й тайли.

## Кімнати

Кімната — текстова карта (`scripts/rooms.gd`), `LevelData.parse` перетворює її на тайли, зони, зірки й вихід. Легенда: `#` тверде, `P` афіша, `1`/`2` спавни, `S` підкидна дошка (непарний ряд, центр — опора), `K` зона кидка, `*` зірка, `E` вихід, `O` ящик, `a–d`/`A–D` плити й двері, `e–h` важкі плити, `@` кільце для батога, `=` крихка полиця, `u`/`v` ліфт-противага, `~`/`T` канат і зона натягу. Невідомий символ (зокрема колишня `W`-гиря) — помилка розбору (`LevelData.KNOWN_CHARS`). Правил v1 і перемикача версій більше немає (ADR-0010). Зони зберігаються по клітинках (`zones`) і як прямокутники (`zone_areas`, для малювання). Дошки — список `LevelData.seesaws` (ряд, початок, довжина, опора); їхній нахил — стан симуляції `Sim.seesaw_down` (який край внизу, 0 ліво / 1 право), тож входить у тест детермінізму. `main.gd` веде послідовність кімнат (`RoomSequence`, розділ нижче): після `room_complete` за 2 с вантажить наступну, F3 перемикає вручну, кімнату можна обрати з меню паузи (остання — пісочниця з тестовою ареною). Назви кімнат — повні ключі перекладу (`room.seesaw.title`, …, поле `title`, `Rooms.title_key()`), `tests/test_i18n.gd` перевіряє їх у всіх `.po`. Тести проходять кожну кімнату сценарієм гравця (`tests/test_zones.gd`), а перебір обходів `tests/room_bypass.gd` шукає шляхи в обхід задуму (`docs/design/reach.md`).

## Послідовність кімнат і меню паузи

- `RoomSequence` (`scripts/room_sequence.gd`): порядок кімнат у грі, крива складності. Блоки: навчальні ручні (P4) → середні (пул G графового генератора, потім ручна «Живий ключ») → складні ручні (4 кімнати за наростанням) → `FROZEN` (лише для розробника). `Rooms.LIST` не переставляємо (тести звертаються за індексом), порядок гри живе в `RoomSequence`. Запис: `{block, hand, pool}`; `load_level`, `title_key`, `title_params` (у кімнати пулу — seed, `Rooms.GENERATED_TITLE_KEY`). `errors` збирає назву без кімнати й помилки пулів. Кімнату визначає номер у послідовності, що важливо для онлайну.
- Пул H (заморожено, ADR-0013) за замовчуванням **не вантажиться** (атомний пул видалено 2026-12-04): `INCLUDE_FROZEN_POOLS := false` (`main.gd`). У грі лише ручні кімнати й пул G; з `true` він дописується в кінець блоком «Архів».
- `RoomMenu` (`scripts/room_menu.gd`): логіка меню паузи без вузлів, тестується напряму (`tests/test_room_menu.gd`). Сторінки `CLOSED`/`PAUSE`/`ROOMS`: «Продовжити», «Кімнати» → список кімнат. Приймає кнопки `up`/`down`/`confirm`/`back`/`toggle` (Start чи P) станом «утримується», сам рахує фронти й автоповтор (24 кадри затримки, крок раз на 6). `update()` повертає дію `none`/`opened`/`resume`/`select`. `blocks_game()` каже `main.gd`, чи крокувати `Sim`: гра стоїть, поки меню відкрите, а після закриття ще доти, доки не відпущено всі п'ять кнопок меню, щоб ні A/B, ні затиснута навігація (W/S на клавіатурі) не стали стрибком чи ударом.
- `RoomMenuView` (`scripts/room_menu_view.gd`): лише малює меню (затемнення, панель, кнопки зі стилем `MenuItem`, прокрутка списку за курсором). Фокус Godot і мишу не використовує, перекладені тексти приходять з `main.gd`.

## Тіла й порядок кроку

`Sim.Body` — спільна база того, що рухається тайлами (позиція, швидкість, `on_ground`, `standing_on`, політ до кільця). Від неї `Player` (герой) і `Crate` (ящик). Гирі більше немає (клас `Kettlebell` прибрано, ADR-0010). Герої й ящики рухаються одним кодом колізій.

Порядок `Sim.step()`: ввід → удари пузом → дії (кидок) → здібності (батіг до кільця) → рух героїв → розділення героїв → падіння в прірву → цілі (зірки, вихід). Порядок кроку для ліфтів, полиць, канатів і плит — у `docs/design/abilities.md` (розділ «Правила»).

## Детермінована симуляція (ADR-0002)

`Sim` — це `RefCounted` без вузлів сцени. Стан повністю описується полями `Sim` і `Sim.Player`, крок залежить лише від стану та вводу. Що це дає:

- **Онлайн:** достатньо синхронізувати ввід (або стан), і обидва ПК бачать те саме.
- **Тести:** симуляцію можна прогнати тисячі кроків без вікна (`tests/`).
- **Повтори і seed:** однаковий seed + однаковий ввід дають однаковий забіг.

Тому фізичний рушій Godot (`CharacterBody2D`) не використовуємо: колізії робимо власні, AABB проти тайлової сітки з роздільним рухом по осях. Кожен крок зміщує гравця менше ніж на тайл (максимальна швидкість × STEP < 16 px), тому тунелювання неможливе.

## Ввід (ADR-0003)

- Пристрій: `kb1` (WASD), `kb2` (стрілки), `padN` (геймпад з індексом N).
- Слот: позиція гравця (0, 1). Пристрій займає вільний слот натисканням стрибка і звільняє його кнопкою Back або відключенням.
- **Онлайн: «керує останній пристрій»** (`InputManager.follow_last_device`, `set_follow_last_device`; `main.gd` вмикає на старті сесії й вимикає при виході). Героєм керує пристрій з останнім значущим натисканням (нове натискання кнопки або вісь понад `SWITCH_STICK` = 0,5 сирого значення); попередній не діє, ввід не сумується. Клавіатура — один пристрій `device.keyboard` (кнопки АБО, осі сума з обмеженням). Локальна гра не змінена. Тест: `tests/test_online_device.gd`.
- Симуляція бачить лише словник вводу гравця. Мережевий гравець у майбутньому буде ще одним джерелом цього словника.

## Рендер (ADR-0005)

- Базова роздільність 1920×1080, `stretch/mode=canvas_items`, MSAA 2D.
- Симуляція в одиницях (тайл = 16), `WorldView` масштабує ×4 (`PX_PER_UNIT`), тож тайл займає 64 px.
- **Інтерполяція:** кожен герой зберігає `prev_x/prev_y` на початку кроку, а рендер малює `lerp(prev, cur, Engine.get_physics_interpolation_fraction())`. Рух плавний на будь-якій частоті монітора.
- Герої — тимчасові фігурки з пружинним squash & stretch. Фінальний арт буде зі скелетною анімацією (ADR-0005).
- Рендерер `gl_compatibility` (сумісність). Можливий перехід на Mobile заради glow/HDR на етапі 9.

## Тема інтерфейсу (ADR-0008)

- `scripts/ui_tokens.gd` (`UiTokens`): токени дизайн-системи (кольори, відступи, радіуси, розміри й ваги шрифтів). Єдине місце, де їх міняють.
- `tools/build_theme.gd` збирає з токенів `assets/theme/duo_theme.tres` (підключена в `project.godot`). Тему руками не правимо: міняємо токен і перезбираємо `godot --headless --path . --script res://tools/build_theme.gd`.
- Шрифти: Fixel Display ExtraBold (заголовки, тости, кнопки) і Comfortaa (текст, HUD), файли в `assets/fonts/`.
- `tests/test_theme.gd`: збережена тема збігається з токенами, шрифти мають українську абетку.

## Мови (ADR-0006)

- `locale/uk.po`, `locale/en.po`: `msgid` — ключ (`hud.slot.waiting`), `msgstr` — текст. Плейсхолдери `{name}` через `String.format()`.
- `Settings` (автозавантаження) вибирає мову: збережена в `user://settings.cfg`, інакше мова системи, інакше англійська. Сигнал `language_changed` оновлює HUD.
- `tests/test_i18n.gd` стежить за повнотою перекладів і відсутністю тексту в коді.

## Генератор і розв'язувач (P5, `scripts/gen/`)

Офлайн-інструменти прототипу, **не викликаються з `Sim`** і не впливають на нього. Чисті `RefCounted`. Дизайн: [design/generator-p5.md](design/generator-p5.md).

- `ReachTable` (`reach_table.gd`): виміряна таблиця досяжності як числа й теги виконання (`robust`/`tight`/`precision`), консервативний і дозвільний режими.
- Модель розбито на шари (кожен наслідує попередній): `PuzzleCore` (`puzzle_core.gd`: сітка, ворота, траєкторії, досяжність, вага, двері, осідання), `PuzzleMech` (`puzzle_mech.gd`: полиця, канат, кільця), `PuzzleLift` (`puzzle_lift.gd`: ліфт), `PuzzleRelax` (`puzzle_relax.gd`: послаблення й евристика), `PuzzleModel` (`puzzle_model.gd`: кінцевий клас, упакований стан). Механіки v2. «Ворота» — двері, крихкі полиці й рядки платформ ліфта.
- Корпус v1 (`V1Corpus`) прибрано, розв'язувач працює на `Rooms.LIST`.
- `PuzzleSolver` (`puzzle_solver.gd`): A* за значущими кроками, статуси `solved`/`unsolvable`/`limit`/`none_within`.
- `PuzzleMetrics` (`puzzle_metrics.gd`): метрика складності (L, R, T, V, X, C, D) і підсумковий бал.
- `GenAtoms` (`atoms.gd`): бібліотека 7 атомів на 17 варіантів (rope, lift, shelf, heavy_plate, throw, pyramid, ring), `VERSION` = 2, шов `join`.
- `RoomGenerator` (`room_generator.gd`): композитор `generate(seed, target)`; атомний пул видалено 2026-12-04; лишилися `check_l0` і `rows_hash`, які використовує `GraphGenerator`.
- `GraphGenerator` (`graph_generator.gd`): генератор «граф спершу» (ADR-0012): граф залежностей від цілі назад, патерни, розкладка у 2 яруси, перевірка патернів і нокаутів. Основний шлях автоматичної генерації, але після ADR-0013 (гібрид) лише для середнього рівня: складні кімнати ручні.
- `RoomPool` (`scripts/room_pool.gd`): кімнати з пулів у грі. Дані: `data/room_pool_graph.json` (графовий, середній, «Шоу №G…») і `data/room_pool_graph_hard.json` (графовий, складний, пул H). У грі вантажиться лише пул G, решта заморожена (`INCLUDE_FROZEN_POOLS`). Збірка: `tools/build_graph_pool.gd`. Виконавець розв'язку в Sim: `tests/pool_sim.gd`; тести `tests/test_graph_generator.gd`, `tests/test_room_pool.gd`.
- `tools/gen_report.gd`: важкі прогони (розв'язки, доведення «не коротше», обходи); окремо від `tools/test.sh`.
- Тести: `tests/test_puzzle_solver.gd`, `tests/test_solver_lift.gd`; фікстури обходів — `tests/solver_fixtures.gd`; `tests/test_gen_atoms.gd`, `tests/test_generator.gd`, хелпери Sim — `tests/sim_drive.gd`.

## Структура папок

```
scenes/      сцени Godot (.tscn)
scripts/     код гри (scripts/gen/ — генератор і розв'язувач P5)
tests/       headless-тести (test_*.gd, extends SceneTree)
tools/       скрипти розробки
locale/      переклади (.po)
assets/      ассети гри (шрифти, тема, іконки; згодом арт)
docs/        документація
build/       артефакти (у .gitignore)
```

## Відомі обмеження

- Взаємодія героїв написана для двох гравців (`_separate_players` бере players[0] і [1]).
- Якщо герой стоїть на напарнику, який підстрибнув під низьку стелю, верхнього не виштовхуємо крізь тайл, він просто злітає з напарника.
