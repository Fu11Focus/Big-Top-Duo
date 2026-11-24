extends Node2D
## Точка входу: симуляція крутиться у _physics_process (рівно 60 разів/с),
## малювання, камера й HUD — у _process з частотою монітора.

const COLORS: Array[Color] = [Color("ff7a45"), Color("2de2e6")]
const ROLE_NAMES := ["Важкий", "Легкий"]
const PX := WorldView.PX_PER_UNIT

var sim: Sim
var input: InputManager
var view: WorldView
var camera: Camera2D
var slot_labels: Array[Label] = []
var _shake := 0.0


func _ready() -> void:
	sim = Sim.new(LevelData.test_level())

	input = InputManager.new()
	input.slots_changed.connect(_update_hud)
	add_child(input)
	Input.joy_connection_changed.connect(func(_d, _c): _update_hud())

	view = WorldView.new()
	view.sim = sim
	view.colors = COLORS
	add_child(view)

	camera = Camera2D.new()
	camera.limit_left = 0
	camera.limit_top = 0
	camera.limit_right = int(sim.level.width * LevelData.TILE * PX)
	camera.limit_bottom = int(sim.level.height * LevelData.TILE * PX)
	camera.position_smoothing_enabled = true
	camera.position_smoothing_speed = 6.0
	add_child(camera)
	camera.position = _camera_focus()
	camera.reset_smoothing()

	_build_hud()
	_update_hud()


func _physics_process(_delta: float) -> void:
	input.poll()
	sim.step([input.player_input(0), input.player_input(1)])
	view.on_events(sim.events)
	_feedback(sim.events)


## Вібрація й трясіння камери у відповідь на події симуляції.
func _feedback(events: Array[Dictionary]) -> void:
	for e in events:
		var id: int = e.id
		match e.type:
			"land":
				if e.heavy:
					input.rumble_slot(id, 0.6 if id == Sim.HEAVY else 0.35, 0.12)
					if id == Sim.HEAVY:
						_shake = maxf(_shake, 10.0)
			"land_on_partner":
				input.rumble_slot(id, 0.25, 0.08)
				var partner := 1 - id
				input.rumble_slot(partner, 0.45, 0.1)
			"fell":
				input.rumble_slot(id, 0.8, 0.25)


func _process(delta: float) -> void:
	view.active = [input.is_active(0), input.is_active(1)]
	camera.position = _camera_focus()
	_shake = move_toward(_shake, 0.0, 40.0 * delta)
	camera.offset = Vector2(randf_range(-1, 1), randf_range(-1, 1)) * _shake


## Середина між активними героями (на етапі 7 камера стане розумнішою).
func _camera_focus() -> Vector2:
	var tracked := sim.players.filter(func(p): return input.is_active(p.id))
	if tracked.is_empty():
		tracked = sim.players
	var sum := Vector2.ZERO
	for p in tracked:
		sum += view.interpolated_pos(p) + Vector2(p.w / 2, p.h / 2)
	return sum / tracked.size() * PX


func _build_hud() -> void:
	var hud := CanvasLayer.new()
	add_child(hud)
	for i in 2:
		var label := Label.new()
		label.add_theme_font_size_override("font_size", 30)
		label.add_theme_color_override("font_color", COLORS[i].lightened(0.2))
		label.add_theme_constant_override("outline_size", 8)
		label.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.7))
		if i == 0:
			label.position = Vector2(28, 20)
		else:
			label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
			label.set_anchors_preset(Control.PRESET_TOP_RIGHT)
			label.grow_horizontal = Control.GROW_DIRECTION_BEGIN
			label.offset_right = -28
			label.offset_top = 20
		hud.add_child(label)
		slot_labels.append(label)

	var help := Label.new()
	help.text = "Рух: стік / хрестовина · A/D · ←/→      Стрибок: нижня кнопка · W/Space · ↑/Enter      Вийти: Back · Скинути: Esc"
	help.add_theme_font_size_override("font_size", 20)
	help.add_theme_color_override("font_color", Color(1, 1, 1, 0.45))
	help.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	help.grow_horizontal = Control.GROW_DIRECTION_BOTH
	help.grow_vertical = Control.GROW_DIRECTION_BEGIN
	help.offset_bottom = -16
	hud.add_child(help)


func _update_hud() -> void:
	var hint := input.join_hint()
	for i in 2:
		var n := input.slot_name(i)
		var role: String = ROLE_NAMES[i]
		slot_labels[i].text = "%s — %s" % [role, n] if n != "" else "%s — натисни %s" % [role, hint]
