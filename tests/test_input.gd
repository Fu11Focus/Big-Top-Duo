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
	print("OK: усі тести пройшли" if failures == 0 else "ПРОВАЛЕНО: %d" % failures)
	quit(failures)


func _check(cond: bool, msg: String) -> void:
	if cond:
		print("  ✓ ", msg)
	else:
		failures += 1
		printerr("  ✗ ", msg)
