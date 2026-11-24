extends Node2D
## Точка входу: симуляція крутиться у _physics_process (рівно 60 разів/с),
## малювання і камера — у _process з частотою монітора.

const COLORS: Array[Color] = [Color("ff8a3d"), Color("3dc8ff")]

var sim: Sim
var input: InputManager
var view: WorldView
var camera: Camera2D
var slot_labels: Array[Label] = []


func _ready() -> void:
	sim = Sim.new(LevelData.test_level())

	input = InputManager.new()
	input.slots_changed.connect(_update_hud)
	add_child(input)

	view = WorldView.new()
	view.sim = sim
	view.colors = COLORS
	add_child(view)

	camera = Camera2D.new()
	camera.limit_left = 0
	camera.limit_top = 0
	camera.limit_right = sim.level.width * LevelData.TILE
	camera.limit_bottom = sim.level.height * LevelData.TILE
	camera.position_smoothing_enabled = true
	camera.position_smoothing_speed = 8.0
	add_child(camera)
	camera.position = _camera_focus()
	camera.reset_smoothing()

	_build_hud()
	_update_hud()


func _physics_process(_delta: float) -> void:
	input.poll()
	sim.step([input.player_input(0), input.player_input(1)])


func _process(_delta: float) -> void:
	view.active = [input.is_active(0), input.is_active(1)]
	# Камера дивиться на середину між гравцями (на етапі 6 стане розумнішою)
	camera.position = _camera_focus()
	view.queue_redraw()


func _camera_focus() -> Vector2:
	var tracked := sim.players.filter(func(p): return input.is_active(p.id))
	if tracked.is_empty():
		tracked = sim.players
	var sum := Vector2.ZERO
	for p in tracked:
		sum += Vector2(p.x + p.w / 2, p.y + p.h / 2)
	return sum / tracked.size()


func _build_hud() -> void:
	var hud := CanvasLayer.new()
	add_child(hud)
	for i in 2:
		var label := Label.new()
		label.add_theme_font_size_override("font_size", 10)
		label.add_theme_color_override("font_color", COLORS[i].lightened(0.3))
		label.add_theme_constant_override("outline_size", 3)
		label.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.8))
		label.position = Vector2(6, 4)
		if i == 1:
			label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
			label.anchor_left = 1.0
			label.anchor_right = 1.0
			label.offset_left = -240
			label.offset_right = -6
			label.offset_top = 4
		hud.add_child(label)
		slot_labels.append(label)

	var help := Label.new()
	help.text = "P1: WASD + Space · P2: стрілки + Enter · геймпад: стік/хрестовина + A · Back — вийти"
	help.add_theme_font_size_override("font_size", 8)
	help.add_theme_color_override("font_color", Color(1, 1, 1, 0.5))
	help.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	help.grow_horizontal = Control.GROW_DIRECTION_BOTH
	help.grow_vertical = Control.GROW_DIRECTION_BEGIN
	help.offset_bottom = -3
	hud.add_child(help)


func _update_hud() -> void:
	for i in 2:
		var n := input.slot_name(i)
		slot_labels[i].text = "Гравець %d: %s" % [i + 1, n if n != "" else "натисни A або стрибок"]
