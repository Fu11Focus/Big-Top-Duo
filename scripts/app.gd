extends Node
## Корінь застосунку: стани «головне меню ↔ екран "Грати онлайн" ↔ гра» (рішення — AppFlow, без вузлів). Гра — окрема
## сцена scenes/main.tscn (main.gd): на вході створюється з нуля, на виході в меню знищується цілком — із Sim,
## WorldView, HUD, камерою, атмосферою, слотами пристроїв і мережевою сесією, тож повторний вхід нічого не
## успадковує. Меню так само: тло (MenuBackdrop) і MainMenuView / OnlineMenuView / SettingsScreen живуть лише поки
## показані. Екрани налаштувань і керування з головного меню — окремі стани (AppFlow.Screen.SETTINGS, CONTROLS;
## SettingsScreen, ControlsScreen + ControlsView); у паузі ті самі екрани показує сама гра.
##
## Старт: без прапорців CLI — меню; з прапорцями розробника (NetCli: --host, --join, --room, --game…) — одразу гра;
## запуск зі Steam із «+connect_lobby <id>» без прапорців — екран «Грати онлайн», який одразу входить у це лобі.
##
## Steam гравця (SteamHub: сервіс, лобі, журнал) належить застосункові й живе між меню та грою: його крок іде
## щокадру фізики на будь-якому екрані, тож запрошення друга видно і в головному меню. Створюється, коли вперше
## показано меню (у грі з прапорців розробника свій водій SteamOnline — двох сервісів Steam одночасно не буває).
## Онлайн-гра з меню: лобі готове → гра з транспортом лобі (GameScreen.start_session); сесія скінчилась → назад на
## екран «Грати онлайн» із причиною; будь-який вихід із гри закриває лобі.

const GAME_SCENE := preload("res://scenes/main.tscn")

var flow: AppFlow
## Розібрані аргументи командного рядка (NetCli.parse); тест може задати свої до входу в дерево.
var cli: Dictionary
## Лобі з «+connect_lobby <id>» (0 — немає); тест може задати своє до входу в дерево.
var launch_lobby := 0
## Гра (main.gd) або null, поки показано меню.
var game: GameScreen
var menu := MainMenu.new()
## Кнопки меню з будь-якого пристрою (слоти гравців тут не потрібні: у гри свій InputManager).
var input: InputManager
## Вузли меню або null, поки йде гра.
var menu_backdrop: MenuBackdrop
var menu_layer: CanvasLayer
var menu_view: MainMenuView
## Екран «Грати онлайн»: вузол (null, поки показано не його) і логіка (живе разом зі Steam).
var online_view: OnlineMenuView
var online: OnlineMenu
## Екран налаштувань із головного меню (null, поки показано не його).
var settings_screen: SettingsScreen
## Екран керування з головного меню: логіка (одна на застосунок) і вузол (null, поки показано не його).
var controls := ControlsScreen.new()
var controls_view: ControlsView
## Steam гравця; null — меню ще не показували (гра з прапорців розробника).
var steam: SteamHub
## Підставний Steam замість плагіна й чи писати файл журналу — для тестів і знімання кадрів (до входу в дерево).
var steam_backend: Object
var steam_file_log := true
## Поточна гра — онлайн через лобі застосунку: на виході з неї лобі закриваємо.
var _game_online := false
## Чому скінчилась онлайн-гра (уже перекладений текст від гри): покажемо на екрані «Грати онлайн».
var _online_notice := ""
## Застосунок закривається (вікно закрили чи «Вийти»): кінець сесії при цьому — не привід міняти екран.
var _quitting := false
## Пункт головного меню, з якого пішли на екран налаштувань чи керування (MainMenu.Item; −1 — ні): повернувшись,
## головне меню відкриється з курсором на ньому.
var _return_item := -1
## Пристрій, що вибрав «Керування» в головному меню: на екрані керування — його значки кнопок.
var _controls_device := ""


func _ready() -> void:
	if cli.is_empty():
		cli = NetCli.parse(OS.get_cmdline_user_args())
		# Проба Steam («-- --steam-probe») — повз меню: її розбирає екран гри (main.gd)
		if OS.get_cmdline_user_args().has(GameScreen.STEAM_PROBE_ARG):
			cli.direct = true
		# Запуск зі Steam із «+connect_lobby <id>»: гравець прийняв запрошення, коли гра була вимкнена. Разом із
		# прапорцями розробника його, як і раніше, розбирає водій SteamOnline у грі
		if not bool(cli.direct):
			launch_lobby = SteamService.launch_lobby_id(OS.get_cmdline_args() + OS.get_cmdline_user_args())
	flow = AppFlow.new(cli, launch_lobby)
	input = InputManager.new()
	input.device_filter = cli.device
	add_child(input)
	Settings.language_changed.connect(_update_menu_texts)
	Input.joy_connection_changed.connect(_on_joy_connection_changed)
	_show_screen()


func _physics_process(_delta: float) -> void:
	var now := Time.get_ticks_usec()
	if steam != null:
		steam.update(now) # колбеки Steam і лобі — на будь-якому екрані, і під час гри теж
	var change := AppFlow.Change.NONE
	match flow.screen:
		AppFlow.Screen.MENU:
			if menu_view == null:
				return
			if steam.retry(now):
				_update_menu_texts() # Steam запустили вже після гри: «Грати онлайн» оживає
			var was_chosen := menu.chosen
			var action := menu.update(input.menu_buttons(), input.menu_devices())
			if menu.chosen >= 0 and was_chosen < 0:
				input.rumble_menu(menu.chosen_by) # корінець квитка відірвано: «клац» у руках того, хто вибрав
			menu_view.show_menu(menu)
			if action.type == "controls":
				_controls_device = menu.chosen_by[0] if not menu.chosen_by.is_empty() else ""
			change = flow.on_menu_action(action.type)
			if change == AppFlow.Change.NONE and steam.available() and online.wants_attention(now):
				# Друг запрошує або вхід у лобі вже почався: показуємо екран «Грати онлайн» із готовим запитом
				change = flow.on_steam_attention(steam.lobby.state != SteamLobby.State.IDLE)
		AppFlow.Screen.ONLINE:
			if online_view == null:
				return
			steam.retry(now) # сюди без Steam потрапляють лише з «+connect_lobby»: «Спробувати ще раз» має шанс
			var was_pressed := online.pressed_item
			var action := online.update(input.menu_buttons(), input.menu_devices(), now)
			if online.pressed_item >= 0 and was_pressed < 0:
				input.rumble_menu(online.pressed_by)
			online_view.set_model(_online_model())
			online_view.show_menu(online)
			if action.type == "back":
				online.close()
			change = flow.on_online_action(action.type)
		AppFlow.Screen.SETTINGS:
			if settings_screen == null:
				return
			steam.retry(now)
			if settings_screen.update():
				change = flow.on_settings_action("back")
			elif steam.available() and online.wants_attention(now):
				# Друг запрошує, поки гравець у налаштуваннях: як і з головного меню — на екран «Грати онлайн»
				change = flow.on_steam_attention(steam.lobby.state != SteamLobby.State.IDLE)
		AppFlow.Screen.CONTROLS:
			if controls_view == null:
				return
			steam.retry(now)
			var closed: Dictionary = controls.update(input.menu_buttons(), input.menu_devices())
			if closed.type == "close":
				controls_view.hide()
				change = flow.on_controls_action("close")
			elif steam.available() and online.wants_attention(now):
				change = flow.on_steam_attention(steam.lobby.state != SteamLobby.State.IDLE)
		AppFlow.Screen.GAME:
			# Локальна гра з меню, а гравець прийняв запрошення в клієнті Steam: лобі вже входить — ведемо на екран онлайну
			if steam != null and not _game_online and steam.lobby.state != SteamLobby.State.IDLE:
				change = flow.on_steam_attention(true)
	# Перебудову вузлів відкладаємо до кінця тіку, як і на виході з гри: камера, створена посеред тіку фізики
	# замість щойно знищеної, не стає поточною (tests/test_app.gd)
	if change != AppFlow.Change.NONE:
		_apply.call_deferred(change)


func _unhandled_key_input(event: InputEvent) -> void:
	if not event.is_pressed() or event.is_echo():
		return
	var key := (event as InputEventKey).physical_keycode
	# F2 — мова, лише для розробника (DevMode), діє і в меню, і в грі; гравець міняє мову в налаштуваннях
	if key == KEY_F2 and DevMode.enabled():
		Settings.cycle_language()
	elif key == KEY_ESCAPE and flow.screen == AppFlow.Screen.ONLINE and online_view != null:
		online.request_back() # Esc на екрані «Грати онлайн» — «Назад», як B і Backspace
	elif key == KEY_ESCAPE and flow.screen == AppFlow.Screen.SETTINGS and settings_screen != null:
		settings_screen.request_back() # і на екрані налаштувань
	elif key == KEY_ESCAPE and flow.screen == AppFlow.Screen.CONTROLS and controls_view != null:
		controls.request_back() # і на екрані керування


## Закриття вікна: онлайн-сесія прощається з напарником (BYE) раніше, ніж завершиться робота зі Steam.
func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST:
		_quitting = true
		if game != null and game.session != null:
			game.session.close()
		_shutdown_steam()


func _exit_tree() -> void:
	_shutdown_steam() # гра (дочірній вузол) уже вийшла з дерева й попрощалася


## Гра просить вийти (меню паузи): у головне меню чи із застосунку. Відкладено: гра ще в середині свого тіку.
func _on_game_menu_requested() -> void:
	_apply.call_deferred(flow.on_game_action("main_menu"))


func _on_game_quit_requested() -> void:
	_apply.call_deferred(flow.on_game_action("quit"))


## Онлайн-сесія гри з меню скінчилась (напарник вийшов, зв'язок утрачено, відмова, розсинхрон): лобі закриваємо
## одразу, гравця повертаємо на екран «Грати онлайн» із причиною.
## Коли застосунок закривається або сесію закрив сам гравець (LOCAL_QUIT), переходу немає. Причину запам'ятовуємо,
## лише якщо перехід на екран онлайну справді відбудеться (гравець міг у цьому ж тіку вийти в головне меню).
func _on_game_online_ended(text: String, reason: int) -> void:
	if _quitting or reason == NetSession.End.LOCAL_QUIT:
		return
	if steam != null:
		steam.game_ended(reason)
	var change := flow.on_game_action("online_ended")
	if change == AppFlow.Change.SCREEN:
		_online_notice = text
	_apply.call_deferred(change)


func _apply(change: AppFlow.Change) -> void:
	if _quitting:
		return
	match change:
		AppFlow.Change.SCREEN:
			_show_screen()
		AppFlow.Change.QUIT:
			_quitting = true
			_free_game() # онлайн: гра на виході прощається з напарником (BYE), перш ніж процес завершиться
			_shutdown_steam()
			get_tree().quit()


## Привести вузли у відповідність до flow.screen: зайве знищити, потрібне створити.
func _show_screen() -> void:
	_free_game()
	_free_menu()
	if flow.screen == AppFlow.Screen.GAME:
		game = GAME_SCENE.instantiate() as GameScreen
		game.net_cli = flow.game_cli()
		game.menu_requested.connect(_on_game_menu_requested)
		game.quit_requested.connect(_on_game_quit_requested)
		_game_online = flow.online_game and steam != null
		if _game_online:
			game.report_net_end = true
			game.online_ended.connect(_on_game_online_ended)
		add_child(game)
		if _game_online:
			# Лобі готове: сесія поверх його транспорту, далі — екран вибору ролей самої гри
			steam.game_started()
			game.start_session(steam.lobby.transport, steam.lobby.is_host)
		return
	_ensure_steam()
	menu_backdrop = MenuBackdrop.new()
	add_child(menu_backdrop)
	menu_layer = CanvasLayer.new()
	add_child(menu_layer)
	if flow.screen == AppFlow.Screen.ONLINE:
		online_view = OnlineMenuView.new()
		menu_layer.add_child(online_view)
		online_view.hovered.connect(online.pointer_hover)
		online_view.clicked.connect(online.pointer_click)
		online_view.back_clicked.connect(online.pointer_back)
		online.open(input.menu_buttons(), input.menu_devices(), _online_notice)
		_online_notice = ""
		if launch_lobby != 0:
			online.join(launch_lobby, Time.get_ticks_usec())
			launch_lobby = 0 # лише раз: повернувшись на цей екран, у те саме лобі самі вже не входимо
		online_view.set_model(_online_model())
		online_view.show_menu(online)
		_return_item = -1
	elif flow.screen == AppFlow.Screen.SETTINGS:
		_online_notice = ""
		settings_screen = SettingsScreen.new()
		settings_screen.input = input
		menu_layer.add_child(settings_screen)
		settings_screen.open()
		_return_item = MainMenu.Item.SETTINGS
	elif flow.screen == AppFlow.Screen.CONTROLS:
		_online_notice = ""
		controls_view = ControlsView.new()
		menu_layer.add_child(controls_view)
		controls_view.back_clicked.connect(controls.request_back)
		controls.open(_controls_device, input.menu_buttons(), input.menu_devices())
		controls_view.show_controls(controls.model(input))
		_return_item = MainMenu.Item.CONTROLS
	else:
		_online_notice = "" # причина кінця гри — лише для екрана «Грати онлайн» одразу після неї
		menu_view = MainMenuView.new()
		menu_layer.add_child(menu_view)
		menu_view.hovered.connect(menu.pointer_hover)
		menu_view.clicked.connect(menu.pointer_click)
		menu.open(input.menu_buttons(), input.menu_devices())
		if _return_item >= 0:
			menu.focus_item(_return_item) # повернулись із налаштувань чи керування: курсор там, звідки пішли
		_return_item = -1
		_update_menu_texts()
		menu_view.show_menu(menu)


## Steam гравця: створюється з першим показом меню й живе до виходу із застосунку.
func _ensure_steam() -> void:
	if steam != null:
		return
	steam = SteamHub.new(steam_backend, steam_file_log)
	steam.launch_lobby = launch_lobby
	online = OnlineMenu.new(steam.lobby)
	online.log_sink = steam.log_line
	steam.start(Time.get_ticks_usec())


func _shutdown_steam() -> void:
	if steam != null:
		steam.shutdown()


func _free_game() -> void:
	if game != null:
		game.free() # онлайн: сесія на виході прощається з напарником (BYE QUIT)
		game = null
		if _game_online:
			steam.game_ended() # вийшли з онлайн-гри самі: лобі покидаємо (після кінця сесії воно вже закрите)
		_game_online = false


func _free_menu() -> void:
	if menu_backdrop != null:
		menu_backdrop.free()
		menu_backdrop = null
	if menu_layer != null:
		menu_layer.free()
		menu_layer = null
		menu_view = null
		online_view = null
		settings_screen = null
		controls_view = null
		controls.close()


func _on_joy_connection_changed(_device: int, _connected: bool) -> void:
	_update_menu_texts()
	if controls_view != null and controls.is_open():
		controls_view.show_controls(controls.model(input)) # значки — геймпада, який щойно з'явився чи зник


## Перекладені тексти головного меню: назва гри, пункти-квитки з номерами, кнопка-підказка «Вибрати» (кнопка
## підключеного геймпада або клавіша), версія (якщо задана в project.godot, application/config/version).
## «Назад» на головній сторінці нічого не робить, тож підказки про неї немає. «Грати онлайн» без Steam — недоступний
## пункт із поясненням. Екран «Грати онлайн» тут не оновлюється: його модель збирається щокадру (_online_model).
func _update_menu_texts() -> void:
	if menu_view == null:
		return
	menu.set_disabled(MainMenu.Item.PLAY_ONLINE, steam.unavailable_key())
	var items: Array[Dictionary] = []
	for i in menu.items.size():
		var reason := menu.reason_key(i)
		items.append({"number": menu.number(i), "text": tr(menu.item_key(i)),
				"reason": tr(reason) if reason != "" else "", "disabled": not menu.is_enabled(i)})
	var prompts: Array[Dictionary] = [
		ButtonPrompt.for_action(input, JOY_BUTTON_A, InputManager.MENU_CONFIRM_KEY_LABEL, tr("ui.prompt.select"))]
	var version := str(ProjectSettings.get_setting("application/config/version", ""))
	menu_view.set_texts(tr("game.title"), items, prompts,
			tr("menu.main.version").format({"version": version}) if version != "" else "")


## Що показати на екрані «Грати онлайн» зараз (перекладені тексти для OnlineMenuView.set_model): заголовок сторінки,
## рядок стану (або причина кінця минулої гри на корені), пункти (на сторінці друзів — ніки з позначками), підказки.
func _online_model() -> Dictionary:
	var state := online.status()
	var status := tr(state.key).format({"name": state.name}) if state.key != "" else ""
	# Причина кінця минулої гри — на корені; запрошення друга поверх неї її не ховає
	if online.notice != "" and (online.page == OnlineMenu.Page.ROOT or online.page == OnlineMenu.Page.INVITED):
		status = online.notice if status == "" else "%s\n%s" % [online.notice, status]
	var items: Array[Dictionary] = []
	var list := online.items()
	for i in list.size():
		if list[i] == OnlineMenu.Item.FRIEND:
			var note := online.friend_note_key(i)
			items.append({"number": i + 1, "text": String(online.friends[i].name), "reason": tr(note) if note != "" else ""})
		else:
			items.append({"number": i + 1, "text": tr(OnlineMenu.ITEM_KEYS[list[i]]), "reason": ""})
	var prompts: Array[Dictionary] = []
	if not list.is_empty():
		prompts.append(ButtonPrompt.for_action(input, JOY_BUTTON_A, InputManager.MENU_CONFIRM_KEY_LABEL,
				tr("ui.prompt.select")).merged({"action": "confirm"}))
	prompts.append(ButtonPrompt.for_action(input, JOY_BUTTON_B, InputManager.MENU_BACK_KEY_LABEL,
			tr("ui.prompt.back")).merged({"action": "back"}))
	return {"page": online.page, "title": tr(online.title_key()), "logo": tr("game.title"), "status": status, "items": items,
			"compact": online.page == OnlineMenu.Page.FRIENDS, "prompts": prompts}
