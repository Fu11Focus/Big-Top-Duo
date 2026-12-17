class_name GameScreen
extends Node2D
## Гра (екран GAME застосунку, scenes/main.tscn): симуляція крутиться у _physics_process (рівно 60 разів/с),
## малювання, камера й HUD — у _process з частотою монітора. Створює й знищує цей вузол app.gd (стани «меню ↔ гра»):
## усе своє — Sim, WorldView, HUD, InputManager зі слотами, камеру, атмосферу, мережеву сесію — гра тримає в собі
## й забирає з собою, коли її знищують (онлайн-сесія закривається в _exit_tree).

## Меню паузи: «У головне меню»; або Start на екрані очікування й вибору ролей онлайн. Вузол гри після цього знищує app.gd.
signal menu_requested
## Меню паузи: «Вийти з гри».
signal quit_requested
## Онлайн-сесія, яку запустив застосунок з екрана «Грати онлайн» (report_net_end), скінчилась не з волі цього гравця:
## text — уже перекладена причина (ті самі hud.net.end.*, що й у тості), reason — NetSession.End.
signal online_ended(text: String, reason: int)

const COLORS: Array[Color] = [UiTokens.HERO_HEAVY, UiTokens.HERO_LIGHT]
## Відступ слотів гравців від лівого/правого краю екрана, px: безпечна зона (телевізори обрізають краї).
const HUD_EDGE_X := UiTokens.SPACE_6
## Відступ слотів гравців від верхнього краю екрана, px: та сама безпечна зона.
const HUD_EDGE_TOP := UiTokens.SPACE_6
## Відступ індикатора утримання перезапуску від верхнього краю, px: одразу під тостом.
const RESTART_INDICATOR_TOP := 140.0
## Скільки секунд висить тост «Кімнату перезапущено».
const RESTART_TOAST_TIME := 1.5
## Відступ підпису з seed згенерованої кімнати від нижнього краю, px: на рівні рядка клавіш розробника.
const SEED_LABEL_BOTTOM := 16.0
## Підказка «Пауза й керування»: відступ від правого й нижнього країв екрана, px, і непрозорість (0..1; менше —
## менше відволікає від гри, але має читатися на темному тлі арени).
const PAUSE_HINT_EDGE := UiTokens.SPACE_6
const PAUSE_HINT_ALPHA := 0.8
const ROLE_KEYS: Array[String] = ["hud.role.heavy", "hud.role.light"]
## Назва клавіші виходу з екрана ролей у головне меню на значку підказки (назва клавіші, а не текст для перекладу);
## на геймпаді — Start із назвою, як на цьому геймпаді (ButtonPrompt). Esc на екрані ролей робить те саме, що P.
const ROLE_EXIT_KEY_LABEL := "Esc"
## Скільки секунд висить повідомлення про кінець онлайн-сесії (відмова, тайм-аут, вихід напарника).
const NET_MESSAGE_TIME := 6.0
## Скільки секунд висить повідомлення про розсинхрон зі шляхом до збереженого звіту: довше, щоб устигнути прочитати
## ім'я файлу й папку (шлях є ще й у журналі гри).
const NET_DESYNC_MESSAGE_TIME := 15.0
## Скільки секунд тримати статус лобі Steam («Чекаємо друга…»): фактично доки його не змінить наступний.
const STEAM_STATUS_TIME := 1.0e6
## Скільки секунд висять тости про дії напарника онлайн: перезапуск, вибір кімнати, продовження гри.
const PARTNER_TOAST_TIME := 2.5
## Тост «Напарник поставив паузу» висить, доки пауза триває (знімає RESUME), — фактично без ліку часу, с.
const PARTNER_PAUSE_TOAST_TIME := 1.0e6
## Найбільша ширина тосту, px екрана 1920×1080 (вікно будь-якого розміру масштабує цей екран цілком): довший текст
## переноситься на наступний рядок, а не виходить за краї (шлях до звіту про розсинхрон).
const TOAST_MAX_WIDTH := 1500.0
## Відступ налагоджувального рядка онлайну від верхнього краю, px: посередині між плашками героїв, над тостом.
const NET_LABEL_TOP := UiTokens.SPACE_6
## Відступ напису «Чекаємо напарника…» від верхнього краю, px: нижче тосту й індикатора перезапуску.
const NET_WAIT_TOP := 200.0
## Через скільки секунд без руху миші її курсор ховається під час гри (у меню, паузі й на екрані ролей видно завжди).
const MOUSE_HIDE_TIME := 2.0
## Тексти кінця онлайн-сесії (NetSession.End → ключ перекладу); відмова — окремо за причиною.
const NET_END_KEYS := {
	NetSession.End.PARTNER_QUIT: "hud.net.end.partner_quit",
	NetSession.End.TIMEOUT: "hud.net.end.timeout",
	NetSession.End.CONNECT_FAILED: "hud.net.end.connect_failed",
	NetSession.End.DISCONNECTED: "hud.net.end.disconnected",
	NetSession.End.PARTNER_DESYNC: "hud.net.end.partner_desync",
	NetSession.End.DESYNC: "hud.net.end.desync",
	NetSession.End.BAD_START: "hud.net.end.bad_start",
}
## Ті самі причини для екрана «Грати онлайн» (гра з меню, report_net_end): без «Граємо локально» — гравець
## повертається в меню, а не в локальну гру.
const NET_END_MENU_KEYS := {
	NetSession.End.PARTNER_QUIT: "menu.online.end.partner_quit",
	NetSession.End.TIMEOUT: "menu.online.end.timeout",
	NetSession.End.CONNECT_FAILED: "menu.online.end.connect_failed",
	NetSession.End.DISCONNECTED: "menu.online.end.disconnected",
	NetSession.End.PARTNER_DESYNC: "menu.online.end.partner_desync",
	NetSession.End.DESYNC: "menu.online.end.desync",
	NetSession.End.BAD_START: "menu.online.end.bad_start",
}
const NET_REJECT_KEYS := {
	NetProtocol.Reject.PROTOCOL: "hud.net.end.reject.protocol",
	NetProtocol.Reject.GODOT: "hud.net.end.reject.godot",
	NetProtocol.Reject.DATA: "hud.net.end.reject.data",
	NetProtocol.Reject.FULL: "hud.net.end.reject.busy",
	NetProtocol.Reject.BUSY: "hud.net.end.reject.busy",
}
const PX := WorldView.PX_PER_UNIT

## Поточна симуляція (= flow.sim; оновлюється, коли кімната починається заново).
var sim: Sim
## Стан сесії: кімната, пауза, відлік переходу, команди (GameFlow, без вузлів).
var flow: GameFlow
## Звідки беремо кадри (ввід героїв і команди сесії): локально — LocalFrameSource, онлайн — LockstepFrameSource (P6)
## або RollbackFrameSource (P7).
var frames: FrameSource
var input: InputManager
var view: WorldView
## Світло, фон і частинки: події кадрів отримує від main (лише показані, без повторів rollback).
var atmosphere: Atmosphere
var camera: GameCamera
var edge_markers: EdgeMarkers
var slot_labels: Array[Label] = []
## Рядок клавіш розробника (F1, F2, F3) унизу: лише в режимі розробника (DevMode).
var help_label: Label
var toast_label: Label
var restart_indicator: HoldIndicator
## Seed згенерованої кімнати в куті екрана: лише в режимі розробника (DevMode).
var seed_label: Label
## Послідовність кімнат гри (крива складності, RoomSequence): навчальні → пул G і «Живий ключ» → складні ручні.
var sequence: RoomSequence
## Меню паузи з вибором кімнати (Start / P): логіка й малювання.
var menu := RoomMenu.new()
var menu_view: RoomMenuView
## Екран налаштувань паузи (той самий SettingsScreen, що в головному меню): показаний, поки меню на сторінці SETTINGS.
var settings_screen: SettingsScreen
## Екран керування паузи (ті самі ControlsScreen і ControlsView, що в головному меню): показаний, поки меню на
## сторінці CONTROLS.
var controls := ControlsScreen.new()
var controls_view: ControlsView
## Фінальний екран «Дякуємо за гру» (логіка й малювання): показаний, коли пройдено останню кімнату послідовності.
## Локальний екран поверх гри: команд сесії не дає, напарнику нічого не шле (в онлайні кожен ПК відкриває його сам
## за тим самим кадром, FramePresenter plan.finished). Поки він відкритий, гра під ним формально йде далі з першої
## кімнати, але ввід героїв нейтральний, а на екрані лишається останній кадр пройденої кімнати (view.sim не міняємо).
var finale := FinaleMenu.new()
var finale_view: FinaleView
## Постійна підказка в куті екрана: кнопка паузи свого пристрою й підпис «Пауза й керування» (рядок клавіш унизу
## бачить лише розробник, а гравцеві треба знати, де пауза й перелік кнопок).
var pause_hint: HBoxContainer
var _toast_time := 0.0
## Поточний тост — про напарника чи стан з'єднання: його видно й поверх меню паузи (решту HUD меню ховає).
var _toast_over_menu := false
var _shake := 0.0
var _kick := Vector2.ZERO # напрямлений поштовх камери (px екрана), гасне сам
## Чи меню паузи зараз тримає гру (RoomMenu.blocks_game) — зміна цього стану стає командою PAUSE / RESUME.
var _menu_blocking := false
## Онлайн (крок 7 P6): аргументи CLI (NetCli.parse), сесія (null — локальна гра), екран ролей, налагоджувальний рядок.
## Аргументи задає app.gd до входу в дерево (гра з головного меню — локальна, без прапорців); порожні — читаємо самі.
var net_cli: Dictionary
var session: NetSession
## Онлайн-гру запущено з екрана «Грати онлайн» (app.gd): коли сесія скінчиться, не лишаємось у локальній грі з
## тостом, а повідомляємо застосунок (online_ended) — він поверне гравця на той екран із причиною.
var report_net_end := false
## Яку підказку дії зараз показує екран ролей: для закріпленої ролі («Скасувати») чи вільної («Закріпити»).
var _role_prompts_locked := false
## Онлайн через Steam із CLI (--steam-host / --steam-join / «+connect_lobby», P8 крок 3); null — Steam не просили.
var steam: SteamOnline
## Ключ «липкого» статусу лобі Steam, який зараз має бути на екрані ("" — немає): повертаємо його, коли згасне
## інший тост, що його перебив.
var _steam_status := ""
var role_view: RoleSelectView
## Налагоджувальний рядок / блок онлайну: лише в режимі розробника (DevMode).
var net_label: Label
## «Чекаємо напарника…»: гра стоїть через мережу довше за секунду (крок 10).
var net_wait_label: Label
## Налагоджувальний HUD онлайну розгорнуто (F1 або L3+R3); згорнутий — один рядок.
var _net_hud_full := false
## Комбінацію геймпада для HUD тримали минулого кадру (для фронту натискання).
var _debug_combo_prev := false
## Кнопки екрана ролей минулого кадру (для фронтів натискання).
var _role_prev := {}
## Онлайн-гру зупинено розсинхроном.
var _desynced := false
## Гру згортають (вихід у меню чи із застосунку): кінець сесії вже не повертає в локальну гру.
var _leaving := false
## Заголовок вікна змінено під онлайн (хост / гість): на виході повертаємо назву гри.
var _window_titled := false
## Скільки секунд миша не рухалась (для ховання курсора під час гри).
var _mouse_idle := 0.0
## Куди збережено дамп розсинхрону цієї сесії ("" — дампу немає): для повідомлення про кінець сесії.
var _desync_dump_path := ""
## Свої команди в дорозі й дії напарника (крок 8 P6): тости й закриття меню, коли гру продовжив напарник.
var commands := CommandTracker.new()
## Зараз показано тост «Напарник поставив паузу» (його знімає RESUME).
var _partner_pause_toast := false
## Що з тіку джерела кадрів показати (без повторів rollback, sim синхронізується до подій) і яку кімнату показано.
var presenter := FramePresenter.new()

const CRATE_SHAKE_DROP := 16.0 # ящик, що впав з висоти тайла й більше, гупає: трясіння камери
const DASH_KICK := 7.0         # ривок легкого: на скільки px екрана кадр смикається в бік ривка
const KICK_DECAY := 14.0       # як швидко поштовх камери повертається на місце (1/с; більше — коротший)
## Для розробника: дописати в кінець послідовності заморожений пул H (ADR-0013) блоком «Архів».
const INCLUDE_FROZEN_POOLS := false
## Для розробника: «-- --steam-probe» замість гри відкриває технічну пробу Steam (tools/steam_probe.tscn).
## У звичайній збірці гри папки tools/ немає — тоді прапорець нічого не робить.
const STEAM_PROBE_ARG := "--steam-probe"
const STEAM_PROBE_SCENE := "res://tools/steam_probe.tscn"

## Для тестів і знімання кадрів: послідовність кімнат замість справжньої (null — справжня; задати до входу гри в
## дерево). Коротка послідовність із кімнат, що проходяться самі, дає дійти до фіналу за секунди.
static var sequence_override: RoomSequence = null


func _ready() -> void:
	if OS.get_cmdline_user_args().has(STEAM_PROBE_ARG) and ResourceLoader.exists(STEAM_PROBE_SCENE):
		set_process(false)
		set_physics_process(false)
		set_process_unhandled_key_input(false)
		get_tree().change_scene_to_file.call_deferred(STEAM_PROBE_SCENE)
		return
	var frozen: Array[RoomPool] = []
	if INCLUDE_FROZEN_POOLS:
		frozen = [RoomPool.load_file(RoomPool.GRAPH_HARD_PATH)]
	sequence = sequence_override if sequence_override != null \
			else RoomSequence.build(RoomPool.load_file(RoomPool.GRAPH_PATH), frozen)
	for e in sequence.errors:
		push_warning(e)
	if net_cli.is_empty():
		net_cli = NetCli.parse(OS.get_cmdline_user_args())
	for e: String in net_cli.errors:
		push_error(e)
	# --room N: локальна гра теж починає з цієї кімнати (онлайн її бере хост у _start_net)
	flow = GameFlow.from_sequence(sequence, _start_room())
	sim = flow.sim

	input = InputManager.new()
	input.device_filter = net_cli.device
	input.slots_changed.connect(_on_slots_changed)
	input.restart_requested.connect(_request_restart)
	add_child(input)
	frames = _local_frames()
	Input.joy_connection_changed.connect(_on_joy_connection_changed)

	view = WorldView.new()
	view.sim = sim
	view.colors = COLORS
	add_child(view)
	_add_atmosphere()

	camera = GameCamera.new()
	add_child(camera)

	_build_hud()
	_update_hud()
	Settings.language_changed.connect(_on_language_changed)
	_on_room_started()
	# Кнопки, які тримають від входу з головного меню (або «залиплі»), у грі не діють, доки їх не відпустять:
	# Start не відкриває паузу, стрибок не приєднує пристрій до слота
	menu.prime(input.menu_buttons(), input.menu_devices())
	input.prime()
	if net_cli.mode != "":
		_start_net()
	# Водій Steam із прапорців — лише для запуску розробником (direct). Гра з меню його не створює: там Steam
	# належить застосункові (SteamHub), зокрема й запуск зі Steam із «+connect_lobby» без прапорців
	if bool(net_cli.get("direct", false)):
		steam = SteamOnline.create(net_cli, OS.get_cmdline_args() + OS.get_cmdline_user_args())
	if steam != null:
		steam.begin(Time.get_ticks_usec())


## Кімната, з якої починає гра: 0 або --room N (у межах послідовності).
func _start_room() -> int:
	return clampi(int(net_cli.room), 0, maxi(0, sequence.size() - 1))


func _on_joy_connection_changed(_device: int, _connected: bool) -> void:
	_update_hud()
	_update_role_texts() # кнопки-підказки екрана ролей — підключеного геймпада
	_update_finale_texts()
	if controls.is_open():
		controls_view.show_controls(controls.model(input)) # значки — геймпада, який щойно з'явився чи зник


## Пристрій у слоті змінився. Онлайн героєм керує останній натиснутий пристрій, тож разом із HUD оновлюємо й
## кнопки-підказки, що беруть значки активного пристрою (екран ролей, фінал).
func _on_slots_changed() -> void:
	_update_hud()
	if input.follow_last_device:
		_update_role_texts()
		_update_finale_texts()


func _local_frames() -> LocalFrameSource:
	return LocalFrameSource.new(_local_inputs)


## Ввід обох героїв локальної гри; під фінальним екраном — нейтральний.
func _local_inputs() -> Array:
	if finale.is_open():
		var idle := NetProtocol.quantize_input(Sim.EMPTY_INPUT)
		return [idle, idle.duplicate()]
	return [input.player_input(0), input.player_input(1)]


# --- Онлайн (крок 7 P6, ADR-0014) ---

## Запуск онлайн-сесії з CLI: транспорт ENet (за потреби — зі штучною мережею), рукостискання, екран ролей.
## Поки сесія не дійшла до гри, кадрів немає (FrameSource без кадрів): локальна гра стоїть.
func _start_net() -> void:
	var host: bool = net_cli.mode == "host"
	var transport: NetTransport
	if steam != null: # лобі Steam готове: транспорт і роль дає воно, далі все як з ENet
		host = steam.is_host()
		transport = steam.take_transport()
	elif host:
		transport = ENetTransport.create_host(net_cli.port)
	else:
		transport = ENetTransport.create_client(net_cli.address, net_cli.port)
	if transport == null:
		var where := str(net_cli.port) if host else "%s:%d" % [net_cli.address, net_cli.port]
		_toast(tr("hud.net.end.socket").format({"address": where}), NET_MESSAGE_TIME, true)
		return
	if net_cli.lag_ms > 0.0 or net_cli.jitter_ms > 0.0 or net_cli.loss > 0.0:
		transport = LagTransport.new(transport, net_cli.lag_ms, net_cli.jitter_ms, net_cli.loss)
	start_session(transport, host)


## Онлайн-сесія над готовим транспортом (ENet чи Steam із CLI; транспорт лобі Steam з екрана «Грати онлайн»;
## у тестах — LoopbackTransport): рукостискання, екран ролей.
func start_session(transport: NetTransport, host: bool) -> void:
	var pools: Array[String] = [RoomPool.GRAPH_PATH]
	if INCLUDE_FROZEN_POOLS:
		pools.append(RoomPool.GRAPH_HARD_PATH)
	var start_room := _start_room()
	var delay: int = net_cli.delay if int(net_cli.delay) > 0 else NetSession.AUTO_INPUT_DELAY
	session = NetSession.new(transport, host, Engine.get_version_info().string, NetProtocol.data_hash(pools), start_room,
			delay)
	# Режим обирає хост: rollback P7 за замовчуванням, --lockstep — P6 для порівняння; гість бере режим зі START
	session.use_rollback = host and not bool(net_cli.lockstep)
	session.log_enabled = true
	session.rollback_failed.connect(_on_rollback_failed)
	session.started.connect(_on_net_started)
	session.ended.connect(_on_net_ended)
	session.state_changed.connect(_on_net_state)
	frames = FrameSource.new()
	_desynced = false
	_desync_dump_path = ""
	# На цьому ПК тепер один гравець: героєм керує останній натиснутий пристрій (клавіатура чи будь-який геймпад)
	input.set_follow_last_device(true)
	_role_prev = input.menu_buttons()
	_update_window_title()
	session.start(Time.get_ticks_usec())
	_update_role_texts()
	_update_hud()


## Крок лобі Steam: статус очікування чи помилка — написом на екрані; лобі готове — сесія поверх його транспорту.
func _update_steam() -> void:
	steam.update(Time.get_ticks_usec())
	var status := steam.take_status()
	if not status.is_empty():
		if _steam_status != "" and toast_label.text == tr(_steam_status):
			_toast("", 0.0) # старий статус прибираємо; чужий тост (кінець гри тощо) не чіпаємо
		_steam_status = status.key if status.sticky else ""
		if status.key != "" and not status.sticky:
			_toast(tr(status.key), NET_MESSAGE_TIME, true)
	if _steam_status != "" and _toast_time <= 0.0:
		_toast(tr(_steam_status), STEAM_STATUS_TIME, true) # і вперше, і після іншого тосту, що перебив статус
	if session == null and steam.ready():
		# Друг зайшов посеред локальної гри: меню паузи під екраном ролей не лишаємо
		if flow.paused:
			flow.apply_command(NetProtocol.Cmd.RESUME)
		menu.close()
		menu_view.show_menu(menu)
		_menu_blocking = false
		_start_net()


## Сесія ще не грає (з'єднання, рукостискання, вибір ролей, очікування READY): показуємо екран ролей.
func _in_role_screen() -> bool:
	return session != null and not session.is_playing()


## Онлайн-гра йде (кадри з Lockstep).
func _online() -> bool:
	return session != null and session.is_playing()


## START: кімната з нуля (кадр 0 на обох ПК), джерело кадрів — Lockstep чи RollbackNet сесії (режим зі START).
## RollbackNet.begin(flow) — тут, до READY: сесія rollback будується над щойно завантаженою кімнатою.
func _on_net_started() -> void:
	if _leaving:
		return
	flow = GameFlow.from_sequence(sequence, session.room_index)
	menu.close()
	_menu_blocking = false
	_reset_command_state()
	if session.rollback != null:
		session.rollback.begin(flow)
		frames = RollbackFrameSource.new(session, _online_input)
	else:
		var source := LockstepFrameSource.new(session, _online_input)
		source.desync.connect(_on_desync)
		frames = source
	_on_room_started()
	_update_hud()


## Стан сесії змінився: гра почалась — сховати екран ролей, плашки героїв — в онлайн-вигляд.
func _on_net_state(_state: int) -> void:
	if _leaving:
		return # гру згортають: вузли HUD уже знищуються
	role_view.visible = _in_role_screen()
	_update_hud()


## Ввід свого героя для Lockstep: поки меню паузи тримає гру чи показано фінал, — нейтральний (меню не повинне
## рухати героя).
func _online_input() -> Dictionary:
	if _menu_blocking or finale.is_open():
		return NetProtocol.quantize_input(Sim.EMPTY_INPUT)
	return input.local_input()


## Lockstep (P6): розсинхрон — гра стоїть із повідомленням.
func _on_desync(frame: int) -> void:
	_desynced = true
	_toast(tr("hud.net.desync").format({"frame": frame}), 1.0e6, true)


## Rollback (P7): розсинхрон чи порушення інваріанту на цьому ПК — до BYE(DESYNC) і кінця сесії, стан RollbackSession
## ще той, що на момент помилки: пишемо дамп розсинхрону; повідомлення гравцю — у _on_net_ended (End.DESYNC).
func _on_rollback_failed(_kind: int, _frame: int) -> void:
	_dump_desync()


## Дамп розсинхрону rollback у user://desync/ (P7 крок 9): на ПК, що виявив розбіжність (_on_rollback_failed), і на
## ПК напарника, який дізнався з BYE(DESYNC) (_on_net_ended). Збирає DesyncDump (чиста логіка), пише DesyncDumpFile.
## Шлях файлу — в журнал і в _desync_dump_path для повідомлення гравцю. Рядки журналу англійською: tests/test_i18n.gd
## не пускає кирилицю в рядки scripts/*.gd.
func _dump_desync() -> void:
	if session == null or session.rollback == null or session.rollback.session == null:
		return
	var room := session.rollback.session.flow.room_index
	var dump := DesyncDump.build(session, frames as RollbackFrameSource, {"time": DesyncDumpFile.timestamp(),
			"game": str(ProjectSettings.get_setting("application/config/version", "")),
			"commit": DesyncDumpFile.git_commit(),
			"room_title": sequence.title_key(room) if room < sequence.size() else "room.sandbox.title"})
	var path := DesyncDumpFile.write(dump)
	if path == "":
		push_warning("Rollback: desync dump was not saved")
		return
	_desync_dump_path = ProjectSettings.globalize_path(path)
	print("[net] desync dump saved: %s (compare two PCs: godot --headless --path . --script res://tools/desync_diff.gd -- <host.json> <guest.json>)"
			% _desync_dump_path)


## Сесія скінчилась: повідомлення й повернення в локальну гру в тій самій кімнаті (пауза напарника знімається).
func _on_net_ended(reason: int) -> void:
	if _leaving:
		return # гру згортають: ні тостів, ні локальної гри після сесії
	var keys := NET_END_MENU_KEYS if report_net_end else NET_END_KEYS
	var key: String = keys.get(reason, "")
	var text := tr(key) if key != "" else ""
	if reason == NetSession.End.REJECTED:
		text = tr(NET_REJECT_KEYS.get(session.reject_reason, keys[NetSession.End.DISCONNECTED]))
	elif reason == NetSession.End.DESYNC:
		var frame := session.rollback.fault_frame if session.rollback != null else -1
		text = tr(key).format({"frame": frame})
	elif reason == NetSession.End.PARTNER_DESYNC:
		_dump_desync() # напарник виявив розбіжність: свій дамп — для того самого кадру (кадр прийшов у BYE)
	var seconds := NET_MESSAGE_TIME
	if _desync_dump_path != "":
		# Повний шлях не влазить у рядок тосту: ім'я файлу й папка — окремими рядками
		text += "\n" + tr("hud.net.end.desync_dump").format({"file": _desync_dump_path.get_file(),
				"folder": _desync_dump_path.get_base_dir()})
		seconds = NET_DESYNC_MESSAGE_TIME
		_desync_dump_path = ""
	session = null
	input.set_follow_last_device(false) # далі локальна гра: пристрої знову приєднуються до слотів стрибком
	if steam != null:
		steam.finish(reason)
	_desynced = false
	frames = _local_frames()
	if flow.paused:
		flow.apply_command(NetProtocol.Cmd.RESUME)
	menu.close()
	_menu_blocking = false
	_reset_command_state()
	role_view.visible = false
	if finale.is_open():
		# Гру вже пройдено: напарник просто пішов із фіналу першим (чи зв'язок скінчився) — це не помилка. Лишаємось
		# на фіналі без повідомлень; лобі закриє застосунок, коли гравець піде в головне меню (app.gd _free_game)
		pass
	elif report_net_end:
		online_ended.emit(text, reason) # застосунок поверне на екран «Грати онлайн» і покаже причину там
	elif text != "":
		_toast(text, seconds, true)
	_update_hud()


## Нова сесія чи повернення в локальну гру: команд у дорозі вже немає.
func _reset_command_state() -> void:
	commands.reset(_my_slot())
	_partner_pause_toast = false
	presenter.reset_effects()


## Кадр екрана ролей: ←/→ (хрестовина, стік, A/D, стрілки) — курсор, A — закріпити, B — скасувати.
func _update_role_screen() -> void:
	var buttons := input.menu_buttons()
	var pressed := {}
	for b: String in buttons:
		pressed[b] = buttons[b] and not _role_prev.get(b, false)
	_role_prev = buttons
	if role_screen_exit(pressed):
		menu_requested.emit()
		return
	if session.state == NetSession.State.ROLES:
		if pressed.left or pressed.up:
			session.set_role_cursor(Sim.HEAVY)
		elif pressed.right or pressed.down:
			session.set_role_cursor(Sim.LIGHT)
		if pressed.confirm:
			session.confirm_role()
		elif pressed.back:
			session.cancel_role()
	_show_role_screen()


## Чи просять вийти з екрана очікування й ролей у головне меню: Start / P у будь-якому стані до початку гри
## (чекаємо гостя, з'єднання, рукостискання, вибір ролей). pressed — фронти кнопок меню цього кадру.
static func role_screen_exit(pressed: Dictionary) -> bool:
	return bool(pressed.get("toggle", false))


## Миша на екрані ролей: наведення на картку — курсор на цю роль, клік — закріпити її (як ←/→ і A).
func _on_role_hovered(role: int) -> void:
	if session != null and session.state == NetSession.State.ROLES:
		session.set_role_cursor(role)


func _on_role_clicked(role: int) -> void:
	if session != null and session.state == NetSession.State.ROLES:
		session.set_role_cursor(role)
		if session.my_role() == role:
			session.confirm_role()


func _input(event: InputEvent) -> void:
	if event is InputEventMouseMotion or event is InputEventMouseButton:
		_mouse_idle = 0.0


## Курсор миші: у паузі й на екрані ролей видно завжди; під час гри ховається, якщо миша не рухається
## MOUSE_HIDE_TIME секунд, і з'являється з першим рухом. Мишу не захоплюємо.
func _update_mouse_cursor(delta: float) -> void:
	_mouse_idle += delta
	var in_menu := menu.is_open() or _in_role_screen() or finale.is_open()
	var mode := Input.MOUSE_MODE_VISIBLE if MenuPointer.cursor_visible(in_menu, _mouse_idle, MOUSE_HIDE_TIME) \
			else Input.MOUSE_MODE_HIDDEN
	if Input.mouse_mode != mode:
		Input.mouse_mode = mode


func _show_role_screen() -> void:
	role_view.visible = _in_role_screen()
	if not role_view.visible:
		return
	var st := session.state
	var choosing := st == NetSession.State.ROLES or st == NetSession.State.STARTING
	var marks: Array[String] = ["", ""]
	var status := ""
	match st:
		NetSession.State.CONNECTING:
			if net_cli.mode == "":
				status = tr("hud.net.status.handshake") # Steam: транспорт уже з'єднаний, адрес і портів немає
			elif session.is_host:
				status = tr("hud.net.status.waiting_guest").format({"port": net_cli.port})
			else:
				status = tr("hud.net.status.connecting").format({"address": "%s:%d" % [net_cli.address, net_cli.port]})
		NetSession.State.HANDSHAKE:
			status = tr("hud.net.status.handshake")
		NetSession.State.ROLES:
			if session.denied:
				status = tr("hud.net.status.denied")
			elif session.lock_pending:
				status = tr("hud.net.status.pending")
			elif session.my_locked():
				status = tr("hud.net.status.locked")
			else:
				status = tr("hud.net.status.pick")
		NetSession.State.STARTING:
			status = tr("hud.net.status.starting")
	if choosing:
		var mine := session.my_role()
		var theirs := session.partner_cursor()
		var you := tr("hud.net.roles.you_locked" if session.my_locked() else "hud.net.roles.you")
		var partner := tr("hud.net.roles.partner_locked" if session.partner_locked() else "hud.net.roles.partner")
		marks[mine] = you
		marks[theirs] = partner if theirs != mine else "%s · %s" % [you, partner]
	var locked := choosing and session.my_locked()
	if locked != _role_prompts_locked:
		_role_prompts_locked = locked
		_update_role_texts() # підказка: «Закріпити», поки роль вільна; «Скасувати», коли закріплена
	role_view.show_state(session.my_role() if choosing else -1, marks, status, not choosing,
			session.my_role() if locked else -1)


func _update_role_texts() -> void:
	if role_view == null:
		return
	var names: Array[String] = [tr(ROLE_KEYS[0]), tr(ROLE_KEYS[1])]
	# Вихід у головне меню — Start на геймпаді (капсула з назвою кнопки цієї родини: Menu, Options…) або P
	var exit := ButtonPrompt.for_action(input, InputManager.PAD_MENU_BUTTONS.toggle, ROLE_EXIT_KEY_LABEL,
			tr("menu.pause.main_menu"))
	var prompts: Array[Dictionary] = [RoleSelectView.action_prompt(input, _role_prompts_locked,
			tr("hud.net.roles.prompt.lock"), tr("hud.net.roles.prompt.unlock")), exit]
	role_view.set_texts(tr("hud.net.roles.title"), names, prompts)


## Закриття вікна: попередити напарника (BYE), а не змусити його чекати тайм-аут.
func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST and session != null:
		session.close()
	if what == NOTIFICATION_WM_CLOSE_REQUEST and steam != null:
		steam.shutdown()
		steam = null # _exit_tree не прощається вдруге


## Гру знищують (вихід у головне меню чи із застосунку, app.gd): онлайн-сесія прощається з напарником (BYE QUIT) —
## він бачить тост «Напарник вийшов» одразу, без тайм-ауту; заголовок вікна знову назва гри.
func _exit_tree() -> void:
	_leaving = true
	if session != null:
		session.close()
		session = null
	if steam != null: # покинути лобі Steam, щоб друг не чекав у порожньому
		steam.shutdown()
		steam = null
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	if _window_titled:
		DisplayServer.window_set_title(str(ProjectSettings.get_setting("application/config/name", "")))


## Чи присутній герой слота: локально — приєднаний пристрій; онлайн — обидва (свій тут, напарник у сесії).
func _slot_active(id: int) -> bool:
	return true if _online() else input.is_active(id)


## Вібрація героя слота: онлайн — лише якщо це наш герой (на геймпаді гравця цього ПК).
func _rumble(id: int, strength: float, seconds: float) -> void:
	if _online():
		if id == session.local_role:
			input.rumble_local(strength, seconds)
	else:
		input.rumble_slot(id, strength, seconds)


## Світло, фон і частинки (лише рендер; сам стежить за зміною кімнати, події кадрів отримує з _physics_process).
func _add_atmosphere() -> void:
	atmosphere = Atmosphere.new()
	atmosphere.view = view
	add_child(atmosphere)


func _room_title(index: int) -> String:
	if index >= sequence.size():
		return tr("room.sandbox.title")
	return tr(sequence.title_key(index)).format(sequence.title_params(index))


func _is_generated(index: int) -> bool:
	return index < sequence.size() and sequence.is_generated(index)


## Кімната почалась заново (вхід, вибір, перехід, перезапуск): GameFlow уже створив новий Sim, тут лише рендер і HUD.
func _on_room_started() -> void:
	sim = flow.sim
	presenter.show_room(flow)
	view.sim = sim
	view.reset()
	camera.snap(_tracked_boxes(), _room_size(), get_viewport_rect().size)
	_kick = Vector2.ZERO
	_update_seed_label()
	_toast(tr("hud.room_title").format({"number": flow.room_index + 1, "title": _room_title(flow.room_index)}), 2.5)


## Перезапуск поточної кімнати (утримання Back / R): команда RESTART на найближчій межі кадру.
func _request_restart() -> void:
	_queue_command(NetProtocol.Cmd.RESTART)


## Команда сесії з цього ПК: у джерело кадрів (онлайн — у кадр вводу на F + input_delay).
func _queue_command(cmd: int, arg: int = 0) -> void:
	commands.on_queued(cmd)
	frames.queue_command(cmd, arg)


## Слот, від імені якого цей ПК дає команди: онлайн — свій герой у Lockstep (відомий уже з START, ще до PLAYING),
## локально — LocalFrameSource.LOCAL_SLOT.
func _my_slot() -> int:
	return session.local_role if session != null else LocalFrameSource.LOCAL_SLOT


## Застосовані на кадрі команди (GameFlow, result.applied): дії напарника — тостом; меню закривається, якщо гру
## продовжив напарник (CommandTracker). Локально всі команди «свої», тостів немає.
func _on_commands_applied(applied: Array) -> void:
	for n: Dictionary in commands.on_applied(applied, menu.is_open()):
		match n.notice:
			CommandTracker.Notice.OWN_RESUMED:
				if _partner_pause_toast: # сам продовжив гру, яку поставив на паузу напарник
					_toast_time = 0.0
					_partner_pause_toast = false
			CommandTracker.Notice.PARTNER_PAUSED:
				_toast(tr("hud.net.partner_paused"), PARTNER_PAUSE_TOAST_TIME, true)
				_partner_pause_toast = true
			CommandTracker.Notice.PARTNER_RESUMED:
				# Не перекриваємо свіжий тост про вибір кімнати чи перезапуск, що прийшов кадром раніше
				if menu.is_open() or _partner_pause_toast or _toast_time <= 0.0:
					_toast(tr("hud.net.partner_resumed"), PARTNER_TOAST_TIME, true)
			CommandTracker.Notice.PARTNER_RESTARTED:
				_toast(tr("hud.net.partner_restarted"), PARTNER_TOAST_TIME, true)
			CommandTracker.Notice.PARTNER_SELECTED_ROOM:
				var room: int = n.room
				_toast(tr("hud.net.partner_selected_room").format({"number": room + 1, "title": _room_title(room)}),
						PARTNER_TOAST_TIME, true)
	if commands.should_close_menu(menu.is_open(), flow.paused):
		menu.close()
		menu_view.show_menu(menu)


## Відгук на перезапуск: вібрація обом і тост поверх назви кімнати.
func _on_restarted() -> void:
	_rumble(0, 0.3, 0.1)
	_rumble(1, 0.3, 0.1)
	_toast(tr("hud.room_restarted"), RESTART_TOAST_TIME)


## Розмір кімнати в пікселях світу (для меж камери).
func _room_size() -> Vector2:
	return Vector2(sim.level.width, sim.level.height) * LevelData.TILE * PX


## Тост посеред екрана на seconds секунд. over_menu — тост про напарника чи стан з'єднання: його видно й поверх
## меню паузи; звичайні тости (назва кімнати, «вихід відчинено») під відкритим меню не показуються.
func _toast(text: String, seconds: float, over_menu: bool = false) -> void:
	toast_label.text = text
	_toast_time = seconds
	_toast_over_menu = over_menu
	_partner_pause_toast = false


## Заголовок вікна: у режимі розробника онлайн-вікно підписане «хост» / «гість» (два вікна на одному ПК);
## у гравця — завжди звичайна назва гри.
func _update_window_title() -> void:
	if session == null or not DevMode.enabled():
		return
	DisplayServer.window_set_title(tr("hud.net.window.host" if session.is_host else "hud.net.window.guest"))
	_window_titled = true


## Що з HUD видно зараз (правило без стану, tests/test_hud_modes.gd). dev — режим розробника (DevMode): службове
## (рядок клавіш розробника, seed кімнати, мережевий рядок) бачить лише він. menu_open — відкрите меню паузи чи
## вибору кімнати, role_screen — екран ролей онлайн: під їхнім напівпрозорим затемненням написи HUD не просвічують.
## Тости під меню паузи — лише про напарника і з'єднання (toast_over_menu); на екрані ролей — усі (стан лобі, помилки).
## finale — фінальний екран: під ним не видно нічого з HUD, і тостів теж (назва першої кімнати, куди формально
## перейшла гра, «напарник поставив паузу»).
static func hud_visibility(dev: bool, menu_open: bool, role_screen: bool, toast_over_menu: bool,
		finale_open: bool = false) -> Dictionary:
	var clear := not menu_open and not role_screen and not finale_open
	return {"slots": clear, "restart": clear, "pause_hint": clear,
			"toast": (not menu_open or toast_over_menu) and not finale_open,
			"help": dev and clear, "seed": dev and clear, "net": dev and clear}


## Застосувати hud_visibility до вузлів HUD (щокадру рендеру: меню відкривається й закривається в тіку фізики).
func _update_hud_visibility() -> void:
	var vis := hud_visibility(DevMode.enabled(), menu.is_open(), _in_role_screen(), _toast_over_menu, finale.is_open())
	if finale.is_open():
		net_wait_label.visible = false
	for label in slot_labels:
		label.visible = vis.slots
	help_label.visible = vis.help
	seed_label.visible = vis.seed
	net_label.visible = vis.net
	toast_label.visible = vis.toast
	pause_hint.visible = vis.pause_hint
	# Індикатор перезапуску сам вирішує, чи його видно (за утриманням): під меню лише робимо прозорим
	restart_indicator.modulate.a = 1.0 if vis.restart else 0.0


## Клавіші розробника (лише DevMode; гравцеві вони не діють — зокрема F3 онлайн не перекине обох у іншу кімнату).
func _unhandled_key_input(event: InputEvent) -> void:
	# Мова (F2) — в app.gd: діє і в головному меню
	if not event.is_pressed() or event.is_echo():
		return
	var key := (event as InputEventKey).physical_keycode
	if key == KEY_ESCAPE:
		# Esc на екранах поверх паузи — «Назад», як B і Backspace (і як у головному меню); у грі — пауза, як P і
		# Start; у відкритій паузі — «Назад»; на екрані ролей — у головне меню, як P. Для всіх, не лише розробника.
		# На фіналі Esc нічого не робить: вихід там один — квиток «У головне меню»
		if finale.is_open() or not input.keyboard_allowed():
			return
		if controls.is_open():
			controls.request_back()
		elif settings_screen != null and settings_screen.is_open():
			settings_screen.request_back()
		elif _in_role_screen():
			menu_requested.emit()
		else:
			menu.request_escape()
		return
	if not DevMode.enabled() or finale.is_open():
		return
	match key:
		KEY_F1: # налагоджувальний HUD онлайну (на геймпаді — обидва стіки, L3 + R3); у локальній грі його немає
			if _online():
				_net_hud_full = not _net_hud_full
		KEY_F3: # тимчасово для розробки: наступна кімната послідовності (з пісочницею в кінці)
			if menu.is_open():
				return # у меню кімнату вибирають зі списку; F3 під ним не діє
			_queue_command(NetProtocol.Cmd.SELECT_ROOM, (flow.room_index + 1) % (flow.sandbox_index() + 1))


func _on_language_changed() -> void:
	_update_hud()
	_update_menu_texts()
	_update_finale_texts()
	_update_role_texts()
	_update_window_title()
	_update_seed_label()
	_toast(tr("hud.language_changed").format({"language": tr("lang.name")}), 1.5)


## Тік 60 Гц: меню (локальний UI, його рішення — команди), опитування вводу, тік джерела кадрів над GameFlow.
## Поки меню тримає гру, ввід не опитуємо (як і раніше): гравці не приєднуються, перезапуск не спрацьовує.
## Онлайн: спершу сесія (прийом пакетів, тайм-аути); поки ролі не обрано — лише екран ролей.
## Джерело кадрів за тік може симулювати кілька кадрів (rollback: відкат, повтор, новий кадр); що показати, вирішує
## FramePresenter: спершу показана sim наздоганяє flow.sim (нова кімната чи лише нове посилання), потім кадри по
## порядку: команди (CommandTracker) — з нових кадрів; події (частинки, вібрація, тости) — косметичні з дедупом при
## повторі, важливі (номер виконано, вихід відчинено) — лише з підтверджених кадрів, рівно раз. Позиції героїв і ящиків,
## які відкат виправив, рендер підтягує плавно (WorldView.smoother, P7 крок 7).
func _physics_process(_delta: float) -> void:
	if steam != null:
		_update_steam()
	if session != null:
		session.update(Time.get_ticks_usec())
	_sync_settings() # меню могли закрити поза його кадром (продовжив напарник, почалась чи скінчилась сесія)
	if _in_role_screen():
		input.poll()
		_update_role_screen()
		return
	if finale.is_open():
		_update_finale()
		return
	if not _update_menu():
		input.poll()
	# Rollback: запам'ятати, де тіла зараз, — після відкату рендер згладить різницю (CorrectionSmoother)
	var smoothing := frames is RollbackFrameSource
	if smoothing:
		view.smoother.capture(sim)
	# Онлайн кадру може не бути (немає вводу напарника, вирівнюємо годинник, розсинхрон): тоді записів немає
	var records := frames.step(flow)
	var plan := presenter.present(flow, records, frames.confirmed_frame())
	if plan.finished:
		# Останню кімнату пройдено: замість першої кімнати — фінал. Команди цього тіку ще враховуємо, решту (нову
		# кімнату, її події й тости) гравцеві не показуємо
		for fr: Dictionary in plan.frames:
			_on_commands_applied(fr.applied)
		_open_finale()
		return
	match plan.room:
		FramePresenter.Room.ROOM:
			_on_room_started()
			if plan.restarted:
				_on_restarted()
		FramePresenter.Room.REBIND:
			sim = flow.sim
			view.sim = sim
			atmosphere.adopt_sim()
	var stepped := false
	for fr: Dictionary in plan.frames:
		_on_commands_applied(fr.applied)
		if fr.stepped:
			stepped = true
		var events: Array[Dictionary] = fr.events
		if not events.is_empty():
			view.on_events(events)
			atmosphere.on_events(events)
			_feedback(events, int(fr.late))
	view.hold_interpolation = not stepped
	# Нова кімната — зсуви скидаються; відкат у тій самій кімнаті — виправлення згладжується
	if smoothing:
		view.smoother.after_tick(plan, flow.sim)


## Останню кімнату послідовності пройдено (FramePresenter plan.finished): фінальний екран поверх гри. Меню паузи
## й екрани поверх нього закриваємо без команд сесії; на екрані лишається останній кадр пройденої кімнати.
func _open_finale() -> void:
	menu.close()
	_menu_blocking = false
	_sync_settings()
	menu_view.show_menu(menu)
	view.hold_interpolation = true
	finale.open(input.menu_buttons(), input.menu_devices())
	_update_finale_texts()
	finale_view.show_menu(finale)
	_update_hud_visibility()


## Тік фіналу (60 Гц): гра під ним крокує далі з нейтральним вводом (в онлайні обмін кадрами й звірка хешів ідуть,
## як ішли), але нічого з неї не показуємо: ні нової кімнати, ні подій, ні тостів. Пауза не відкривається, пристрої
## не опитуються (ніхто не приєднується, перезапуск не спрацьовує). «У головне меню» — той самий вихід, що з паузи.
func _update_finale() -> void:
	var was_pressed := finale.pressed
	var action := finale.update(input.menu_buttons(), input.menu_devices())
	if finale.pressed and not was_pressed:
		input.rumble_menu(finale.pressed_by)
	finale_view.show_menu(finale)
	var records := frames.step(flow)
	var plan := presenter.present(flow, records, frames.confirmed_frame())
	for fr: Dictionary in plan.frames:
		_on_commands_applied(fr.applied)
	if action.type == "main_menu":
		menu_requested.emit()


func _update_finale_texts() -> void:
	if finale_view == null:
		return
	var prompts: Array[Dictionary] = [
		ButtonPrompt.for_action(input, JOY_BUTTON_A, InputManager.MENU_CONFIRM_KEY_LABEL, tr("ui.prompt.select"))]
	finale_view.set_texts(tr(FinaleMenu.TITLE_KEY), tr(FinaleMenu.TEXT_KEY), tr(FinaleMenu.ITEM_KEY), prompts)


## Вібрація й трясіння камери у відповідь на події симуляції. late — на скільки кадрів події запізнились (онлайн:
## важливі показуються лише з підтвердженого кадру; FramePresenter), щоб тост не пережив відлік до наступної кімнати.
func _feedback(events: Array[Dictionary], late: int = 0) -> void:
	for e in events:
		var id: int = e.id
		match e.type:
			"land":
				if e.heavy:
					_rumble(id, 0.6 if id == Sim.HEAVY else 0.35, 0.12)
					if id == Sim.HEAVY:
						_shake = maxf(_shake, 10.0)
			"land_on_partner":
				_rumble(id, 0.25, 0.08)
				var partner := 1 - id
				_rumble(partner, 0.45, 0.1)
			"fell":
				_rumble(id, 0.8, 0.25)
			"seesaw":
				if id >= 0: # гиря (id −1) нікого не трусить, лише підкинутого
					_rumble(id, 0.35, 0.1)
				if e.target != -1:
					# Підкинутому сильніше; впіймав ритм — ще сильніше й трусне камеру
					_rumble(e.target, 0.95 if e.timed else 0.6, 0.18 if e.timed else 0.12)
					if e.timed:
						_shake = maxf(_shake, 4.0)
			"seesaw_timed":
				_rumble(id, 0.95, 0.18)
				_shake = maxf(_shake, 4.0)
			"grab":
				_rumble(id, 0.3, 0.08)
				_rumble(e.target, 0.3, 0.08)
			"throw":
				_rumble(id, 0.6, 0.12)
				_rumble(e.target, 0.4, 0.1)
			"star":
				_rumble(id, 0.3, 0.08)
			"exit_open":
				_toast(tr("hud.exit_open"), 1.5)
			"room_complete":
				_rumble(0, 0.5, 0.3)
				_rumble(1, 0.5, 0.3)
				_toast(tr("hud.room_complete"), maxi(GameFlow.NEXT_ROOM_FRAMES - late, 1) * Sim.STEP)
			"bump":
				if e.target != -1:
					_rumble(id, 0.5, 0.1)
					_rumble(e.target, 0.7, 0.15)
					_shake = maxf(_shake, 6.0)
			"poster_broken":
				_rumble(id, 0.3, 0.06)
				_shake = maxf(_shake, 4.0)
			"dash_go": # легкий рушає з завмирання (на спуску — одразу)
				_rumble(id, 0.4, 0.09) # короткий різкий «вжух»
				_kick = Vector2(DASH_KICK * float(e.dir), 0.0)
			"plate_down":
				if id >= 0:
					_rumble(id, 0.2, 0.06) # легкий «клац» плити під ногами
			"plate_latch":
				if id >= 0:
					_rumble(id, 0.45, 0.12) # плита «на один раз» клацнула назавжди
				_shake = maxf(_shake, 2.0)
			"door_open":
				_rumble(0, 0.12, 0.08)
				_rumble(1, 0.12, 0.08)
			"door_push":
				if id >= 0:
					_rumble(id, 0.35, 0.1) # двері (v2) виштовхнули з прорізу
			"fragile_crack":
				if id >= 0:
					_rumble(id, 0.15, 0.06) # полиця (v2) тріснула під ногами, але тримає
			"fragile_break":
				_rumble(0, 0.5, 0.15) # полиця (v2) зламалась: відчувають обоє
				_rumble(1, 0.5, 0.15)
				_shake = maxf(_shake, 5.0)
			"lift_start":
				for r: int in e.riders:
					_rumble(r, 0.15, 0.06) # ліфт (v2) рушив під ногами
			"lift_stop":
				for r: int in e.riders:
					_rumble(r, 0.35 if e.blocked else 0.25, 0.08) # доїхав або вперся
			"lift_push":
				if id >= 0:
					_rumble(id, 0.35, 0.1) # ліфт виштовхнув зі шляху
			"rope_grip":
				_rumble(id, 0.12, 0.05) # узявся за трос натягу (v2)
			"rope_taut":
				if id >= 0:
					_rumble(id, 0.25, 0.08) # канат натягнувся в руках
			"rope_slack":
				for r: int in e.riders:
					_rumble(r, 0.5, 0.15) # канат провис під ногами — падаєш
				if id >= 0 and not (e.riders as Array).is_empty():
					_rumble(id, 0.3, 0.1) # відпустив, поки напарник ішов
			"crate_land":
				if e.drop >= CRATE_SHAKE_DROP:
					_shake = maxf(_shake, 2.0)
			"whip":
				_rumble(id, 0.4 if e.hit else 0.15, 0.08)


func _process(delta: float) -> void:
	_update_mouse_cursor(delta)
	view.active = [_slot_active(0), _slot_active(1)]
	view.action_labels = _action_labels()
	var combo := DevMode.enabled() and input.debug_combo_held()
	if combo and not _debug_combo_prev and _online():
		_net_hud_full = not _net_hud_full
	_debug_combo_prev = combo
	_update_net_label()
	_update_hud_visibility()
	var tracked := _tracked_players()
	var velocity := Vector2.ZERO
	for p in tracked:
		velocity += Vector2(p.vx, p.vy) * PX / tracked.size()
	camera.follow(_tracked_boxes(), velocity, _room_size(), get_viewport_rect().size, delta)
	_shake = move_toward(_shake, 0.0, 40.0 * delta)
	_kick *= exp(-KICK_DECAY * delta)
	_update_restart_indicator()
	_toast_time = maxf(0.0, _toast_time - delta)
	toast_label.modulate.a = clampf(_toast_time / 0.4, 0.0, 1.0)
	# «Менше руху»: камера не труситься й не смикається (вібрація геймпада лишається)
	camera.shake((Vector2(randf_range(-1, 1), randf_range(-1, 1)) * _shake + _kick) * UiMotion.scale())
	var points: Array[Vector2] = []
	var marker_colors: Array[Color] = []
	for p in tracked:
		points.append(_hero_box(p).get_center())
		marker_colors.append(COLORS[p.id])
	edge_markers.update_markers(points, marker_colors, camera)


func _update_restart_indicator() -> void:
	restart_indicator.progress = input.restart_progress()
	if restart_indicator.visible:
		var screen := get_viewport_rect().size
		restart_indicator.position = Vector2(roundf((screen.x - restart_indicator.size.x) * 0.5), RESTART_INDICATOR_TOP)


## Підписи кнопки дії над героями: онлайн — лише над своїм героєм (з пристрою гравця цього ПК).
func _action_labels() -> Array[String]:
	if not _online():
		return [input.action_label(0), input.action_label(1)]
	var slot := input.local_slot()
	return InputManager.online_action_labels(session.local_role, input.action_label(slot) if slot >= 0 else "")


## Налагоджувальний HUD онлайну (крок 10), лише в режимі розробника (DevMode; гравцеві рядок порожній): згорнутий — рядок RTT, затримка, кадр; розгорнутий (F1 / L3+R3) — ще
## розкид RTT, кадр напарника, переваги кадрів (своя й напарника, знак GGPO, і середні по вікну FrameSync), остання
## рекомендація сну, зупинки й сни вирівнювання за останні секунди, пакети, звірений хеш. Тут же напис «Чекаємо
## напарника…», коли гра стоїть через мережу.
func _update_net_label() -> void:
	if _online() and frames is RollbackFrameSource:
		_update_rollback_label(frames as RollbackFrameSource)
		return
	var source := frames as LockstepFrameSource
	if not _online() or source == null:
		net_label.text = ""
		net_wait_label.visible = false
		return
	var waiting := source.waiting_for_partner()
	net_wait_label.visible = waiting
	if waiting:
		var silent_s := maxf(source.stall_ticks * Sim.STEP, session.silence_usec() / 1.0e6)
		net_wait_label.text = tr("hud.net.waiting").format({"seconds": floori(silent_s)})
	if not DevMode.enabled():
		net_label.text = ""
		return
	if not _net_hud_full:
		net_label.text = tr("hud.net.debug").format({"rtt": session.rtt_ms, "delay": session.input_delay,
				"frame": source.last_frame()})
		return
	var lock := source.lock
	var st := source.stats()
	var lines: Array[String] = []
	lines.append(tr("hud.net.hud.rtt").format({"rtt": session.rtt_ms, "avg": roundi(maxf(session.rtt_avg_ms, 0.0)),
			"jitter": "%.1f" % session.jitter_ms, "delay": session.input_delay,
			"delay_ms": roundi(session.input_delay * Lockstep.FRAME_MS)}))
	lines.append(tr("hud.net.hud.frames").format({"frame": source.last_frame(),
			"remote": lock.remote_frame_estimate(session.rtt_avg_ms),
			"local_adv": "%+d" % session.local_frame_advantage, "remote_adv": "%+d" % session.remote_frame_advantage,
			"local_avg": "%+.1f" % source.sync.local_average(), "remote_avg": "%+.1f" % source.sync.remote_average()}))
	if source.sync.last_recommendation_frame >= 0:
		lines.append(tr("hud.net.hud.sync").format({"sleep": source.sync.last_recommendation,
				"frame": source.sync.last_recommendation_frame, "count": source.sync.recommendations}))
	else:
		lines.append(tr("hud.net.hud.sync_none"))
	lines.append(tr("hud.net.hud.stalls").format({"seconds": roundi(int(st.ticks) * Sim.STEP), "stalls": st.stalls,
			"stall_ms": roundi(int(st.stall_ticks) * Lockstep.FRAME_MS),
			"longest_ms": roundi(int(st.longest) * Lockstep.FRAME_MS), "sleeps": st.sleeps,
			"sleep_ms": roundi(int(st.sleep_ticks) * Lockstep.FRAME_MS)}))
	lines.append(tr("hud.net.hud.packets").format({"received": lock.packets_unique,
			"loss": "%.1f" % (lock.packet_loss() * 100.0), "duplicates": lock.packets_duplicate,
			"rejected": lock.packets_rejected}))
	if lock.last_checked_frame >= 0:
		lines.append(tr("hud.net.hud.hash").format({"hash": String.num_uint64(lock.last_checked_hash, 16),
				"frame": lock.last_checked_frame}))
	else:
		lines.append(tr("hud.net.hud.hash_none"))
	lines.append(tr("hud.net.hud.hint"))
	net_label.text = "\n".join(lines)


## Налагоджувальний HUD rollback (P7): згорнутий — рядок режиму, RTT, затримки й кадру; розгорнутий (F1 / L3+R3) — RTT і
## затримка, кадр (новий і підтверджений), перевага кадрів і вирівнювання (як у lockstep), ліміт передбачення, відкати
## (скільки, повторено кадрів, найглибший), зупинки й сни за останні секунди, пакети, кадр останньої звірки хешу.
func _update_rollback_label(source: RollbackFrameSource) -> void:
	var waiting := source.waiting_for_partner()
	net_wait_label.visible = waiting
	if waiting:
		net_wait_label.text = tr("hud.net.waiting").format({"seconds": floori(source.waiting_seconds())})
	if not DevMode.enabled():
		net_label.text = ""
		return
	if not _net_hud_full:
		net_label.text = tr("hud.net.debug.rollback").format({"rtt": session.rtt_ms, "delay": session.input_delay,
				"frame": source.last_frame()})
		return
	var net := source.net
	var rs := net.session.stats()
	var st := source.stats()
	var lines: Array[String] = []
	lines.append(tr("hud.net.hud.rtt").format({"rtt": session.rtt_ms, "avg": roundi(maxf(session.rtt_avg_ms, 0.0)),
			"jitter": "%.1f" % session.jitter_ms, "delay": session.input_delay,
			"delay_ms": roundi(session.input_delay * Lockstep.FRAME_MS)}))
	lines.append(tr("hud.net.hud.frames_rollback").format({"frame": rs.frame, "confirmed": rs.confirmed,
			"local_adv": "%+d" % session.local_frame_advantage, "remote_adv": "%+d" % session.remote_frame_advantage,
			"local_avg": "%+.1f" % source.sync.local_average(), "remote_avg": "%+.1f" % source.sync.remote_average()}))
	lines.append(tr("hud.net.hud.rollback").format({"prediction": net.max_prediction, "rollbacks": rs.rollbacks,
			"replayed": rs.replayed, "depth": rs.max_depth}))
	if source.sync.last_recommendation_frame >= 0:
		lines.append(tr("hud.net.hud.sync").format({"sleep": source.sync.last_recommendation,
				"frame": source.sync.last_recommendation_frame, "count": source.sync.recommendations}))
	else:
		lines.append(tr("hud.net.hud.sync_none"))
	lines.append(tr("hud.net.hud.stalls").format({"seconds": roundi(int(st.ticks) * Sim.STEP), "stalls": st.stalls,
			"stall_ms": roundi(int(st.stall_ticks) * Lockstep.FRAME_MS),
			"longest_ms": roundi(int(st.longest) * Lockstep.FRAME_MS), "sleeps": st.sleeps,
			"sleep_ms": roundi(int(st.sleep_ticks) * Lockstep.FRAME_MS)}))
	lines.append(tr("hud.net.hud.packets").format({"received": net.rx_seq.unique,
			"loss": "%.1f" % (net.packet_loss() * 100.0), "duplicates": net.rx_seq.duplicate,
			"rejected": net.packets_rejected}))
	if net.last_checked_frame >= 0:
		lines.append(tr("hud.net.hud.hash").format({"hash": String.num_uint64(net.last_checked_hash, 16),
				"frame": net.last_checked_frame}))
	else:
		lines.append(tr("hud.net.hud.hash_none"))
	lines.append(tr("hud.net.hud.hint"))
	net_label.text = "\n".join(lines)


## Герої, за якими стежить камера: активні гравці (якщо ніхто не приєднався — обидва).
func _tracked_players() -> Array[Sim.Player]:
	var tracked: Array[Sim.Player] = []
	for p in sim.players:
		if _slot_active(p.id):
			tracked.append(p)
	if tracked.is_empty():
		tracked.assign(sim.players)
	return tracked


## Прямокутник героя в пікселях світу (інтерпольований між кроками Sim).
func _hero_box(p: Sim.Player) -> Rect2:
	return Rect2(view.interpolated_pos(p) * PX, Vector2(p.w, p.h) * PX)


func _tracked_boxes() -> Array[Rect2]:
	var boxes: Array[Rect2] = []
	for p in _tracked_players():
		boxes.append(_hero_box(p))
	return boxes


func _build_hud() -> void:
	var hud := CanvasLayer.new()
	add_child(hud)
	edge_markers = EdgeMarkers.new()
	hud.add_child(edge_markers)
	for i in 2:
		var label := Label.new()
		label.theme_type_variation = &"HudSlotHeavy" if i == 0 else &"HudSlotLight"
		if i == 0:
			label.position = Vector2(HUD_EDGE_X, HUD_EDGE_TOP)
		else:
			label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
			label.set_anchors_preset(Control.PRESET_TOP_RIGHT)
			label.grow_horizontal = Control.GROW_DIRECTION_BEGIN
			label.offset_right = -HUD_EDGE_X
			label.offset_top = HUD_EDGE_TOP
		hud.add_child(label)
		slot_labels.append(label)

	var help := Label.new()
	help_label = help
	help.theme_type_variation = &"HudHelp"
	help.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	help.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	help.grow_horizontal = Control.GROW_DIRECTION_BOTH
	help.grow_vertical = Control.GROW_DIRECTION_BEGIN
	help.offset_bottom = -16
	hud.add_child(help)

	toast_label = Label.new()
	toast_label.theme_type_variation = &"Toast"
	toast_label.set_anchors_preset(Control.PRESET_CENTER_TOP)
	toast_label.grow_horizontal = Control.GROW_DIRECTION_BOTH
	# Фіксована ширина з перенесенням: короткий тост — по центру, як і раніше; довгий (шлях до файлу) — у кілька рядків
	toast_label.custom_minimum_size.x = TOAST_MAX_WIDTH
	toast_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	toast_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	toast_label.offset_top = 80
	toast_label.modulate.a = 0.0
	hud.add_child(toast_label)

	restart_indicator = HoldIndicator.new()
	hud.add_child(restart_indicator)

	seed_label = Label.new()
	seed_label.theme_type_variation = &"HudHelp"
	seed_label.set_anchors_preset(Control.PRESET_BOTTOM_LEFT)
	seed_label.grow_vertical = Control.GROW_DIRECTION_BEGIN
	seed_label.offset_left = HUD_EDGE_X
	seed_label.offset_bottom = -SEED_LABEL_BOTTOM
	hud.add_child(seed_label)

	net_label = Label.new()
	net_label.theme_type_variation = &"HudHelp"
	net_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	net_label.set_anchors_preset(Control.PRESET_CENTER_TOP)
	net_label.grow_horizontal = Control.GROW_DIRECTION_BOTH
	net_label.offset_top = NET_LABEL_TOP
	hud.add_child(net_label)

	net_wait_label = Label.new()
	net_wait_label.theme_type_variation = &"Toast"
	net_wait_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	net_wait_label.set_anchors_preset(Control.PRESET_CENTER_TOP)
	net_wait_label.grow_horizontal = Control.GROW_DIRECTION_BOTH
	net_wait_label.offset_top = NET_WAIT_TOP
	net_wait_label.visible = false
	hud.add_child(net_wait_label)

	pause_hint = ButtonPrompt.row([])
	pause_hint.set_anchors_preset(Control.PRESET_BOTTOM_RIGHT)
	pause_hint.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	pause_hint.grow_vertical = Control.GROW_DIRECTION_BEGIN
	pause_hint.offset_right = -PAUSE_HINT_EDGE
	pause_hint.offset_bottom = -PAUSE_HINT_EDGE
	pause_hint.modulate.a = PAUSE_HINT_ALPHA
	hud.add_child(pause_hint)

	var menu_layer := CanvasLayer.new()
	menu_layer.layer = hud.layer + 1
	add_child(menu_layer)
	menu_view = RoomMenuView.new()
	menu_layer.add_child(menu_view)
	menu_view.hovered.connect(menu.pointer_hover)
	menu_view.clicked.connect(menu.pointer_click)
	settings_screen = SettingsScreen.new()
	settings_screen.input = input
	settings_screen.in_panel = true
	menu_layer.add_child(settings_screen)
	# Після меню паузи: поки екран керування видно, мишу забирає він
	controls_view = ControlsView.new()
	menu_layer.add_child(controls_view)
	controls_view.back_clicked.connect(controls.request_back)
	role_view = RoleSelectView.new()
	menu_layer.add_child(role_view)
	role_view.hovered.connect(_on_role_hovered)
	role_view.clicked.connect(_on_role_clicked)
	finale_view = FinaleView.new()
	menu_layer.add_child(finale_view)
	finale_view.clicked.connect(finale.pointer_click)
	_update_menu_texts()


## Кадр меню паузи (60 Гц, до вводу гравців). true — гра цього кадру стоїть: меню відкрите або після закриття
## ще тримають якусь його кнопку (RoomMenu.blocks_game). Меню — локальний UI; його рішення стають командами сесії:
## гра стала — PAUSE, знову йде — RESUME, вибір кімнати — SELECT_ROOM, «Перезапустити кімнату» — RESTART. GameFlow на
## паузі просто не крокує Sim. Налаштування — теж локальний UI (SettingsScreen), команд не дають.
## Онлайн меню відкрите лише в того, хто його відкрив; напарник бачить тост, може відкрити своє меню й продовжити.
## Коли гру продовжив напарник, меню закривається само (_on_commands_applied) без своєї RESUME.
func _update_menu() -> bool:
	var was_pressed := menu.pressed_item
	var action := menu.update(input.menu_buttons(), mini(flow.room_index, sequence.size() - 1), sequence.size(),
			input.menu_devices())
	if menu.pressed_item >= 0 and was_pressed < 0:
		input.rumble_menu(menu.pressed_by) # корінець квитка відірвано: «клац» у руках того, хто вибрав
	match action.type:
		"opened":
			# Фокус — кольором героя того, хто відкрив паузу (онлайн — своєї ролі)
			menu_view.set_focus_slot(RoomMenu.focus_slot(session.local_role if session != null else -1,
					menu.opened_by, input.slots))
			_update_menu_texts()
			commands.on_menu_opened()
		"restart":
			# Наявна команда сесії; меню вже закрите, тож нижче, коли воно перестане тримати гру, піде RESUME
			_request_restart()
		"select":
			_queue_command(NetProtocol.Cmd.SELECT_ROOM, int(action.room))
		"controls":
			# Локальний екран, як і налаштування; значки — пристрою, що вибрав пункт (миша — типовий вибір)
			controls.open(menu.pressed_by[0] if not menu.pressed_by.is_empty() else menu.opened_by,
					input.menu_buttons(), input.menu_devices())
			controls_view.show_controls(controls.model(input))
		"settings":
			# Локальний екран: напарнику нічого не йде, гра лишається на паузі (меню відкрите)
			settings_screen.open(menu.opened_by, RoomMenu.focus_slot(session.local_role if session != null else -1,
					menu.opened_by, input.slots))
		"main_menu":
			menu_requested.emit()
		"quit":
			quit_requested.emit()
	_sync_settings() # Start у налаштуваннях чи на екрані керування закрив паузу цілком
	if settings_screen.update():
		menu.leave_subpage() # «Назад»: знову сторінка паузи
	if controls.update(input.menu_buttons(), input.menu_devices()).type == "close":
		controls_view.hide()
		menu.leave_subpage()
	menu_view.show_menu(menu)
	var blocking := menu.blocks_game()
	# PAUSE і на відкритті меню, поки гра ще стоїть після попереднього закриття (кнопки ще тримають)
	if blocking and (not _menu_blocking or action.type == "opened"):
		_queue_command(NetProtocol.Cmd.PAUSE)
	elif not blocking and _menu_blocking:
		if commands.take_resume():
			_queue_command(NetProtocol.Cmd.RESUME)
	_menu_blocking = blocking
	return blocking


## Екрани налаштувань і керування показано рівно тоді, коли меню паузи на їхній сторінці (SETTINGS, CONTROLS).
func _sync_settings() -> void:
	if settings_screen.is_open() and menu.page != RoomMenu.Page.SETTINGS:
		settings_screen.close()
	if controls.is_open() and menu.page != RoomMenu.Page.CONTROLS:
		controls.close()
		controls_view.hide()


## Перекладені тексти меню: пункти паузи, список кімнат послідовності з блоками, кнопки-підказки «Вибрати» й
## «Назад» (кнопки підключеного геймпада або клавіші).
func _update_menu_texts() -> void:
	if menu_view == null:
		return
	var pause_items: Array[String] = []
	for key in RoomMenu.PAUSE_KEYS:
		pause_items.append(tr(key))
	# Значки — пристрою, який відкрив паузу (клавіатура чи саме цей геймпад); меню закрите — типовий вибір
	var device := menu.opened_by if menu.is_open() else ""
	var prompts: Array[Dictionary] = [
		ButtonPrompt.for_action(input, JOY_BUTTON_A, InputManager.MENU_CONFIRM_KEY_LABEL, tr("ui.prompt.select"), device),
		ButtonPrompt.for_action(input, JOY_BUTTON_B, InputManager.MENU_BACK_KEY_LABEL, tr("ui.prompt.back"), device)]
	menu_view.set_texts(tr("menu.pause.title"), tr("menu.rooms.title"), pause_items, prompts, tr("menu.pause.confirm"))
	var items: Array[String] = []
	var blocks: Array[String] = []
	for i in sequence.size():
		items.append(_room_title(i))
		blocks.append(tr(RoomSequence.BLOCK_KEYS[sequence.block(i)]))
	menu_view.set_rooms(items, blocks)


## Назва згенерованої кімнати з seed у куті екрана весь час, поки її граємо; у ручних кімнатах — порожньо.
## Видно лише розробникові (_update_hud_visibility).
func _update_seed_label() -> void:
	if seed_label == null:
		return
	seed_label.text = _room_title(flow.room_index) if _is_generated(flow.room_index) else ""


func _update_hud() -> void:
	var hint := input.join_hint()
	help_label.text = tr("hud.help")
	# Кнопка паузи пристрою гравця: Start (Menu, Options…) підключеного геймпада або Esc
	var pause_prompts: Array[Dictionary] = [ButtonPrompt.for_action(input, InputManager.PAD_MENU_BUTTONS.toggle,
			InputManager.key_label(InputManager.PAUSE_KEYS[0]), tr("hud.pause_hint"))]
	ButtonPrompt.fill_row(pause_hint, pause_prompts)
	restart_indicator.set_text(tr("hud.restart_hold"))
	for i in 2:
		var role := tr(ROLE_KEYS[i])
		if _online():
			# Онлайн: свій герой — пристрій гравця цього ПК, герой напарника — «напарник онлайн»
			if i != session.local_role:
				slot_labels[i].text = tr("hud.slot.remote").format({"role": role})
				continue
			var slot := input.local_slot()
			var mine := input.slot_name(slot) if slot >= 0 else ""
			if mine != "":
				slot_labels[i].text = tr("hud.slot.joined").format({"role": role, "device": mine})
			else:
				slot_labels[i].text = tr("hud.slot.waiting").format({"role": role, "buttons": hint})
			continue
		var device := input.slot_name(i)
		if device != "":
			slot_labels[i].text = tr("hud.slot.joined").format({"role": role, "device": device})
		else:
			slot_labels[i].text = tr("hud.slot.waiting").format({"role": role, "buttons": hint})
