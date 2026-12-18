# Duo — кооперативний платформер на двох

Сайд-скролер-головоломка для двох гравців у кооперативі. Сюжет «Цирк уночі»: двоє акробатів, зони вмінь на рівні, передаваний реквізит, складність у послідовності дій (ADR-0004, `docs/design/abilities.md`). Геймпад як основне керування, рівні генеруються процедурно. Гра на одному екрані, а згодом і онлайн (кожен на своєму ПК). Платформи: macOS, Windows, Linux. Рушій: **Godot 4.7**, мова: **GDScript**.

Перед роботою над фічею прочитай відповідний документ у `docs/` (індекс: `docs/README.md`).

## Команди

- Тести: `tools/test.sh` (headless, усі `tests/test_*.gd`; код виходу = кількість невдалих наборів)
- Скріншот кадру гри: `tools/screenshot.sh [кадрів]` → `build/screenshot.png` (відкриває вікно на кілька секунд)
- Запустити гру (головне меню): `godot --path .`; одразу в локальну гру, повз меню: `godot --path . -- --game`
- Режим розробника (`DevMode`, `scripts/dev_mode.gd`): службове на екрані (рядок клавіш розробника, seed, мережевий HUD, заголовок вікна «хост/гість») і клавіші F1 (мережевий HUD) / F2 (мова) / F3 (наступна кімната) / L3+R3 діють лише в ньому. Debug-збірка (редактор, `godot --path .`) — розробник, експортована релізна — гравець. Подивитись «очима гравця» без експорту: `godot --path . -- --player` (з `--game` — одразу в гру); увімкнути в релізній збірці: `-- --dev`
- Онлайн через Steam (dev-прапорці, потрібен плагін): `-- --steam-host [--steam-invite <початок ніка>]`, `-- --steam-join`; проба `-- --steam-probe`
- Журнал Steam гравця: `user://steam_online.log`, попередні сесії `steam_online.1.log` … `.8.log`. Тести й `tools/screenshot.sh` пишуть в окремий `steam_online.auto.log`; запускаючи гру руками для перевірки (не живий тест), додавай `DUO_AUTO_RUN=1 godot --path . …`, щоб не чіпати журнал гравця
- Встановити плагін GodotSteam (бінарники не в git): `tools/fetch_godotsteam.sh`, потім `godot --headless --path . --import`
- Скріншот головного меню: `tools/screenshot.sh 90 menu`
- Редактор: `godot -e --path .`
- Перезібрати тему інтерфейсу після зміни токенів: `godot --headless --path . --script res://tools/build_theme.gd`
- Порівняти дампи розсинхрону двох ПК (`user://desync/*.json`): `godot --headless --path . --script res://tools/desync_diff.gd -- <дамп A> <дамп B>`
- Перереєструвати класи після додавання нового `class_name`: `godot --headless --path . --import`

## Архітектура (деталі: `docs/architecture.md`)

- Коренева сцена `scenes/app.tscn` (`scripts/app.gd`, `AppFlow` у `app_flow.gd`): стани MENU/GAME, створює й звільняє екран гри. Меню: `main_menu.gd`/`main_menu_view.gd`, `menu_backdrop.gd`, `menu_input.gd`, `menu_pointer.gd`; компоненти «Квиток»: `ticket_item.gd` (`TicketItem`), `button_prompt.gd` (`ButtonPrompt`).
- `scripts/sim.gd` (`Sim`): **детермінована** симуляція. Чиста логіка на `RefCounted`, без вузлів сцени.
- `scripts/level_data.gd` (`LevelData`): тайлова сітка рівня, зони, зірки, вихід.
- `scripts/rooms.gd` (`Rooms`): ручні кімнати-уроки (текстові карти).
- `scripts/room_sequence.gd` (`RoomSequence`): порядок кімнат у грі (навчальні → середні: пул G + «Живий ключ» → складні ручні), крива складності. Пул H за замовчуванням не вантажиться (атомний пул видалено 2026-12-04) (`INCLUDE_FROZEN_POOLS := false` у `main.gd`): у грі лише ручні кімнати й пул G.
- `scripts/room_menu.gd` (`RoomMenu`): логіка меню паузи з вибором кімнати (без вузлів, `tests/test_room_menu.gd`); `scripts/room_menu_view.gd` (`RoomMenuView`): лише малює його.
- `scripts/input_manager.gd` (`InputManager`): пристрої → слоти гравців → нейтральний ввід `{move_x, move_y, jump, bump, action, ability}` (`ability` — батіг легкого до кілець `@`; Y важкого — резерв; є ще `aim_digital`, `dash`). В онлайні `follow_last_device`: героєм керує пристрій з останнім значущим натисканням, клавіатура — один пристрій.
- `scripts/world_view.gd` (`WorldView`): лише малює стан `Sim`.
- `scripts/gen/` (`ReachTable`, `PuzzleCore`, `PuzzleMech`, `PuzzleLift`, `PuzzleRelax`, `PuzzleModel`, `PuzzleSolver`, `PuzzleMetrics`, `GenAtoms` у `atoms.gd`, `RoomGenerator` у `room_generator.gd`): абстрактна модель кімнати на механіках v2, розв'язувач, метрика, атоми й композитор кімнат для генератора P5 (офлайн, пул кімнат, ADR-0011); працює на `Rooms.LIST`, гри він не стосується. Тести: `tests/test_puzzle_solver.gd`, `test_solver_lift.gd`, `solver_fixtures.gd`, `test_gen_atoms.gd`, `test_generator.gd`, `sim_drive.gd`. Не викликається з `Sim` (`docs/design/generator-p5.md`).
- `scripts/gen/graph_generator.gd` (`GraphGenerator`): генератор «граф спершу» (ADR-0012); після ADR-0013 дає лише середній рівень (пул G), складні кімнати ручні. `scripts/room_pool.gd` (`RoomPool`): пул кімнат у грі з `data/room_pool_graph.json` і `data/room_pool_graph_hard.json` (пул H); збірка `tools/build_graph_pool.gd`; виконавець в Sim `tests/pool_sim.gd`.
- `scripts/room_sequence.gd` (`RoomSequence`): порядок кімнат у грі (навчальні → середні → складні, ADR-0013). `scripts/room_menu.gd` (`RoomMenu`, логіка) і `room_menu_view.gd` (`RoomMenuView`, малювання): пауза й вибір кімнати (Start / P / Esc). `scripts/finale_menu.gd` (`FinaleMenu`, логіка) і `finale_view.gd` (`FinaleView`): фінальний екран після останньої кімнати, локальний екран поверх гри (`GameScreen`).
- `scripts/net/` (онлайн, P6–P7): `Lockstep` і `RollbackNet` (rollback, режим за замовчуванням), `RollbackSession` (кільце знімків, передбачення, відкат), `RollbackFrameSource`/`LockstepFrameSource`/`LocalFrameSource` (джерела кадрів для `main.gd`), `FramePresenter` (ефекти при повторі), `DesyncDump`/`DesyncDumpFile` (дамп розсинхрону в `user://desync/`, P7 крок 9), `PacketSeq`, `FrameSync`, `NetSession`, транспорти (ENet, Loopback, Lag). `scripts/correction_smoother.gd` (`CorrectionSmoother`): згладжування після відкату, лише рендер. Інструменти: `tools/bench_rollback.gd`, `tools/net_lab.gd`, `tools/desync_diff.gd`, `tests/rollback_lab.gd`. Деталі: `docs/architecture.md`, `docs/design/online-p7.md`.
- `scripts/ui_tokens.gd` (`UiTokens`): токени дизайн-системи; з них `tools/build_theme.gd` збирає `assets/theme/duo_theme.tres` (руками не правити).
- `scripts/settings.gd` (автозавантаження `Settings`): збережені налаштування — мова, повний екран, «менше руху» (`UiMotion` у `ui_motion.gd`: прапорець для рендера). Екран налаштувань: `settings_menu.gd` (`SettingsMenu`, логіка), `settings_menu_view.gd` (`SettingsMenuView`), `settings_screen.gd` (`SettingsScreen`: один екран для головного меню й паузи). Екран «Керування» (теж із головного меню й паузи): `controls_screen.gd` (`ControlsScreen`, логіка й модель рядків), `controls_view.gd` (`ControlsView`).
- `locale/*.po`: переклади (ключ → текст).
- `scripts/net/steam_*.gd` (P8, ADR-0016): `SteamService` (єдине місце викликів Steam), `SteamTransport`, `SteamLobby`, `SteamOnline` (dev-прапорці), `SteamLog`, `SteamHub` (Steam гравця, живе при `app.gd`), `SteamCallbackLog`. Екран «Грати онлайн» (крок 4): `scripts/online_menu.gd` (`OnlineMenu`, логіка) і `online_menu_view.gd` (`OnlineMenuView`, малювання); `AppFlow.Screen { MENU, ONLINE, GAME, SETTINGS, CONTROLS }`. Тести з `tests/fake_steam.gd`, `test_online_menu.gd`, `test_app_online.gd`.
- `scripts/main.gd` (`GameScreen`, екран гри, не коренева сцена): збирає все разом. `_physics_process` (60 Гц) викликає `sim.step()`, `_process` займається рендером і камерою.

## Режим роботи: оркестратор і сабагенти

Головна сесія — **оркестратор**: завжди на зв'язку з користувачем, обговорює, розмірковує, планує й ухвалює рішення разом із ним. Виконання й пошук передає сабагентам (`.claude/agents/`), запускаючи їх **у фоні**, щоб відповідати на повідомлення, поки вони працюють.

| Агент | Для чого |
|---|---|
| `explorer` | пошук і розвідка без змін: де код, як працює, що зачепить зміна, Godot API |
| `godot-dev` | зміни коду, тести, `tools/test.sh`, скріншоти |
| `reviewer` | незалежне рев'ю дифу перед комітом |
| `docs-keeper` | roadmap, devlog, ideas, design, ADR, architecture |

Правила оркестратора:
- Сам робить лише дрібне й миттєве: відповісти з того, що вже відомо, глянути один файл, `git status`, коміт на прохання користувача.
- Бриф сабагенту — як колезі: мета, що вже вирішено з користувачем, файли й документи, обмеження, що повернути. Сабагент бачить лише бриф.
- Паралельно — лише незалежні задачі. Два `godot-dev` не редагують ті самі файли одночасно (за потреби — `isolation: worktree`).
- Результат сабагента перевіряє: читає звіт і, за потреби, дифи та `tools/test.sh`. Користувачу передає суть, а не сирий звіт. Чесно каже, якщо щось не вдалося.
- Поки агент працює — не вигадує його результат; на питання відповідає, що він ще працює.

## Жорсткі правила

1. **Симуляція детермінована** (ADR-0002). У `Sim` і всьому, що він викликає, заборонено: вузли сцени, `Input`, `Time`, `delta` з рушія, `randf()/randi()` та глобальний RNG, фізичний рушій Godot, ітерація по `Dictionary` там, де порядок впливає на результат. Випадковість береться лише з `RandomNumberGenerator`, який належить стану і має seed. Крок фіксований: `Sim.STEP`.
2. **Ввід у симуляцію подається лише через словник вводу гравця.** Нові дії додаються туди (наприклад, `"action": bool`), а не читаються напряму.
3. **Кожна зміна геймплейної логіки супроводжується тестом** у `tests/`. Тест детермінізму має лишатися зеленим.
4. **Жодного тексту для гравця в коді** (ADR-0006). Лише ключі перекладу через `tr()` і `String.format()` з іменованими плейсхолдерами. Новий рядок додається одразу в усі `locale/*.po`, `tests/test_i18n.gd` це перевіряє.
5. **Пріоритет геймпада.** Будь-яка фіча має керуватися з геймпада, зокрема меню. Клавіатура — запасний варіант, клавіші фізичні (`is_physical_key_pressed`).
6. Перед тим як вважати роботу завершеною: `tools/test.sh` зелений. Для візуальних змін додатково `tools/screenshot.sh` і перегляд кадру.

## Стиль коду

- Офіційний GDScript style guide: `snake_case` для функцій і змінних, `PascalCase` для класів, `CONSTANT_CASE` для констант, табуляція.
- Статична типізація всюди (`var x := 0.0`, `-> void`, `Array[Player]`).
- Ідентифікатори англійською. Коментарі й документація українською. Тексти UI лише в `locale/*.po`.
- Налаштовувані числа геймплею виносити в іменовані константи з коментарем, що вони означають для гравця.

## Документація — обов'язково підтримувати

- `docs/roadmap.md`: оновлювати статус етапу після роботи. Поточна фаза й порядок робіт — там же (ADR-0009); перед новою задачею звіряти з фазою.
- `docs/devlog.md`: короткий запис про кожну суттєву сесію (дата, що зроблено, що далі).
- `docs/ideas.md`: будь-яку нову ідею від користувача чи свою записувати сюди, навіть сиру.
- `docs/decisions/`: архітектурне чи дизайнерське рішення з альтернативами оформлювати як ADR (шаблон `0000-template.md`).
- `docs/design/`: дизайн механік. Оновлювати, коли механіка змінюється.

## Git

- Гілка `main` стабільна. Фічі робимо в гілках `feat/…`, `fix/…`, `docs/…`.
- Conventional Commits: `feat: …`, `fix: …`, `docs: …`, `test: …`, `refactor: …`, `chore: …`. Опис українською.
- Комітити лише коли просить користувач.

## Спілкування

Користувач спілкується українською, відповідати українською.
