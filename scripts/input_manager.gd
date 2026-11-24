class_name InputManager
extends Node
## Ввід. Кожен "пристрій" (геймпад або половина клавіатури) займає вільний слот
## натисканням кнопки стрибка. Гра бачить лише нейтральний ввід { move_x, jump }.
## Пізніше мережевий гравець стане ще одним джерелом такого самого вводу.
## Клавіші фізичні: працює незалежно від розкладки (укр/англ).

signal slots_changed

const DEADZONE := 0.3
const KEYBOARDS := {
	"kb1": {"name": "Клавіатура (WASD)", "left": [KEY_A], "right": [KEY_D], "jump": [KEY_W, KEY_SPACE]},
	"kb2": {"name": "Клавіатура (стрілки)", "left": [KEY_LEFT], "right": [KEY_RIGHT], "jump": [KEY_UP, KEY_ENTER]},
}

var slots: Array[String] = ["", ""]
var _devices := {}
var _prev := {}
var _prev_escape := false


## Викликати раз на крок симуляції перед читанням вводу.
func poll() -> void:
	var before_slots := slots.duplicate()
	var devices := _read_all()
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
		elif slot != -1 and s.leave and not before.get("leave", false):
			slots[slot] = ""
		_prev[id] = s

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


func player_input(slot: int) -> Dictionary:
	var id := slots[slot]
	var s: Dictionary = _devices.get(id, {})
	# У кадрі приєднання не передаємо стрибок, щоб персонаж не підскакував
	if s.is_empty() or s.get("joined_now", false):
		return {"move_x": 0.0, "jump": false}
	return {"move_x": s.move_x, "jump": s.jump}


func is_active(slot: int) -> bool:
	return slots[slot] != ""


func slot_name(slot: int) -> String:
	var id := slots[slot]
	if id == "":
		return ""
	if KEYBOARDS.has(id):
		return KEYBOARDS[id].name
	return _pad_name(int(id.substr(3)))


func _read_all() -> Dictionary:
	var out := {}
	for id: String in KEYBOARDS:
		var map: Dictionary = KEYBOARDS[id]
		var move := (1.0 if _held(map.right) else 0.0) - (1.0 if _held(map.left) else 0.0)
		out[id] = {"move_x": move, "jump": _held(map.jump), "leave": false}

	for d in Input.get_connected_joypads():
		var ax := Input.get_joy_axis(d, JOY_AXIS_LEFT_X)
		var move := 0.0
		if absf(ax) > DEADZONE:
			move = (ax - signf(ax) * DEADZONE) / (1.0 - DEADZONE)
		if Input.is_joy_button_pressed(d, JOY_BUTTON_DPAD_LEFT):
			move = -1.0
		if Input.is_joy_button_pressed(d, JOY_BUTTON_DPAD_RIGHT):
			move = 1.0
		out["pad%d" % d] = {
			"move_x": move,
			"jump": Input.is_joy_button_pressed(d, JOY_BUTTON_A),
			"leave": Input.is_joy_button_pressed(d, JOY_BUTTON_BACK),
		}
	return out


func _held(keys: Array) -> bool:
	for k in keys:
		if Input.is_physical_key_pressed(k):
			return true
	return false


func _rumble(id: String, strength: float, seconds: float) -> void:
	if id.begins_with("pad"):
		Input.start_joy_vibration(int(id.substr(3)), strength * 0.5, strength, seconds)


func _pad_name(device: int) -> String:
	var raw := Input.get_joy_name(device).to_lower()
	if "xbox" in raw or "xinput" in raw:
		return "Геймпад Xbox"
	if "ps4" in raw or "ps5" in raw or "dualsense" in raw or "dualshock" in raw or "playstation" in raw:
		return "Геймпад PlayStation"
	if "switch" in raw or "pro controller" in raw:
		return "Геймпад Switch Pro"
	return "Геймпад"
