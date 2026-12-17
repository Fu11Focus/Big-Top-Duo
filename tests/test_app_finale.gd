extends SceneTree
## Фінал наскрізно, на справжніх вузлах (scenes/app.tscn, app.gd, main.gd), клавішами через Input, локальна гра:
## головне меню → «Грати разом» → коротка послідовність із трьох кімнат (tests/finale_rooms.gd через
## GameScreen.sequence_override) → пройдено не останню кімнату: фіналу немає → F3 (розробник) на останній кімнаті
## веде в пісочницю, фіналу немає → остання кімната пройдена по-справжньому: фінальний екран. Під ним: HUD схований,
## на екрані лишилась пройдена кімната (а не перша), ввід героїв у симуляцію не йде, пауза (P, Esc) не відкривається,
## натискання в перші пів секунди нічого не робить. «У головне меню» (Enter) повертає в меню, гри немає.
## GameScreen названо лише динамічно: скрипт тесту компілюється раніше за автозавантаження Settings.
## Запуск: tools/test.sh

const FakeSteam := preload("res://tests/fake_steam.gd")
const FinaleRooms := preload("res://tests/finale_rooms.gd")

## Скільки тіків фізики даємо грі між кроками (ввід і меню читаються в тіках).
const SETTLE_TICKS := 4
## Скільки тіків щонайбільше чекаємо переходу після виконаного номера (відлік GameFlow.NEXT_ROOM_FRAMES і запас).
const ROOM_TICKS := GameFlow.NEXT_ROOM_FRAMES + 40

var failures := 0
var _steam_world := {}


func _initialize() -> void:
	Engine.max_fps = 60 # headless без обмеження проскакує кадри швидше за тіки фізики
	_run.call_deferred()


func _run() -> void:
	var game_script: GDScript = load("res://scripts/main.gd")
	game_script.sequence_override = FinaleRooms.make([true, false, true] as Array[bool])
	DevMode.set_override(DevMode.Override.DEV)
	InputManager.pads_override = []
	var app: Node = (load("res://scenes/app.tscn") as PackedScene).instantiate()
	app.cli = NetCli.parse(PackedStringArray())
	var fake := FakeSteam.new(_steam_world, 76561198000001234, "Tester")
	fake.init_status = 2
	app.steam_backend = fake
	app.steam_file_log = false
	root.add_child(app)
	await _ticks(MenuInput.PRESS_FRAMES)
	await _tap(KEY_ENTER)
	await _wait(func() -> bool: return app.game != null, 40)
	var game: Node = app.game
	_check(game != null and game.sequence.size() == 3 and game.flow.room_index == 0 and not game.finale.is_open()
			and not game.finale_view.visible, "гра з короткою послідовністю: три кімнати, фіналу на старті немає")
	if game == null:
		return _finish(app)

	# Перша кімната проходиться сама: далі друга, без фіналу
	await _wait(func() -> bool: return game.flow.room_index == 1, ROOM_TICKS)
	await _ticks()
	_check(game.flow.room_index == 1 and not game.finale.is_open() and not game.finale_view.visible
			and game.view.sim == game.flow.sim, "пройдено не останню кімнату: наступна кімната, фіналу немає")

	# F3 розробника: на останню кімнату й одразу далі з неї — пісочниця, фіналу немає
	await _tap(KEY_F3)
	_check(game.flow.room_index == 2, "F3 — остання кімната послідовності")
	await _tap(KEY_F3)
	await _ticks()
	_check(game.flow.room_index == game.flow.sandbox_index() and not game.finale.is_open(),
			"F3 на останній кімнаті — пісочниця, як раніше; фіналу немає")

	# Остання кімната пройдена по-справжньому: фінал
	game.input.slots[0] = "kb1"
	game._queue_command(NetProtocol.Cmd.SELECT_ROOM, 2)
	await _ticks()
	var last_sim: Sim = game.flow.sim
	_check(game.flow.room_index == 2 and not game.finale.is_open(), "знову остання кімната, номер ще святкується")
	_key(KEY_SPACE, true) # гравець саме тисне стрибок, коли з'являється фінал
	await _wait(func() -> bool: return game.finale.is_open(), ROOM_TICKS)
	_key(KEY_SPACE, false)
	await _ticks(2)
	_check(game.finale.is_open() and game.finale_view.visible and game.finale_view.is_visible_in_tree(),
			"остання кімната пройдена: фінальний екран")
	_check(game.finale_view.title_text() == app.tr("menu.finale.title") and game.finale_view.body_text() == app.tr("menu.finale.text")
			and game.finale_view.title_text() != "menu.finale.title" and game.finale_view.ticket().is_focused(),
			"фінал: подяка, рядок тексту, квиток «У головне меню» у фокусі")
	_check(game.flow.room_index == 0 and game.view.sim == last_sim and game.sim == last_sim and game.flow.sim != last_sim,
			"симуляція формально в першій кімнаті, а на екрані лишилась пройдена остання")
	_check(not game.slot_labels[0].visible and not game.slot_labels[1].visible and not game.toast_label.visible
			and not game.pause_hint.visible and not game.help_label.visible and not game.seed_label.visible
			and not game.net_label.visible and game.restart_indicator.modulate.a == 0.0, "під фіналом HUD схований повністю")

	# Натискання в перші пів секунди (Enter) нічого не робить
	await _tap(KEY_ENTER)
	await _ticks(MenuInput.PRESS_FRAMES)
	_check(app.flow.screen == AppFlow.Screen.GAME and app.game == game and not game.finale.pressed,
			"Enter одразу після появи фіналу (захист від випадкового натискання) нічого не робить")

	# Ввід героїв заблоковано, пауза не відкривається
	var hero_x: float = game.flow.sim.players[0].x
	var tick: int = game.flow.sim.tick
	_key(KEY_D, true)
	await _tap(KEY_P)
	await _tap(KEY_ESCAPE)
	_key(KEY_D, false)
	_check(not game.menu.is_open() and not game.flow.paused and game.frames.pending_count() == 0,
			"P і Esc на фіналі паузу не відкривають, команд сесії немає")
	_check(game.flow.sim.tick > tick and is_equal_approx(game.flow.sim.players[0].x, hero_x) and game.input.slots[0] == "kb1",
			"гра під фіналом іде, але ввід героя (D) у симуляцію не потрапляє")
	await _tap(KEY_F3)
	_check(game.flow.room_index == 0 and game.finale.is_open(), "F3 на фіналі не діє")

	# «У головне меню»
	await _wait(func() -> bool: return game.finale.accepts_input(), FinaleMenu.INPUT_GUARD + 10)
	_key(KEY_ENTER, true)
	await _ticks(2)
	_check(game.finale.pressed and game.finale_view.ticket().is_torn() and app.flow.screen == AppFlow.Screen.GAME,
			"Enter після захисту: корінець квитка відривається")
	_key(KEY_ENTER, false)
	await _wait(func() -> bool: return app.flow.screen == AppFlow.Screen.MENU and app.menu_view != null, 60)
	_check(app.flow.screen == AppFlow.Screen.MENU and app.game == null and app.menu_view != null and app.menu.chosen == -1,
			"«У головне меню»: головне меню, гри немає, нічого не вибрано")
	_finish(app)


func _finish(app: Node) -> void:
	print("  frames used: %d of 600 (test.sh hang guard)" % Engine.get_process_frames())
	app.free()
	(load("res://scripts/main.gd") as GDScript).sequence_override = null
	DevMode.set_override(DevMode.Override.NONE)
	InputManager.pads_override = null
	FakeSteam.dispose_world(_steam_world)
	print("OK: усі тести пройшли" if failures == 0 else "ПРОВАЛЕНО: %d" % failures)
	quit(failures)


## Чекає умови не довше max_ticks тіків фізики.
func _wait(cond: Callable, max_ticks: int) -> void:
	for i in max_ticks:
		if cond.call():
			return
		await physics_frame


func _tap(code: Key) -> void:
	_key(code, true)
	await _ticks()
	_key(code, false)
	await _ticks()


func _key(code: Key, pressed: bool) -> void:
	var e := InputEventKey.new()
	e.physical_keycode = code
	e.keycode = code
	e.pressed = pressed
	Input.parse_input_event(e)


func _ticks(count: int = SETTLE_TICKS) -> void:
	for i in count:
		await physics_frame
	await process_frame


func _check(cond: bool, what: String) -> void:
	if cond:
		print("  ✓ ", what)
	else:
		failures += 1
		print("  ✗ ", what)
