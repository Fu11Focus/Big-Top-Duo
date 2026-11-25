extends SceneTree
## Діагностика геймпадів (інструмент розробника, не частина гри; текст не перекладається).
## Показує в консолі й у вікні всі підключені геймпади: id, назву, GUID, get_joy_info,
## і в реальному часі — натиснуті кнопки та відхилені осі кожного id.
## Запуск (з вікном: headless геймпадів не бачить): godot --path . --script res://tools/joypads.gd
## Закрити: Esc або закрити вікно.

## Відхилення осі, з якого вона вважається «рухається» (щоб не друкувати шум стіка).
const AXIS_SHOWN := 0.2

var _label := Label.new()
var _last_state := {}


func _initialize() -> void:
	root.title = "Duo: joypads"
	var bg := ColorRect.new()
	bg.color = Color(0.08, 0.08, 0.1)
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.add_child(bg)
	_label.position = Vector2(16, 16)
	_label.add_theme_font_size_override("font_size", 18)
	root.add_child(_label)
	Input.joy_connection_changed.connect(_on_connection_changed)
	_print_devices()


func _on_connection_changed(device: int, connected: bool) -> void:
	print("[joypads] пристрій %d %s" % [device, "підключено" if connected else "відключено"])
	_print_devices()


func _print_devices() -> void:
	var pads := Input.get_connected_joypads()
	print("[joypads] підключено пристроїв: %d" % pads.size())
	for d in pads:
		print("  " + _describe(d))


func _describe(d: int) -> String:
	return "id=%d name=\"%s\" guid=%s info=%s" % [d, Input.get_joy_name(d), Input.get_joy_guid(d), Input.get_joy_info(d)]


func _state(d: int) -> String:
	var parts: Array[String] = []
	for b in JOY_BUTTON_MAX:
		if Input.is_joy_button_pressed(d, b):
			parts.append("btn%d" % b)
	for a in JOY_AXIS_MAX:
		var v := Input.get_joy_axis(d, a)
		if absf(v) >= AXIS_SHOWN:
			parts.append("axis%d=%.2f" % [a, v])
	return " ".join(parts) if not parts.is_empty() else "-"


func _process(_delta: float) -> bool:
	if Input.is_physical_key_pressed(KEY_ESCAPE):
		return true
	var pads := Input.get_connected_joypads()
	var lines: Array[String] = ["Геймпадів: %d   (Esc — вихід)" % pads.size(), ""]
	for d in pads:
		var state := _state(d)
		lines.append(_describe(d))
		lines.append("    натиснуто: " + state)
		lines.append("")
		# У консоль — лише зміни стану, щоб лог було зручно скопіювати
		if _last_state.get(d, "") != state:
			_last_state[d] = state
			print("[joypads] id=%d: %s" % [d, state])
	_label.text = "\n".join(lines)
	return false
