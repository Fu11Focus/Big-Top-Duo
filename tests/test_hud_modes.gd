extends SceneTree
## Режим розробника й режим гравця (DevMode) на справжній грі (scenes/app.tscn → GameScreen):
## правило режиму (тип збірки, прапорці --dev / --player, підміна для тестів); службові написи HUD (рядок клавіш
## розробника, seed кімнати, мережевий рядок) видно лише розробникові, написи гравця (слоти, тости) — обом;
## F3 (наступна кімната) і F2 (мова) гравцеві не діють; заголовок вікна «хост / гість» — лише розробникові;
## під відкритим меню паузи й на екрані ролей написи HUD сховані, тост про напарника лишається.
## GameScreen тут названо лише динамічно: скрипт тесту компілюється раніше за автозавантаження Settings.
## Запуск: tools/test.sh

const FakeSteam := preload("res://tests/fake_steam.gd")

## Скільки тіків фізики даємо грі між кроками (ввід і меню читаються в тіках).
const SETTLE_TICKS := 8

var failures := 0
var _steam_world := {}


func _initialize() -> void:
	Engine.max_fps = 60 # headless без обмеження проскакує кадри швидше за тіки фізики
	InputManager.pads_override = [] # підказки й меню не залежать від геймпадів, підключених до ПК, де йде прогін
	_run.call_deferred()


func _run() -> void:
	_test_rule()
	_test_visibility_rule()
	await _test_game(true)
	await _test_game(false)
	DevMode.set_override(DevMode.Override.NONE)
	FakeSteam.dispose_world(_steam_world)
	print("OK: усі тести пройшли" if failures == 0 else "ПРОВАЛЕНО: %d" % failures)
	quit(failures)


func _test_rule() -> void:
	var none := PackedStringArray()
	_check(DevMode.resolve(true, none) and not DevMode.resolve(false, none),
			"без прапорців: налагоджувальна збірка — розробник, релізна — гравець")
	_check(DevMode.resolve(false, PackedStringArray(["--dev"])), "--dev вмикає режим розробника в релізній збірці")
	_check(not DevMode.resolve(true, PackedStringArray(["--game", "--player"])),
			"--player показує гру очима гравця в налагоджувальній збірці")
	_check(not DevMode.resolve(true, PackedStringArray(["--dev", "--player"])), "обидва прапорці: перемагає --player")
	_check(not NetCli.parse(PackedStringArray(["--player"])).direct and not NetCli.parse(PackedStringArray(["--dev"])).direct,
			"--player і --dev самі не ведуть повз головне меню")
	DevMode.set_override(DevMode.Override.PLAYER)
	var player := DevMode.enabled()
	DevMode.set_override(DevMode.Override.DEV)
	_check(not player and DevMode.enabled(), "підміна для тестів перемикає обидва режими")
	DevMode.set_override(DevMode.Override.NONE)
	_check(DevMode.enabled() == DevMode.resolve(OS.is_debug_build(), OS.get_cmdline_user_args()),
			"без підміни — за правилом для цього запуску")


func _test_visibility_rule() -> void:
	var game_script: GDScript = load("res://scripts/main.gd")
	var dev: Dictionary = game_script.hud_visibility(true, false, false, false)
	var player: Dictionary = game_script.hud_visibility(false, false, false, false)
	_check(dev.help and dev.seed and dev.net and dev.slots and dev.toast and dev.restart,
			"розробник у грі бачить усе")
	_check(not player.help and not player.seed and not player.net, "гравець не бачить службового")
	_check(player.slots and player.toast and player.restart, "гравець бачить слоти, тости й індикатор перезапуску")
	for is_dev: bool in [true, false]:
		var paused: Dictionary = game_script.hud_visibility(is_dev, true, false, false)
		var all_hidden := true
		for k: String in paused:
			all_hidden = all_hidden and not paused[k]
		_check(all_hidden, "під меню паузи нічого з HUD не просвічує (розробник: %s)" % is_dev)
		_check(game_script.hud_visibility(is_dev, true, false, true).toast,
				"тост про напарника видно й поверх меню паузи (розробник: %s)" % is_dev)
		var roles: Dictionary = game_script.hud_visibility(is_dev, false, true, false)
		_check(roles.toast and not roles.slots and not roles.help and not roles.seed and not roles.net,
				"на екрані ролей — лише тости (розробник: %s)" % is_dev)


## Гра в одному з режимів: видимість написів, клавіші розробника, пауза, заголовок вікна онлайн.
func _test_game(dev: bool) -> void:
	var who := "розробник" if dev else "гравець"
	DevMode.set_override(DevMode.Override.DEV if dev else DevMode.Override.PLAYER)
	var app: Node = (load("res://scenes/app.tscn") as PackedScene).instantiate()
	app.cli = NetCli.parse(PackedStringArray(["--game"]))
	var fake := FakeSteam.new(_steam_world, 76561198000001234, "Tester")
	fake.init_status = 2
	app.steam_backend = fake
	app.steam_file_log = false
	root.add_child(app)
	await _ticks()
	var game: Node = app.game
	_check(game != null, "%s: гра запущена" % who)
	if game == null:
		app.free()
		return
	_check(game.help_label.visible == dev and game.seed_label.visible == dev and game.net_label.visible == dev,
			"%s: рядок клавіш розробника, seed і мережевий рядок %s" % [who, "видно" if dev else "сховано"])
	_check(game.help_label.text != "", "%s: рядок клавіш розробника має текст (ключ hud.help)" % who)
	_check(game.slot_labels[0].visible and game.slot_labels[1].visible and game.toast_label.visible
			and game.slot_labels[0].text != "", "%s: підписи слотів і тост видно" % who)

	# F3 — наступна кімната: лише розробник
	var room: int = game.flow.room_index
	await _tap(KEY_F3)
	_check(game.flow.room_index == (room + 1 if dev else room),
			"%s: F3 %s (кімната %d → %d)" % [who, "веде в наступну кімнату" if dev else "не діє", room, game.flow.room_index])

	# F2 — мова: гравцеві не діє (у режимі розробника не тиснемо: перемикання пише файл налаштувань гравця)
	if not dev:
		var locale := TranslationServer.get_locale()
		await _tap(KEY_F2)
		_check(TranslationServer.get_locale() == locale, "%s: F2 мову не міняє" % who)

	# Пауза: під меню написи HUD сховані, тост про напарника — ні
	await _tap(KEY_P)
	_check(game.menu.is_open(), "%s: P відкриває паузу" % who)
	_check(not game.slot_labels[0].visible and not game.slot_labels[1].visible and not game.help_label.visible
			and not game.seed_label.visible and not game.net_label.visible and not game.toast_label.visible
			and game.restart_indicator.modulate.a == 0.0, "%s: під меню паузи HUD не просвічує" % who)
	game._toast("partner", 5.0, true)
	await _ticks(2)
	_check(game.toast_label.visible and game.toast_label.modulate.a > 0.0, "%s: тост про напарника видно поверх паузи" % who)
	game._toast("", 0.0)
	await _tap(KEY_P)
	_check(not game.menu.is_open() and game.slot_labels[0].visible and game.help_label.visible == dev
			and game.restart_indicator.modulate.a == 1.0, "%s: після паузи HUD повертається" % who)

	# Онлайн: заголовок вікна «хост / гість» — лише розробникові; на екрані ролей підписи слотів сховані
	var ends := LoopbackTransport.create_pair(7)
	game.start_session(ends[0], true)
	await _ticks(2)
	_check(game._window_titled == dev, "%s: заголовок вікна онлайн %s" % [who, "«хост»" if dev else "звичайний"])
	_check(not game.slot_labels[0].visible and not game.help_label.visible and game.toast_label.visible,
			"%s: на екрані ролей підписи HUD сховані, тости видно" % who)
	app.free()
	await _ticks(2)


## Коротке натискання клавіші через Input, як від справжньої клавіатури.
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
