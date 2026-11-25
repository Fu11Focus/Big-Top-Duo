extends SceneTree
## Визначення типу геймпада за назвою (запасний шлях, коли немає vendor id).

var failures := 0


func _init() -> void:
	var F := InputManager.PadFamily
	var cases := {
		"Xbox Wireless Controller": F.XBOX,
		"XInput Controller": F.XBOX,
		"DualSense Wireless Controller": F.PLAYSTATION,
		"PS4 Controller": F.PLAYSTATION,
		"Sony Interactive Entertainment Wireless Controller": F.PLAYSTATION,
		"Nintendo Switch Pro Controller": F.NINTENDO,
		"Joy-Con (L/R)": F.NINTENDO,
		"8BitDo SN30 Pro": F.GENERIC,
		"": F.GENERIC,
	}
	for name: String in cases:
		var got := InputManager.family_from_name(name)
		_check(got == cases[name], "«%s» → %s" % [name, F.keys()[cases[name]]])
	# Персональна здібність (Y): ключ вводу є в порожньому вводі й на обох половинах клавіатури
	_check(Sim.EMPTY_INPUT.has("ability") and Sim.EMPTY_INPUT.ability == false, "у вводі є ключ ability")
	_check(InputManager.KEYBOARDS.kb1.ability == [KEY_Q] and InputManager.KEYBOARDS.kb2.ability == [KEY_PERIOD],
			"здібність: Q для WASD, «.» для стрілок")
	# Ривок (RB): ключ вводу є в порожньому вводі, клавіші не перетинаються з іншими діями
	_check(Sim.EMPTY_INPUT.has("dash") and Sim.EMPTY_INPUT.dash == false, "у вводі є ключ dash")
	_check(InputManager.KEYBOARDS.kb1.dash == [KEY_F] and InputManager.KEYBOARDS.kb2.dash == [KEY_SEMICOLON],
			"ривок: F для WASD, «;» для стрілок")
	var used := {}
	var clash := false
	for id: String in InputManager.KEYBOARDS:
		var map: Dictionary = InputManager.KEYBOARDS[id]
		for action in ["left", "right", "jump", "bump", "action", "ability", "dash"]:
			for k: int in map[action]:
				clash = clash or used.has(k)
				used[k] = true
	_check(not clash, "клавіші обох половин клавіатури не повторюються")
	# Цифровий приціл: ключ у порожньому вводі (стік за замовчуванням) і в кожному зчитаному пристрої
	_check(Sim.EMPTY_INPUT.has("aim_digital") and Sim.EMPTY_INPUT.aim_digital == false,
			"у вводі є ключ aim_digital (за замовчуванням — стік)")
	var im := InputManager.new()
	var devices: Dictionary = im._read_all()
	for id: String in InputManager.KEYBOARDS:
		_check(devices.has(id) and devices[id].aim_digital == true, "клавіатура %s — цифровий напрямок" % id)
	im.slots[0] = "kb1"
	im._devices = devices
	var inp: Dictionary = im.player_input(0)
	_check(inp.has("aim_digital") and inp.aim_digital == true, "player_input передає aim_digital у симуляцію")
	_check(inp.keys().all(func(k: String) -> bool: return Sim.EMPTY_INPUT.has(k)) \
			and Sim.EMPTY_INPUT.keys().all(func(k: String) -> bool: return inp.has(k)),
			"player_input має ті самі ключі, що й Sim.EMPTY_INPUT")
	im.free()
	_test_hold_button()
	_test_back_and_restart()
	print("OK: усі тести пройшли" if failures == 0 else "ПРОВАЛЕНО: %d" % failures)
	quit(failures)


## Кроків по DT, щоб натрапити на поріг t (з запасом в один крок).
const DT := 1.0 / 60.0


func _steps(t: float) -> int:
	return int(ceil(t / DT)) + 1


## Тримає кнопку n кроків (перший крок — натискання); повертає всі події.
func _hold(b: HoldButton, n: int) -> Array:
	var events := []
	for i in n:
		events.append(b.update(true, DT))
	return events


func _test_hold_button() -> void:
	var E := HoldButton.Event
	# Коротке натискання: подія TAP лише на відпусканні, утримання не спрацьовує
	var b := HoldButton.new()
	var ev := _hold(b, 5)
	_check(not ev.has(E.TAP) and not ev.has(E.HOLD), "коротке натискання: поки тримаєш — жодної події")
	_check(b.update(false, DT) == E.TAP, "коротке натискання спрацьовує на відпусканні")
	_check(b.update(false, DT) == E.NONE, "після відпускання подія не повторюється")
	_check(b.progress() == 0.0, "після відпускання індикатор порожній")
	# Утримання: HOLD рівно один раз після HOLD_TIME, відпускання після нього — нічого
	b = HoldButton.new()
	ev = _hold(b, _steps(HoldButton.HOLD_TIME) + 30)
	_check(ev.count(E.HOLD) == 1 and not ev.has(E.TAP), "утримання: HOLD рівно один раз")
	var first_hold := ev.find(E.HOLD)
	_check(first_hold > 0 and abs(first_hold * DT - HoldButton.HOLD_TIME) <= DT * 1.01,
			"утримання спрацьовує на порозі HOLD_TIME")
	_check(b.update(false, DT) == E.NONE, "відпускання після утримання — не коротке натискання")
	# Утримання, не дотягнуте до порогу: ні HOLD, ні TAP (передумав — нічого не стається)
	b = HoldButton.new()
	ev = _hold(b, _steps(HoldButton.HOLD_TIME) - 6)
	_check(not ev.has(E.HOLD), "недотримане утримання не перезапускає")
	_check(b.progress() > 0.5 and b.progress() < 1.0, "індикатор заповнюється під час утримання")
	_check(b.update(false, DT) == E.NONE, "недотримане утримання не стає «вийти зі слота»")
	_check(b.progress() == 0.0, "відпускання скидає прогрес")
	# Після скидання відлік іде з нуля: друге коротке утримання не «докопичує» перше
	ev = _hold(b, _steps(HoldButton.HOLD_TIME) - 6)
	_check(not ev.has(E.HOLD), "відлік утримання починається заново після відпускання")
	# Індикатор не блимає від короткого натискання
	b = HoldButton.new()
	_hold(b, int(HoldButton.TAP_MAX / DT) - 1)
	_check(b.progress() == 0.0, "під час короткого натискання індикатор схований")
	_check(HoldButton.TAP_MAX < HoldButton.HOLD_TIME, "коротке натискання коротше за утримання")


## InputManager: Back гравця — коротко «вийти зі слота», утримання — перезапуск без виходу.
## Зчитування пристроїв підмінено: тест не залежить від підключених геймпадів.
func _test_back_and_restart() -> void:
	var im := FakeInput.new()
	var restarts := [0]
	im.restart_requested.connect(func() -> void: restarts[0] += 1)
	im.slots[0] = "pad0"
	# Коротке Back — вийти зі слота
	im.back = true
	for i in 5:
		im.poll()
	_check(im.slots[0] == "pad0", "поки Back затиснутий — гравець ще в слоті")
	im.back = false
	im.poll()
	_check(im.slots[0] == "" and restarts[0] == 0, "коротке Back — вийти зі слота, без перезапуску")
	# Утримання Back — перезапуск, гравець лишається в слоті
	im.slots[0] = "pad0"
	im.back = true
	for i in _steps(HoldButton.HOLD_TIME) + 20:
		im.poll()
	_check(restarts[0] == 1, "утримання Back — рівно один перезапуск")
	im.back = false
	im.poll()
	_check(im.slots[0] == "pad0", "після утримання Back гравець лишається в слоті")
	# Вільний геймпад (не в слоті) кімнату не перезапускає
	im.slots[0] = ""
	im.back = true
	for i in _steps(HoldButton.HOLD_TIME) + 5:
		im.poll()
	_check(restarts[0] == 1, "Back вільного геймпада не перезапускає кімнату")
	im.back = false
	im.poll()
	_check(InputManager.RESTART_KEY not in _all_keyboard_keys(), "клавіша перезапуску не зайнята діями гравців")
	im.free()


func _all_keyboard_keys() -> Array:
	var keys := []
	for id: String in InputManager.KEYBOARDS:
		var map: Dictionary = InputManager.KEYBOARDS[id]
		for action in ["left", "right", "jump", "bump", "action", "ability", "dash"]:
			keys.append_array(map[action])
	return keys


## InputManager з підміненим зчитуванням: один геймпад pad0, лише кнопка Back.
class FakeInput extends InputManager:
	var back := false

	func _read_all() -> Dictionary:
		return {"pad0": {"move_x": 0.0, "move_y": 0.0, "jump": false, "bump": false, "action": false,
				"ability": false, "aim_digital": false, "dash": false, "leave": back}}


func _check(cond: bool, msg: String) -> void:
	if cond:
		print("  ✓ ", msg)
	else:
		failures += 1
		printerr("  ✗ ", msg)
