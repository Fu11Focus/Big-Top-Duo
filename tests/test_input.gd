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
	# Онлайн-підказка над героями: кнопка лише над своїм героєм, над напарником порожньо (кульки немає)
	_check(InputManager.online_action_labels(0, "X") == ["X", ""], "онлайн, роль 0: кнопка лише над героєм 0")
	_check(InputManager.online_action_labels(1, "□") == ["", "□"], "онлайн, роль 1: кнопка лише над героєм 1")
	_check(InputManager.online_action_labels(-1, "X") == ["", ""], "онлайн до START (роль -1): підписів немає")
	_check(InputManager.online_action_labels(1, "") == ["", ""], "онлайн без пристрою: підписів немає")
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
	_test_duplicate_pads()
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


## Дублікати одного фізичного геймпада (DualShock 3 на macOS видно як два пристрої):
## займає слот лише один, тінь звільняється, коли її кнопки розходяться з основним.
func _test_duplicate_pads() -> void:
	const GUID := "030000004c0500006802000000010000"
	const NAME := "PLAYSTATION(R)3 Controller"
	var im := FakePads.new()
	im.add("pad0", GUID, NAME)
	im.add("pad1", GUID, NAME)
	# Обидва пристрої в один кадр показують те саме натискання стрибка
	im.press("pad0", "jump")
	im.press("pad1", "jump")
	im.poll()
	_check(im.slots == ["pad0", ""], "дублікат: зайнято один слот, основний — менший id")
	_check(im.is_shadow("pad1"), "дублікат позначено тінню")
	# Той самий стан і нові спільні натискання — друга копія не приєднується
	for i in 10:
		im.poll()
	im.release("pad0", "jump")
	im.release("pad1", "jump")
	im.poll()
	im.press("pad0", "jump")
	im.press("pad1", "jump")
	im.press("pad0", "action")
	im.press("pad1", "action")
	for i in 5:
		im.poll()
	_check(im.slots[1] == "" and im.is_shadow("pad1"), "спільні натискання в наступних кадрах — тінь не приєднується")
	_check(im.player_input(0).action == true, "основний геймпад керує героєм")
	# Драйвер запізнюється на кадр: дублікат натиснув на кадр пізніше
	var lag := FakePads.new()
	lag.add("pad0", GUID, NAME)
	lag.add("pad1", GUID, NAME)
	lag.press("pad1", "jump")
	lag.poll()
	lag.press("pad0", "jump")
	lag.poll()
	_check(lag.slots == ["pad1", ""] and lag.is_shadow("pad0"), "дублікат із запізненням на кадр — теж тінь")
	lag.free()
	# Стани розійшлися (на «тіні» натиснули інше) — це окремий геймпад, він може приєднатися
	im.release("pad0", "jump")
	im.release("pad1", "jump")
	im.release("pad0", "action")
	im.release("pad1", "action")
	im.poll()
	im.press("pad1", "bump")
	for i in InputManager.SHADOW_DESYNC_FRAMES:
		im.poll()
	_check(not im.is_shadow("pad1"), "розбіжність кнопок — тінь стає окремим геймпадом")
	_check(im.slots[1] == "", "звільнена тінь сама не займає слот")
	im.release("pad1", "bump")
	im.poll()
	im.press("pad1", "jump")
	im.poll()
	_check(im.slots == ["pad0", "pad1"], "колишня тінь приєднується власним стрибком")
	im.free()
	# Один пристрій ніколи не займає два слоти, хоч би скільки разів натискав
	var one := FakePads.new()
	one.add("pad0", GUID, NAME)
	for i in 4:
		one.press("pad0", "jump")
		one.poll()
		one.release("pad0", "jump")
		one.poll()
	_check(one.slots == ["pad0", ""], "один геймпад займає щонайбільше один слот")
	one.free()
	# Два однакові справжні геймпади, натиснуті в різні моменти, — обидва грають
	var two := FakePads.new()
	two.add("pad0", GUID, NAME)
	two.add("pad1", GUID, NAME)
	two.press("pad0", "jump")
	two.poll()
	for i in InputManager.SHADOW_WINDOW_FRAMES + 1:
		two.poll()
	two.press("pad1", "jump")
	two.poll()
	_check(two.slots == ["pad0", "pad1"], "два однакові геймпади в різні моменти — обидва приєднуються")
	two.free()
	# Дублікат на мить розійшовся (основний тримав Select, якого тінь не бачить) і звільнився,
	# поки стрибок затиснутий на обох: затиснутий стрибок не займає вільний слот
	var blip := FakePads.new()
	blip.add("pad0", GUID, NAME)
	blip.add("pad1", GUID, NAME)
	blip.press("pad0", "jump")
	blip.press("pad1", "jump")
	blip.poll()
	blip.press("pad0", "leave")
	for i in InputManager.SHADOW_DESYNC_FRAMES + 2:
		blip.poll()
	_check(not blip.is_shadow("pad1") and blip.slots == ["pad0", ""], "звільнена тінь із затиснутим стрибком не займає слот")
	blip.free()
	# Дублікат із запізненням у кілька кадрів (у межах вікна) — теж тінь
	var slow := FakePads.new()
	slow.add("pad0", GUID, NAME)
	slow.add("pad1", GUID, NAME)
	slow.press("pad0", "jump")
	slow.poll()
	for i in InputManager.SHADOW_WINDOW_FRAMES - 1:
		slow.poll()
	slow.press("pad1", "jump")
	slow.poll()
	_check(slow.slots == ["pad0", ""] and slow.is_shadow("pad1"), "дублікат із запізненням у межах вікна — тінь")
	slow.free()
	# Справжній випадок macOS: дублікат DualShock 3 має іншу назву, GUID і vendor
	var mac := FakePads.new()
	mac.add("pad0", GUID, NAME)
	mac.add("pad1", "0500b7b5ac05000004000000ae796d04", "HID")
	mac.press("pad0", "jump")
	mac.press("pad1", "jump")
	mac.poll()
	_check(mac.slots == ["pad0", ""] and mac.is_shadow("pad1"), "дублікат з іншою назвою й GUID — теж тінь")
	mac.free()
	# Двоє людей влучили в те саме вікно: другий стає тінню, але звільняється й приєднується повторним стрибком
	var race := FakePads.new()
	race.add("pad0", GUID, NAME)
	race.add("pad1", GUID, NAME)
	race.press("pad0", "jump")
	race.press("pad1", "jump")
	race.poll()
	race.release("pad1", "jump")
	for i in InputManager.SHADOW_DESYNC_FRAMES:
		race.poll()
	race.press("pad1", "jump")
	race.poll()
	_check(race.slots == ["pad0", "pad1"], "випадковий збіг двох людей: другий приєднується повторним стрибком")
	race.free()
	# Клавіатура в той самий кадр — не дублікат геймпада
	var kb := FakePads.new()
	kb.add("pad0", GUID, NAME)
	kb.add("kb1", "", "")
	kb.press("pad0", "jump")
	kb.press("kb1", "jump")
	kb.poll()
	_check(kb.slots.has("pad0") and kb.slots.has("kb1"), "клавіатура й геймпад в один кадр — обидва приєднуються")
	kb.free()
	# Тінь, основний якої відключився, звільняється
	var gone := FakePads.new()
	gone.add("pad0", GUID, NAME)
	gone.add("pad1", GUID, NAME)
	gone.press("pad0", "jump")
	gone.press("pad1", "jump")
	gone.poll()
	gone.states.erase("pad0")
	gone.poll()
	_check(not gone.is_shadow("pad1") and gone.slots == ["", ""], "основний відключився — тінь звільнено, слот теж")
	gone.free()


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


## InputManager з підміненим зчитуванням: набір геймпадів зі станом, який задає тест.
class FakePads extends InputManager:
	var states := {}

	func add(id: String, guid: String, pad_name: String) -> void:
		states[id] = {"move_x": 0.0, "move_y": 0.0, "jump": false, "bump": false, "action": false,
				"ability": false, "aim_digital": false, "dash": false, "leave": false, "guid": guid, "name": pad_name}

	func press(id: String, button: String) -> void:
		states[id][button] = true

	func release(id: String, button: String) -> void:
		states[id][button] = false

	func _read_all() -> Dictionary:
		return states.duplicate(true)


func _check(cond: bool, msg: String) -> void:
	if cond:
		print("  ✓ ", msg)
	else:
		failures += 1
		printerr("  ✗ ", msg)
