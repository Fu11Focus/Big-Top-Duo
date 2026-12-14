extends Node
## Корінь застосунку: стани «головне меню ↔ гра» (рішення — AppFlow, без вузлів). Гра — окрема сцена scenes/main.tscn
## (main.gd): на вході створюється з нуля, на виході в меню знищується цілком — із Sim, WorldView, HUD, камерою,
## атмосферою, слотами пристроїв і мережевою сесією, тож повторний вхід нічого не успадковує. Меню так само:
## тло (MenuBackdrop) і MainMenuView живуть лише поки показані.
##
## Старт: без прапорців CLI — меню; з прапорцями розробника (NetCli: --host, --join, --room, --game…) — одразу гра.

const GAME_SCENE := preload("res://scenes/main.tscn")

var flow: AppFlow
## Розібрані аргументи командного рядка (NetCli.parse); тест може задати свої до входу в дерево.
var cli: Dictionary
## Гра (main.gd) або null, поки показано меню.
var game: GameScreen
var menu := MainMenu.new()
## Кнопки меню з будь-якого пристрою (слоти гравців тут не потрібні: у гри свій InputManager).
var input: InputManager
## Вузли меню або null, поки йде гра.
var menu_backdrop: MenuBackdrop
var menu_layer: CanvasLayer
var menu_view: MainMenuView


func _ready() -> void:
	if cli.is_empty():
		cli = NetCli.parse(OS.get_cmdline_user_args())
		# Проба Steam («-- --steam-probe») і запуск зі Steam із «+connect_lobby <id>» — теж повз меню: їх розбирає
		# екран гри (main.gd), а до появи екрана «Грати онлайн» (P8 крок 4) меню про них не знає.
		if OS.get_cmdline_user_args().has(GameScreen.STEAM_PROBE_ARG) \
				or OS.get_cmdline_args().has(SteamService.CONNECT_LOBBY_ARG):
			cli.direct = true
	flow = AppFlow.new(cli)
	input = InputManager.new()
	input.device_filter = cli.device
	add_child(input)
	Settings.language_changed.connect(_update_menu_texts)
	Input.joy_connection_changed.connect(_on_joy_connection_changed)
	_show_screen()


func _physics_process(_delta: float) -> void:
	if flow.screen != AppFlow.Screen.MENU or menu_view == null:
		return
	var was_chosen := menu.chosen
	var action := menu.update(input.menu_buttons(), input.menu_devices())
	if menu.chosen >= 0 and was_chosen < 0:
		input.rumble_menu(menu.chosen_by) # корінець квитка відірвано: «клац» у руках того, хто вибрав
	menu_view.show_menu(menu)
	# Перебудову вузлів відкладаємо до кінця тіку, як і на виході з гри: камера, створена посеред тіку фізики
	# замість щойно знищеної, не стає поточною (tests/test_app.gd)
	var change := flow.on_menu_action(action.type)
	if change != AppFlow.Change.NONE:
		_apply.call_deferred(change)


func _unhandled_key_input(event: InputEvent) -> void:
	# Тимчасово: перемикання мови, доки немає меню налаштувань (етап 8); діє і в меню, і в грі
	if event.is_pressed() and not event.is_echo() and (event as InputEventKey).physical_keycode == KEY_F2:
		Settings.cycle_language()


## Гра просить вийти (меню паузи): у головне меню чи із застосунку. Відкладено: гра ще в середині свого тіку.
func _on_game_menu_requested() -> void:
	_apply.call_deferred(flow.on_game_action("main_menu"))


func _on_game_quit_requested() -> void:
	_apply.call_deferred(flow.on_game_action("quit"))


func _apply(change: AppFlow.Change) -> void:
	match change:
		AppFlow.Change.SCREEN:
			_show_screen()
		AppFlow.Change.QUIT:
			_free_game() # онлайн: гра на виході прощається з напарником (BYE), перш ніж процес завершиться
			get_tree().quit()


## Привести вузли у відповідність до flow.screen: зайве знищити, потрібне створити.
func _show_screen() -> void:
	if flow.screen == AppFlow.Screen.GAME:
		_free_menu()
		_free_game()
		game = GAME_SCENE.instantiate() as GameScreen
		game.net_cli = flow.game_cli()
		game.menu_requested.connect(_on_game_menu_requested)
		game.quit_requested.connect(_on_game_quit_requested)
		add_child(game)
	else:
		_free_game()
		_free_menu()
		menu_backdrop = MenuBackdrop.new()
		add_child(menu_backdrop)
		menu_layer = CanvasLayer.new()
		add_child(menu_layer)
		menu_view = MainMenuView.new()
		menu_layer.add_child(menu_view)
		menu_view.hovered.connect(menu.pointer_hover)
		menu_view.clicked.connect(menu.pointer_click)
		menu.open(input.menu_buttons(), input.menu_devices())
		_update_menu_texts()
		menu_view.show_menu(menu)


func _free_game() -> void:
	if game != null:
		game.free()
		game = null


func _free_menu() -> void:
	if menu_backdrop != null:
		menu_backdrop.free()
		menu_backdrop = null
	if menu_layer != null:
		menu_layer.free()
		menu_layer = null
		menu_view = null


func _on_joy_connection_changed(_device: int, _connected: bool) -> void:
	_update_menu_texts()


## Перекладені тексти головного меню: назва гри, пункти-квитки з номерами, кнопка-підказка «Вибрати» (кнопка
## підключеного геймпада або клавіша), версія (якщо задана в project.godot, application/config/version).
## «Назад» на головній сторінці нічого не робить, тож підказки про неї немає.
func _update_menu_texts() -> void:
	if menu_view == null:
		return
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
