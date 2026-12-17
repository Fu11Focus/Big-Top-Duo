extends SceneTree
## Налаштування й пауза наскрізно, на справжніх вузлах (scenes/app.tscn, app.gd, main.gd), клавішами через Input:
## головне меню → «Налаштування» → зміна кожного пункту (діє одразу, екран перемальовується, мова — теж) → назад
## (Esc і Backspace) з курсором на «Налаштування»; гра → пауза → «Налаштування» (той самий екран поверх гри, гра на
## паузі) → назад на паузу (Esc) → Start закриває все; пауза → «Перезапустити кімнату» (кімната заново, пауза знята).
## Налаштування тут — автозавантаження Settings у режимі тесту: файл гравця не читається й не пишеться
## (tests/test_settings.gd). GameScreen і SettingsScreen названо лише динамічно: скрипт тесту компілюється раніше за
## автозавантаження. Steam підставний і «не запущений»: «Грати онлайн» вимкнено, курсор його оминає.
## Запуск: tools/test.sh

const FakeSteam := preload("res://tests/fake_steam.gd")

## Скільки тіків фізики (60 Гц) чекати перед кроком сценарію: меню читає кнопки в тіках, тож натискання й
## відпускання клавіші мають побачити хоча б по одному тіку (KEY_TICKS); натиснутий пункт спрацьовує лише після
## відриву корінця квитка, а зміна екрана застосунку ще й відкладена до кінця тіку (SETTLE_TICKS — після Enter).
## Увесь сценарій має вміститись у запас tools/test.sh (600 кадрів).
const KEY_TICKS := 2
## Скільки тіків кімната йде перед перезапуском: помітно більше, ніж мине від перезапуску до перевірки.
const RUN_TICKS := 50
const SETTLE_TICKS := MenuInput.PRESS_FRAMES + 3

var failures := 0
var app: Node
var settings: Node
## Кроки сценарію: {action: Callable, wait: тіків перед кроком}.
var _steps: Array[Dictionary] = []
## Останньою натиснули Enter: наступна перевірка чекає довше (відрив корінця).
var _after_confirm := false
var _next_tick := 0
var _steam_world := {}
var _menu_nodes := 0
var _locale := ""
var _title_before := ""
var _sim_tick := 0
var _room := 0


func _initialize() -> void:
	Engine.max_fps = 60 # headless без обмеження проскакує кадри швидше за тіки фізики
	InputManager.pads_override = [] # підказки й меню не залежать від геймпадів, підключених до ПК, де йде прогін
	settings = root.get_node("Settings")
	app = (load("res://scenes/app.tscn") as PackedScene).instantiate()
	app.cli = NetCli.parse(PackedStringArray())
	var fake := FakeSteam.new(_steam_world, 76561198000001234, "Tester")
	fake.init_status = 2
	app.steam_backend = fake
	app.steam_file_log = false
	root.add_child(app)
	_after_confirm = true # перший крок чекає, доки застосунок покаже меню
	_script()
	_next_tick = Engine.get_physics_frames() + int(_steps[0].wait)


func _process(_delta: float) -> bool:
	if Engine.get_physics_frames() < _next_tick:
		return false
	var step: Dictionary = _steps.pop_front()
	(step.action as Callable).call()
	if _steps.is_empty():
		return _finish()
	_next_tick = Engine.get_physics_frames() + int(_steps[0].wait)
	return false


func _finish() -> bool:
	print("  frames used: %d of 600 (test.sh hang guard)" % Engine.get_process_frames())
	app.free()
	settings.set_reduced_motion(false)
	settings.set_fullscreen(false)
	settings.set_language(_locale)
	FakeSteam.dispose_world(_steam_world)
	print("OK: усі тести пройшли" if failures == 0 else "ПРОВАЛЕНО: %d" % failures)
	quit(failures)
	return true


## Крок-перевірка: після Enter — коли пункт уже спрацював, інакше — щойно меню побачило клавішу.
func _step(action: Callable) -> void:
	_steps.append({"action": action, "wait": SETTLE_TICKS if _after_confirm else KEY_TICKS})
	_after_confirm = false


## Натиснути й відпустити клавішу: два кроки сценарію (і натискання, і відпускання має побачити тік фізики).
func _tap(code: Key, times: int = 1) -> void:
	for i in times:
		_steps.append({"action": _key.bind(code, true), "wait": SETTLE_TICKS if _after_confirm else KEY_TICKS})
		_steps.append({"action": _key.bind(code, false), "wait": KEY_TICKS})
		_after_confirm = code == KEY_ENTER


func _key(code: Key, pressed: bool) -> void:
	var e := InputEventKey.new()
	e.physical_keycode = code
	e.keycode = code
	e.pressed = pressed
	Input.parse_input_event(e)


func _script() -> void:
	# --- Головне меню → налаштування ---
	_step(func() -> void:
		_check(app.flow.screen == AppFlow.Screen.MENU and app.menu_view != null and app.settings_screen == null,
				"старт: головне меню, екрана налаштувань немає")
		_check(app.menu.items.has(MainMenu.Item.SETTINGS)
				and app.menu_view.ticket(app.menu.items.find(MainMenu.Item.SETTINGS)) != null, "у меню є квиток «Налаштування»")
		_menu_nodes = _count(app)
		_locale = settings.language)
	_tap(KEY_DOWN, 2)
	_step(func() -> void:
		_check(app.menu.items[app.menu.cursor] == MainMenu.Item.SETTINGS,
				"двічі вниз — на «Налаштування» (вимкнений «Грати онлайн» курсор оминає, далі «Керування»)"))
	_tap(KEY_ENTER)
	_step(func() -> void:
		_check_settings_screen("Enter на «Налаштування»")
		var s: Node = app.settings_screen
		_check(s.view.ticket_count() == 4 and s.view.ticket(0).is_focused() and not s.in_panel,
				"чотири квитки, курсор на «Мова», розкладка головного меню")
		_check(s.view.title_text() == app.tr("menu.settings.title") and s.value_text(SettingsMenu.Item.LANGUAGE) == app.tr("lang.name")
				and s.value_text(SettingsMenu.Item.FULLSCREEN) == app.tr("menu.settings.off")
				and s.value_text(SettingsMenu.Item.BACK) == "", "заголовок і поточні значення: мова, повний екран вимкнено")
		_title_before = s.view.title_text())
	# Мова: діє одразу, відкритий екран перемальовується
	_tap(KEY_ENTER)
	_step(func() -> void:
		var s: Node = app.settings_screen
		_check(settings.language != _locale and TranslationServer.get_locale() == settings.language, "Enter на «Мова» — мову змінено одразу")
		_check(s.view.title_text() != _title_before and s.view.title_text() == app.tr("menu.settings.title")
				and s.value_text(SettingsMenu.Item.LANGUAGE) == app.tr("lang.name") and app.flow.screen == AppFlow.Screen.SETTINGS,
				"відкритий екран одразу перемальовано новою мовою («%s» → «%s»)" % [_title_before, s.view.title_text()]))
	_tap(KEY_ENTER)
	_step(func() -> void:
		_check(settings.language == _locale and app.settings_screen.view.title_text() == _title_before, "ще раз — мова повернулась"))
	# Повний екран: значення міняється й показується; вікно в автоматичному запуску не чіпаємо
	_tap(KEY_DOWN)
	_tap(KEY_ENTER)
	_step(func() -> void:
		var mode := DisplayServer.window_get_mode()
		_check(settings.fullscreen and app.settings_screen.value_text(SettingsMenu.Item.FULLSCREEN) == app.tr("menu.settings.on"),
				"Enter на «Повний екран» — увімкнено, значення на квитку оновилось")
		_check(mode != DisplayServer.WINDOW_MODE_FULLSCREEN and mode != DisplayServer.WINDOW_MODE_EXCLUSIVE_FULLSCREEN,
				"у тесті справжнє вікно не розгортається"))
	_tap(KEY_ENTER)
	_step(func() -> void:
		_check(not settings.fullscreen, "ще раз — вимкнено"))
	# Менше руху: доходить до рендера
	_tap(KEY_DOWN)
	_tap(KEY_ENTER)
	_step(func() -> void:
		_check(settings.reduced_motion and UiMotion.reduced
				and app.settings_screen.value_text(SettingsMenu.Item.REDUCED_MOTION) == app.tr("menu.settings.on"),
				"Enter на «Менше руху» — увімкнено, рендер це бачить (UiMotion)")
		_check(app.settings_screen.menu.cursor == 2 and app.settings_screen.is_open(), "перемикач екран не закриває, курсор на місці"))
	_tap(KEY_ENTER)
	_step(func() -> void:
		_check(not settings.reduced_motion and not UiMotion.reduced, "ще раз — вимкнено"))
	# Назад: Esc
	_tap(KEY_ESCAPE)
	_step(func() -> void:
		_check_main_menu("Esc у налаштуваннях")
		_check(_count(app) == _menu_nodes, "меню після налаштувань — стільки ж вузлів, як на старті (%d і %d)" % [_count(app), _menu_nodes]))
	# Ще раз туди й назад: Backspace і пункт «Назад»
	_tap(KEY_ENTER)
	_step(func() -> void:
		_check_settings_screen("вдруге"))
	_tap(KEY_BACKSPACE)
	_step(func() -> void:
		_check_main_menu("Backspace у налаштуваннях"))
	_tap(KEY_ENTER)
	_tap(KEY_UP)
	_step(func() -> void:
		_check(app.settings_screen != null and app.settings_screen.menu.items[app.settings_screen.menu.cursor] == SettingsMenu.Item.BACK,
				"вгору з «Мова» — на «Назад»"))
	_tap(KEY_ENTER)
	_step(func() -> void:
		_check_main_menu("пункт «Назад»"))
	# --- Гра → пауза → налаштування ---
	_tap(KEY_UP, 2)
	_tap(KEY_ENTER)
	_step(func() -> void:
		_check(app.flow.screen == AppFlow.Screen.GAME and app.game != null and app.settings_screen == null,
				"«Грати разом»: гра; екран налаштувань головного меню знищено")
		_check(app.game.settings_screen != null and not app.game.settings_screen.is_open() and not app.game.settings_screen.visible
				and app.game.settings_screen.in_panel, "у грі свій екран налаштувань (розкладка паузи), поки схований"))
	_tap(KEY_P)
	_step(func() -> void:
		_check(app.game.menu.is_open() and app.game.flow.paused and app.game.menu_view.visible, "P — пауза")
		_check(RoomMenu.PAUSE_KEYS.size() == 7 and _all_on_screen(), "усі сім пунктів паузи на екрані")
		_sim_tick = app.game.flow.sim.tick
		_room = app.game.flow.room_index)
	_tap(KEY_DOWN, RoomMenu.PauseItem.SETTINGS)
	_tap(KEY_ENTER)
	_step(func() -> void:
		var g: Node = app.game
		_check(g.menu.page == RoomMenu.Page.SETTINGS and g.settings_screen.is_open() and g.settings_screen.visible
				and not g.menu_view.visible, "Enter на «Налаштування»: екран налаштувань замість вікна паузи")
		_check(g.flow.paused and g.menu.blocks_game() and g.flow.sim.tick == _sim_tick and app.flow.screen == AppFlow.Screen.GAME,
				"гра лишається на паузі, стан застосунку — гра")
		_check(g.settings_screen.view.ticket_count() == 4 and g.settings_screen.view.ticket(0).is_focused(), "ті самі чотири пункти"))
	_tap(KEY_DOWN, 2)
	_tap(KEY_ENTER)
	_step(func() -> void:
		var g: Node = app.game
		_check(settings.reduced_motion and UiMotion.reduced and g.settings_screen.is_open() and g.flow.paused
				and g.flow.sim.tick == _sim_tick, "«Менше руху» з паузи: увімкнено, гра стоїть")
		_check(g.frames.pending_count() == 0, "налаштування команд сесії не дають"))
	_tap(KEY_ENTER)
	_tap(KEY_ESCAPE)
	_step(func() -> void:
		var g: Node = app.game
		_check(not settings.reduced_motion and not g.settings_screen.is_open() and not g.settings_screen.visible,
				"Esc у налаштуваннях паузи — «Назад», як у головному меню: екран закрито")
		_check(g.menu.page == RoomMenu.Page.PAUSE and g.menu.pause_cursor == RoomMenu.PauseItem.SETTINGS and g.menu_view.visible
				and g.flow.paused, "знову вікно паузи, курсор на «Налаштування», гра на паузі"))
	_tap(KEY_ENTER)
	_step(func() -> void:
		_check(app.game.settings_screen.is_open(), "знову в налаштуваннях"))
	_tap(KEY_P)
	_step(func() -> void:
		var g: Node = app.game
		_check(not g.menu.is_open() and not g.settings_screen.is_open() and not g.settings_screen.visible and not g.menu_view.visible,
				"P у налаштуваннях закриває паузу цілком")
		_check(not g.flow.paused and g.flow.sim.tick > _sim_tick, "гра знову йде")
		_sim_tick = g.flow.sim.tick)
	# --- Пауза → «Перезапустити кімнату» ---
	_steps.append({"action": func() -> void: pass, "wait": RUN_TICKS}) # кімната має встигнути «постаріти»
	_tap(KEY_P)
	_step(func() -> void:
		_check(app.game.menu.is_open() and app.game.flow.paused and app.game.flow.sim.tick > 30,
				"кімната вже йшла якийсь час (тік %d), пауза" % app.game.flow.sim.tick)
		_sim_tick = app.game.flow.sim.tick)
	_tap(KEY_DOWN, RoomMenu.PauseItem.RESTART)
	_tap(KEY_ENTER)
	_step(func() -> void:
		var g: Node = app.game
		_check(not g.menu.is_open() and not g.menu_view.visible, "Enter на «Перезапустити кімнату»: меню закрите")
		_check(not g.flow.paused and g.flow.room_index == _room and g.flow.sim.tick > 0 and g.flow.sim.tick < _sim_tick,
				"кімнату почато заново й знято з паузи (тік %d після %d)" % [g.flow.sim.tick, _sim_tick])
		_check(g.frames.pending_count() == 0 and g.commands.own_pause_in_flight == 0, "команд у черзі не лишилось")
		_check(g.toast_label.text == g.tr("hud.room_restarted") and g.toast_label.visible and g.toast_label.modulate.a > 0.5,
				"тост «кімнату перезапущено» гравець бачить: меню вже закрите")
		_check(g.pause_hint.visible and g.slot_labels[0].visible, "HUD знову на екрані"))


func _check_settings_screen(when: String) -> void:
	_check(app.flow.screen == AppFlow.Screen.SETTINGS and app.settings_screen != null and app.settings_screen.is_open()
			and app.settings_screen.visible and app.menu_view == null and app.game == null and app.menu_backdrop != null,
			"%s: екран налаштувань поверх арени, головного меню й гри немає" % when)
	_check_single(when)


func _check_main_menu(when: String) -> void:
	_check(app.flow.screen == AppFlow.Screen.MENU and app.menu_view != null and app.settings_screen == null and app.game == null,
			"%s: знову головне меню" % when)
	_check(app.menu.items[app.menu.cursor] == MainMenu.Item.SETTINGS and app.menu.chosen == -1
			and app.menu_view.ticket(app.menu.cursor).is_focused(), "%s: курсор на «Налаштування», нічого не вибрано" % when)
	_check_single(when)


## Рівно по одному: атмосфера зі сяйвом, поточна камера, WorldView.
func _check_single(when: String) -> void:
	var envs := app.find_children("*", "WorldEnvironment", true, false).size()
	var cameras := app.find_children("*", "Camera2D", true, false)
	var current := cameras.size() == 1 and (cameras[0] as Camera2D).is_current()
	var views := 0
	for n in app.find_children("*", "Node2D", true, false):
		if n is WorldView:
			views += 1
	_check(envs == 1 and current and views == 1,
			"%s: одна атмосфера, одна поточна камера, один WorldView (%d, %d, %d)" % [when, envs, cameras.size(), views])


func _all_on_screen() -> bool:
	var screen := root.get_visible_rect()
	for i in RoomMenu.PAUSE_KEYS.size():
		if not screen.encloses(app.game.menu_view.pause_ticket(i).get_global_rect()):
			return false
	return true


func _count(node: Node) -> int:
	var n := 1
	for c in node.get_children(true):
		n += _count(c)
	return n


func _check(cond: bool, what: String) -> void:
	if cond:
		print("  ✓ ", what)
	else:
		failures += 1
		print("  ✗ ", what)
