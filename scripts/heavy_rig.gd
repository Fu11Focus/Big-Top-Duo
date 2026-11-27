class_name HeavyRig
extends Node2D
## Скелетний риг важкого акробата: частини з аркуша (assets/characters/heavy/, нарізка
## tools/process_parts.py) на кістках Skeleton2D/Bone2D і процедурний аніматор.
## Суто рендер: читає стан Sim, нічого в ньому не змінює (детермінізм не зачіпає).
##
## Початок координат рига — середина низу хітбокса (підлога під ногами). WorldView ставить
## позицію (інтерполяцію), масштаб (squash & stretch і дзеркалення за facing) і прозорість.
## Арт намальований обличчям праворуч.
##
## Кістки: корінь у тазі (hips) → тулуб (torso) → голова, плечі → передпліччя → кисті;
## таз → стегна → гомілки → стопи. Частини малює CanvasGroup у порядку шарів (LAYERS):
## дальні кінцівки позаду, ближні попереду; група складає їх в одне зображення, тож
## напівпрозорість неактивного слота не просвічує на стиках частин.

const PARTS_DIR := "res://assets/characters/heavy/"
const RIM_SHADER := preload("res://assets/shaders/hero_rim.gdshader")

## Анімації тіла (ноги, корпус) — від того, чи стоїть і як рухається.
const ANIM_IDLE := &"idle"
const ANIM_RUN := &"run"
const ANIM_JUMP := &"jump"
const ANIM_FALL := &"fall"
## Анімації рук: поверх анімації тіла, коли руки чимось зайняті.
const ARMS_FREE := &"free"   # руки рухаються з тілом
const ARMS_AIM := &"aim"     # тримає легкого над головою й цілиться
const ARMS_BELL := &"bell"   # несе гирю перед собою
const ARMS_CARRY := &"carry" # легкий стоїть на голові: руки трохи вгору, страхує
const ARMS_ROPE := &"rope"   # тримає канат (v2): руки вперед до каната, відхилився назад, ноги впираються

## Висота тулуба в одиницях симуляції — задає масштаб усього рига (решта частин — у пропорції
## аркуша). 6.3 — силует трохи вищий за хітбокс 12×18 (≈20 од.): у профіль важкий вужчий
## за хітбокс, тож зростом добираємо читабельність.
const TORSO_UNITS := 6.3
## Голова на аркуші завелика відносно тулуба (порівняно з модельним аркушем) — зменшуємо тут.
const HEAD_SCALE := 0.74
## Контурне світло навколо силуету (art-direction: герої найяскравіші, з легким контурним світлом):
## теплий золотий, товщина в пікселях екрана.
const RIM_COLOR := Color(UiTokens.GOLD, 0.7)
const RIM_WIDTH := 1.4
## Дальня кисть — та сама відкрита долоня, що й ближня, лише в тіні.
const FAR_TINT := Color(0.82, 0.8, 0.86)

## Швидкість (од./с), з якої вважаємо, що біжить, а не стоїть.
const RUN_MIN_SPEED := 6.0
## Скільки одиниць пробігає за повний цикл кроків (два кроки). Більше — повільніше перебирає ногами.
const RUN_CYCLE_UNITS := 30.0
## Дихання в стійці: скільки вдихів за секунду і наскільки «роздувається» тулуб.
const BREATH_RATE := 0.45
const BREATH_AMOUNT := 0.025
## Як швидко поза тягнеться до потрібної (більше — різкіші переходи між анімаціями).
const POSE_BLEND := 20.0
## Приземлення: скільки секунд триває присід і за якої швидкості падіння він найглибший.
const LAND_TIME := 0.32
const LAND_SPEED_FULL := 420.0
## Удар пузом: скільки секунд триває рух «пузо вперед, плечі назад».
const BUMP_TIME := 0.38

## Частини: текстура, шар, точка обертання (pivot) і кінець (end) в частках розміру текстури.
## Для кінцівок кість іде від pivot до end (end — суглоб наступної частини), спрайт повертається так,
## щоб ця вісь дивилась уздовж кістки. Решта (таз, тулуб, голова, стопи) не повертаються,
## а точки кріплення дітей задає socket — у частках розміру текстури батька.
const BONES: Array[Dictionary] = [
	{"name": "hips", "parent": "", "tex": "hips", "pivot": Vector2(0.5, 0.1)},
	{"name": "torso", "parent": "hips", "socket": Vector2(0.5, 0.2), "tex": "torso", "pivot": Vector2(0.53, 0.93)},
	{"name": "head", "parent": "torso", "socket": Vector2(0.45, 0.1), "tex": "head", "pivot": Vector2(0.5, 0.87),
			"scale": HEAD_SCALE},
	{"name": "upper_arm_near", "parent": "torso", "socket": Vector2(0.24, 0.27), "tex": "upper_arm_near",
			"pivot": Vector2(0.51, 0.18), "end": Vector2(0.49, 0.84)},
	{"name": "forearm_near", "parent": "upper_arm_near", "tex": "forearm_near",
			"pivot": Vector2(0.4, 0.18), "end": Vector2(0.78, 0.89)},
	{"name": "hand_near", "parent": "forearm_near", "tex": "fist_near",
			"pivot": Vector2(0.17, 0.5), "end": Vector2(0.86, 0.5)},
	{"name": "upper_arm_far", "parent": "torso", "socket": Vector2(0.7, 0.24), "tex": "upper_arm_far",
			"pivot": Vector2(0.51, 0.18), "end": Vector2(0.49, 0.84)},
	{"name": "forearm_far", "parent": "upper_arm_far", "tex": "forearm_far",
			"pivot": Vector2(0.5, 0.18), "end": Vector2(0.55, 0.91)},
	{"name": "hand_far", "parent": "forearm_far", "tex": "fist_far",
			"pivot": Vector2(0.17, 0.5), "end": Vector2(0.86, 0.5)},
	{"name": "thigh_near", "parent": "hips", "socket": Vector2(0.64, 0.55), "tex": "thigh_near",
			"pivot": Vector2(0.57, 0.15), "end": Vector2(0.43, 0.89)},
	{"name": "shin_near", "parent": "thigh_near", "tex": "shin_near",
			"pivot": Vector2(0.5, 0.13), "end": Vector2(0.52, 0.95)},
	{"name": "foot_near", "parent": "shin_near", "tex": "foot_near", "pivot": Vector2(0.32, 0.3)},
	{"name": "thigh_far", "parent": "hips", "socket": Vector2(0.36, 0.52), "tex": "thigh_far",
			"pivot": Vector2(0.55, 0.15), "end": Vector2(0.44, 0.89)},
	{"name": "shin_far", "parent": "thigh_far", "tex": "shin_far",
			"pivot": Vector2(0.5, 0.13), "end": Vector2(0.5, 0.95)},
	{"name": "foot_far", "parent": "shin_far", "tex": "foot_far", "pivot": Vector2(0.32, 0.3)},
]
## Порядок малювання, від найдальшого до найближчого. Стопа позаду гомілки: халява стопи ховається
## під зрізом гомілки-чобота, і шов на щиколотці не видно.
const LAYERS: Array[String] = [
	"forearm_far", "hand_far", "upper_arm_far",
	"thigh_far", "foot_far", "shin_far",
	"hips",
	"thigh_near", "foot_near", "shin_near",
	"head", "torso",
	"forearm_near", "hand_near", "upper_arm_near",
]
## Підошва стопи (п'ята й носок) у частках текстури стопи: нею риг стоїть на підлозі.
const SOLE: Array[Vector2] = [Vector2(0.06, 0.95), Vector2(0.96, 0.95)]
## Відкрита долоня (для пози «руки вгору»): точки як у кулака.
const OPEN_HAND := {"tex": "hand_open", "pivot": Vector2(0.17, 0.5), "end": Vector2(0.92, 0.45)}

var _body: Node2D          # масштаб «пікселі текстур → одиниці симуляції»
var _skeleton: Skeleton2D
var _group: CanvasGroup
var _bones := {}           # ім'я → Bone2D
var _sprites := {}         # ім'я → Sprite2D
var _offsets := {}         # ім'я → Transform2D спрайта в просторі своєї кістки
var _fists := {}           # ім'я кисті → [кулак, долоня] (Texture2D)
var _open_offset := Transform2D.IDENTITY
var _fist_offsets := {}
var _hip_height := 0.0     # висота тазу над підлогою в стійці, px текстур

## Стан аніматора (лише рендер).
var _pose := {}            # ім'я кістки → поточний кут, рад
var _time := 0.0
var _run_phase := 0.0
var _land_t := 1.0         # час від приземлення, с (≥ LAND_TIME — не присідає)
var _land_k := 0.0         # глибина присіду, 0..1
var _bump_t := 1.0         # час від удару пузом, с
var _hips_y := 0.0         # висота тазу (y донизу) у просторі рига, px текстур
var _open_hands := false


func _init() -> void:
	_body = Node2D.new()
	add_child(_body)
	_skeleton = Skeleton2D.new()
	_body.add_child(_skeleton)
	_group = CanvasGroup.new()
	# Частини зменшуються в 2–3 рази: без mip-рівнів дрібні деталі мерехтять
	_group.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	var rim := ShaderMaterial.new()
	rim.shader = RIM_SHADER
	rim.set_shader_parameter(&"rim_color", RIM_COLOR)
	rim.set_shader_parameter(&"rim_width", RIM_WIDTH)
	_group.material = rim
	_body.add_child(_group)
	_build()


## Чи всі частини на місці (для тестів і запасного варіанта у WorldView).
static func parts_available() -> bool:
	for b in BONES:
		if not ResourceLoader.exists(PARTS_DIR + str(b.tex) + ".png"):
			return false
	return ResourceLoader.exists(PARTS_DIR + str(OPEN_HAND.tex) + ".png")


## Анімація тіла від стану героя. Чиста функція: лише читає стан Sim.
static func body_anim(p: Sim.Player) -> StringName:
	if p.held_by != -1 or not p.on_ground:
		return ANIM_JUMP if p.vy < 0.0 else ANIM_FALL
	if absf(p.vx) > RUN_MIN_SPEED:
		return ANIM_RUN
	return ANIM_IDLE


## Чим зайняті руки. Чиста функція: лише читає стан Sim.
static func arms_anim(sim: Sim, p: Sim.Player) -> StringName:
	if p.aiming:
		return ARMS_AIM
	if p.grip_rope != -1:
		return ARMS_ROPE
	if sim.bell.holder == p.id:
		return ARMS_BELL
	if sim.rider_of(p) != -1:
		return ARMS_CARRY
	return ARMS_FREE


func bone(bone_name: String) -> Bone2D:
	return _bones.get(bone_name)


func bone_names() -> Array:
	return _bones.keys()


## Скільки одиниць симуляції в пікселі текстури частин.
func units_per_px() -> float:
	return _body.scale.x


## Найнижча точка підошов у просторі рига, од. симуляції (0 — стоїть на підлозі).
func sole_y() -> float:
	return (bone("hips").position.y + _lowest_sole()) * units_per_px()


## Обрис усіх частин у просторі рига (без дзеркалення й squash), од. симуляції.
func visual_rect() -> Rect2:
	var r := Rect2()
	var first := true
	for n in _sprites:
		var spr: Sprite2D = _sprites[n]
		var size := spr.texture.get_size()
		for corner: Vector2 in [Vector2.ZERO, Vector2(size.x, 0.0), size, Vector2(0.0, size.y)]:
			var pt := spr.transform * corner * units_per_px()
			if first:
				r = Rect2(pt, Vector2.ZERO)
				first = false
			else:
				r = r.expand(pt)
	return r


## Прозорість усього рига разом (неактивний слот), без просвічування стиків.
func set_alpha(a: float) -> void:
	_group.self_modulate.a = a


## Нова кімната: скидає анімацію в стійку.
func reset() -> void:
	_land_t = LAND_TIME
	_bump_t = BUMP_TIME
	_hips_y = -_hip_height
	_run_phase = 0.0
	for n in _bones:
		_pose[n] = 0.0


## Події симуляції для цього героя: приземлення і удар пузом.
func on_events(events: Array[Dictionary], id: int) -> void:
	for e in events:
		if int(e.id) != id:
			continue
		match e.type:
			"land", "land_on_partner":
				_land_t = 0.0
				_land_k = clampf(float(e.speed) / LAND_SPEED_FULL, 0.25, 1.0)
			"bump":
				_bump_t = 0.0


## Кадр анімації: поза від стану героя, плавний перехід, кістки → спрайти, ноги на підлогу.
func animate(sim: Sim, p: Sim.Player, delta: float) -> void:
	_time += delta
	_land_t += delta
	_bump_t += delta
	var body := body_anim(p)
	var arms := arms_anim(sim, p)
	if body == ANIM_RUN:
		_run_phase = fmod(_run_phase + absf(p.vx) * delta / RUN_CYCLE_UNITS * TAU, TAU)
	var target := target_pose(body, arms)
	var k := 1.0 - exp(-POSE_BLEND * delta)
	for n in target:
		_pose[n] = lerpf(_pose.get(n, 0.0), target[n], k)
	_set_open_hands(arms == ARMS_AIM or arms == ARMS_CARRY or (arms == ARMS_FREE and body == ANIM_FALL))
	var breath := sin(_time * BREATH_RATE * TAU) * BREATH_AMOUNT if body == ANIM_IDLE else 0.0
	_apply_pose(breath)
	# На опорі стоїть підошвою на підлозі (присід опускає таз); у повітрі таз плавно
	# повертається на висоту стійки
	if p.on_ground and p.held_by == -1:
		_hips_y = -_lowest_sole()
	else:
		_hips_y = lerpf(_hips_y, -_hip_height, k)
	bone("hips").position.y = _hips_y
	_sync_sprites()


## Цільова поза: кути кісток у радіанах. Додатний кут повертає кість за годинниковою стрілкою:
## опущена кінцівка йде назад, тулуб і голова нахиляються вперед. fwd() — «уперед на N°».
func target_pose(body: StringName, arms: StringName) -> Dictionary:
	var q := {}
	for n in _bones:
		q[n] = 0.0
	match body:
		ANIM_IDLE:
			var b := sin(_time * BREATH_RATE * TAU)
			q.thigh_near = fwd(4.0)
			q.thigh_far = fwd(-3.0)
			q.shin_near = fwd(-3.0)
			q.upper_arm_near = fwd(-4.0 + 2.0 * b)
			q.forearm_near = fwd(14.0)
			q.upper_arm_far = fwd(8.0 - 2.0 * b)
			q.forearm_far = fwd(18.0)
			q.head = deg_to_rad(-1.5 * b)
		ANIM_RUN:
			var s := sin(_run_phase)
			var c := cos(_run_phase)
			q.torso = deg_to_rad(9.0)
			q.head = deg_to_rad(-6.0)
			q.thigh_near = fwd(34.0 * s)
			q.thigh_far = fwd(-34.0 * s)
			q.shin_near = fwd(-(12.0 + 60.0 * maxf(0.0, c)))
			q.shin_far = fwd(-(12.0 + 60.0 * maxf(0.0, -c)))
			q.upper_arm_near = fwd(-40.0 * s)
			q.upper_arm_far = fwd(40.0 * s)
			q.forearm_near = fwd(80.0)
			q.forearm_far = fwd(80.0)
		ANIM_JUMP:
			q.thigh_near = fwd(60.0)
			q.shin_near = fwd(-85.0)
			q.thigh_far = fwd(20.0)
			q.shin_far = fwd(-55.0)
			q.upper_arm_near = fwd(165.0)
			q.forearm_near = fwd(15.0)
			q.upper_arm_far = fwd(155.0)
			q.forearm_far = fwd(20.0)
			q.head = deg_to_rad(-8.0)
		ANIM_FALL:
			q.thigh_near = fwd(22.0)
			q.shin_near = fwd(-25.0)
			q.thigh_far = fwd(-8.0)
			q.shin_far = fwd(-35.0)
			q.upper_arm_near = fwd(115.0)
			q.forearm_near = fwd(25.0)
			q.upper_arm_far = fwd(85.0)
			q.forearm_far = fwd(30.0)
			q.head = deg_to_rad(6.0)
	# Приземлення: присід, сила від швидкості падіння
	var land := 0.0
	if body != ANIM_JUMP and body != ANIM_FALL and _land_t < LAND_TIME:
		land = _land_k * pow(1.0 - _land_t / LAND_TIME, 2.0)
	if land > 0.0:
		q.thigh_near = lerpf(q.thigh_near, fwd(55.0), land)
		q.thigh_far = lerpf(q.thigh_far, fwd(40.0), land)
		q.shin_near = lerpf(q.shin_near, fwd(-95.0), land)
		q.shin_far = lerpf(q.shin_far, fwd(-85.0), land)
		q.torso = lerpf(q.torso, deg_to_rad(20.0), land)
		q.head = lerpf(q.head, deg_to_rad(-14.0), land)
		q.upper_arm_near = lerpf(q.upper_arm_near, fwd(30.0), land)
		q.upper_arm_far = lerpf(q.upper_arm_far, fwd(40.0), land)
	# Удар пузом: таз і пузо вперед, плечі й руки назад
	if _bump_t < BUMP_TIME:
		var bump := 1.0 - pow(_bump_t / BUMP_TIME, 2.0)
		q.torso = lerpf(q.torso, deg_to_rad(-20.0), bump)
		q.head = lerpf(q.head, deg_to_rad(-6.0), bump)
		q.hips = lerpf(q.hips, deg_to_rad(-6.0), bump)
		q.upper_arm_near = lerpf(q.upper_arm_near, fwd(-40.0), bump)
		q.upper_arm_far = lerpf(q.upper_arm_far, fwd(-30.0), bump)
		q.forearm_near = lerpf(q.forearm_near, fwd(25.0), bump)
		q.forearm_far = lerpf(q.forearm_far, fwd(25.0), bump)
	# Руки, зайняті реквізитом чи напарником
	match arms:
		ARMS_AIM:
			q.torso = deg_to_rad(-5.0)
			q.upper_arm_near = fwd(172.0)
			q.forearm_near = fwd(10.0)
			q.upper_arm_far = fwd(176.0)
			q.forearm_far = fwd(6.0)
			q.head = deg_to_rad(-12.0)
		ARMS_CARRY:
			q.upper_arm_near = fwd(140.0)
			q.forearm_near = fwd(55.0)
			q.upper_arm_far = fwd(150.0)
			q.forearm_far = fwd(45.0)
		ARMS_ROPE:
			# Тягне канат на себе: тулуб назад, руки витягнуті вперед і трохи вниз, ноги впираються
			q.torso = deg_to_rad(-14.0)
			q.head = deg_to_rad(-4.0)
			q.upper_arm_near = fwd(78.0)
			q.forearm_near = fwd(8.0)
			q.upper_arm_far = fwd(70.0)
			q.forearm_far = fwd(12.0)
			q.thigh_near = fwd(22.0)
			q.shin_near = fwd(-6.0)
			q.thigh_far = fwd(-16.0)
			q.shin_far = fwd(-8.0)
		ARMS_BELL:
			q.upper_arm_near = fwd(30.0)
			q.forearm_near = fwd(55.0)
			q.upper_arm_far = fwd(42.0)
			q.forearm_far = fwd(50.0)
	# Стопа тримається майже паралельно підлозі: гасить кути стегна й гомілки
	for side: String in ["near", "far"]:
		q["foot_" + side] = -(q["thigh_" + side] + q["shin_" + side]) * 0.85
	return q


## Кут «уперед на deg градусів» для опущеної кінцівки (вперед — проти годинникової стрілки).
static func fwd(deg: float) -> float:
	return -deg_to_rad(deg)


func _build() -> void:
	var tex := {}
	for b in BONES:
		tex[b.tex] = load(PARTS_DIR + str(b.tex) + ".png") as Texture2D
	var open_tex := load(PARTS_DIR + str(OPEN_HAND.tex) + ".png") as Texture2D
	var torso_h := (tex["torso"] as Texture2D).get_height()
	_body.scale = Vector2.ONE * (TORSO_UNITS / torso_h)

	for b in BONES:
		var n: String = b.name
		var t: Texture2D = tex[b.tex]
		var bn := Bone2D.new()
		bn.name = n
		bn.set_autocalculate_length_and_angle(false)
		var offset := _part_offset(t, b.pivot, b.get("end", null), float(b.get("scale", 1.0)))
		_offsets[n] = offset
		var parent: String = b.parent
		var pos := Vector2.ZERO
		if parent != "":
			var pb: Dictionary = _bone_def(parent)
			var pt: Texture2D = tex[pb.tex]
			# Кінцівка кріпиться до кінця батьківської, решта — до socket на текстурі батька
			var at: Vector2 = pb.end if b.get("socket") == null else b.socket
			pos = _offsets[parent] * (at * pt.get_size())
		bn.position = pos
		if b.has("end"):
			bn.set_length(((b.end - b.pivot) * t.get_size()).length())
		var holder: Node = _skeleton if parent == "" else _bones[parent]
		holder.add_child(bn)
		bn.rest = bn.transform
		_bones[n] = bn
		_pose[n] = 0.0
		var spr := Sprite2D.new()
		spr.name = n
		spr.texture = t
		spr.centered = false
		_sprites[n] = spr
	for n in LAYERS:
		_group.add_child(_sprites[n])

	# Кисті: кулак або відкрита долоня
	for side: String in ["near", "far"]:
		var hn := "hand_" + side
		_fists[hn] = [_sprites[hn].texture, open_tex]
		_fist_offsets[hn] = _offsets[hn]
	_open_offset = _part_offset(open_tex, OPEN_HAND.pivot, OPEN_HAND.end, 1.0)

	# Висота тазу: у стійці підошви на підлозі (y = 0)
	_apply_pose(0.0)
	_hip_height = _lowest_sole()
	_hips_y = -_hip_height
	bone("hips").position.y = _hips_y
	bone("hips").rest = bone("hips").transform
	_sync_sprites()


func _bone_def(n: String) -> Dictionary:
	for b in BONES:
		if b.name == n:
			return b
	return {}


## Трансформ спрайта в просторі кістки: pivot у початку координат, вісь pivot → end уздовж кістки (+Y).
func _part_offset(t: Texture2D, pivot: Vector2, end: Variant, s: float) -> Transform2D:
	var size := t.get_size()
	var a := pivot * size
	var rot := 0.0
	if end != null:
		var axis: Vector2 = (end as Vector2) * size - a
		rot = Vector2.DOWN.angle() - axis.angle()
	return Transform2D(rot, Vector2(s, s), 0.0, Vector2.ZERO) * Transform2D(0.0, -a)


func _set_open_hands(open: bool) -> void:
	if open == _open_hands:
		return
	_open_hands = open
	for hn in _fists:
		var spr: Sprite2D = _sprites[hn]
		spr.texture = _fists[hn][1 if open else 0]
		_offsets[hn] = _open_offset if open else _fist_offsets[hn]
		# Дальня відкрита долоня — та сама текстура, що й ближня, тож затінюємо її
		spr.modulate = FAR_TINT if open and hn == "hand_far" else Color.WHITE


func _apply_pose(breath: float) -> void:
	for n in _bones:
		var bn: Bone2D = _bones[n]
		bn.rotation = _pose.get(n, 0.0)
	var torso := bone("torso")
	torso.scale = Vector2(1.0 + breath, 1.0 + breath * 0.6)


## Трансформ кістки в просторі рига (до масштабу _body), без звертання до дерева сцени.
func _rig_xform(n: String) -> Transform2D:
	var bn: Bone2D = _bones[n]
	var xf := bn.transform
	var parent := bn.get_parent()
	while parent is Bone2D:
		xf = (parent as Bone2D).transform * xf
		parent = parent.get_parent()
	return xf


## Найнижча точка підошов (y донизу) відносно тазу: на скільки підошва нижча за таз у поточній позі.
func _lowest_sole() -> float:
	var hips_y := bone("hips").position.y
	var lowest := -INF
	for side: String in ["near", "far"]:
		var fn: String = "foot_" + side
		var xf := _rig_xform(fn) * (_offsets[fn] as Transform2D)
		var size := (_sprites[fn] as Sprite2D).texture.get_size()
		for s in SOLE:
			lowest = maxf(lowest, (xf * (s * size)).y - hips_y)
	return lowest


func _sync_sprites() -> void:
	for n in _sprites:
		(_sprites[n] as Sprite2D).transform = _rig_xform(n) * (_offsets[n] as Transform2D)
