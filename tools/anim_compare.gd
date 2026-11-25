extends SceneTree
## Спайк (не продакшн, у гру не вбудовано): порівняння анімації бігу важкого.
## Ліворуч — покадрова з AI-аркуша (art/source/characters/heavy/run-test.png, нарізка
## tools/anim_slice_run.py), праворуч — скелетний HeavyRig у стані бігу. Обидва «біжать на місці»
## на реальному масштабі гри при максимальному зумі камери, підлога й стовпчики тла прокручуються.
##
## Запуск:   godot --path . --script res://tools/anim_compare.gd
## Клавіші:  пробіл — пауза; ←/→ — повільніше/швидше (×0.5 / ×2); 1/2 — масштаб ×1/×2;
##           A — кадри вирівняні / як на аркуші (без вирівнювання); F — темп кадрів: як у скелета / 12 к/с;
##           Esc — вихід.
## Запис:    godot --path . --fixed-fps 60 --script res://tools/anim_compare.gd -- \
##             --capture build/anim_compare/capture [--frames 60] [--zoom 2] [--speed 0.25] [--raw] [--fps12]
##             (додай --resolution 1920x1080 перед --script, щоб кадри були в масштабі 1080p)
##           зберігає кадри в'юпорта (обрізані навколо героїв) у PNG і виходить.
## Тексту на екрані немає навмисно (правило i18n): що де — описано тут.

const FRAMES_DIR := "res://build/anim_compare/frames/"
const FRAME_COUNT := 8
## Масштаб гри: пікселі на одиницю симуляції × максимальний зум камери.
const SCREEN_PX_PER_UNIT := WorldView.PX_PER_UNIT * GameCamera.ZOOM_MAX
## Поле навколо фігури на полотні кадру (tools/anim_slice_run.py, PAD) і висота найвищої фігури, px кадру.
const FRAME_PAD := 12.0
const FRAME_FIG_H := 181.0
## Відстань між героями, px екрана.
const GAP := 360.0
const FLOOR_Y := 640.0

var _speed := 1.0
var _paused := false
var _zoom := 1.0
var _raw := false
var _fps12 := false
var _phase := 0.0          # час покадрової анімації, с

var _stage: Node2D
var _backdrop: RunBackdrop
var _sprite: Sprite2D
var _rig: HeavyRig
var _sim: Sim
var _player: Sim.Player
var _frames := {}          # "aligned"/"raw" → Array[Texture2D]
var _prev_keys := {}

var _capture_dir := ""
var _capture_frames := 60
var _captured := 0
var _warmup := 30


func _initialize() -> void:
	_parse_args()
	RenderingServer.set_default_clear_color(UiTokens.BG_000)
	for mode: String in ["aligned", "raw"]:
		var list: Array[Texture2D] = []
		for i in FRAME_COUNT:
			var path := ProjectSettings.globalize_path(FRAMES_DIR + "%s/run_%d.png" % [mode, i + 1])
			var img := Image.load_from_file(path)
			if img == null:
				printerr("Немає кадрів: спершу tools/anim_slice_run.py (%s)" % path)
				quit(1)
				return
			img.generate_mipmaps()
			list.append(ImageTexture.create_from_image(img))
		_frames[mode] = list

	_stage = Node2D.new()
	root.add_child(_stage)
	_backdrop = RunBackdrop.new()
	_stage.add_child(_backdrop)

	# Скелет: справжній Sim, важкий на землі зі швидкістю бігу
	_sim = Sim.new(LevelData.test_level())
	var idle := {"move_x": 0.0, "jump": false}
	for t in 60:
		_sim.step([idle, idle])
	_sim.bell.holder = -1
	_player = _sim.players[Sim.HEAVY]
	_player.vx = run_speed()
	_rig = HeavyRig.new()
	_rig.scale = Vector2.ONE * SCREEN_PX_PER_UNIT
	_rig.position = Vector2(GAP / 2.0, 0.0)
	_stage.add_child(_rig)

	# Покадрова: той самий зріст, що й у рига в стійці
	_sprite = Sprite2D.new()
	_sprite.centered = false
	_sprite.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	var tex: Texture2D = _frames.aligned[0]
	var rig_h := _rig.visual_rect().size.y * SCREEN_PX_PER_UNIT
	var s := rig_h / FRAME_FIG_H
	_sprite.scale = Vector2(s, s)
	# Якір — низ-центр фігури (над полем) у точці підлоги
	_sprite.position = Vector2(-GAP / 2.0, 0.0) - Vector2(tex.get_width() / 2.0, tex.get_height() - FRAME_PAD) * s
	# Те саме контурне світло, що й у рига (CanvasGroup + hero_rim), щоб порівняння було чесним
	var group := CanvasGroup.new()
	var rim := ShaderMaterial.new()
	rim.shader = HeavyRig.RIM_SHADER
	rim.set_shader_parameter(&"rim_color", HeavyRig.RIM_COLOR)
	rim.set_shader_parameter(&"rim_width", HeavyRig.RIM_WIDTH)
	group.material = rim
	_stage.add_child(group)
	group.add_child(_sprite)
	print("риг: зріст %.0f px; кадри: масштаб %.2f; темп кадрів %.1f к/с; цикл %.3f с" % [
			rig_h, s, sprite_fps(), run_cycle_time()])
	_layout()


func _parse_args() -> void:
	var args := OS.get_cmdline_user_args()
	var i := 0
	while i < args.size():
		match args[i]:
			"--capture":
				_capture_dir = args[i + 1]
				i += 1
			"--frames":
				_capture_frames = args[i + 1].to_int()
				i += 1
			"--zoom":
				_zoom = args[i + 1].to_float()
				i += 1
			"--speed":
				_speed = args[i + 1].to_float()
				i += 1
			"--raw":
				_raw = true
			"--fps12":
				_fps12 = true
		i += 1


static func run_speed() -> float:
	return Sim.BODIES[Sim.HEAVY].run_speed


## Тривалість повного циклу скелета (два кроки), с.
static func run_cycle_time() -> float:
	return HeavyRig.RUN_CYCLE_UNITS / run_speed()


## Темп кадрів аркуша: 8 кадрів на цикл скелета, або фіксовані 12 к/с.
func sprite_fps() -> float:
	return 12.0 if _fps12 else FRAME_COUNT / run_cycle_time()


func _layout() -> void:
	var vp := root.get_visible_rect().size
	_stage.scale = Vector2.ONE * _zoom
	_stage.position = Vector2(vp.x / 2.0, FLOOR_Y if _zoom <= 1.0 else vp.y / 2.0 + 90.0 * _zoom)


func _process(delta: float) -> bool:
	_handle_keys()
	var dt := 0.0 if _paused else delta * _speed
	_phase += dt
	var list: Array = _frames["raw" if _raw else "aligned"]
	_sprite.texture = list[int(floor(_phase * sprite_fps())) % FRAME_COUNT]
	_rig.animate(_sim, _player, dt)
	_backdrop.scroll += run_speed() * SCREEN_PX_PER_UNIT * dt
	_backdrop.queue_redraw()
	if _capture_dir != "":
		return _capture()
	return false


func _capture() -> bool:
	if _warmup > 0:
		_warmup -= 1
		return false
	DirAccess.make_dir_recursive_absolute(_capture_dir)
	var img := root.get_texture().get_image()
	if img.get_format() != Image.FORMAT_RGBA8:
		img.convert(Image.FORMAT_RGBA8)
	# Обрізка навколо героїв: частки в'юпорта, бо розмір вікна може відрізнятися від 1920×1080
	var sz := Vector2(img.get_width(), img.get_height())
	var r := Rect2(sz * Vector2(0.3, 0.38), sz * Vector2(0.4, 0.3)) if _zoom <= 1.0 \
			else Rect2(sz * Vector2(0.2, 0.15), sz * Vector2(0.6, 0.7))
	img = img.get_region(Rect2i(r))
	img.save_png("%s/f_%03d.png" % [_capture_dir, _captured])
	_captured += 1
	return _captured >= _capture_frames


func _handle_keys() -> void:
	if _pressed(KEY_SPACE):
		_paused = not _paused
	if _pressed(KEY_LEFT):
		_speed = maxf(0.125, _speed * 0.5)
	if _pressed(KEY_RIGHT):
		_speed = minf(2.0, _speed * 2.0)
	if _pressed(KEY_1):
		_zoom = 1.0
		_layout()
	if _pressed(KEY_2):
		_zoom = 2.0
		_layout()
	if _pressed(KEY_A):
		_raw = not _raw
	if _pressed(KEY_F):
		_fps12 = not _fps12
	if _pressed(KEY_ESCAPE):
		quit()


## Натиснуто в цьому кадрі (фізична клавіша, перехід із відпущеної).
func _pressed(key: Key) -> bool:
	var down := Input.is_physical_key_pressed(key)
	var was: bool = _prev_keys.get(key, false)
	_prev_keys[key] = down
	return down and not was


## Тло: темна сцена, підлога з рисками й далекі стовпчики (паралакс), що їдуть ліворуч.
class RunBackdrop extends Node2D:
	var scroll := 0.0

	func _draw() -> void:
		var half := 1400.0
		# Далекі стовпчики «шапіто» — повільніше, ніж підлога
		var far := fmod(scroll * 0.35, 220.0)
		var x := -half - far
		while x < half:
			draw_rect(Rect2(x, -520.0, 26.0, 520.0), UiTokens.BG_200)
			x += 220.0
		# Підлога
		draw_rect(Rect2(-half, 0.0, half * 2.0, 400.0), UiTokens.BG_100)
		draw_line(Vector2(-half, 0.0), Vector2(half, 0.0), UiTokens.INK_300, 2.0)
		var near := fmod(scroll, 96.0)
		x = -half - near
		while x < half:
			draw_line(Vector2(x, 2.0), Vector2(x - 30.0, 40.0), UiTokens.BG_300, 6.0)
			x += 96.0
