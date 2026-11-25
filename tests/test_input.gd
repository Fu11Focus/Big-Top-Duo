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
	print("OK: усі тести пройшли" if failures == 0 else "ПРОВАЛЕНО: %d" % failures)
	quit(failures)


func _check(cond: bool, msg: String) -> void:
	if cond:
		print("  ✓ ", msg)
	else:
		failures += 1
		printerr("  ✗ ", msg)
