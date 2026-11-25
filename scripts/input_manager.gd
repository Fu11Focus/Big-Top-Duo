class_name InputManager
extends Node
## Ввід. Кожен "пристрій" (геймпад або половина клавіатури) займає вільний слот
## натисканням кнопки стрибка. Гра бачить лише нейтральний ввід
## { move_x, move_y, jump, bump, action, ability, aim_digital, dash }.
## Пізніше мережевий гравець стане ще одним джерелом такого самого вводу (ADR-0003).
## Клавіші фізичні: працює незалежно від розкладки (укр/англ).

signal slots_changed
## Хтось із гравців протримав Back (геймпад) або R (клавіатура) HoldButton.HOLD_TIME: кімнату — спочатку.
signal restart_requested

## Сімейство геймпада: визначає підписи кнопок у підказках (ADR-0005).
enum PadFamily { XBOX, PLAYSTATION, NINTENDO, GENERIC }

const VENDOR_MICROSOFT := 0x045E
const VENDOR_SONY := 0x054C
const VENDOR_NINTENDO := 0x057E

## Підписи кнопок за позицією: [нижня, права, ліва, верхня, «назад»].
## Godot (SDL) нумерує кнопки за позицією, тож на Nintendo нижня кнопка — «B».
const BUTTON_LABELS := {
	PadFamily.XBOX: ["A", "B", "X", "Y", "View"],
	PadFamily.PLAYSTATION: ["✕", "○", "□", "△", "Share"],
	PadFamily.NINTENDO: ["B", "A", "Y", "X", "−"],
	PadFamily.GENERIC: ["A", "B", "X", "Y", "Back"],
}
## Ключі перекладу назв геймпадів (locale/*.po).
const FAMILY_NAMES := {
	PadFamily.XBOX: "device.pad.xbox",
	PadFamily.PLAYSTATION: "device.pad.playstation",
	PadFamily.NINTENDO: "device.pad.nintendo",
	PadFamily.GENERIC: "device.pad.generic",
}

const DEADZONE := 0.3
## Клавіша перезапуску кімнати (фізична, тримати): не зайнята жодною половиною клавіатури.
const RESTART_KEY := KEY_R
## Ривок (dash): F для WASD і «;» для стрілок. Shift/Ctrl не беремо: фізичні KEY_SHIFT/KEY_CTRL
## не розрізняють лівий і правий, тож ривок одного гравця спрацьовував би від клавіші іншого.
const KEYBOARDS := {
	"kb1": {"name": "device.keyboard.wasd", "left": [KEY_A], "right": [KEY_D], "jump": [KEY_W, KEY_SPACE], "bump": [KEY_S], "action": [KEY_E], "ability": [KEY_Q], "dash": [KEY_F], "jump_label": "Space", "action_label": "E"},
	"kb2": {"name": "device.keyboard.arrows", "left": [KEY_LEFT], "right": [KEY_RIGHT], "jump": [KEY_UP, KEY_ENTER], "bump": [KEY_DOWN], "action": [KEY_SLASH], "ability": [KEY_PERIOD], "dash": [KEY_SEMICOLON], "jump_label": "Enter", "action_label": "/"},
}

var slots: Array[String] = ["", ""]
var _devices := {}
var _prev := {}
var _prev_escape := false
## Back кожного геймпада: коротке натискання — вийти зі слота, утримання — перезапуск кімнати.
var _back_buttons := {}
## R на клавіатурі: утримання — перезапуск кімнати (спільна для обох половин клавіатури).
var _restart_key := HoldButton.new()


## Викликати раз на крок симуляції перед читанням вводу.
func poll() -> void:
	var before_slots := slots.duplicate()
	var devices := _read_all()
	var restart := false
	for id: String in devices:
		var s: Dictionary = devices[id]
		var before: Dictionary = _prev.get(id, {})
		var slot := slots.find(id)
		if slot == -1 and s.jump and not before.get("jump", false):
			var free := slots.find("")
			if free != -1:
				slots[free] = id
				s.joined_now = true
				_rumble(id, 0.4, 0.15)
		_prev[id] = s
		if id.begins_with("pad"):
			var back: HoldButton = _back_buttons.get(id, HoldButton.new())
			_back_buttons[id] = back
			match back.update(s.leave, _step()):
				HoldButton.Event.TAP:
					# Вийти зі слота — на відпусканні короткого натискання (див. HoldButton)
					if slot != -1:
						slots[slot] = ""
				HoldButton.Event.HOLD:
					if slot != -1: # перезапускає лише гравець, а не вільний геймпад
						restart = true
	for id: String in _back_buttons.keys():
		if not devices.has(id):
			_back_buttons.erase(id)
	if _restart_key.update(Input.is_physical_key_pressed(RESTART_KEY), _step()) == HoldButton.Event.HOLD:
		restart = true

	# Геймпад відключився — звільняємо слот
	for i in slots.size():
		if slots[i] != "" and not devices.has(slots[i]):
			slots[i] = ""

	var esc := Input.is_physical_key_pressed(KEY_ESCAPE)
	if esc and not _prev_escape:
		slots.fill("")
	_prev_escape = esc

	_devices = devices
	if slots != before_slots:
		slots_changed.emit()
	if restart:
		restart_requested.emit()


## Заповнення індикатора перезапуску 0..1: найдовше утримання серед Back гравців і клавіші R.
func restart_progress() -> float:
	var best := _restart_key.progress()
	for id: String in _back_buttons:
		if slots.has(id):
			best = maxf(best, (_back_buttons[id] as HoldButton).progress())
	return best


## Тривалість одного опитування, с: poll() викликається раз на фізичний кадр.
func _step() -> float:
	return 1.0 / Engine.physics_ticks_per_second


func player_input(slot: int) -> Dictionary:
	var id := slots[slot]
	var s: Dictionary = _devices.get(id, {})
	# У кадрі приєднання не передаємо стрибок, щоб персонаж не підскакував
	if s.is_empty() or s.get("joined_now", false):
		return Sim.EMPTY_INPUT.duplicate()
	return {"move_x": s.move_x, "move_y": s.move_y, "jump": s.jump, "bump": s.bump, "action": s.action,
			"ability": s.ability, "aim_digital": s.aim_digital, "dash": s.dash}


func is_active(slot: int) -> bool:
	return slots[slot] != ""


## Перекладена назва пристрою слота або "" для вільного слота.
func slot_name(slot: int) -> String:
	var id := slots[slot]
	if id == "":
		return ""
	if KEYBOARDS.has(id):
		return tr(KEYBOARDS[id].name)
	return tr(FAMILY_NAMES[pad_family(int(id.substr(3)))])


## Підпис кнопки дії (X) для пристрою слота: для підказки над героєм.
func action_label(slot: int) -> String:
	var id := slots[slot]
	if KEYBOARDS.has(id):
		return KEYBOARDS[id].action_label
	if id.begins_with("pad"):
		return pad_button_label(int(id.substr(3)), JOY_BUTTON_X)
	return ""


## Підказка, як приєднатися: кнопки підключених, але ще не зайнятих геймпадів + клавіатура.
func join_hint() -> String:
	var parts: Array[String] = []
	for d in Input.get_connected_joypads():
		if slots.has("pad%d" % d):
			continue
		var label := pad_button_label(d, JOY_BUTTON_A)
		if not parts.has(label):
			parts.append(label)
	for id: String in KEYBOARDS:
		if not slots.has(id):
			parts.append(KEYBOARDS[id].jump_label)
	return " / ".join(parts)


func pad_button_label(device: int, button: JoyButton) -> String:
	var labels: Array = BUTTON_LABELS[pad_family(device)]
	match button:
		JOY_BUTTON_A: return labels[0]
		JOY_BUTTON_B: return labels[1]
		JOY_BUTTON_X: return labels[2]
		JOY_BUTTON_Y: return labels[3]
		JOY_BUTTON_BACK: return labels[4]
	return "?"


## Визначає тип геймпада за USB vendor id, а якщо його немає — за назвою.
func pad_family(device: int) -> PadFamily:
	var info := Input.get_joy_info(device)
	var vendor := int(str(info.get("vendor_id", "0")))
	match vendor:
		VENDOR_MICROSOFT: return PadFamily.XBOX
		VENDOR_SONY: return PadFamily.PLAYSTATION
		VENDOR_NINTENDO: return PadFamily.NINTENDO
	return family_from_name(Input.get_joy_name(device))


static func family_from_name(raw_name: String) -> PadFamily:
	var n := raw_name.to_lower()
	for key in ["xbox", "xinput", "microsoft"]:
		if key in n:
			return PadFamily.XBOX
	for key in ["playstation", "dualsense", "dualshock", "ps3", "ps4", "ps5", "sony"]:
		if key in n:
			return PadFamily.PLAYSTATION
	for key in ["nintendo", "switch", "pro controller", "joy-con"]:
		if key in n:
			return PadFamily.NINTENDO
	return PadFamily.GENERIC


## Вібрація геймпада гравця (клавіатура ігнорується).
func rumble_slot(slot: int, strength: float, seconds: float) -> void:
	_rumble(slots[slot], strength, seconds)


func _read_all() -> Dictionary:
	var out := {}
	for id: String in KEYBOARDS:
		var map: Dictionary = KEYBOARDS[id]
		var move := (1.0 if _held(map.right) else 0.0) - (1.0 if _held(map.left) else 0.0)
		# Вертикаль клавіатури (для прицілу кидка): клавіша стрибка — вгору, клавіша удару — вниз
		var move_y := (1.0 if _held(map.bump) else 0.0) - (1.0 if _held(map.jump) else 0.0)
		# Клавіші — цифровий напрямок: приціл кидка обертається плавно, а не стрибає між 8 напрямками
		out[id] = {"move_x": move, "move_y": move_y, "jump": _held(map.jump), "bump": _held(map.bump),
				"action": _held(map.action), "ability": _held(map.ability), "aim_digital": true, "dash": _held(map.dash), "leave": false}

	for d in Input.get_connected_joypads():
		var move := _axis(d, JOY_AXIS_LEFT_X)
		var dpad := false # хрестовина, як і клавіші, — цифровий напрямок
		if Input.is_joy_button_pressed(d, JOY_BUTTON_DPAD_LEFT):
			move = -1.0
			dpad = true
		if Input.is_joy_button_pressed(d, JOY_BUTTON_DPAD_RIGHT):
			move = 1.0
			dpad = true
		var move_y := _axis(d, JOY_AXIS_LEFT_Y)
		if Input.is_joy_button_pressed(d, JOY_BUTTON_DPAD_UP):
			move_y = -1.0
			dpad = true
		if Input.is_joy_button_pressed(d, JOY_BUTTON_DPAD_DOWN):
			move_y = 1.0
			dpad = true
		out["pad%d" % d] = {
			"move_x": move,
			"move_y": move_y,
			"jump": Input.is_joy_button_pressed(d, JOY_BUTTON_A),
			"bump": Input.is_joy_button_pressed(d, JOY_BUTTON_B),
			"action": Input.is_joy_button_pressed(d, JOY_BUTTON_X),
			"ability": Input.is_joy_button_pressed(d, JOY_BUTTON_Y),
			"aim_digital": dpad,
			"dash": Input.is_joy_button_pressed(d, JOY_BUTTON_RIGHT_SHOULDER), # RB / R1 / R
			"leave": Input.is_joy_button_pressed(d, JOY_BUTTON_BACK),
		}
	return out


## Вісь стіка з мертвою зоною, розтягнута до -1..1.
func _axis(device: int, axis: JoyAxis) -> float:
	var a := Input.get_joy_axis(device, axis)
	if absf(a) <= DEADZONE:
		return 0.0
	return (a - signf(a) * DEADZONE) / (1.0 - DEADZONE)


func _held(keys: Array) -> bool:
	for k in keys:
		if Input.is_physical_key_pressed(k):
			return true
	return false


func _rumble(id: String, strength: float, seconds: float) -> void:
	if id.begins_with("pad"):
		Input.start_joy_vibration(int(id.substr(3)), strength * 0.5, strength, seconds)
