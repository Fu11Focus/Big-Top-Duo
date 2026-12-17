extends SceneTree
## Онлайн: героєм гравця цього ПК керує останній пристрій, з якого було значуще натискання (клавіатура чи будь-який
## геймпад), попередній ігнорується; дрейф стіка не перемикає; підказки показують значки активного пристрою; меню
## керується з будь-якого пристрою. Локальна гра прив'язує пристрої до слотів стрибком, як раніше.
## Частина 1 — InputManager із підміненим зчитуванням пристроїв; частина 2 — справжня онлайн-гра (два GameScreen
## через LoopbackTransport), пристрої — події через Input, геймпад підставний (pads_override).
## GameScreen тут названо лише динамічно: скрипт тесту компілюється раніше за автозавантаження Settings.
## Запуск: tools/test.sh

const FinaleRooms := preload("res://tests/finale_rooms.gd")

## Скільки тіків щонайбільше чекаємо рукостискання й вибору ролей.
const START_TICKS := 120
## Скільки тіків даємо герою, щоб зрушити (затримка вводу онлайн + розгін).
const MOVE_TICKS := 20
## Підставний геймпад гри (номер пристрою).
const PAD := 0

var failures := 0


func _initialize() -> void:
	Engine.max_fps = 60 # headless без обмеження проскакує кадри швидше за тіки фізики
	_run.call_deferred()


func _run() -> void:
	_test_follow()
	_test_follow_edges()
	_test_keyboard_merged()
	_test_local_unchanged()
	await _test_online_game()
	print("  frames used: %d of 600 (test.sh hang guard)" % Engine.get_process_frames())
	(load("res://scripts/main.gd") as GDScript).sequence_override = null
	DevMode.set_override(DevMode.Override.NONE)
	InputManager.pads_override = null
	print("OK: усі тести пройшли" if failures == 0 else "ПРОВАЛЕНО: %d" % failures)
	quit(failures)


## Останній натиснутий пристрій керує, попередній ігнорується, дрейф не перемикає.
func _test_follow() -> void:
	var im := FakeDevices.new()
	var changes := [0]
	im.slots_changed.connect(func() -> void: changes[0] += 1)
	im.add("kb1")
	im.add("kb2")
	im.add("pad0")
	im.add("pad1")
	im.set_follow_last_device(true)
	im.poll()
	_check(im.slots == ["", ""] and im.local_slot() == -1 and not im.local_input().jump,
			"онлайн: поки нічого не натиснуто — активного пристрою немає, ввід нейтральний")

	# Перше натискання (не обов'язково стрибок) — пристрій одразу керує
	im.states.kb1.action = true
	im.poll()
	_check(im.slots == ["kb1", ""] and im.local_input().action and changes[0] == 1,
			"онлайн: перша ж клавіша дії робить клавіатуру активною, натискання діє одразу")

	# Геймпад: стік — тепер керує він, утримувана клавіша клавіатури героя не рухає
	im.states.pad0.move_x = 1.0
	im.poll()
	var inp := im.local_input()
	_check(im.slots == ["pad0", ""] and inp.move_x > 0.9 and not inp.action and changes[0] == 2,
			"онлайн: відхилив стік геймпада — керує геймпад, клавіатура ігнорується (ввід не сумується)")
	for i in 30:
		im.poll()
	_check(im.slots == ["pad0", ""], "онлайн: утримувана клавіша попереднього пристрою керування не повертає")

	# Назад на клавіатуру — новим натисканням; стрибок у кадрі перемикання не губиться
	im.states.kb1.jump = true
	im.poll()
	inp = im.local_input()
	_check(im.slots == ["kb1", ""] and inp.jump and inp.action and is_zero_approx(inp.move_x),
			"онлайн: нова клавіша — знову керує клавіатура, стрибок діє в тому ж кадрі, стік геймпада ігнорується")

	# Друга половина клавіатури — той самий пристрій: нічого не перемикається, клавіші обох половин діють разом
	im.states.kb2.move_x = -1.0
	im.poll()
	inp = im.local_input()
	_check(im.slots == ["kb1", ""] and inp.move_x < -0.9 and inp.jump and inp.action and changes[0] == 3,
			"онлайн: стрілки під час гри на WASD — та сама клавіатура, без перемикання")
	im.states.pad1.dash = true
	im.poll()
	_check(im.slots == ["pad1", ""] and im.local_input().dash, "онлайн: кнопка на іншому геймпаді — керує він")
	im.states.pad0.move_x = 0.0
	im.states.pad1.dash = false
	im.poll()

	# Дрейф і тремтіння стіка під порогом не перемикають
	var drift: Array[float] = [0.05, 0.2, 0.0, InputManager.SWITCH_AXIS - 0.01, 0.1, -0.2, -(InputManager.SWITCH_AXIS - 0.01)]
	var stolen := false
	for v in drift:
		im.states.pad0.move_x = v
		im.states.pad0.move_y = -v
		im.poll()
		stolen = stolen or im.slots[0] != "pad1"
	_check(not stolen, "онлайн: дрейф стіка під порогом перемикання керування не забирає")
	im.states.pad0.move_x = InputManager.SWITCH_AXIS + 0.01
	im.poll()
	_check(im.slots == ["pad0", ""], "онлайн: стік за порогом перемикання — керування переходить")

	# Start теж «узяв геймпад у руки» (у ввід героя він не йде)
	im.states.pad1.pause = true
	im.poll()
	_check(im.slots == ["pad1", ""] and im.local_input() == NetProtocol.quantize_input(Sim.EMPTY_INPUT),
			"онлайн: Start робить геймпад активним, у ввід героя не потрапляє")
	_check(changes[0] == 6, "онлайн: кожне перемикання сповіщає slots_changed (підказки оновлюються): %d" % changes[0])
	im.free()


## Межі: одночасні натискання, другий слот, відключення, тіні, увімкнення режиму.
func _test_follow_edges() -> void:
	var im := FakeDevices.new()
	im.add("kb1")
	im.add("pad0")
	im.set_follow_last_device(true)
	# Обидва в один кадр, активного ще немає — геймпад (пріоритет геймпада)
	im.states.kb1.jump = true
	im.states.pad0.jump = true
	im.poll()
	_check(im.slots == ["pad0", ""], "онлайн: клавіатура й геймпад в один кадр — керує геймпад, другий слот порожній")
	im.states.kb1.jump = false
	im.states.pad0.jump = false
	im.poll()
	# Натиснули на активному й на іншому в один кадр — активний лишається
	im.states.kb1.bump = true
	im.states.pad0.action = true
	im.poll()
	_check(im.slots == ["pad0", ""], "онлайн: натискання на активному й на іншому в один кадр — активний лишається")
	# Відпускання — не натискання
	im.states.kb1.bump = false
	im.states.pad0.action = false
	im.poll()
	_check(im.slots == ["pad0", ""], "онлайн: відпускання клавіші керування не забирає")
	# Активний геймпад відключився: героя ніхто не веде, доки не натиснуть на іншому
	im.states.erase("pad0")
	im.poll()
	_check(im.slots == ["", ""], "онлайн: активний геймпад відключився — слот вільний")
	im.states.kb1.action = true
	im.poll()
	_check(im.slots == ["kb1", ""], "онлайн: після відключення геймпада керує клавіатура з першого натискання")
	im.free()

	# Дублікат геймпада (тінь) керування не перебирає
	var dup := FakeDevices.new()
	dup.add("pad0")
	dup.add("pad1")
	dup.set_follow_last_device(true)
	dup.states.pad0.jump = true
	dup.states.pad1.jump = true
	dup.poll()
	_check(dup.slots == ["pad0", ""] and dup.is_shadow("pad1"), "онлайн: дублікат геймпада — тінь, керує основний")
	dup.states.pad0.jump = false
	dup.states.pad1.jump = false
	dup.poll()
	dup.states.pad0.action = true
	dup.states.pad1.action = true
	dup.poll()
	_check(dup.slots == ["pad0", ""], "онлайн: натискання тіні керування не забирає")
	dup.free()

	# Увімкнення режиму: уже приєднаний пристрій лишається активним у слоті 0; вимкнення слоти не чіпає
	var on := FakeDevices.new()
	on.add("kb2")
	on.slots = ["", "kb2"]
	on.set_follow_last_device(true)
	_check(on.slots == ["kb2", ""] and on.local_slot() == 0, "онлайн: приєднаний раніше пристрій лишається активним")
	on.set_follow_last_device(false)
	_check(on.slots == ["kb2", ""] and not on.follow_last_device, "кінець онлайну: пристрій лишається в слоті")
	on.free()


## Онлайн клавіатура — один пристрій: половини змішуються, протилежні напрямки гасяться, підписи не мерехтять.
func _test_keyboard_merged() -> void:
	var im := FakeDevices.new()
	var changes := [0]
	im.slots_changed.connect(func() -> void: changes[0] += 1)
	im.add("kb1")
	im.add("kb2")
	im.add("pad0")
	im.set_follow_last_device(true)
	# Рух на A, стрибок на Enter — одночасно
	im.states.kb1.move_x = -1.0
	im.poll()
	im.states.kb2.jump = true
	im.poll()
	var inp := im.local_input()
	_check(im.slots == ["kb1", ""] and inp.move_x < -0.9 and inp.jump and changes[0] == 1,
			"онлайн: A + Enter — герой іде й стрибає, клавіатура не «перемикається»")
	_check(im.action_label(0) == InputManager.KEYBOARDS.kb1.action_label and im.slot_name(0) == im.tr("device.keyboard"),
			"онлайн: підпис дії — половини, з якої почали (WASD), назва пристрою — просто клавіатура")
	# Дія й ривок з різних половин, вертикаль прицілу — теж
	im.states.kb2.action = true
	im.states.kb1.dash = true
	im.states.kb2.move_y = -1.0
	im.poll()
	inp = im.local_input()
	_check(inp.action and inp.dash and inp.jump and inp.move_y < -0.9 and inp.move_x < -0.9 and inp.aim_digital,
			"онлайн: кнопки обох половин діють разом (АБО), осі зливаються")
	# Протилежні напрямки з різних половин гасяться; відпустив одну клавішу — герой іде в бік другої
	im.states.kb2.move_x = 1.0
	im.poll()
	_check(is_zero_approx(im.local_input().move_x), "онлайн: A + стрілка вправо — герой стоїть (як A + D)")
	im.states.kb1.move_x = 0.0
	im.poll()
	_check(im.local_input().move_x > 0.9, "онлайн: відпустив A — герой іде праворуч за стрілкою")
	# Той самий напрямок з обох половин — не швидше за звичайний
	im.states.kb1.move_x = 1.0
	im.poll()
	_check(is_equal_approx(im.local_input().move_x, 1.0), "онлайн: D + стрілка вправо — звичайний рух, не подвійний")
	_check(im.slots == ["kb1", ""] and changes[0] == 1 and im.action_label(0) == InputManager.KEYBOARDS.kb1.action_label,
			"онлайн: за всю змішану гру підписи не мінялись")
	# Геймпад перебирає керування, клавіші обох половин ще затиснуті — ігноруються
	im.states.pad0.bump = true
	im.poll()
	inp = im.local_input()
	_check(im.slots == ["pad0", ""] and inp.bump and not inp.jump and is_zero_approx(inp.move_x),
			"онлайн: кнопка геймпада — керує геймпад, уся клавіатура ігнорується")
	for id: String in ["kb1", "kb2"]:
		im.states.erase(id)
		im.add(id)
	im.poll()
	# Повернення на клавіатуру зі стрілок: підписи — цієї половини; далі WASD їх не міняє
	im.states.kb2.action = true
	im.poll()
	_check(im.slots == ["kb2", ""] and im.local_input().action and im.action_label(0) == InputManager.KEYBOARDS.kb2.action_label,
			"онлайн: з геймпада на клавіатуру клавішею «/» — підпис дії половини зі стрілками")
	im.states.kb1.move_x = 1.0
	im.states.kb1.action = true
	im.poll()
	_check(im.slots == ["kb2", ""] and im.local_input().move_x > 0.9
			and im.action_label(0) == InputManager.KEYBOARDS.kb2.action_label,
			"онлайн: далі WASD діє, а підпис лишається (без мерехтіння)")
	im.free()

	# Затиснута до онлайну клавіша іншої половини не здається новим натисканням
	var held := FakeDevices.new()
	held.add("kb1")
	held.add("kb2")
	held.add("pad0")
	held.states.kb2.bump = true
	held.poll()
	held.set_follow_last_device(true)
	held.poll()
	_check(held.slots == ["", ""], "онлайн: клавіша, затиснута ще до сесії, клавіатуру активною не робить")
	held.free()

	# Локальна гра: половини — окремі пристрої двох гравців
	var local := FakeDevices.new()
	local.add("kb1")
	local.add("kb2")
	local.states.kb1.jump = true
	local.poll()
	local.states.kb2.jump = true
	local.poll()
	local.states.kb1.move_x = -1.0
	local.states.kb2.move_x = 1.0
	local.poll()
	_check(local.slots == ["kb1", "kb2"] and local.player_input(0).move_x < -0.9 and local.player_input(1).move_x > 0.9
			and local.slot_name(0) == local.tr("device.keyboard.wasd") and local.slot_name(1) == local.tr("device.keyboard.arrows"),
			"локальна гра: половини клавіатури — два пристрої, кожна веде свого героя, назви окремі")
	local.free()


## Локальна гра: слоти — стрибком, два пристрої — два герої, чужі натискання слот не забирають.
func _test_local_unchanged() -> void:
	var im := FakeDevices.new()
	im.add("kb1")
	im.add("pad0")
	_check(not im.follow_last_device, "локальна гра: режим «останній пристрій» вимкнено за замовчуванням")
	im.states.kb1.action = true
	im.states.pad0.move_x = 1.0
	im.poll()
	_check(im.slots == ["", ""], "локальна гра: дія чи стік без стрибка до слота не приєднують")
	im.states.kb1.jump = true
	im.poll()
	_check(im.slots == ["kb1", ""] and not im.player_input(0).jump, "локальна гра: стрибок приєднує, у кадрі приєднання не діє")
	im.states.pad0.action = true
	im.poll()
	_check(im.slots == ["kb1", ""] and im.player_input(0).action,
			"локальна гра: натискання іншого пристрою героя не забирає")
	im.states.pad0.jump = true
	im.poll()
	_check(im.slots == ["kb1", "pad0"], "локальна гра: другий пристрій стрибком займає другий слот")
	im.poll()
	_check(im.player_input(0).action and is_zero_approx(im.player_input(0).move_x) and im.player_input(1).move_x > 0.9
			and im.player_input(1).jump, "локальна гра: кожен пристрій веде свого героя")
	InputManager.pads_override = [PAD]
	_check(im.hint_pad() == PAD, "локальна гра: підказки меню — першого підключеного геймпада, хоч у слоті 0 клавіатура")
	InputManager.pads_override = null
	im.free()


## Справжня онлайн-гра: клавіатура → геймпад → клавіатура; герой іде за активним пристроєм, підказки — теж.
func _test_online_game() -> void:
	var game_script: GDScript = load("res://scripts/main.gd")
	game_script.sequence_override = FinaleRooms.make([false] as Array[bool])
	DevMode.set_override(DevMode.Override.PLAYER)
	InputManager.pads_override = [PAD]
	var protocol := NetProtocol.PROTOCOL_VERSION
	var ends := LoopbackTransport.create_pair(7)
	var host := _game()
	var guest := _game()
	# Обидві гри читають той самий Input: «ПК гостя» чує лише стрілки, тож пристрої тесту бачить тільки хост
	guest.input.device_filter = "kb2"
	_check(not host.input.follow_last_device, "до онлайну гра прив'язує пристрої до слотів (локальний режим)")
	host.start_session(ends[0], true)
	guest.start_session(ends[1], false)
	_check(host.input.follow_last_device, "онлайн-сесія вмикає режим «керує останній пристрій»")
	for i in START_TICKS:
		if host.session.is_playing() and guest.session.is_playing():
			break
		_pick_roles(host.session, guest.session)
		await physics_frame
	_check(host.session.is_playing() and guest.session.is_playing(), "онлайн-сесія грає на обох ПК")
	if not (host.session.is_playing() and guest.session.is_playing()):
		host.free()
		guest.free()
		return
	var role: int = host.session.local_role
	var hero := func() -> float: return host.flow.sim.players[role].x
	var partner := func() -> float: return host.flow.sim.players[1 - role].x
	var partner_x: float = partner.call()

	# Клавіатура: D — герой іде праворуч; значок паузи — клавіша
	var x: float = hero.call()
	_key(KEY_D, true)
	await _ticks(MOVE_TICKS)
	_check(host.input.slots == ["kb1", ""] and hero.call() > x + 0.2, "клавіша D: керує клавіатура, герой іде праворуч")
	_check(_pause_glyph(host) == ButtonPrompt.Glyph.KEY and host.input.hint_pad() == -1,
			"активна клавіатура: підказка паузи — клавіша, хоч геймпад і підключено")

	# Змішана гра: D тримають, стрибок — Enter з іншої половини; клавіатура та сама, герой іде далі
	_key(KEY_ENTER, true)
	await _ticks(4)
	_key(KEY_ENTER, false)
	x = hero.call()
	await _ticks(MOVE_TICKS)
	_check(host.input.slots == ["kb1", ""] and hero.call() > x + 0.2
			and host.view.action_labels[role] == InputManager.KEYBOARDS.kb1.action_label
			and host.slot_labels[role].text.contains(host.tr("device.keyboard"))
			and not host.slot_labels[role].text.contains(host.tr("device.keyboard.wasd")),
			"D + Enter: рух не пропав, підписи не змінились, у HUD — просто «клавіатура»")

	# Дрейф стіка: у мертвій зоні й одразу за нею (нижче порога перемикання) — клавіатура лишається
	_axis(JOY_AXIS_LEFT_X, -0.2)
	await _ticks(4)
	_axis(JOY_AXIS_LEFT_X, -(InputManager.SWITCH_STICK - 0.05))
	await _ticks(4)
	x = hero.call()
	await _ticks(MOVE_TICKS)
	_check(host.input.slots == ["kb1", ""] and hero.call() > x + 0.2,
			"дрейф стіка геймпада нижче порога: керує далі клавіатура, герой іде праворуч")

	# Геймпад: стік ліворуч до упору — керує він; D досі затиснута, але героя вже не веде
	_axis(JOY_AXIS_LEFT_X, -1.0)
	await _ticks(MOVE_TICKS)
	x = hero.call()
	await _ticks(MOVE_TICKS)
	_check(host.input.slots == ["pad0", ""] and hero.call() < x - 0.2,
			"стік геймпада ліворуч: керує геймпад, затиснута D ігнорується — герой іде ліворуч")
	_check(_pause_glyph(host) == ButtonPrompt.Glyph.PILL and host.input.hint_pad() == PAD,
			"активний геймпад: підказка паузи оновилась на кнопку геймпада")
	_check(host.view.action_labels[role] == host.input.pad_button_label(PAD, InputManager.PAD_BUTTONS.action)
			and host.view.action_labels[1 - role] == "", "підпис кнопки дії над своїм героєм — геймпада")

	# Назад на клавіатуру: нова клавіша (E — дія); D усе ще тримають — герой знову йде праворуч
	_key(KEY_E, true)
	await _ticks(MOVE_TICKS)
	x = hero.call()
	await _ticks(MOVE_TICKS)
	_check(host.input.slots == ["kb1", ""] and hero.call() > x + 0.2,
			"нова клавіша: знову керує клавіатура (стік геймпада досі відхилений, але ігнорується)")
	_check(_pause_glyph(host) == ButtonPrompt.Glyph.KEY
			and host.view.action_labels[role] == InputManager.KEYBOARDS.kb1.action_label,
			"підказка паузи й підпис кнопки дії знову клавіатурні")
	_key(KEY_E, false)
	_key(KEY_D, false)
	_axis(JOY_AXIS_LEFT_X, 0.0)
	await _ticks(4)

	# Меню паузи — з будь-якого пристрою: відкрив геймпад (хоч героя веде клавіатура), закрила клавіатура
	_button(JOY_BUTTON_START, true)
	await _ticks(4)
	_button(JOY_BUTTON_START, false)
	await _ticks(4)
	await _wait(func() -> bool: return host.flow.paused, 40) # PAUSE — команда сесії: діє з кадру попереду
	_check(host.menu.is_open() and host.menu.opened_by == "pad0" and host.flow.paused,
			"Start геймпада відкриває паузу, коли героя веде клавіатура")
	_key(KEY_P, true)
	await _ticks(4)
	_key(KEY_P, false)
	await _ticks(MenuInput.PRESS_FRAMES + 8)
	_check(not host.menu.is_open() and not host.flow.paused, "P на клавіатурі закриває паузу, відкриту геймпадом")

	_check(is_equal_approx(partner.call(), partner_x), "герой напарника від пристроїв цього ПК не рухається")
	var hr: RollbackNet = host.session.rollback
	_check(NetProtocol.PROTOCOL_VERSION == protocol and host.session.is_playing() and guest.session.is_playing()
			and (hr == null or hr.fault == RollbackNet.Fault.NONE) and not host._desynced and not guest._desynced,
			"сесія жива, розсинхрону немає, версія протоколу та сама")

	# Кінець сесії: гра знову локальна
	guest.free()
	await _wait(func() -> bool: return host.session == null, 60)
	_check(host.session == null and not host.input.follow_last_device,
			"після кінця онлайн-сесії пристрої знову приєднуються до слотів стрибком")
	host.free()
	await _ticks(2)


## Значок підказки «Пауза» в HUD гри.
func _pause_glyph(game: Node) -> int:
	return (game.pause_hint.get_child(0) as ButtonPrompt).glyph()


func _game() -> Node:
	var game: Node = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	game.net_cli = NetCli.parse(PackedStringArray())
	game.net_cli.delay = 3 # фіксована затримка вводу: старт не чекає замірів RTT (майже секунду)
	root.add_child(game)
	return game


func _pick_roles(host: NetSession, guest: NetSession) -> void:
	if guest.state == NetSession.State.ROLES and not guest.my_locked() and not guest.lock_pending:
		guest.set_role_cursor(Sim.HEAVY)
		guest.confirm_role()
	if host.state == NetSession.State.ROLES and not host.my_locked() and guest.my_locked():
		host.set_role_cursor(Sim.LIGHT)
		host.confirm_role()


func _wait(cond: Callable, max_ticks: int) -> void:
	for i in max_ticks:
		if cond.call():
			return
		await physics_frame


func _key(code: Key, pressed: bool) -> void:
	var e := InputEventKey.new()
	e.physical_keycode = code
	e.keycode = code
	e.pressed = pressed
	Input.parse_input_event(e)


## Вісь підставного геймпада — подією через Input, як від справжнього.
func _axis(axis: JoyAxis, value: float) -> void:
	var e := InputEventJoypadMotion.new()
	e.device = PAD
	e.axis = axis
	e.axis_value = value
	Input.parse_input_event(e)


func _button(button: JoyButton, pressed: bool) -> void:
	var e := InputEventJoypadButton.new()
	e.device = PAD
	e.button_index = button
	e.pressed = pressed
	Input.parse_input_event(e)


func _ticks(count: int) -> void:
	for i in count:
		await physics_frame
	await process_frame


func _check(cond: bool, what: String) -> void:
	if cond:
		print("  ✓ ", what)
	else:
		failures += 1
		print("  ✗ ", what)


## InputManager з підміненим зчитуванням: набір пристроїв зі станом, який задає тест (без справжніх геймпадів).
class FakeDevices extends InputManager:
	var states := {}

	func add(id: String) -> void:
		states[id] = {"move_x": 0.0, "move_y": 0.0, "jump": false, "bump": false, "action": false, "ability": false,
				"aim_digital": id.begins_with("kb"), "dash": false, "leave": false, "pause": false}

	func _read_all() -> Dictionary:
		return states.duplicate(true)
