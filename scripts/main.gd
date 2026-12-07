extends Node2D
## Точка входу: симуляція крутиться у _physics_process (рівно 60 разів/с),
## малювання, камера й HUD — у _process з частотою монітора.

const COLORS: Array[Color] = [UiTokens.HERO_HEAVY, UiTokens.HERO_LIGHT]
## Відступ слотів гравців від лівого/правого краю екрана, px: безпечна зона (телевізори обрізають краї).
const HUD_EDGE_X := UiTokens.SPACE_6
## Відступ слотів гравців від верхнього краю екрана, px: та сама безпечна зона.
const HUD_EDGE_TOP := UiTokens.SPACE_6
## Відступ індикатора утримання перезапуску від верхнього краю, px: одразу під тостом.
const RESTART_INDICATOR_TOP := 140.0
## Скільки секунд висить тост «Кімнату перезапущено».
const RESTART_TOAST_TIME := 1.5
## Відступ підпису з seed згенерованої кімнати від нижнього краю, px: на рівні рядка допомоги.
const SEED_LABEL_BOTTOM := 16.0
const ROLE_KEYS := ["hud.role.heavy", "hud.role.light"]
const PX := WorldView.PX_PER_UNIT

## Поточна симуляція (= flow.sim; оновлюється, коли кімната починається заново).
var sim: Sim
## Стан сесії: кімната, пауза, відлік переходу, команди (GameFlow, без вузлів).
var flow: GameFlow
## Звідки беремо кадри (ввід героїв і команди сесії): локально — LocalFrameSource, онлайн — через Lockstep (крок 7).
var frames: FrameSource
var input: InputManager
var view: WorldView
var camera: GameCamera
var edge_markers: EdgeMarkers
var slot_labels: Array[Label] = []
var help_label: Label
var toast_label: Label
var restart_indicator: HoldIndicator
## Seed згенерованої кімнати в куті екрана: гравець може сказати, яку кімнату грав.
var seed_label: Label
## Послідовність кімнат гри (крива складності, RoomSequence): навчальні → пул G і «Живий ключ» → складні ручні.
var sequence: RoomSequence
## Меню паузи з вибором кімнати (Start / P): логіка й малювання.
var menu := RoomMenu.new()
var menu_view: RoomMenuView
var _toast_time := 0.0
var _shake := 0.0
var _kick := Vector2.ZERO # напрямлений поштовх камери (px екрана), гасне сам
## Чи меню паузи зараз тримає гру (RoomMenu.blocks_game) — зміна цього стану стає командою PAUSE / RESUME.
var _menu_blocking := false

const CRATE_SHAKE_DROP := 16.0 # ящик, що впав з висоти тайла й більше, гупає: трясіння камери
const DASH_KICK := 7.0         # ривок легкого: на скільки px екрана кадр смикається в бік ривка
const KICK_DECAY := 14.0       # як швидко поштовх камери повертається на місце (1/с; більше — коротший)
## Для розробника: дописати в кінець послідовності заморожений пул H (ADR-0013) блоком «Архів».
const INCLUDE_FROZEN_POOLS := false


func _ready() -> void:
	var frozen: Array[RoomPool] = []
	if INCLUDE_FROZEN_POOLS:
		frozen = [RoomPool.load_file(RoomPool.GRAPH_HARD_PATH)]
	sequence = RoomSequence.build(RoomPool.load_file(RoomPool.GRAPH_PATH), frozen)
	for e in sequence.errors:
		push_warning(e)
	flow = GameFlow.from_sequence(sequence)
	sim = flow.sim

	input = InputManager.new()
	input.slots_changed.connect(_update_hud)
	input.restart_requested.connect(_request_restart)
	add_child(input)
	frames = LocalFrameSource.new(func() -> Array: return [input.player_input(0), input.player_input(1)])
	Input.joy_connection_changed.connect(func(_d, _c): _update_hud())

	view = WorldView.new()
	view.sim = sim
	view.colors = COLORS
	add_child(view)
	_add_atmosphere()

	camera = GameCamera.new()
	add_child(camera)

	_build_hud()
	_update_hud()
	Settings.language_changed.connect(_on_language_changed)
	_on_room_started()


## Світло, фон і частинки (лише рендер, сам стежить за зміною кімнати й подіями Sim).
func _add_atmosphere() -> void:
	var atmosphere := Atmosphere.new()
	atmosphere.view = view
	add_child(atmosphere)


func _room_title(index: int) -> String:
	if index >= sequence.size():
		return tr("room.sandbox.title")
	return tr(sequence.title_key(index)).format(sequence.title_params(index))


func _is_generated(index: int) -> bool:
	return index < sequence.size() and sequence.is_generated(index)


## Кімната почалась заново (вхід, вибір, перехід, перезапуск): GameFlow уже створив новий Sim, тут лише рендер і HUD.
func _on_room_started() -> void:
	sim = flow.sim
	view.sim = sim
	view.reset()
	camera.snap(_tracked_boxes(), _room_size(), get_viewport_rect().size)
	_kick = Vector2.ZERO
	_update_seed_label()
	_toast(tr("hud.room_title").format({"number": flow.room_index + 1, "title": _room_title(flow.room_index)}), 2.5)


## Перезапуск поточної кімнати (утримання Back / R): команда RESTART на найближчій межі кадру.
func _request_restart() -> void:
	frames.queue_command(NetProtocol.Cmd.RESTART)


## Відгук на перезапуск: вібрація обом і тост поверх назви кімнати.
func _on_restarted() -> void:
	input.rumble_slot(0, 0.3, 0.1)
	input.rumble_slot(1, 0.3, 0.1)
	_toast(tr("hud.room_restarted"), RESTART_TOAST_TIME)


## Розмір кімнати в пікселях світу (для меж камери).
func _room_size() -> Vector2:
	return Vector2(sim.level.width, sim.level.height) * LevelData.TILE * PX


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
		KEY_F3: # тимчасово для розробки: наступна кімната послідовності (з пісочницею в кінці)
			if menu.is_open():
				return # у меню кімнату вибирають зі списку; F3 під ним не діє
			frames.queue_command(NetProtocol.Cmd.SELECT_ROOM, (flow.room_index + 1) % (flow.sandbox_index() + 1))


func _on_language_changed() -> void:
	_update_hud()
	_update_menu_texts()
	_update_seed_label()
	_toast(tr("hud.language_changed").format({"language": tr("lang.name")}), 1.5)


## Тік 60 Гц: меню (локальний UI, його рішення — команди), опитування вводу, кадр із джерела кадрів → GameFlow.
## Поки меню тримає гру, ввід не опитуємо (як і раніше): гравці не приєднуються, перезапуск не спрацьовує.
func _physics_process(_delta: float) -> void:
	if not _update_menu():
		input.poll()
	var frame: Variant = frames.next_frame()
	if frame == null:
		return # онлайн: кадру напарника ще немає — чекаємо
	var result := flow.step_frame(frame)
	if result.room_started:
		_on_room_started()
		if result.restarted:
			_on_restarted()
	if result.stepped:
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
				_toast(tr("hud.room_complete"), GameFlow.NEXT_ROOM_FRAMES * Sim.STEP)
			"bump":
				if e.target != -1:
					input.rumble_slot(id, 0.5, 0.1)
					input.rumble_slot(e.target, 0.7, 0.15)
					_shake = maxf(_shake, 6.0)
			"poster_broken":
				input.rumble_slot(id, 0.3, 0.06)
				_shake = maxf(_shake, 4.0)
			"dash_go": # легкий рушає з завмирання (на спуску — одразу)
				input.rumble_slot(id, 0.4, 0.09) # короткий різкий «вжух»
				_kick = Vector2(DASH_KICK * float(e.dir), 0.0)
			"plate_down":
				if id >= 0:
					input.rumble_slot(id, 0.2, 0.06) # легкий «клац» плити під ногами
			"plate_latch":
				if id >= 0:
					input.rumble_slot(id, 0.45, 0.12) # плита «на один раз» клацнула назавжди
				_shake = maxf(_shake, 2.0)
			"door_open":
				input.rumble_slot(0, 0.12, 0.08)
				input.rumble_slot(1, 0.12, 0.08)
			"door_push":
				if id >= 0:
					input.rumble_slot(id, 0.35, 0.1) # двері (v2) виштовхнули з прорізу
			"fragile_crack":
				if id >= 0:
					input.rumble_slot(id, 0.15, 0.06) # полиця (v2) тріснула під ногами, але тримає
			"fragile_break":
				input.rumble_slot(0, 0.5, 0.15) # полиця (v2) зламалась: відчувають обоє
				input.rumble_slot(1, 0.5, 0.15)
				_shake = maxf(_shake, 5.0)
			"lift_start":
				for r: int in e.riders:
					input.rumble_slot(r, 0.15, 0.06) # ліфт (v2) рушив під ногами
			"lift_stop":
				for r: int in e.riders:
					input.rumble_slot(r, 0.35 if e.blocked else 0.25, 0.08) # доїхав або вперся
			"lift_push":
				if id >= 0:
					input.rumble_slot(id, 0.35, 0.1) # ліфт виштовхнув зі шляху
			"rope_grip":
				input.rumble_slot(id, 0.12, 0.05) # узявся за трос натягу (v2)
			"rope_taut":
				if id >= 0:
					input.rumble_slot(id, 0.25, 0.08) # канат натягнувся в руках
			"rope_slack":
				for r: int in e.riders:
					input.rumble_slot(r, 0.5, 0.15) # канат провис під ногами — падаєш
				if id >= 0 and not (e.riders as Array).is_empty():
					input.rumble_slot(id, 0.3, 0.1) # відпустив, поки напарник ішов
			"crate_land":
				if e.drop >= CRATE_SHAKE_DROP:
					_shake = maxf(_shake, 2.0)
			"whip":
				input.rumble_slot(id, 0.4 if e.hit else 0.15, 0.08)


func _process(delta: float) -> void:
	view.active = [input.is_active(0), input.is_active(1)]
	view.action_labels = [input.action_label(0), input.action_label(1)]
	var tracked := _tracked_players()
	var velocity := Vector2.ZERO
	for p in tracked:
		velocity += Vector2(p.vx, p.vy) * PX / tracked.size()
	camera.follow(_tracked_boxes(), velocity, _room_size(), get_viewport_rect().size, delta)
	_shake = move_toward(_shake, 0.0, 40.0 * delta)
	_kick *= exp(-KICK_DECAY * delta)
	_update_restart_indicator()
	_toast_time = maxf(0.0, _toast_time - delta)
	toast_label.modulate.a = clampf(_toast_time / 0.4, 0.0, 1.0)
	camera.shake(Vector2(randf_range(-1, 1), randf_range(-1, 1)) * _shake + _kick)
	var points: Array[Vector2] = []
	var marker_colors: Array[Color] = []
	for p in tracked:
		points.append(_hero_box(p).get_center())
		marker_colors.append(COLORS[p.id])
	edge_markers.update_markers(points, marker_colors, camera)


func _update_restart_indicator() -> void:
	restart_indicator.progress = input.restart_progress()
	if restart_indicator.visible:
		var screen := get_viewport_rect().size
		restart_indicator.position = Vector2(roundf((screen.x - restart_indicator.size.x) * 0.5), RESTART_INDICATOR_TOP)


## Герої, за якими стежить камера: активні гравці (якщо ніхто не приєднався — обидва).
func _tracked_players() -> Array[Sim.Player]:
	var tracked: Array[Sim.Player] = []
	for p in sim.players:
		if input.is_active(p.id):
			tracked.append(p)
	if tracked.is_empty():
		tracked.assign(sim.players)
	return tracked


## Прямокутник героя в пікселях світу (інтерпольований між кроками Sim).
func _hero_box(p: Sim.Player) -> Rect2:
	return Rect2(view.interpolated_pos(p) * PX, Vector2(p.w, p.h) * PX)


func _tracked_boxes() -> Array[Rect2]:
	var boxes: Array[Rect2] = []
	for p in _tracked_players():
		boxes.append(_hero_box(p))
	return boxes


func _build_hud() -> void:
	var hud := CanvasLayer.new()
	add_child(hud)
	edge_markers = EdgeMarkers.new()
	hud.add_child(edge_markers)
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

	restart_indicator = HoldIndicator.new()
	hud.add_child(restart_indicator)

	seed_label = Label.new()
	seed_label.theme_type_variation = &"HudHelp"
	seed_label.set_anchors_preset(Control.PRESET_BOTTOM_LEFT)
	seed_label.grow_vertical = Control.GROW_DIRECTION_BEGIN
	seed_label.offset_left = HUD_EDGE_X
	seed_label.offset_bottom = -SEED_LABEL_BOTTOM
	hud.add_child(seed_label)

	var menu_layer := CanvasLayer.new()
	menu_layer.layer = hud.layer + 1
	add_child(menu_layer)
	menu_view = RoomMenuView.new()
	menu_layer.add_child(menu_view)
	_update_menu_texts()


## Кадр меню паузи (60 Гц, до вводу гравців). true — гра цього кадру стоїть: меню відкрите або після закриття
## ще тримають якусь його кнопку (RoomMenu.blocks_game). Меню — локальний UI; його рішення стають командами сесії:
## гра стала — PAUSE, знову йде — RESUME, вибір кімнати — SELECT_ROOM. GameFlow на паузі просто не крокує Sim.
func _update_menu() -> bool:
	var action := menu.update(input.menu_buttons(), mini(flow.room_index, sequence.size() - 1), sequence.size())
	match action.type:
		"opened":
			_update_menu_texts()
		"select":
			frames.queue_command(NetProtocol.Cmd.SELECT_ROOM, int(action.room))
	menu_view.show_menu(menu)
	var blocking := menu.blocks_game()
	if blocking != _menu_blocking:
		frames.queue_command(NetProtocol.Cmd.PAUSE if blocking else NetProtocol.Cmd.RESUME)
		_menu_blocking = blocking
	return blocking


## Перекладені тексти меню: пункти паузи, список кімнат послідовності з блоками, підказка з кнопками геймпада.
func _update_menu_texts() -> void:
	if menu_view == null:
		return
	var pause_items: Array[String] = []
	for key in RoomMenu.PAUSE_KEYS:
		pause_items.append(tr(key))
	var pads := Input.get_connected_joypads()
	var pad := pads[0] if not pads.is_empty() else -1
	var hint := tr("menu.hint").format({
		"confirm": input.pad_button_label(pad, JOY_BUTTON_A) if pad >= 0 else "A",
		"back": input.pad_button_label(pad, JOY_BUTTON_B) if pad >= 0 else "B"})
	menu_view.set_texts(tr("menu.pause.title"), tr("menu.rooms.title"), pause_items, hint)
	var items: Array[String] = []
	var blocks: Array[String] = []
	for i in sequence.size():
		items.append(tr("menu.rooms.item").format({"number": i + 1, "title": _room_title(i)}))
		blocks.append(tr(RoomSequence.BLOCK_KEYS[sequence.block(i)]))
	menu_view.set_rooms(items, blocks)


## Назва згенерованої кімнати з seed у куті екрана весь час, поки її граємо; у ручних кімнатах — порожньо.
func _update_seed_label() -> void:
	if seed_label == null:
		return
	seed_label.text = _room_title(flow.room_index) if _is_generated(flow.room_index) else ""


func _update_hud() -> void:
	var hint := input.join_hint()
	help_label.text = tr("hud.help")
	restart_indicator.set_text(tr("hud.restart_hold"))
	for i in 2:
		var device := input.slot_name(i)
		var role := tr(ROLE_KEYS[i])
		if device != "":
			slot_labels[i].text = tr("hud.slot.joined").format({"role": role, "device": device})
		else:
			slot_labels[i].text = tr("hud.slot.waiting").format({"role": role, "buttons": hint})
