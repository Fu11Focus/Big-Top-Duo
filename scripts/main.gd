extends Node2D
## Точка входу: симуляція крутиться у _physics_process (рівно 60 разів/с),
## малювання, камера й HUD — у _process з частотою монітора.

const COLORS: Array[Color] = [UiTokens.HERO_HEAVY, UiTokens.HERO_LIGHT]
## Відступ слотів гравців від лівого/правого краю екрана, px: безпечна зона (телевізори обрізають краї).
const HUD_EDGE_X := UiTokens.SPACE_6
## Відступ слотів гравців від верхнього краю екрана, px: та сама безпечна зона.
const HUD_EDGE_TOP := UiTokens.SPACE_6
const ROLE_KEYS := ["hud.role.heavy", "hud.role.light"]
const PX := WorldView.PX_PER_UNIT

var sim: Sim
var input: InputManager
var view: WorldView
var camera: Camera2D
var slot_labels: Array[Label] = []
var help_label: Label
var toast_label: Label
var _toast_time := 0.0
var _shake := 0.0
## Поточна кімната: 0..Rooms.count()-1 — уроки, Rooms.count() — пісочниця (тестова арена).
var room_index := 0
var _next_room_in := -1.0 # відлік до наступної кімнати після виконання номера, с

const NEXT_ROOM_DELAY := 2.0 # скільки секунд святкуємо виконаний номер
const BELL_SHAKE_DROP := 16.0 # гиря, що впала з висоти тайла й більше, гупає: вібрація й трясіння


func _ready() -> void:
	sim = Sim.new(_load_level(room_index))

	input = InputManager.new()
	input.slots_changed.connect(_update_hud)
	add_child(input)
	Input.joy_connection_changed.connect(func(_d, _c): _update_hud())

	view = WorldView.new()
	view.sim = sim
	view.colors = COLORS
	add_child(view)
	_add_atmosphere()

	camera = Camera2D.new()
	camera.position_smoothing_enabled = true
	camera.position_smoothing_speed = 6.0
	add_child(camera)

	_build_hud()
	_update_hud()
	Settings.language_changed.connect(_on_language_changed)
	_start_room(room_index)


## Світло, фон і частинки (лише рендер, сам стежить за зміною кімнати й подіями Sim).
func _add_atmosphere() -> void:
	var atmosphere := Atmosphere.new()
	atmosphere.view = view
	add_child(atmosphere)


func _load_level(index: int) -> LevelData:
	return Rooms.load_room(index) if index < Rooms.count() else LevelData.test_level()


func _room_title(index: int) -> String:
	return tr(Rooms.title_key(index) if index < Rooms.count() else "room.sandbox.title")


func _start_room(index: int) -> void:
	room_index = index
	sim = Sim.new(_load_level(index))
	view.sim = sim
	view.reset()
	_fit_camera_limits()
	camera.position = _camera_focus()
	camera.reset_smoothing()
	_next_room_in = -1.0
	_toast(tr("hud.room_title").format({"number": index + 1, "title": _room_title(index)}), 2.5)


## Межі камери по кімнаті; якщо кімната менша за екран — центруємо її.
func _fit_camera_limits() -> void:
	var size := Vector2(sim.level.width, sim.level.height) * LevelData.TILE * PX
	var screen := get_viewport_rect().size
	var lo := Vector2.ZERO
	var hi := size
	for axis in 2:
		if size[axis] < screen[axis]:
			lo[axis] = (size[axis] - screen[axis]) / 2
			hi[axis] = lo[axis] + screen[axis]
	camera.limit_left = int(lo.x)
	camera.limit_top = int(lo.y)
	camera.limit_right = int(hi.x)
	camera.limit_bottom = int(hi.y)


func _toast(text: String, seconds: float) -> void:
	toast_label.text = text
	_toast_time = seconds


func _unhandled_key_input(event: InputEvent) -> void:
	# Тимчасово: перемикання мови, доки немає меню налаштувань (етап 8)
	if not event.is_pressed() or event.is_echo():
		return
	match (event as InputEventKey).physical_keycode:
		KEY_F2:
			Settings.cycle_language()
		KEY_F3: # тимчасово для розробки: наступна кімната (з пісочницею в кінці)
			_start_room((room_index + 1) % (Rooms.count() + 1))


func _on_language_changed() -> void:
	_update_hud()
	_toast(tr("hud.language_changed").format({"language": tr("lang.name")}), 1.5)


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
			"seesaw":
				if id >= 0: # гиря (id −1) нікого не трусить, лише підкинутого
					input.rumble_slot(id, 0.35, 0.1)
				if e.target != -1:
					# Підкинутому сильніше; впіймав ритм — ще сильніше й трусне камеру
					input.rumble_slot(e.target, 0.95 if e.timed else 0.6, 0.18 if e.timed else 0.12)
					if e.timed:
						_shake = maxf(_shake, 4.0)
			"seesaw_timed":
				input.rumble_slot(id, 0.95, 0.18)
				_shake = maxf(_shake, 4.0)
			"grab":
				input.rumble_slot(id, 0.3, 0.08)
				input.rumble_slot(e.target, 0.3, 0.08)
			"throw":
				input.rumble_slot(id, 0.6, 0.12)
				input.rumble_slot(e.target, 0.4, 0.1)
			"star":
				input.rumble_slot(id, 0.3, 0.08)
			"exit_open":
				_toast(tr("hud.exit_open"), 1.5)
			"room_complete":
				input.rumble_slot(0, 0.5, 0.3)
				input.rumble_slot(1, 0.5, 0.3)
				_toast(tr("hud.room_complete"), NEXT_ROOM_DELAY)
				_next_room_in = NEXT_ROOM_DELAY
			"bump":
				if e.target != -1:
					input.rumble_slot(id, 0.5, 0.1)
					input.rumble_slot(e.target, 0.7, 0.15)
					_shake = maxf(_shake, 6.0)
			"poster_broken":
				input.rumble_slot(id, 0.3, 0.06)
				_shake = maxf(_shake, 4.0)
			"kettlebell_place", "kettlebell_pickup", "kettlebell_drop":
				input.rumble_slot(id, 0.3, 0.08)
			"kettlebell_blocked":
				input.rumble_slot(id, 0.15, 0.05) # короткий слабкий «туп»: гиря не влізла
			"kettlebell_land":
				if e.drop >= BELL_SHAKE_DROP:
					input.rumble_slot(Sim.HEAVY, 0.4, 0.1)
					_shake = maxf(_shake, 3.0)
			"kettlebell_return":
				input.rumble_slot(Sim.HEAVY, 0.5, 0.15)
			"dash":
				input.rumble_slot(id, 0.25, 0.06) # легкий короткий «вжух»
			"whip":
				input.rumble_slot(id, 0.4 if e.hit else 0.15, 0.08)
				if e.target != -1:
					input.rumble_slot(e.target, 0.6, 0.15)


func _process(delta: float) -> void:
	if _next_room_in > 0.0:
		_next_room_in -= delta
		if _next_room_in <= 0.0:
			_start_room((room_index + 1) % Rooms.count())
	view.active = [input.is_active(0), input.is_active(1)]
	view.action_labels = [input.action_label(0), input.action_label(1)]
	camera.position = _camera_focus()
	_shake = move_toward(_shake, 0.0, 40.0 * delta)
	_toast_time = maxf(0.0, _toast_time - delta)
	toast_label.modulate.a = clampf(_toast_time / 0.4, 0.0, 1.0)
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
		label.theme_type_variation = &"HudSlotHeavy" if i == 0 else &"HudSlotLight"
		if i == 0:
			label.position = Vector2(HUD_EDGE_X, HUD_EDGE_TOP)
		else:
			label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
			label.set_anchors_preset(Control.PRESET_TOP_RIGHT)
			label.grow_horizontal = Control.GROW_DIRECTION_BEGIN
			label.offset_right = -HUD_EDGE_X
			label.offset_top = HUD_EDGE_TOP
		hud.add_child(label)
		slot_labels.append(label)

	var help := Label.new()
	help_label = help
	help.theme_type_variation = &"HudHelp"
	help.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	help.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	help.grow_horizontal = Control.GROW_DIRECTION_BOTH
	help.grow_vertical = Control.GROW_DIRECTION_BEGIN
	help.offset_bottom = -16
	hud.add_child(help)

	toast_label = Label.new()
	toast_label.theme_type_variation = &"Toast"
	toast_label.set_anchors_preset(Control.PRESET_CENTER_TOP)
	toast_label.grow_horizontal = Control.GROW_DIRECTION_BOTH
	toast_label.offset_top = 80
	toast_label.modulate.a = 0.0
	hud.add_child(toast_label)


func _update_hud() -> void:
	var hint := input.join_hint()
	help_label.text = tr("hud.help")
	for i in 2:
		var device := input.slot_name(i)
		var role := tr(ROLE_KEYS[i])
		if device != "":
			slot_labels[i].text = tr("hud.slot.joined").format({"role": role, "device": device})
		else:
			slot_labels[i].text = tr("hud.slot.waiting").format({"role": role, "buttons": hint})
