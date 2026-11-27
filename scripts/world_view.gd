class_name WorldView
extends Node2D
## Малює рівень і героїв зі стану Sim. Нічого в Sim не змінює.
## Позиції інтерполюються між кроками симуляції, тож рух плавний на 120+ Гц.
## Важкий — скелетний риг із частин арту (HeavyRig), легкий — поки тимчасова фігурка;
## обидва з присіданням і розтягуванням (squash & stretch).
## Порядок шарів: усе з _draw() → риг важкого (дочірній вузол) → FrontLayer (приціл, підказки,
## батіг, спалахи, клапті афіш — поверх героїв).

const TILE := LevelData.TILE
## Перемикач рендеру важкого: true — скелетний риг (HeavyRig), false — тимчасова фігурка.
const USE_HEAVY_RIG := true
## Скільки пікселів в одиниці симуляції (тайл 16 од. = 64 px при 1080p).
const PX_PER_UNIT := 4.0

## Сяйво (glow, див. Atmosphere): у скільки разів колір яскравіший за білий. > 1 — світиться.
const EDGE_GLOW := 1.25 # кромки платформ: легке бурштинове світло, щоб край читався
const STAR_GLOW := 2.2  # зірки, підсвітка піднятого краю дошки, спалахи ритму
const EXIT_GLOW := 1.8  # відчинений вихід
const NEON_GLOW := 2.0  # неон зон: стовп світла, іконка трюку, пунктир прицілу
const DASH_GLOW := 1.6  # швидкісні риски ривка легкого: короткий світлий спалах позаду

const COLOR_TILE := UiTokens.BG_200
const COLOR_TILE_DARK := UiTokens.BG_100
const COLOR_EDGE := Color(UiTokens.AMBER * EDGE_GLOW, 1.0)
const COLOR_POSTER := Color("e8d6a8")     # папір афіші
const COLOR_POSTER_INK := Color("d0384a") # смуги фарби на афіші
const DEBRIS_LIFE := 0.8                  # скільки секунд летять клапті афіші
const DEBRIS_GRAVITY := 260.0
const COLOR_STAR := Color(Color("ffd23f") * STAR_GLOW, 1.0)
const COLOR_EXIT_OPEN := Color(Color("7cff9b") * EXIT_GLOW, 1.0)
const COLOR_EXIT_LOCKED := Color("5a4a78")
## Колір та іконка кожного типу зони (дизайн-система: AbilityZone).
const ZONE_COLORS := {
	LevelData.ZONE_THROW: Color(Color("ff5fa2") * NEON_GLOW, 1.0),
	LevelData.ZONE_TENSION: Color(UiTokens.NEON_CYAN * NEON_GLOW, 1.0),
}
const ZONE_ICONS := {
	LevelData.ZONE_THROW: preload("res://assets/icons/icon_action_throw_partner.png"),
}
## Густота стовпа світла над зоною біля підлоги (вгорі згасає до нуля). Колір зони HDR, тож світиться.
const ZONE_PILLAR_ALPHA := 0.16
const ZONE_ICON_SIZE := 18.0 # розмір іконки над зоною, в одиницях (≈72 px)
## Підкидна дошка: дерев'яна планка на опорі. Нахил у рендері плавний, у Sim — миттєвий.
const COLOR_PLANK := UiTokens.AMBER
const COLOR_PLANK_DARK := Color("a8552c")
const PLANK_THICK := 3.0       # товщина планки, в одиницях
const SEESAW_TILT_SPEED := 22.0 # як швидко планка доходить до нового нахилу (більше — різкіше)
const FLASH_LIFE := 0.45       # скільки секунд горить спалах «впіймав ритм»
## Підказка ритму (Sim.seesaw_cue / seesaw_window): край дошки під героєм світиться білим (видно
## на бурштиновій планці), наростаючи, поки напарник падає; у відкритому вікні горить повністю й
## пульсує, а над головою — стрілка «вгору» кольору героя.
const CUE_GLOW := 2.4          # яскравість краю у відкритому вікні (HDR, > 1 — світиться)
const CUE_MIN_ALPHA := 0.15    # з якої прозорості світіння починає наростати
const CUE_PULSE_SPEED := 22.0  # пульс у відкритому вікні (рад/с): швидкий, «зараз!»
const CUE_ARROW_SIZE := 3.5    # стрілка над головою, в одиницях
const CUE_ARROW_GAP := 7.0     # на скільки одиниць стрілка вище за верх хітбокса (риг важкого вищий)
const COLOR_CUE := Color.WHITE
const EDGE_FLASH_LIFE := 0.35  # спалах краю дошки після влучання в ритм, секунди
const EDGE_MISS_LIFE := 0.5    # тьмяне згасання краю після промаху, секунди
const COLOR_MISS := Color(UiTokens.INK_300, 0.8)
## Гиря важкого й батіг легкого (ADR-0007). Тимчасові фігури, поки немає арту.
const COLOR_BELL := Color("7a7396")
const COLOR_BELL_SHINE := Color("d9d3f2")
const COLOR_WHIP := Color("f2e3c6")
const WHIP_FX_LIFE := 0.18     # скільки секунд видно хльост батога
const WHIP_AIM_DASH := 3.0     # приціл батога: довжина риски пунктиру, в одиницях (проміжок такий самий)
const WHIP_AIM_ALPHA := 0.7    # приціл батога: прозорість пунктиру
const WHIP_TARGET_PAD := 2.5   # рамка підсвітки цілі, у яку влучить батіг: відступ від тіла, в одиницях
## Ривок легкого (RB): шлейф силуетів і швидкісні риски позаду.
const DASH_GHOST_LIFE := 0.26  # скільки секунд тане кожен силует шлейфу
const DASH_GHOST_ALPHA := 0.45 # прозорість свіжого силуету шлейфу (далі тане до нуля)
const DASH_LINES_LIFE := 0.34  # скільки секунд видно швидкісні риски після початку ривка
## Деформація легкого: у завмиранні стискається вбік і витягується вгору («набирає» ривок),
## у польоті ривка — навпаки, витягнутий уздовж і приплюснутий.
const DASH_FREEZE_SCALE := Vector2(0.78, 1.18)
const DASH_FLY_SCALE := Vector2(1.35, 0.8)
const COLOR_DASH_LINE := Color(Color.WHITE * DASH_GLOW, 1.0)
## Об'єкти світу (P3). Колір літери зв'язує плиту з її дверима (a → A): неон дизайн-системи,
## рожевий — останнім, бо ним уже світиться зона кидка.
const LETTER_COLORS: Array[Color] = [UiTokens.NEON_LIME, UiTokens.NEON_VIOLET, UiTokens.NEON_CYAN,
		UiTokens.NEON_PINK]
const PLATE_GLOW := 2.2         # лампочка натиснутої плити й відчинених дверей світиться
const PLATE_PAD_UP := 3.0       # висота подушки плити, коли її не натиснуто, в одиницях
const PLATE_PAD_DOWN := 1.0     # і коли натиснуто
const PLATE_PRESS_SPEED := 18.0 # як швидко плита опускається й піднімається в рендері (більше — різкіше)
const DOOR_ANIM_SPEED := 5.0    # як швидко ґрати дверей ховаються вгору чи опускаються (частка за секунду)
## Важка плита (v2): ширший сталевий постамент із заклепками й дві лампочки («вага 2»).
const COLOR_HEAVY_PLATE := Color("5b5470")      # сталь постаменту
const COLOR_HEAVY_PLATE_RIVET := Color("a59fc0") # заклепки
## Кільце для батога (v2): металеве кільце на кронштейні, що світиться, коли на нього цілиться батіг.
const COLOR_RING := Color("e8c26a")
const RING_RADIUS := 3.2     # радіус кільця, в одиницях
const RING_THICK := 1.1      # товщина кільця
const RING_GLOW := 2.0       # сяйво кільця під прицілом і в мить підтягування
const COLOR_CRATE := Color("8a5230")      # дерево ящика
const COLOR_CRATE_DARK := Color("5e3420") # щілини між дошками
## Крихка полиця (v2): старі вицвілі дошки на ажурних кроквах — видно, що вона ненадійна.
const COLOR_FRAGILE := Color("b4946a")       # вицвіле дерево дощок
const COLOR_FRAGILE_DARK := Color("4a3426")  # щілини, крокви, тріщини
const COLOR_FRAGILE_STRAIN := Color("ff6a3d") # тріщини світяться, поки на полиці вага
const FRAGILE_PLANK := 5.0        # товщина настилу зверху тайла, в одиницях; нижче — ажурні крокви
const FRAGILE_SHAKE := 0.35       # на скільки одиниць тремтить настил під вагою
const FRAGILE_SHAKE_SPEED := 45.0 # частота тремтіння (рад/с)
const FRAGILE_STRAIN_GLOW := 1.8  # яскравість тріщин під вагою (HDR)
const FRAGILE_CHIPS := 2          # скільки трісок відлітає, коли на полиці вперше з'являються тріщини
const FRAGILE_DEBRIS := 5         # скільки уламків на кожен тайл зламаної полиці
## Ліфт-противага (v2): сталева платформа на вуздечці, мотузка через два блоки під стелею.
const COLOR_LIFT := Color("6d6a86")       # сталь платформи
const COLOR_LIFT_DARK := Color("3c3950")  # низ платформи, напрямні шахти
const COLOR_LIFT_ROPE := Color("c9a66b")  # мотузка
const COLOR_LIFT_PIP := UiTokens.AMBER    # вогники ваги на платформі
const LIFT_WHEEL_R := 3.0     # радіус блока під стелею, в одиницях
const LIFT_BRIDLE_H := 6.0    # висота вуздечки (трикутник мотузок) над платформою
const LIFT_PIP_GLOW := 1.8    # вогники ваги світяться (HDR)
const LIFT_JOLT := 1.2        # на скільки одиниць платформа смикається, рушаючи й стаючи (лише рендер)
const LIFT_JOLT_DECAY := 12.0 # як швидко гасне смикання (1/с)
## Канат із натягом (v2): лише рендер, на Sim не впливає.
const COLOR_ROPE := Color("dcc08a")       # пенька каната
const COLOR_ROPE_DARK := Color("5c4632")  # стовпчики кріплення, блок, бухта на підлозі
const ROPE_THICK := 1.1        # товщина каната, в одиницях
const ROPE_SAG := 40.0         # провислий канат посередині на 2.5 тайла нижче (видно: по ньому не пройти)
const ROPE_SAG_HALF := 0.45    # легкий тримає (натяг 1): канат провисає майже наполовину
const ROPE_SAG_SPEED := 9.0    # як швидко канат натягується й провисає (більше — різкіше)
const ROPE_DIP := 1.0          # на скільки натягнутий канат прогинається під ногами легкого
const ROPE_POST_H := 9.0       # стовпчик кріплення над поверхнею каната
const ROPE_WHEEL_R := 1.8      # блок на стовпчику з боку зони натягу
const ROPE_TWANG := 2.2        # амплітуда тремтіння каната в мить натягу чи провисання
const ROPE_TWANG_DECAY := 5.0  # як швидко тремтіння гасне (1/с)
const ROPE_SEGMENTS := 24      # з скількох відрізків малюємо канат
const BALANCE_SWAY := 0.09     # легкий на канаті балансує: нахил тіла, рад
const BALANCE_SPEED := 4.2     # частота балансування (рад/с)

var sim: Sim
var _cached_prompt_font: Font
var colors: Array[Color] = []
var active: Array[bool] = [false, false]
## Підписи кнопки дії для кожного слота (з InputManager): «X», «□», «E»…
var action_labels: Array[String] = ["", ""]
var _time := 0.0

## Візуальний стан героїв: масштаб squash & stretch, що пружно повертається до 1.
var _squash: Array[Vector2] = []
var _squash_vel: Array[Vector2] = []
## Клапті розірваних афіш: { pos, vel, rot, spin, life }. Суто візуальні, на Sim не впливають.
var _debris: Array[Dictionary] = []
## Нахил кожної дошки в рендері: 0 — лівий край унизу, 1 — правий. Тягнеться до стану Sim.
var _seesaw_tilt: Array[float] = []
## Спалахи вчасного поштовху: { pos, life }. Суто візуальні.
var _flashes: Array[Dictionary] = []
## Спалахи й згасання краю дошки: { board, side, hit, life }. Суто візуальні.
var _edge_fx: Array[Dictionary] = []
## Squash & stretch гирі (приземлилась — сплющилась).
var _bell_squash := Vector2.ONE
var _bell_squash_vel := Vector2.ZERO
## Об'єкти світу в рендері: глибина натискання плит (0..1), відкритість дверей (0..1),
## squash ящиків. Тягнуться до стану Sim, на нього не впливають.
var _plate_anim: Array[float] = []
var _door_anim: Array[float] = []
var _crate_squash: Array[Vector2] = []
var _crate_squash_vel: Array[Vector2] = []
## Смикання платформ ліфтів (за індексом level.lifts): рушив — угору, став — униз; гасне саме.
var _lift_jolt: Array[float] = []
## Канати: провисання 0..1 (0 — натягнутий, 1 — провислий) і тремтіння від натягу/провисання.
var _rope_sag: Array[float] = []
var _rope_twang: Array[float] = []
## Хльости батога: { from, to, hit, life, id }. Суто візуальні.
var _whips: Array[Dictionary] = []
## Шлейф ривка: силуети { pos, size, id, life } і риски { id, dir, life }. Суто візуальні.
var _dash_ghosts: Array[Dictionary] = []
var _dash_lines: Array[Dictionary] = []
## Риг важкого (null — малюємо тимчасову фігурку) і шар поверх героїв.
var _heavy_rig: HeavyRig
var _front: FrontLayer
## Клітинка замурованої гирі (LevelData.kettlebell_sealed; -1, -1 — немає): малюємо її як стіну, гирю не малюємо.
var _sealed_bell := Vector2i(-1, -1)


## Шар поверх героїв: малює те, що має перекривати риг важкого (WorldView малює під ним).
class FrontLayer extends Node2D:
	var view: WorldView

	func _draw() -> void:
		view.draw_front(self)


func _ready() -> void:
	scale = Vector2(PX_PER_UNIT, PX_PER_UNIT)
	if USE_HEAVY_RIG and HeavyRig.parts_available():
		_heavy_rig = HeavyRig.new()
		add_child(_heavy_rig)
	_front = FrontLayer.new()
	_front.view = self
	add_child(_front)
	reset()


## Після заміни sim (нова кімната) скидає візуальний стан.
func reset() -> void:
	_squash.clear()
	_squash_vel.clear()
	_debris.clear()
	_flashes.clear()
	_edge_fx.clear()
	_whips.clear()
	_dash_ghosts.clear()
	_dash_lines.clear()
	_bell_squash = Vector2.ONE
	_bell_squash_vel = Vector2.ZERO
	_seesaw_tilt.clear()
	for d in sim.seesaw_down:
		_seesaw_tilt.append(float(d))
	for p in sim.players:
		_squash.append(Vector2.ONE)
		_squash_vel.append(Vector2.ZERO)
	_plate_anim.clear()
	for d in sim.plate_down:
		_plate_anim.append(1.0 if d else 0.0)
	_door_anim.clear()
	for o in sim.door_open:
		_door_anim.append(1.0 if o else 0.0)
	_crate_squash.clear()
	_crate_squash_vel.clear()
	for c in sim.crates:
		_crate_squash.append(Vector2.ONE)
		_crate_squash_vel.append(Vector2.ZERO)
	_lift_jolt.clear()
	for i in sim.lift_offset.size():
		_lift_jolt.append(0.0)
	_rope_sag.clear()
	_rope_twang.clear()
	for i in sim.rope_taut.size():
		_rope_sag.append(_rope_sag_target(i))
		_rope_twang.append(0.0)
	if _heavy_rig != null:
		_heavy_rig.reset()
	# Замурована гиря = кімната без гирі, Sim вимагає W: малюємо нішу стіною, гирю не малюємо
	_sealed_bell = sim.level.kettlebell_cell if sim.level.kettlebell_sealed() else Vector2i(-1, -1)


## Видимий на екрані прямокутник у локальних координатах вузла (для WorldView і фону — в
## одиницях Sim). Враховує все, що робить камера: позицію, зум, трясіння.
static func visible_local_rect(item: Node2D) -> Rect2:
	return item.get_global_transform_with_canvas().affine_inverse() * item.get_viewport_rect()


## Позиція героя між попереднім і поточним кроком симуляції.
func interpolated_pos(p: Sim.Player) -> Vector2:
	var t := Engine.get_physics_interpolation_fraction()
	return Vector2(lerpf(p.prev_x, p.x, t), lerpf(p.prev_y, p.y, t))


## Важкий, якого малює риг, або null (риг вимкнено чи важкого в кімнаті немає).
func _rig_player() -> Sim.Player:
	if _heavy_rig == null:
		return null
	for p in sim.players:
		if p.body == Sim.HEAVY:
			return p
	return null


## Реакція на події симуляції (викликається після кожного кроку).
func on_events(events: Array[Dictionary]) -> void:
	var rp := _rig_player()
	if rp != null:
		_heavy_rig.on_events(events, rp.id)
	for e in events:
		var id: int = e.id
		match e.type:
			"jump":
				_squash[id] = Vector2(0.75, 1.3)
			"seesaw":
				if e.get("kettlebell", false):
					_bell_squash = Vector2(1.4, 0.65)
				elif e.get("crate", -1) != -1:
					_crate_squash[e.crate] = Vector2(1.3, 0.7)
				else:
					_squash[id] = Vector2(1.45, 0.6) # той, хто впав, присідає разом із краєм
				if e.target != -1:
					_squash[e.target] = Vector2(0.5, 1.7) if e.timed else Vector2(0.62, 1.45)
					if e.timed:
						_spawn_flash(sim.players[e.target])
						_spawn_edge_fx(e.board, e.side, true)
			"seesaw_timed":
				_squash[id] = Vector2(0.5, 1.7)
				_spawn_flash(sim.players[id])
				_spawn_edge_fx(e.board, e.side, true)
			"seesaw_miss":
				_spawn_edge_fx(e.board, e.side, false)
			"grab":
				_squash[id] = Vector2(1.25, 0.8) # присів, підхоплюючи
				_squash[e.target] = Vector2(0.85, 1.2)
			"throw":
				_squash[id] = Vector2(0.8, 1.35)
				_squash[e.target] = Vector2(0.6, 1.5)
			"land", "land_on_partner":
				var k := clampf(float(e.speed) / 400.0, 0.15, 1.0)
				_squash[id] = Vector2(1.0 + 0.45 * k, 1.0 - 0.4 * k)
			"fell":
				_squash[id] = Vector2(0.5, 1.6)
			"bump":
				_squash[id] = Vector2(1.35, 0.8) # важкий випинає пузо
				if e.target != -1:
					_squash[e.target] = Vector2(1.4, 0.65)
			"poster_broken":
				_spawn_debris(e.tx, e.ty)
			"fragile_crack":
				var seg: Dictionary = sim.level.fragiles[e.index]
				for k in FRAGILE_CHIPS:
					_spawn_chip(Vector2((int(seg.x0) + randf() * int(seg.len)) * TILE, int(seg.row) * TILE + 1.0))
			"fragile_break":
				for tx in range(int(e.x0), int(e.x0) + int(e.len)):
					_spawn_debris(tx, int(e.row), [COLOR_FRAGILE, COLOR_FRAGILE_DARK], FRAGILE_DEBRIS, true)
			"kettlebell_place", "kettlebell_drop":
				_squash[id] = Vector2(1.2, 0.85)
				_bell_squash = Vector2(0.85, 1.2)
			"kettlebell_blocked":
				# «Туп»: гиря в руках сплющується об перешкоду, важкий смикається — покласти не вийшло
				_bell_squash = Vector2(1.3, 0.7)
				_squash[id] = Vector2(1.1, 0.9)
			"kettlebell_pickup":
				_squash[id] = Vector2(1.3, 0.75) # присів, піднімаючи
				_bell_squash = Vector2(0.8, 1.25)
			"kettlebell_land":
				var kb := clampf(float(e.speed) / 400.0, 0.2, 1.0)
				_bell_squash = Vector2(1.0 + 0.4 * kb, 1.0 - 0.35 * kb)
			"kettlebell_return":
				_bell_squash = Vector2(0.6, 1.4)
			"whip":
				_squash[id] = Vector2(1.25, 0.85)
				_whips.append({"from": e.from, "to": e.to, "hit": e.hit, "life": WHIP_FX_LIFE, "id": id})
				if e.target != -1:
					_squash[e.target] = Vector2(0.7, 1.4)
				elif e.kettlebell:
					_bell_squash = Vector2(0.75, 1.3)
			"lift_start":
				_lift_jolt[e.index] = -LIFT_JOLT * float(e.dir)
			"lift_stop":
				_lift_jolt[e.index] = LIFT_JOLT * (1.5 if e.blocked else 1.0)
			"rope_taut", "rope_slack":
				_rope_twang[e.index] = 1.0
			"rope_grip":
				_squash[id] = Vector2(1.12, 0.9) # присів, беручись за трос
			"lift_push":
				if id >= 0:
					_squash[id] = Vector2(0.8, 1.2)
				elif int(e.crate) >= 0:
					_crate_squash[e.crate] = Vector2(0.85, 1.15)
			"crate_land":
				var kc := clampf(float(e.speed) / 400.0, 0.15, 1.0)
				_crate_squash[e.index] = Vector2(1.0 + 0.25 * kc, 1.0 - 0.22 * kc)
			"crate_return":
				_crate_squash[e.index] = Vector2(0.7, 1.3)
			# Підготовку до ривка (dash) малює _body_scale за станом завмирання: окремий стиск від
			# події разом із DASH_FREEZE_SCALE спотворював легкого надто сильно (≈0.66 × 1.32)
			"dash_go":
				_dash_lines.append({"id": id, "dir": int(e.dir), "life": DASH_LINES_LIFE})
	# Шлейф: щокроку ривка лишаємо силует там, де герой був на початку кроку (рендер уже позаду
	# поточної позиції Sim, тож силует з неї вилазив би попереду героя)
	for p in sim.players:
		if p.dashing() and not p.dash_frozen(): # у завмиранні стоїть на місці — шлейфу немає
			_dash_ghosts.append({"pos": Vector2(p.prev_x, p.prev_y), "size": Vector2(p.w, p.h), "id": p.id,
					"life": DASH_GHOST_LIFE})


func _spawn_flash(p: Sim.Player) -> void:
	_flashes.append({"pos": Vector2(p.x + p.w / 2, p.bottom()), "life": FLASH_LIFE})


func _spawn_edge_fx(board: int, side: int, hit: bool) -> void:
	if board < 0 or board >= _seesaw_tilt.size():
		return
	_edge_fx.append({"board": board, "side": side, "hit": hit,
			"life": EDGE_FLASH_LIFE if hit else EDGE_MISS_LIFE})


func _spawn_debris(tx: int, ty: int, palette: Array[Color] = [COLOR_POSTER, COLOR_POSTER_INK], count := 6,
		falling := false) -> void:
	# Розкид клаптів — рендер, тож тут можна звичайну випадковість. Уламки полиці падають униз,
	# клапті афіші розлітаються вгору й убік
	for i in count:
		_debris.append({
			"pos": Vector2((tx + randf()) * TILE, (ty + randf() * (0.4 if falling else 1.0)) * TILE),
			"vel": Vector2(randf_range(-35, 35), randf_range(-40, 30)) if falling
					else Vector2(randf_range(-40, 90), randf_range(-110, -20)),
			"rot": randf() * TAU, "spin": randf_range(-12, 12),
			"life": DEBRIS_LIFE * (1.4 if falling else 1.0),
			"color": palette[i % palette.size()],
		})


## Тріска з-під ніг, коли полиця вперше тріснула.
func _spawn_chip(pos: Vector2) -> void:
	_debris.append({"pos": pos, "vel": Vector2(randf_range(-30, 30), randf_range(-70, -40)),
			"rot": randf() * TAU, "spin": randf_range(-14, 14), "life": DEBRIS_LIFE * 0.6,
			"color": COLOR_FRAGILE})


func _process(delta: float) -> void:
	_time += delta
	# Пружина: масштаб повертається до (1, 1) з легким «перескоком»
	for i in _squash.size():
		var force := (Vector2.ONE - _squash[i]) * 320.0 - _squash_vel[i] * 18.0
		_squash_vel[i] += force * delta
		_squash[i] += _squash_vel[i] * delta
	for d in _debris:
		d.vel.y += DEBRIS_GRAVITY * delta
		d.pos += d.vel * delta
		d.rot += d.spin * delta
		d.life -= delta
	_debris = _debris.filter(func(d): return d.life > 0.0)
	for f in _flashes:
		f.life -= delta
	_flashes = _flashes.filter(func(f): return f.life > 0.0)
	for fx in _edge_fx:
		fx.life -= delta
	_edge_fx = _edge_fx.filter(func(fx): return fx.life > 0.0)
	var bell_force := (Vector2.ONE - _bell_squash) * 320.0 - _bell_squash_vel * 18.0
	_bell_squash_vel += bell_force * delta
	_bell_squash += _bell_squash_vel * delta
	for wh in _whips:
		wh.life -= delta
	_whips = _whips.filter(func(wh): return wh.life > 0.0)
	for g in _dash_ghosts:
		g.life -= delta
	_dash_ghosts = _dash_ghosts.filter(func(g): return g.life > 0.0)
	for dl in _dash_lines:
		dl.life -= delta
	_dash_lines = _dash_lines.filter(func(dl): return dl.life > 0.0)
	var k :=minf(1.0, delta * SEESAW_TILT_SPEED)
	for i in _seesaw_tilt.size():
		_seesaw_tilt[i] = lerpf(_seesaw_tilt[i], float(sim.seesaw_down[i]), k)
	var kp := minf(1.0, delta * PLATE_PRESS_SPEED)
	for i in _plate_anim.size():
		_plate_anim[i] = lerpf(_plate_anim[i], 1.0 if sim.plate_down[i] else 0.0, kp)
	for i in _door_anim.size():
		_door_anim[i] = move_toward(_door_anim[i], 1.0 if sim.door_open[i] else 0.0, DOOR_ANIM_SPEED * delta)
	for i in _crate_squash.size():
		var cf := (Vector2.ONE - _crate_squash[i]) * 320.0 - _crate_squash_vel[i] * 18.0
		_crate_squash_vel[i] += cf * delta
		_crate_squash[i] += _crate_squash_vel[i] * delta
	for i in _lift_jolt.size():
		_lift_jolt[i] *= exp(-LIFT_JOLT_DECAY * delta)
	var ks := minf(1.0, delta * ROPE_SAG_SPEED)
	for i in _rope_sag.size():
		_rope_sag[i] = lerpf(_rope_sag[i], _rope_sag_target(i), ks)
		_rope_twang[i] *= exp(-ROPE_TWANG_DECAY * delta)
	_update_rig(delta)
	queue_redraw()
	_front.queue_redraw()


## Риг важкого: стоїть ногами на низу хітбокса, дзеркалиться за facing, той самий squash & stretch.
func _update_rig(delta: float) -> void:
	if _heavy_rig == null:
		return
	var p := _rig_player()
	_heavy_rig.visible = p != null
	if p == null:
		return
	var s := _body_scale(p)
	_heavy_rig.position = interpolated_pos(p) + Vector2(p.w / 2, p.h)
	_heavy_rig.scale = Vector2(s.x * p.facing, s.y)
	_heavy_rig.set_alpha(_alpha(p))
	_heavy_rig.animate(sim, p, delta)


func _draw() -> void:
	_draw_zones()
	_draw_seesaws()
	_draw_tiles()
	_draw_fragiles()
	_draw_lifts()
	_draw_ropes()
	_draw_doors()
	_draw_plates()
	_draw_rings()
	_draw_exit()
	_draw_stars()
	_draw_crates()
	if sim.bell.holder == -1 and _sealed_bell.x < 0:
		_draw_bell()
	_draw_dash_fx()
	var rp := _rig_player()
	if rp != null and sim.bell.holder >= 0:
		_draw_bell() # з ригом гиря в руках позаду нього: ближня рука лягає на гирю спереду
	for p in sim.players:
		if p == rp:
			_draw_shadow(p) # саме тіло — вузол HeavyRig поверх цього шару
		else:
			_draw_player(p)
	if rp == null and sim.bell.holder >= 0:
		_draw_bell() # у руках — поверх фігурки важкого


## Поверх героїв (викликає FrontLayer): батіг, приціл, підказки, спалахи, клапті афіш.
func draw_front(ci: CanvasItem) -> void:
	_draw_ring_ropes(ci)
	_draw_whips(ci)
	for p in sim.players:
		if p.aiming:
			_draw_throw_preview(ci, p)
		elif p.whip_aiming:
			_draw_whip_preview(ci, p)
		elif active[p.id] and sim.can_throw(p):
			_draw_prompt(ci, p, action_labels[p.id])
		elif active[p.id] and sim.can_grip(p):
			_draw_prompt(ci, p, action_labels[p.id], LevelData.ZONE_TENSION)
	_draw_flashes(ci)
	_draw_cue_arrows(ci)
	for d in _debris:
		ci.draw_set_transform(d.pos, d.rot)
		ci.draw_rect(Rect2(-2, -1.5, 4, 3), Color(d.color, clampf(d.life / 0.3, 0.0, 1.0)))
	ci.draw_set_transform(Vector2.ZERO)


func _draw_tiles() -> void:
	var level := sim.level
	var on_screen := visible_local_rect(self)
	var top_left := on_screen.position
	var view_size := on_screen.size
	var x0 := maxi(0, floori(top_left.x / TILE) - 1)
	var y0 := maxi(0, floori(top_left.y / TILE) - 1)
	var x1 := mini(level.width - 1, ceili((top_left.x + view_size.x) / TILE) + 1)
	var y1 := mini(level.height - 1, ceili((top_left.y + view_size.y) / TILE) + 1)

	for ty in range(y0, y1 + 1):
		for tx in range(x0, x1 + 1):
			var sealed := Vector2i(tx, ty) == _sealed_bell
			if not (sealed or level.solid_at(tx, ty)) or _is_pivot(tx, ty) or level.door_at(tx, ty) \
					or level.fragile_at(tx, ty):
				continue
			var pos := Vector2(tx * TILE, ty * TILE)
			if level.poster_at(tx, ty):
				_draw_poster(pos, ty)
				continue
			var above_sealed := Vector2i(tx, ty - 1) == _sealed_bell
			var exposed_top := not (above_sealed or level.solid_at(tx, ty - 1)) or level.poster_at(tx, ty - 1) \
					or _is_pivot(tx, ty - 1) or level.door_at(tx, ty - 1) or level.fragile_at(tx, ty - 1)
			draw_rect(Rect2(pos, Vector2(TILE, TILE)), COLOR_TILE if exposed_top else COLOR_TILE_DARK)
			if exposed_top:
				draw_rect(Rect2(pos, Vector2(TILE, 1.0)), COLOR_EDGE)
				draw_rect(Rect2(pos + Vector2(0, 1.0), Vector2(TILE, 1.5)), Color(COLOR_EDGE, 0.25))


## Крихкі полиці (v2): цілі — вицвілий настил на ажурних кроквах зі щілинами між короткими дошками
## (крихкість видно одразу). Хтось уже стояв — тріщини; поки на полиці вага — тріщини світяться,
## настил тремтить. Зламана не малюється (уламки — _debris).
func _draw_fragiles() -> void:
	for f in sim.level.fragiles.size():
		if sim.fragile_broken[f]:
			continue
		var seg: Dictionary = sim.level.fragiles[f]
		var loaded: bool = sim.fragile_load[f] > 0.0
		var shake := sin(_time * FRAGILE_SHAKE_SPEED) * FRAGILE_SHAKE if loaded else 0.0
		for k in int(seg.len):
			var tx := int(seg.x0) + k
			var pos := Vector2(tx * TILE, int(seg.row) * TILE)
			# Крокви: рамка й навхрест, крізь них видно фон
			var truss := Rect2(pos + Vector2(0, FRAGILE_PLANK), Vector2(TILE, TILE - FRAGILE_PLANK))
			draw_rect(truss.grow(-0.5), COLOR_FRAGILE_DARK, false, 1.0)
			draw_line(truss.position + Vector2(1, 0), truss.end - Vector2(1, 1), COLOR_FRAGILE_DARK, 0.8, true)
			draw_line(Vector2(truss.position.x + 1, truss.end.y - 1), Vector2(truss.end.x - 1, truss.position.y),
					COLOR_FRAGILE_DARK, 0.8, true)
			# Настил: дві короткі дошки на тайл зі щілиною між ними
			var deck := pos + Vector2(0, shake)
			for half in 2:
				var x := deck.x + half * TILE / 2.0
				draw_rect(Rect2(Vector2(x + 0.4, deck.y), Vector2(TILE / 2.0 - 0.8, FRAGILE_PLANK)), COLOR_FRAGILE)
			draw_rect(Rect2(deck, Vector2(TILE, 0.8)), Color(COLOR_EDGE, 0.55))
			draw_rect(Rect2(deck + Vector2(0, FRAGILE_PLANK - 0.6), Vector2(TILE, 0.6)), COLOR_FRAGILE_DARK)
			if sim.fragile_cracked[f]:
				var c := Color(COLOR_FRAGILE_STRAIN * FRAGILE_STRAIN_GLOW, 1.0) if loaded else COLOR_FRAGILE_DARK
				_draw_crack(deck, tx, c)


## Ліфти-противаги (v2): напрямні шахти (видно хід і межі), сталеві платформи на вуздечках, мотузка
## вгору до блоків під стелею й поміж блоками. Блоки крутяться разом із рухом. На платформі —
## вогники ваги (скільки на ній зараз: 1 легкий, 2 важкий чи ящик, 3 піраміда).
func _draw_lifts() -> void:
	var it := Engine.get_physics_interpolation_fraction()
	var reach := sim.lift_reach()
	for i in sim.lift_offset.size():
		var off := lerpf(sim.lift_prev[i], sim.lift_offset[i], it)
		var wheels: Array[Vector2] = []
		var rects: Array[Rect2] = []
		for side in 2:
			var r := sim.lift_rect_at(i, side, off)
			r.position.y += _lift_jolt[i] * (1.0 if side == 0 else -1.0)
			rects.append(r)
			var seg := sim.level.lift_seg(i, side)
			wheels.append(Vector2(r.get_center().x, _lift_ceiling(seg) + LIFT_WHEEL_R + 1.0))
			# Напрямні шахти: від верхнього до нижнього положення, з упорами на кінцях
			var y0: float = int(seg.row) * TILE - reach
			var y1: float = int(seg.row) * TILE + reach + Sim.LIFT_THICK
			for x: float in [r.position.x - 0.6, r.end.x + 0.6]:
				draw_line(Vector2(x, y0), Vector2(x, y1), Color(COLOR_LIFT_DARK, 0.7), 0.6, true)
				draw_line(Vector2(x - 1.0, y0), Vector2(x + 1.0, y0), COLOR_LIFT_DARK, 0.8, true)
				draw_line(Vector2(x - 1.0, y1), Vector2(x + 1.0, y1), COLOR_LIFT_DARK, 0.8, true)
		# Мотузка між блоками (по верху) і від кожного блока вниз до вуздечки
		var rope := Color(COLOR_LIFT_ROPE, 0.95)
		draw_line(wheels[0] - Vector2(0, LIFT_WHEEL_R), wheels[1] - Vector2(0, LIFT_WHEEL_R), rope, 0.8, true)
		var spin := off / LIFT_WHEEL_R
		for side in 2:
			var r := rects[side]
			var wheel := wheels[side]
			var away := -signf(wheels[1 - side].x - wheel.x)
			if away == 0.0:
				away = -1.0 if side == 0 else 1.0
			var hook := Vector2(r.get_center().x, r.position.y - LIFT_BRIDLE_H)
			draw_line(hook, wheel + Vector2(away * LIFT_WHEEL_R, 0), rope, 0.8, true)
			draw_line(r.position + Vector2(1.0, 0), hook, rope, 0.6, true)
			draw_line(Vector2(r.end.x - 1.0, r.position.y), hook, rope, 0.6, true)
			# Блок: обід, вісь, спиці (крутяться з рухом)
			draw_rect(Rect2(wheel.x - 1.0, wheel.y - LIFT_WHEEL_R - 1.0, 2.0, 1.0), COLOR_LIFT_DARK)
			draw_circle(wheel, LIFT_WHEEL_R, COLOR_LIFT_DARK, true, -1.0, true)
			draw_arc(wheel, LIFT_WHEEL_R, 0.0, TAU, 16, COLOR_LIFT, 0.8, true)
			for k in 3:
				var a := spin + k * TAU / 3.0
				draw_line(wheel, wheel + Vector2(cos(a), sin(a)) * (LIFT_WHEEL_R - 0.5), COLOR_LIFT, 0.5, true)
			draw_arc(wheel, LIFT_WHEEL_R, PI, TAU, 10, rope, 0.7, true)
			# Платформа: сталь, світла кромка зверху, темний низ, заклепки
			draw_rect(r, COLOR_LIFT)
			draw_rect(Rect2(r.position, Vector2(r.size.x, 1.0)), COLOR_EDGE)
			draw_rect(Rect2(r.position.x, r.end.y - 1.0, r.size.x, 1.0), COLOR_LIFT_DARK)
			draw_circle(hook, 0.8, COLOR_LIFT_DARK, true, -1.0, true)
			# Вогники ваги
			var load := int(roundf(sim.lift_load[i * 2 + side]))
			var lit := Atmosphere.hdr(COLOR_LIFT_PIP, LIFT_PIP_GLOW)
			for k in mini(load, 6):
				var px := r.get_center().x + (k - (load - 1) / 2.0) * 2.4
				draw_circle(Vector2(px, r.position.y + 2.2), 0.7, lit, true, -1.0, true)


## Верх блока ліфта: найближча стеля над верхнім положенням платформи (низ першого твердого тайла
## над шахтою по колонці середини платформи).
func _lift_ceiling(seg: Dictionary) -> float:
	var tx: int = int(seg.x0) + int(int(seg.len) / 2.0)
	var ty: int = int(seg.row) - LevelData.LIFT_REACH - 1
	while ty >= 0 and not sim.level.solid_at(tx, ty):
		ty -= 1
	return (ty + 1) * TILE


## Цільове провисання каната i: 0 — натягнутий, ROPE_SAG_HALF — тримає легкий (натяг 1), 1 — ніхто.
func _rope_sag_target(i: int) -> float:
	if sim.rope_taut[i]:
		return 0.0
	return 1.0 if sim.rope_tension[i] == 0.0 else ROPE_SAG_HALF


## Канати (v2): стовпчики кріплення на кінцях, канат між ними (натягнутий — рівний, прогинається під
## легким; провислий — дугою донизу, видно здалеку, що по ньому не пройти). Від кінця з боку зони натягу —
## блок і трос: до рук того, хто тримає, або вільним кінцем до бухти на підлозі зони.
func _draw_ropes() -> void:
	for i in sim.rope_taut.size():
		var span := sim.rope_span(i)
		var top := sim.rope_top(i)
		var a := Vector2(span.x, top + ROPE_THICK / 2)
		var b := Vector2(span.y, top + ROPE_THICK / 2)
		var sag := _rope_sag[i] * ROPE_SAG
		var rider := -1.0
		for p in sim.players:
			if p.on_rope == i:
				rider = interpolated_pos(p).x + p.w / 2
		var pts := PackedVector2Array()
		for k in ROPE_SEGMENTS + 1:
			var t := float(k) / ROPE_SEGMENTS
			var pt := a.lerp(b, t)
			pt.y += sag * 4.0 * t * (1.0 - t)
			pt.y += sin(t * PI * 3.0 + _time * 40.0) * sin(t * PI) * _rope_twang[i] * ROPE_TWANG
			if rider >= 0.0:
				var d := absf(pt.x - rider) / maxf(1.0, (rider - a.x) if pt.x < rider else (b.x - rider))
				pt.y += ROPE_DIP * maxf(0.0, 1.0 - d)
			pts.append(pt)
		draw_polyline(pts, Color(COLOR_ROPE_DARK, 0.6), ROPE_THICK + 0.8, true)
		draw_polyline(pts, COLOR_ROPE, ROPE_THICK, true)
		# Стовпчики на кінцях
		for end: Vector2 in [a, b]:
			draw_rect(Rect2(end.x - 0.8, top - ROPE_POST_H, 1.6, ROPE_POST_H + 1.0), COLOR_ROPE_DARK)
			draw_circle(Vector2(end.x, top - ROPE_POST_H), 1.1, COLOR_ROPE_DARK, true, -1.0, true)
		_draw_tension_cable(i, a if int(sim.level.ropes[i].anchor) == 0 else b)


## Трос натягу від кінця каната через блок на стовпчику: до рук того, хто тримає, або до бухти в зоні.
func _draw_tension_cable(i: int, end: Vector2) -> void:
	var wheel := Vector2(end.x, sim.rope_top(i) - ROPE_POST_H + ROPE_WHEEL_R)
	draw_circle(wheel, ROPE_WHEEL_R, COLOR_ROPE_DARK, true, -1.0, true)
	draw_arc(wheel, ROPE_WHEEL_R, 0.0, TAU, 12, COLOR_ROPE, 0.6, true)
	draw_line(end, wheel, COLOR_ROPE, ROPE_THICK * 0.8, true)
	var zone: Rect2i = sim.level.ropes[i].zone
	var holder := sim.rope_holder(i)
	var to: Vector2
	var slack := 0.0
	if holder != -1:
		var p := sim.players[holder]
		var pos := interpolated_pos(p)
		# Руки — попереду на рівні грудей (у рига й у фігурки приблизно однаково)
		to = Vector2(pos.x + p.w / 2 + p.facing * p.w * 0.75, pos.y + p.h * 0.42)
		slack = 0.0 if sim.rope_taut[i] else 3.0
	else:
		var floor_y := float(zone.end.y * TILE)
		to = Vector2((zone.position.x + zone.size.x * 0.5) * TILE, floor_y - 0.8)
		slack = 6.0
		# Бухта: вільний кінець лежить на підлозі зони — тут береться
		draw_set_transform(to, 0.0, Vector2(1.0, 0.35))
		draw_arc(Vector2.ZERO, 3.0, 0.0, TAU, 14, COLOR_ROPE, 1.0, true)
		draw_arc(Vector2.ZERO, 1.8, 0.0, TAU, 10, COLOR_ROPE, 0.8, true)
		draw_set_transform(Vector2.ZERO)
	var pts := PackedVector2Array()
	var from := wheel + Vector2(ROPE_WHEEL_R * signf(to.x - wheel.x), 0.0)
	var lowest := to.y if holder == -1 else INF # вільний трос лежить на підлозі, а не під нею
	for k in 13:
		var t := k / 12.0
		var pt := from.lerp(to, t)
		pt.y = minf(pt.y + slack * 4.0 * t * (1.0 - t), lowest)
		pts.append(pt)
	draw_polyline(pts, COLOR_ROPE, ROPE_THICK * 0.8, true)


## Тріщина-блискавка через настил одного тайла. Форма залежить лише від колонки (сталий малюнок).
func _draw_crack(deck: Vector2, tx: int, c: Color) -> void:
	var jitter := float((tx * 7919) % 13) / 13.0
	var pts := PackedVector2Array([
		deck + Vector2(2.0 + jitter * 4.0, 0.0),
		deck + Vector2(5.0 + jitter * 3.0, FRAGILE_PLANK * 0.45),
		deck + Vector2(3.5 + jitter * 5.0, FRAGILE_PLANK * 0.7),
		deck + Vector2(7.0 + jitter * 4.0, FRAGILE_PLANK),
	])
	draw_polyline(pts, c, 0.7, true)
	draw_line(pts[1], pts[1] + Vector2(3.0, 0.8), c, 0.5, true)


func _is_pivot(tx: int, ty: int) -> bool:
	for s: Dictionary in sim.level.seesaws:
		if s.pivot == tx and s.row == ty:
			return true
	return false


## Підкидна дошка: опора-трикутник і пряма планка під нахилом. Планка проходить через висоти
## країв у Sim посередині кожного краю; нижній кінець ховається під підлогу (тайли малюються після).
## Піднятий край ледь пульсує — туди стрибати.
func _draw_seesaws() -> void:
	var pulse := 0.5 + 0.5 * sin(_time * 4.0)
	for i in sim.level.seesaws.size():
		var s: Dictionary = sim.level.seesaws[i]
		var low := sim.seesaw_low_top(i)
		var high := low - Sim.SEESAW_RAISE
		var t := _seesaw_tilt[i] # 0 — лівий унизу
		var left_y := lerpf(low, high, t)
		var right_y := lerpf(high, low, t)
		var pivot_x: float = (int(s.pivot) + 0.5) * TILE
		var half_edge := (pivot_x - int(s.x0) * TILE - TILE / 2.0) / 2.0 # від центру краю до опори
		var mid_dx := TILE / 2.0 + half_edge
		var slope := (right_y - left_y) / (2.0 * mid_dx)
		var center_y := (left_y + right_y) / 2.0
		var x0: float = int(s.x0) * TILE
		var x1: float = (int(s.x0) + int(s.len)) * TILE
		var a := Vector2(x0, center_y + slope * (x0 - pivot_x))
		var b := Vector2(x1, center_y + slope * (x1 - pivot_x))
		# Опора: трикутник від підлоги до верху клітинки
		var base_y := low
		var apex := Vector2(pivot_x, low - TILE)
		var tri := PackedVector2Array([apex, Vector2(pivot_x + TILE * 0.45, base_y), Vector2(pivot_x - TILE * 0.45, base_y)])
		draw_colored_polygon(tri, COLOR_TILE)
		draw_polyline(PackedVector2Array([tri[2], apex, tri[1]]), COLOR_EDGE, 1.0, true)
		# Планка
		var n := (b - a).normalized().orthogonal() * -1.0
		if n.y > 0.0:
			n = -n
		var plank := PackedVector2Array([a, b, b - n * PLANK_THICK, a - n * PLANK_THICK])
		draw_colored_polygon(plank, COLOR_PLANK_DARK)
		draw_line(a, b, COLOR_PLANK, 1.2, true)
		draw_circle(Vector2(pivot_x, center_y + PLANK_THICK / 2.0), 1.4, COLOR_TILE_DARK, true, -1.0, true)
		# Підсвітка піднятого краю
		var up_side := 1 - sim.seesaw_down[i]
		var span := sim.seesaw_edge_span(i, up_side)
		var pa := Vector2(span.x, center_y + slope * (span.x - pivot_x))
		var pb := Vector2(span.y, center_y + slope * (span.y - pivot_x))
		draw_line(pa - n * 0.8, pb - n * 0.8, Color(COLOR_STAR, 0.25 + 0.45 * pulse), 1.6, true)
		var edge_line := func(side: int) -> PackedVector2Array:
			var sp := sim.seesaw_edge_span(i, side)
			return PackedVector2Array([Vector2(sp.x, center_y + slope * (sp.x - pivot_x)) - n * 0.8,
					Vector2(sp.y, center_y + slope * (sp.y - pivot_x)) - n * 0.8])
		# Підказка «зараз!»: край під героєм світиться, у вікні — на повну й пульсує
		for p in sim.players:
			var cue: float = sim.seesaw_cue[p.id]
			if cue <= 0.0 or sim.seesaw_cue_edge[p.id] / 2 != i:
				continue
			var ln: PackedVector2Array = edge_line.call(sim.seesaw_cue_edge[p.id] % 2)
			if sim.seesaw_window[p.id]:
				var fast := 0.5 + 0.5 * sin(_time * CUE_PULSE_SPEED)
				draw_line(ln[0], ln[1], Color(COLOR_CUE * CUE_GLOW, 0.75 + 0.25 * fast), 2.6 + 0.8 * fast, true)
			else:
				var k := cue * cue # повільно на початку, швидше перед вікном
				draw_line(ln[0], ln[1], Color(COLOR_CUE * lerpf(1.0, CUE_GLOW * 0.7, k),
						lerpf(CUE_MIN_ALPHA, 0.6, k)), lerpf(1.2, 2.0, k), true)
		# Влучання — яскравий спалах краю; промах — тьмяне сіре згасання
		for fx in _edge_fx:
			if fx.board != i:
				continue
			var lf: PackedVector2Array = edge_line.call(fx.side)
			if fx.hit:
				var kh: float = fx.life / EDGE_FLASH_LIFE # 1 → 0
				draw_line(lf[0], lf[1], Color(COLOR_STAR * 1.2, kh), 1.6 + 3.0 * kh, true)
			else:
				var km: float = fx.life / EDGE_MISS_LIFE
				draw_line(lf[0] + Vector2(0, 1.0 - km), lf[1] + Vector2(0, 1.0 - km),
						Color(COLOR_MISS, 0.8 * km), 2.2 * km + 0.4, true)


## Плита-кнопка: низький постамент на підлозі клітинки, подушка, що опускається, і лампочка кольору
## літери (натиснута — світиться). Плита «на один раз» має замок: відчинений, поки не спрацювала,
## і замкнений, світлий — коли зафіксувалась назавжди.
func _draw_plates() -> void:
	for i in sim.level.plates.size():
		var pl: Dictionary = sim.level.plates[i]
		var cell: Vector2i = pl.cell
		var c: Color = LETTER_COLORS[int(pl.letter)]
		var t := _plate_anim[i]
		var floor_y := (cell.y + 1) * TILE
		var x0 := cell.x * TILE + 1.5
		var w := TILE - 3.0
		var heavy: bool = pl.get("heavy", false)
		# Постамент (важка плита — ширший сталевий із заклепками)
		if heavy:
			draw_rect(Rect2(cell.x * TILE, floor_y - 2.2, TILE, 2.2), COLOR_HEAVY_PLATE)
			for rx: float in [1.5, TILE - 1.5]:
				draw_circle(Vector2(cell.x * TILE + rx, floor_y - 1.1), 0.5, COLOR_HEAVY_PLATE_RIVET, true, -1.0, true)
		else:
			draw_rect(Rect2(x0 - 0.5, floor_y - 1.2, w + 1.0, 1.2), UiTokens.BG_300)
		# Подушка: опускається при натисканні
		var pad_h := lerpf(PLATE_PAD_UP, PLATE_PAD_DOWN, t)
		var base_h := 2.2 if pl.get("heavy", false) else 1.2
		var pad := Rect2(x0 + 1.0, floor_y - base_h - pad_h, w - 2.0, pad_h)
		draw_rect(pad, UiTokens.BG_200.lerp(c, 0.25))
		draw_rect(Rect2(pad.position, Vector2(pad.size.x, 0.6)), Color(c, 0.5 + 0.5 * t))
		# Лампочка: тьмяна, коли відпущена, яскраве сяйво, коли натиснута
		var lamp := Vector2(cell.x * TILE + TILE / 2.0, pad.position.y - 1.2)
		var lit := Atmosphere.hdr(c, PLATE_GLOW)
		draw_circle(lamp, 4.5, Color(c, 0.1 + 0.2 * t), true, -1.0, true)
		if heavy:
			# Дві лампочки — «потрібна вага 2»
			for dx: float in [-2.3, 2.3]:
				draw_circle(lamp + Vector2(dx, 0), 1.5, c.darkened(0.55).lerp(lit, t), true, -1.0, true)
		else:
			draw_circle(lamp, 1.8, c.darkened(0.55).lerp(lit, t), true, -1.0, true)
		if pl.latch:
			_draw_latch_lock(Vector2(x0 + w - 2.0, pad.position.y - 2.5), c, sim.plate_latched[i])


## Кільця для батога (v2): кронштейн до найближчої стелі над кільцем (якщо вона поруч) і кільце.
## Під прицілом батога кільце світиться й пульсує.
func _draw_rings() -> void:
	var aimed := {}
	for p in sim.players:
		if p.whip_aiming:
			var pv := sim.whip_preview(p)
			if not pv.is_empty() and int(pv.get("ring", -1)) != -1:
				aimed[int(pv.ring)] = true
		if p.ring_pull != -1:
			aimed[p.ring_pull] = true
	var pulse := 0.5 + 0.5 * sin(_time * 10.0)
	for r in sim.level.rings.size():
		var c := sim.level.rings[r]
		var center := sim.ring_center(r)
		if sim.level.solid_at(c.x, c.y - 1):
			draw_line(Vector2(center.x, c.y * TILE), center - Vector2(0, RING_RADIUS), COLOR_HEAVY_PLATE, 1.2, true)
			draw_rect(Rect2(center.x - 2.0, c.y * TILE, 4.0, 1.0), COLOR_HEAVY_PLATE)
		var lit: bool = aimed.has(r)
		var col := Atmosphere.hdr(COLOR_RING, RING_GLOW) if lit else COLOR_RING
		draw_circle(center, RING_RADIUS + 2.5, Color(COLOR_RING, 0.18 + (0.25 * pulse if lit else 0.0)), true, -1.0, true)
		draw_arc(center, RING_RADIUS, 0.0, TAU, 20, col, RING_THICK, true)
		draw_arc(center, RING_RADIUS, PI * 1.1, PI * 1.6, 8, Color(1, 1, 1, 0.6), 0.5, true)


## Мотузка батога від легкого до кільця, поки він летить до нього (v2).
func _draw_ring_ropes(ci: CanvasItem) -> void:
	for p in sim.players:
		if p.ring_pull == -1:
			continue
		var pos := interpolated_pos(p)
		var hand := Vector2(pos.x + p.w / 2, pos.y + 1.0)
		ci.draw_line(hand, sim.ring_center(p.ring_pull), Color(COLOR_WHIP, 0.9), 1.0, true)


## Замочок плити «на один раз»: дужка відкрита — ще не спрацювала, закрита й світиться — назавжди.
func _draw_latch_lock(pos: Vector2, c: Color, locked: bool) -> void:
	var body_c := Atmosphere.hdr(c, PLATE_GLOW) if locked else c.darkened(0.3)
	var shackle_y := pos.y - 1.6 if locked else pos.y - 2.6
	var shackle_x := pos.x if locked else pos.x + 0.9
	draw_arc(Vector2(shackle_x, shackle_y), 1.1, PI, TAU, 10, body_c, 0.6, true)
	draw_line(Vector2(shackle_x - 1.1, shackle_y), Vector2(shackle_x - 1.1, pos.y - 0.6), body_c, 0.6, true)
	if locked:
		draw_line(Vector2(shackle_x + 1.1, shackle_y), Vector2(shackle_x + 1.1, pos.y - 0.6), body_c, 0.6, true)
	draw_rect(Rect2(pos.x - 1.6, pos.y - 0.8, 3.2, 2.4), body_c)


## Двері: ґрати кольору літери під балкою з лампочкою. Відчиняючись, ґрати плавно ховаються вгору
## (лише рендер, у Sim двері відчиняються миттєво); відчинені — лишається тьмяна рамка прорізу.
func _draw_doors() -> void:
	for i in sim.level.doors.size():
		var d: Dictionary = sim.level.doors[i]
		var c: Color = LETTER_COLORS[int(d.letter)]
		var rect := Rect2(int(d.x) * TILE, int(d.y0) * TILE, TILE, int(d.h) * TILE)
		var t := _door_anim[i]
		var closed_h := rect.size.y * (1.0 - t)
		# Тло прорізу: зачинені — завіса кольору літери, відчинені — ледь помітна
		draw_rect(Rect2(rect.position, Vector2(rect.size.x, closed_h)), Color(c.darkened(0.5), 0.55))
		draw_rect(rect, Color(c, 0.05 + 0.05 * t))
		# Бокові стійки
		draw_rect(Rect2(rect.position, Vector2(1.5, rect.size.y)), UiTokens.BG_300)
		draw_rect(Rect2(rect.end.x - 1.5, rect.position.y, 1.5, rect.size.y), UiTokens.BG_300)
		# Ґрати: три прути з гострими кінцями, ховаються вгору
		if closed_h > 0.5:
			for k in 3:
				var x := rect.position.x + rect.size.x * (k + 1) / 4.0
				var bottom := rect.position.y + closed_h
				draw_line(Vector2(x, rect.position.y), Vector2(x, bottom - 1.0), c, 1.2, true)
				draw_colored_polygon(PackedVector2Array([Vector2(x - 1.0, bottom - 1.5), Vector2(x + 1.0, bottom - 1.5),
						Vector2(x, bottom)]), c)
			draw_rect(Rect2(rect.position.x + 1.5, rect.position.y + closed_h - 3.0, rect.size.x - 3.0, 0.8),
					Color(c, 0.9))
		# Балка з лампочкою: світиться, коли двері відчинені
		draw_rect(Rect2(rect.position.x, rect.position.y, rect.size.x, 2.0), UiTokens.BG_300)
		draw_rect(Rect2(rect.position.x, rect.position.y + 2.0, rect.size.x, 0.5), Color(c, 0.6))
		var lamp := Vector2(rect.get_center().x, rect.position.y + 1.0)
		draw_circle(lamp, 0.9, c.darkened(0.5).lerp(Atmosphere.hdr(c, PLATE_GLOW), t), true, -1.0, true)


## Ящик: дерев'яні дошки з діагональною розпоркою й бурштиновою кромкою, як у платформ.
func _draw_crates() -> void:
	var it := Engine.get_physics_interpolation_fraction()
	for i in sim.crates.size():
		var c := sim.crates[i]
		var pos := Vector2(lerpf(c.prev_x, c.x, it), lerpf(c.prev_y, c.y, it))
		var s := _crate_squash[i]
		var base := pos + Vector2(c.w / 2, c.h)
		# Тінь
		draw_set_transform(base, 0.0, Vector2(s.x, 0.3))
		draw_circle(Vector2.ZERO, c.w * 0.55, Color(0, 0, 0, 0.35), true, -1.0, true)
		draw_set_transform(base, 0.0, s)
		var r := Rect2(-c.w / 2, -c.h, c.w, c.h)
		draw_rect(r, COLOR_CRATE)
		# Дошки: горизонтальні щілини
		for k in range(1, 3):
			draw_rect(Rect2(r.position.x + 1.5, r.position.y + c.h * k / 3.0 - 0.3, c.w - 3.0, 0.6), COLOR_CRATE_DARK)
		# Рамка й розпорка
		draw_rect(r.grow(-0.75), COLOR_PLANK_DARK, false, 1.5)
		draw_line(Vector2(r.position.x + 1.5, r.end.y - 1.5), Vector2(r.end.x - 1.5, r.position.y + 1.5),
				COLOR_PLANK_DARK, 1.6, true)
		# Кромка: світла бурштинова зверху, як у платформ
		draw_rect(Rect2(r.position, Vector2(c.w, 1.0)), COLOR_EDGE)
		draw_rect(Rect2(r.position + Vector2(0, 1.0), Vector2(c.w, 1.0)), Color(COLOR_EDGE, 0.25))
		draw_rect(r, Color(COLOR_CRATE_DARK, 0.9), false, 0.5)
		draw_set_transform(Vector2.ZERO)


## Стрілка «вгору» над героєм, поки стрибок зарахувався б у ритм; перед вікном ледь проступає.
func _draw_cue_arrows(ci: CanvasItem) -> void:
	for p in sim.players:
		var cue: float = sim.seesaw_cue[p.id]
		if cue <= 0.0:
			continue
		var open: bool = sim.seesaw_window[p.id]
		var alpha := 1.0 if open else 0.35 * cue * cue
		var hero := colors[p.id] if p.id < colors.size() else COLOR_STAR
		var pos := interpolated_pos(p)
		var bob := (0.5 + 0.5 * sin(_time * CUE_PULSE_SPEED)) * 1.2 if open else 0.0
		var tip := Vector2(pos.x + p.w / 2, pos.y - CUE_ARROW_GAP - bob)
		var a := CUE_ARROW_SIZE
		var tri := PackedVector2Array([tip, tip + Vector2(a, a), tip + Vector2(-a, a)])
		ci.draw_colored_polygon(tri, Color(hero * (CUE_GLOW if open else 1.0), alpha))


## Спалах «впіймав ритм»: кільце, що розходиться, і промені.
func _draw_flashes(ci: CanvasItem) -> void:
	for f in _flashes:
		var k: float = 1.0 - float(f.life) / FLASH_LIFE # 0 → 1
		var c := Color(COLOR_STAR, 1.0 - k)
		ci.draw_arc(f.pos, 4.0 + 18.0 * k, 0.0, TAU, 32, c, 1.5, true)
		for r in 8:
			var dir := Vector2.from_angle(r * TAU / 8.0 + 0.3)
			ci.draw_line(f.pos + dir * (6.0 + 14.0 * k), f.pos + dir * (9.0 + 20.0 * k), c, 1.2, true)


## Зона вмінь: напівпрозора підсвітка ділянки, світла смуга на підлозі й іконка трюку над нею.
func _draw_zones() -> void:
	var pulse := 0.5 + 0.5 * sin(_time * 3.0)
	for area: Dictionary in sim.level.zone_areas:
		var r: Rect2i = area.rect
		var c: Color = ZONE_COLORS[area.kind]
		var rect := Rect2(r.position * TILE, r.size * TILE)
		# Підсвітка сходить на нуль догори: стовп світла від підлоги
		var glow_h := TILE * 3.0
		var top := Color(c, 0.0)
		var bottom := Color(c, ZONE_PILLAR_ALPHA)
		draw_polygon(PackedVector2Array([Vector2(rect.position.x, rect.end.y - glow_h), Vector2(rect.end.x, rect.end.y - glow_h),
				rect.end, Vector2(rect.position.x, rect.end.y)]), PackedColorArray([top, top, bottom, bottom]))
		draw_rect(Rect2(rect.position.x, rect.end.y - 1.5, rect.size.x, 1.5), Color(c, 0.6 + 0.4 * pulse))
		var icon_pos := Vector2(rect.get_center().x - ZONE_ICON_SIZE / 2, rect.end.y - glow_h - ZONE_ICON_SIZE + 4.0 - pulse)
		draw_circle(icon_pos + Vector2(ZONE_ICON_SIZE, ZONE_ICON_SIZE) / 2, ZONE_ICON_SIZE * 0.62, Color(c, 0.12), true, -1.0, true)
		if ZONE_ICONS.has(area.kind):
			var tex: Texture2D = ZONE_ICONS[area.kind]
			draw_texture_rect(tex, Rect2(icon_pos, Vector2(ZONE_ICON_SIZE, ZONE_ICON_SIZE)), false, c)
		else:
			_draw_tension_icon(icon_pos + Vector2(ZONE_ICON_SIZE, ZONE_ICON_SIZE) / 2, c)


## Іконка зони натягу (поки немає намальованої): кулак тягне канат на себе від стовпчика.
func _draw_tension_icon(center: Vector2, c: Color) -> void:
	var s := ZONE_ICON_SIZE / 2.0
	var post_x := center.x + s * 0.55
	draw_line(Vector2(post_x, center.y - s * 0.55), Vector2(post_x, center.y + s * 0.6), c, 1.4, true)
	draw_line(Vector2(center.x - s * 0.35, center.y - s * 0.15), Vector2(post_x, center.y - s * 0.4), c, 1.0, true)
	draw_circle(Vector2(center.x - s * 0.45, center.y - s * 0.1), s * 0.22, c, true, -1.0, true)
	for k in 2:
		var x := center.x - s * (0.15 - 0.22 * k)
		draw_line(Vector2(x - s * 0.08, center.y + s * 0.2), Vector2(x + s * 0.08, center.y + s * 0.38), c, 0.8, true)


func _draw_stars() -> void:
	for i in sim.level.stars.size():
		if sim.star_taken[i]:
			continue
		var c := sim.level.stars[i]
		var center := Vector2((c.x + 0.5) * TILE, (c.y + 0.5) * TILE + sin(_time * 2.5 + i) * 1.2)
		draw_circle(center, 7.0, Color(COLOR_STAR, 0.15), true, -1.0, true)
		draw_colored_polygon(_star_points(center, 5.0, 2.2, _time * 0.8), COLOR_STAR)


func _star_points(center: Vector2, outer: float, inner: float, rot: float) -> PackedVector2Array:
	var pts := PackedVector2Array()
	for k in 10:
		var r := outer if k % 2 == 0 else inner
		var a := rot + k * PI / 5.0 - PI / 2.0
		pts.append(center + Vector2(cos(a), sin(a)) * r)
	return pts


## Вихід: арка-завіса. Зачинений — тьмяний з ґратами, відчинений — світиться.
func _draw_exit() -> void:
	var cells := sim.level.exit_cells
	if cells.is_empty():
		return
	var rect := Rect2(cells[0] * TILE, Vector2(TILE, TILE))
	for c in cells:
		rect = rect.merge(Rect2(c * TILE, Vector2(TILE, TILE)))
	var open := sim.exit_open()
	var c := COLOR_EXIT_OPEN if open else COLOR_EXIT_LOCKED
	draw_rect(rect, Color(c, 0.18 if open else 0.12))
	draw_rect(rect, Color(c, 0.9), false, 1.0)
	if open:
		var pulse := 0.5 + 0.5 * sin(_time * 4.0)
		draw_rect(rect.grow(1.0 + pulse), Color(c, 0.25), false, 1.0)
	else:
		for k in 3:
			var x := rect.position.x + rect.size.x * (k + 1) / 4.0
			draw_line(Vector2(x, rect.position.y + 1), Vector2(x, rect.end.y - 1), Color(c, 0.9), 0.8)


## Пунктир прицілу: точки траєкторії, що тьмяніють до кінця; світлі, «біжать» уперед.
func _draw_throw_preview(ci: CanvasItem, p: Sim.Player) -> void:
	var pts := sim.throw_preview(p)
	var c: Color = ZONE_COLORS[LevelData.ZONE_THROW]
	var n := pts.size()
	for i in n:
		var k := 1.0 - float(i) / maxf(1.0, n)
		var r := 1.3 + 0.5 * k + 0.4 * sin(_time * 10.0 - i * 0.8)
		ci.draw_circle(pts[i], r, Color(c, 0.25 + 0.65 * k), true, -1.0, true)


## Приціл батога: пунктир від легкого до місця удару (обривається на стіні), що «біжить» уперед.
## Ціль, у яку влучить, — у пульсуючій рамці кольору зірки, на кінці лінії — кільце.
func _draw_whip_preview(ci: CanvasItem, p: Sim.Player) -> void:
	var pv := sim.whip_preview(p)
	if pv.is_empty():
		return
	var from: Vector2 = pv.from
	var to: Vector2 = pv.to
	var dir: Vector2 = pv.dir
	var line_len := from.distance_to(to)
	var step := WHIP_AIM_DASH * 2.0
	var u := fmod(_time * 24.0, step)
	while u < line_len:
		var a := from + dir * u
		var b := from + dir * minf(u + WHIP_AIM_DASH, line_len)
		ci.draw_line(a, b, Color(COLOR_WHIP, WHIP_AIM_ALPHA * (1.0 - 0.5 * u / maxf(line_len, 1.0))), 1.0, true)
		u += step
	var target: Sim.Body = pv.target
	if int(pv.get("ring", -1)) != -1:
		# Влучить у кільце (v2): кільце світиться в _draw_rings, тут — рамка навколо нього
		var rc := sim.ring_center(int(pv.ring))
		var rpulse := 0.5 + 0.5 * sin(_time * 10.0)
		ci.draw_arc(rc, RING_RADIUS + WHIP_TARGET_PAD + rpulse * 0.8, 0.0, TAU, 20, Color(COLOR_STAR, 0.6 + 0.4 * rpulse), 1.0, true)
		return
	if target == null:
		ci.draw_circle(to, 1.2, Color(COLOR_WHIP, WHIP_AIM_ALPHA), true, -1.0, true)
		return
	var pos := Vector2(target.x, target.y)
	if target is Sim.Player:
		pos = interpolated_pos(target as Sim.Player)
	var pulse := 0.5 + 0.5 * sin(_time * 10.0)
	var pad := WHIP_TARGET_PAD + pulse * 0.8
	var rect := Rect2(pos - Vector2(pad, pad), Vector2(target.w, target.h) + Vector2(pad, pad) * 2.0)
	ci.draw_rect(rect, Color(COLOR_STAR, 0.6 + 0.4 * pulse), false, 1.0, true)
	ci.draw_arc(to, 2.5, 0.0, TAU, 16, Color(COLOR_STAR, 0.9), 1.0, true)


## Кулька-підказка над героєм з кнопкою, яку можна натиснути.
func _draw_prompt(ci: CanvasItem, p: Sim.Player, label: String, zone := LevelData.ZONE_THROW) -> void:
	var pos := interpolated_pos(p)
	var center := Vector2(pos.x + p.w / 2, pos.y - 30.0 + sin(_time * 6.0) * 0.8)
	ci.draw_circle(center, 5.0, Color(1, 1, 1, 0.92), true, -1.0, true)
	ci.draw_circle(center, 5.0, Color(ZONE_COLORS[zone], 1.0), false, 0.8, true)
	# Текст малюємо у дрібнішому масштабі, щоб шрифт не розмивався при ×4
	var font := _prompt_font()
	var size := 28
	var k := 1.0 / PX_PER_UNIT
	var text_w := font.get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT, -1, size).x
	ci.draw_set_transform(center, 0.0, Vector2(k, k))
	ci.draw_string(font, Vector2(-text_w / 2, size * 0.35), label, HORIZONTAL_ALIGNMENT_LEFT, -1, size, UiTokens.BG_100)
	ci.draw_set_transform(Vector2.ZERO)


## Шрифт кульки-підказки: той самий жирний Comfortaa, що й у плашках HUD (з теми проєкту).
func _prompt_font() -> Font:
	if _cached_prompt_font == null:
		var theme := ThemeDB.get_project_theme()
		if theme != null and theme.has_font(&"font", &"HudSlot"):
			_cached_prompt_font = theme.get_font(&"font", &"HudSlot")
		else:
			_cached_prompt_font = ThemeDB.fallback_font
	return _cached_prompt_font


## Тимчасова афіша: папір із косими смугами фарби, поки немає арту.
func _draw_poster(pos: Vector2, ty: int) -> void:
	draw_rect(Rect2(pos + Vector2(2, 0), Vector2(TILE - 4, TILE)), COLOR_POSTER)
	var stripe := 3.0 + (ty % 2) * 5.0
	draw_rect(Rect2(pos + Vector2(2, stripe), Vector2(TILE - 4, 3)), COLOR_POSTER_INK)
	draw_rect(Rect2(pos + Vector2(2, 0), Vector2(1, TILE)), Color(0, 0, 0, 0.25))


## Прозорість героя: неактивний слот (ніхто не керує) напівпрозорий.
func _alpha(p: Sim.Player) -> float:
	return 1.0 if active[p.id] else 0.35


## Масштаб героя: пружний squash & stretch від подій плюс деформація в русі.
func _body_scale(p: Sim.Player) -> Vector2:
	var s := _squash[p.id]
	# Під час ривка — витягнутий уздовж ривка й приплюснутий; інакше в повітрі легко витягуємо
	# за вертикальною швидкістю
	if p.dash_frozen():
		s *= DASH_FREEZE_SCALE
	elif p.dashing():
		s *= DASH_FLY_SCALE
	elif not p.on_ground:
		var stretch := clampf(absf(p.vy) / 900.0, 0.0, 0.18)
		s *= Vector2(1.0 - stretch * 0.6, 1.0 + stretch)
	return s


## Тінь під ногами.
func _draw_shadow(p: Sim.Player) -> void:
	var feet := interpolated_pos(p) + Vector2(p.w / 2, p.h)
	draw_set_transform(feet, 0.0, Vector2(1.0, 0.3))
	draw_circle(Vector2.ZERO, p.w * _body_scale(p).x * 0.6, Color(0, 0, 0, 0.35 * _alpha(p)), true, -1.0, true)
	draw_set_transform(Vector2.ZERO)


## Тимчасова фігурка героя (легкий; важкий — коли риг вимкнено).
func _draw_player(p: Sim.Player) -> void:
	var c := colors[p.id]
	var alpha := _alpha(p)
	var pos := interpolated_pos(p)
	var feet := pos + Vector2(p.w / 2, p.h)
	var s := _body_scale(p)
	var w := p.w * s.x
	var h := p.h * s.y
	var heavy := p.body == Sim.HEAVY

	_draw_shadow(p)
	# Легкий на канаті балансує: тіло хитається довкола ніг, руки розкинуті
	var balancing := p.on_rope != -1
	var tilt := sin(_time * BALANCE_SPEED + p.id) * BALANCE_SWAY if balancing else 0.0
	draw_set_transform(feet, tilt)
	feet = Vector2.ZERO

	# Тулуб (важкий — ширший, з плечима; легкий — тонший)
	var head_r := w * (0.32 if heavy else 0.42)
	var body_h := h - head_r * 1.8
	var body_top := feet.y - body_h
	var shoulder := w * (0.5 if heavy else 0.36)
	var waist := w * (0.36 if heavy else 0.26)
	var body := PackedVector2Array([
		Vector2(feet.x - shoulder, body_top), Vector2(feet.x + shoulder, body_top),
		Vector2(feet.x + waist, feet.y), Vector2(feet.x - waist, feet.y),
	])
	draw_colored_polygon(body, Color(c, alpha))
	# Смужка костюма
	draw_line(Vector2(feet.x - shoulder * 0.8, body_top + body_h * 0.35),
			Vector2(feet.x + shoulder * 0.8, body_top + body_h * 0.35), Color(1, 1, 1, 0.5 * alpha), 0.8, true)

	# Голова
	var head := Vector2(feet.x + p.facing * w * 0.05, body_top - head_r * 0.85)
	draw_circle(head, head_r, Color(c.lightened(0.25), alpha), true, -1.0, true)
	# Очі дивляться туди, куди герой рухається
	var eye_dx := p.facing * head_r * 0.35
	for side in [-1.0, 1.0]:
		var eye := head + Vector2(eye_dx + side * head_r * 0.32, -head_r * 0.05)
		draw_circle(eye, head_r * 0.2, Color(1, 1, 1, alpha), true, -1.0, true)
		draw_circle(eye + Vector2(p.facing * head_r * 0.07, 0), head_r * 0.1, Color(0.05, 0.04, 0.1, alpha), true, -1.0, true)
	# Руки малюємо лише тоді, коли вони щось роблять: балансують на канаті чи тримають трос натягу
	var arm := Color(c.lightened(0.15), alpha)
	var shoulder_y := body_top + body_h * 0.15
	if balancing:
		for side in [-1.0, 1.0]:
			var elbow := Vector2(side * w * 0.8, shoulder_y - 0.4)
			var hand := Vector2(side * w * 1.3, shoulder_y - 1.2 - side * tilt * 6.0)
			draw_polyline(PackedVector2Array([Vector2(side * shoulder, shoulder_y), elbow, hand]), arm, 1.0, true)
			draw_circle(hand, 0.8, arm, true, -1.0, true)
	elif p.grip_rope != -1:
		var hand := Vector2(p.facing * w * 0.75, -p.h * 0.58)
		for side in [-1.0, 1.0]:
			draw_line(Vector2(side * shoulder * 0.7, shoulder_y), hand, arm, 1.0, true)
		draw_circle(hand, 1.0, arm, true, -1.0, true)
	draw_set_transform(Vector2.ZERO)


## Ривок: тануть силуети шлейфу (колір героя) і швидкісні риски позаду героя, що тягнуться за ним.
func _draw_dash_fx() -> void:
	for g in _dash_ghosts:
		var k: float = float(g.life) / DASH_GHOST_LIFE # 1 → 0
		var size: Vector2 = g.size * (0.7 + 0.3 * k) # тане й зменшується
		var feet: Vector2 = g.pos + Vector2(g.size.x / 2, g.size.y)
		var c := Color(colors[g.id], DASH_GHOST_ALPHA * k)
		# Силует фігурки: тулуб і голова (як у _draw_player, без деталей)
		var head_r := size.x * 0.42
		var body_h := size.y - head_r * 1.8
		draw_rect(Rect2(feet.x - size.x * 0.32, feet.y - body_h, size.x * 0.64, body_h), c)
		draw_circle(Vector2(feet.x, feet.y - body_h - head_r * 0.85), head_r, c, true, -1.0, true)
	for dl in _dash_lines:
		var p := sim.players[dl.id]
		var k: float = float(dl.life) / DASH_LINES_LIFE
		var pos := interpolated_pos(p)
		var dir: float = float(dl.dir)
		var back_x := pos.x + (p.w * 0.5) - dir * (p.w * 0.5 + 2.0)
		for r in 3:
			var y := pos.y + p.h * (0.25 + 0.25 * r)
			var length := (10.0 + 6.0 * ((r + 1) % 2)) * (0.4 + 0.6 * k)
			var start := back_x - dir * (2.0 + r % 2 * 3.0)
			draw_line(Vector2(start, y), Vector2(start - dir * length, y), Color(COLOR_DASH_LINE, 0.75 * k), 0.9, true)


## Гиря: кругле тіло з ручкою зверху й відблиском. Позиція інтерполюється, як у героїв.
func _draw_bell() -> void:
	var b := sim.bell
	var t := Engine.get_physics_interpolation_fraction()
	var pos := Vector2(lerpf(b.prev_x, b.x, t), lerpf(b.prev_y, b.y, t))
	var s := _bell_squash
	var base := pos + Vector2(b.w / 2, b.h) # низ по центру
	var r := b.w * 0.5
	draw_set_transform(base, 0.0, s)
	if b.holder == -1:
		# Тінь
		draw_set_transform(base, 0.0, Vector2(s.x, 0.3))
		draw_circle(Vector2.ZERO, r * 0.9, Color(0, 0, 0, 0.35), true, -1.0, true)
		draw_set_transform(base, 0.0, s)
	var body_c := Vector2(0, -r * 0.82)
	# Ручка: товста дуга над тілом
	draw_arc(Vector2(0, -r * 1.45), r * 0.5, PI * 1.05, PI * 1.95, 16, COLOR_BELL.darkened(0.25), 2.4, true)
	draw_arc(Vector2(0, -r * 1.45), r * 0.5, PI * 1.05, PI * 1.95, 16, Color(COLOR_BELL_SHINE, 0.5), 0.6, true)
	draw_circle(body_c, r * 0.82, COLOR_BELL, true, -1.0, true)
	draw_rect(Rect2(-r * 0.55, -r * 0.18, r * 1.1, r * 0.18), COLOR_BELL) # пласке дно
	draw_circle(body_c + Vector2(-r * 0.3, -r * 0.3), r * 0.22, Color(COLOR_BELL_SHINE, 0.7), true, -1.0, true)
	draw_arc(body_c, r * 0.82, 0.0, TAU, 24, COLOR_BELL.darkened(0.45), 0.7, true)
	draw_set_transform(Vector2.ZERO)


## Хльост батога: хвиляста лінія від легкого до цілі (або на всю дальність), що швидко гасне.
## Влучання — яскравий спалах на кінці.
func _draw_whips(ci: CanvasItem) -> void:
	for wh in _whips:
		var k: float = float(wh.life) / WHIP_FX_LIFE # 1 → 0
		var from: Vector2 = wh.from
		var to: Vector2 = wh.to
		var d := to - from
		var n := d.orthogonal().normalized()
		var pts := PackedVector2Array()
		var segs := 12
		for i in segs + 1:
			var u := float(i) / segs
			var wave := sin(u * PI * 3.0 + (1.0 - k) * 12.0) * 2.0 * k * sin(u * PI)
			pts.append(from + d * u + n * wave)
		ci.draw_polyline(pts, Color(COLOR_WHIP, 0.35 + 0.65 * k), 1.3, true)
		if wh.hit:
			ci.draw_arc(to, 2.0 + 6.0 * (1.0 - k), 0.0, TAU, 16, Color(COLOR_STAR, k), 1.2, true)
		else:
			ci.draw_circle(to, 1.0 + k, Color(COLOR_WHIP, k), true, -1.0, true)
