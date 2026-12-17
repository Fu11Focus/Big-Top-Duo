extends SceneTree
## Екран керування наскрізно, на справжніх вузлах (scenes/app.tscn, app.gd, main.gd), клавішами й мишею через Input,
## у режимі гравця (DevMode): головне меню з п'ятьма пунктами → «Керування» → назад (Esc, Backspace, клік по
## підказці) з курсором на «Керування»; гра → постійна підказка «Пауза й керування» → пауза (підказка схована, сім
## пунктів) → «Керування» поверх паузи (гра стоїть, команд немає) → назад (Esc, Backspace) → Start закриває все.
## Esc у грі — пауза (як P), у відкритій паузі — «Назад»; слотів героїв Esc не скидає. Геймпади — підставний
## порожній перелік (InputManager.pads_override): підказки не залежать від того, що підключено до ПК. GameScreen названо лише динамічно: скрипт тесту компілюється раніше за
## автозавантаження Settings. Steam підставний і «не запущений».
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
var _sim_tick := 0


func _initialize() -> void:
	Engine.max_fps = 60 # headless без обмеження проскакує кадри швидше за тіки фізики
	settings = root.get_node("Settings")
	DevMode.set_override(DevMode.Override.PLAYER)
	InputManager.pads_override = []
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
	DevMode.set_override(DevMode.Override.NONE)
	InputManager.pads_override = null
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


func _mouse(target: Rect2) -> void:
	var at := root.get_final_transform() * target.get_center()
	var e := InputEventMouseButton.new()
	e.button_index = MOUSE_BUTTON_LEFT
	e.pressed = true
	e.position = at
	e.global_position = at
	Input.parse_input_event(e)


func _script() -> void:
	# --- Головне меню → керування ---
	_step(func() -> void:
		var order: Array[int] = [MainMenu.Item.PLAY_LOCAL, MainMenu.Item.PLAY_ONLINE, MainMenu.Item.CONTROLS,
				MainMenu.Item.SETTINGS, MainMenu.Item.QUIT]
		_check(app.flow.screen == AppFlow.Screen.MENU and app.menu.items == order and app.controls_view == null,
				"старт: головне меню з п'ятьма пунктами (разом, онлайн, керування, налаштування, вийти)")
		var screen := root.get_visible_rect()
		var inside := true
		for i in order.size():
			inside = inside and screen.encloses(app.menu_view.ticket(i).get_global_rect())
		_check(inside, "усі п'ять квитків на екрані")
		_menu_nodes = _count(app)
		_locale = settings.language
		settings.set_language("uk"))
	_tap(KEY_DOWN)
	_step(func() -> void:
		_check(app.menu.items[app.menu.cursor] == MainMenu.Item.CONTROLS, "вниз — на «Керування» (вимкнений «Грати онлайн» курсор оминає)"))
	_tap(KEY_ENTER)
	_step(func() -> void:
		_check_controls_screen("Enter на «Керування»")
		var v: ControlsView = app.controls_view
		_check(app.controls.device == InputManager.MENU_KEYBOARD and v.header_texts().size() == 2,
				"відкрито з клавіатури — показано клавіші обох половин клавіатури")
		_check(v.title_text() == "Керування" and v.row_count() == 8,
				"заголовок і вісім рядків дій (виходу зі слота на клавіатурі немає)")
		var pause := -1
		var leave := -1
		for i in v.row_count():
			if v.row_text(i) == app.tr("menu.controls.pause"):
				pause = i
			if v.row_text(i) == app.tr("menu.controls.leave"):
				leave = i
		_check(pause >= 0 and v.row_glyphs(pause).size() == 2 and v.row_glyphs(pause)[0].glyph_text() == "Esc"
				and v.row_glyphs(pause)[1].glyph_text() == "P" and leave < 0,
				"рядок «Пауза» показує обидві клавіші, Esc і P; рядка про звільнення героїв немає"))
	_tap(KEY_ENTER)
	_step(func() -> void:
		_check(app.flow.screen == AppFlow.Screen.CONTROLS and app.controls.is_open(), "Enter на екрані керування нічого не робить"))
	_tap(KEY_ESCAPE)
	_step(func() -> void:
		_check_main_menu("Esc на екрані керування")
		_check(_count(app) == _menu_nodes, "меню після керування — стільки ж вузлів, як на старті (%d і %d)" % [_count(app), _menu_nodes]))
	_tap(KEY_ENTER)
	_step(func() -> void:
		_check_controls_screen("вдруге"))
	_tap(KEY_BACKSPACE)
	_step(func() -> void:
		_check_main_menu("Backspace на екрані керування"))
	_tap(KEY_ENTER)
	_step(func() -> void:
		_check_controls_screen("втретє")
		_mouse(app.controls_view.back_prompt_rect()))
	_step(func() -> void:
		_check_main_menu("клік по підказці «Назад»"))
	# --- Гра: підказка паузи; пауза → керування ---
	_tap(KEY_UP)
	_tap(KEY_ENTER)
	_step(func() -> void:
		var g: Node = app.game
		_check(app.flow.screen == AppFlow.Screen.GAME and g != null and app.controls_view == null and not app.controls.is_open(),
				"«Грати разом»: гра; екран керування головного меню знищено")
		_check(g.controls_view != null and not g.controls_view.visible and not g.controls.is_open(), "у грі свій екран керування, поки схований")
		var hints: Array = g.pause_hint.find_children("*", "ButtonPrompt", true, false)
		_check(g.pause_hint.visible and g.pause_hint.is_visible_in_tree() and hints.size() == 1
				and (hints[0] as ButtonPrompt).glyph_text() == "Esc" and root.get_visible_rect().encloses(g.pause_hint.get_global_rect()),
				"гравець бачить підказку паузи: клавіша Esc (геймпада немає), у межах екрана")
		_check(not g.help_label.visible and not g.seed_label.visible, "службового рядка розробника гравець не бачить")
		_check(not g.pause_hint.get_global_rect().intersects(g.slot_labels[0].get_global_rect())
				and not g.pause_hint.get_global_rect().intersects(g.slot_labels[1].get_global_rect())
				and not g.pause_hint.get_global_rect().intersects(g.toast_label.get_global_rect()),
				"підказка не перекриває підписи слотів і тости")
		g.input.slots[0] = "kb1") # гравець приєднався: Esc його зі слота не скидає
	# Esc у грі — пауза; у паузі — «Назад» (зі списку кімнат на сторінку паузи, зі сторінки паузи — у гру)
	_tap(KEY_ESCAPE)
	_step(func() -> void:
		var g: Node = app.game
		_check(g.menu.is_open() and g.menu.page == RoomMenu.Page.PAUSE and g.flow.paused
				and g.menu.opened_by == InputManager.MENU_KEYBOARD and g.input.slots[0] == "kb1",
				"Esc у грі відкриває паузу (як P), героя зі слота не скидає"))
	_tap(KEY_DOWN, RoomMenu.PauseItem.ROOMS)
	_tap(KEY_ENTER)
	_tap(KEY_ESCAPE)
	_step(func() -> void:
		var g: Node = app.game
		_check(g.menu.page == RoomMenu.Page.PAUSE and g.menu.pause_cursor == RoomMenu.PauseItem.ROOMS and g.flow.paused,
				"Esc у списку кімнат — назад на сторінку паузи"))
	_tap(KEY_ESCAPE)
	_step(func() -> void:
		var g: Node = app.game
		_check(not g.menu.is_open() and not g.flow.paused and g.input.slots[0] == "kb1" and app.flow.screen == AppFlow.Screen.GAME,
				"Esc на сторінці паузи — продовжити гру; герой досі у слоті"))
	_tap(KEY_P)
	_step(func() -> void:
		var g: Node = app.game
		_check(g.menu.is_open() and g.flow.paused and g.menu_view.visible and not g.pause_hint.visible,
				"P — пауза; підказка паузи схована під меню разом з іншими написами HUD")
		_check(RoomMenu.PAUSE_KEYS.size() == 7 and _all_on_screen(), "усі сім пунктів паузи на екрані")
		_sim_tick = g.flow.sim.tick)
	_tap(KEY_DOWN, RoomMenu.PauseItem.CONTROLS)
	_tap(KEY_ENTER)
	_step(func() -> void:
		var g: Node = app.game
		_check(g.menu.page == RoomMenu.Page.CONTROLS and g.controls.is_open() and g.controls_view.visible and not g.menu_view.visible
				and g.controls_view.row_count() == 8, "Enter на «Керування»: екран керування замість вікна паузи")
		_check(g.flow.paused and g.menu.blocks_game() and g.flow.sim.tick == _sim_tick and g.frames.pending_count() == 0
				and app.flow.screen == AppFlow.Screen.GAME, "гра лишається на паузі, команд сесії немає")
		_check(g.controls_view.get_index() > g.menu_view.get_index(), "екран керування стоїть у дереві після меню паузи (миша — йому)"))
	_tap(KEY_DOWN)
	_tap(KEY_ENTER)
	_step(func() -> void:
		var g: Node = app.game
		_check(g.menu.page == RoomMenu.Page.CONTROLS and g.menu.pause_cursor == RoomMenu.PauseItem.CONTROLS and g.controls.is_open(),
				"навігація й Enter меню під екраном керування не чіпають"))
	_tap(KEY_ESCAPE)
	_step(func() -> void:
		var g: Node = app.game
		_check(not g.controls.is_open() and not g.controls_view.visible and g.menu.page == RoomMenu.Page.PAUSE
				and g.menu.pause_cursor == RoomMenu.PauseItem.CONTROLS and g.menu_view.visible and g.flow.paused,
				"Esc — назад на паузу: курсор на «Керування», гра на паузі"))
	_tap(KEY_ENTER)
	_tap(KEY_BACKSPACE)
	_step(func() -> void:
		var g: Node = app.game
		_check(not g.controls.is_open() and not g.controls_view.visible and g.menu.page == RoomMenu.Page.PAUSE and g.menu_view.visible,
				"туди й назад Backspace — так само"))
	_tap(KEY_ENTER)
	_step(func() -> void:
		_check(app.game.controls.is_open() and app.game.controls_view.visible, "знову на екрані керування"))
	_tap(KEY_P)
	_step(func() -> void:
		var g: Node = app.game
		_check(not g.menu.is_open() and not g.controls.is_open() and not g.controls_view.visible and not g.menu_view.visible,
				"P на екрані керування закриває паузу цілком")
		_check(not g.flow.paused and g.flow.sim.tick > _sim_tick and g.pause_hint.visible, "гра знову йде, підказка паузи знову на екрані")
		_check(g.input.slots[0] == "kb1", "Esc як «Назад» героя зі слота не скинув"))


func _check_controls_screen(when: String) -> void:
	_check(app.flow.screen == AppFlow.Screen.CONTROLS and app.controls_view != null and app.controls.is_open()
			and app.controls_view.visible and app.menu_view == null and app.game == null and app.menu_backdrop != null,
			"%s: екран керування поверх арени, головного меню й гри немає" % when)
	_check_single(when)


func _check_main_menu(when: String) -> void:
	_check(app.flow.screen == AppFlow.Screen.MENU and app.menu_view != null and app.controls_view == null
			and not app.controls.is_open() and app.game == null, "%s: знову головне меню" % when)
	_check(app.menu.items[app.menu.cursor] == MainMenu.Item.CONTROLS and app.menu.chosen == -1
			and app.menu_view.ticket(app.menu.cursor).is_focused(), "%s: курсор на «Керування», нічого не вибрано" % when)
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
