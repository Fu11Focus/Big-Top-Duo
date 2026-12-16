class_name Backdrop
extends Node2D
## Фон «цирку вночі» позаду ігрового шару (art-direction: 70–80% кадру темне, глибина шарами,
## тінь фіолетова, світло живе). Усе процедурне, поки немає арту:
## - дальній шар: небо-купол із градієнтом, смуги полотна шапіто, вогники-зірки;
## - середній: силуети трибун і щогл (приглушені, темніші за платформи);
## - світло (окремий шар з адитивним змішуванням): прожектори, що гуляють, ореоли гірлянд,
##   туман біля підлоги й м'яке світло навколо героїв.
## Координати — в одиницях симуляції, як у WorldView (масштаб PX_PER_UNIT). Лише рендер.

const TILE := LevelData.TILE

# --- Небо й купол ---

## Колір неба вгорі кімнати: найглибший чорнильно-фіолетовий.
const SKY_TOP := Color("07051a")
## Колір неба біля підлоги: тепліший відсвіт арени, але темніший за платформи (BG_200).
const SKY_BOTTOM := Color("150d2a")
## Скільки смуг полотна шапіто розходиться від верхівки купола.
const TENT_STRIPES := 16
## Колір світлих смуг полотна: ледь помітні, щоб купол читався, але не відволікав.
const TENT_STRIPE_COLOR := Color(0.62, 0.42, 0.95, 0.024)
## Наскільки високо над стелею кімнати верхівка купола, у тайлах.
const TENT_APEX_TILES := 7.0
## Паралакс дальнього шару: 0 — нерухомий відносно екрана, 1 — рухається разом зі світом.
const FAR_PARALLAX := 0.15
## Скільки вогників-зірок у куполі.
const STAR_COUNT := 90
## Колір вогників-зірок (тепла крейда, приглушена мерехтінням).
const STAR_COLOR := Color("e9dcf0")
## Найбільша яскравість (альфа) вогника-зірки: фон не має сперечатися з ігровим шаром.
const STAR_ALPHA := 0.55
## Як швидко мерехтять вогники-зірки (радіан фази за секунду).
const STAR_TWINKLE_SPEED := 1.7

# --- Середній шар ---

## Колір силуетів трибун і щогл: темніший за низ неба, тож читаються як силуети.
const SILHOUETTE_COLOR := Color("110a22")
## Паралакс середнього шару (між дальнім і ігровим).
const MID_PARALLAX := 0.45
## Найвища сходинка трибуни біля стіни, у тайлах.
const STAND_HEIGHT_TILES := 3.5
## Ширина трибуни з кожного боку, у тайлах.
const STAND_WIDTH_TILES := 5

# --- Гірлянди ---

## Довжина одного прольоту гірлянди між кріпленнями, у тайлах (приблизно, підганяється під кімнату).
const GARLAND_SPAN_TILES := 7.0
## Провис дроту посередині прольоту, в одиницях (16 од. = тайл).
const GARLAND_SAG := 9.0
## Відстань між лампочками вздовж гірлянди, в одиницях.
const BULB_STEP := 8.0
## Радіус лампочки, в одиницях (≈4 px).
const BULB_RADIUS := 1.0
## У скільки разів лампочка яскравіша за білий: > 1 — світиться через glow.
const BULB_GLOW := 2.4
## Наскільки глибоко лампочки «дихають» (частка яскравості): живе, але не блимає.
const BULB_FLICKER := 0.3
## Розмір м'якого ореолу навколо лампочки, в одиницях.
const BULB_HALO_SIZE := 16.0
## Яскравість ореолу лампочки (альфа в адитивному шарі).
const BULB_HALO_ALPHA := 0.09
## Кольори лампочок по черзі: бурштин, золото, тепла лампа, рожевий неон.
const BULB_COLORS: Array[Color] = [UiTokens.AMBER, UiTokens.GOLD, UiTokens.LAMP, UiTokens.NEON_PINK]
## Колір дроту гірлянди.
const WIRE_COLOR := Color("2b1f40")

# --- Прожектори ---

## Прожектори: де висять (частка ширини кімнати), колір, як далеко й як швидко гуляють.
## swing — амплітуда в радіанах, speed — кутова частота (рад/с): повільно, ~40–50 с на цикл.
const SPOTS: Array[Dictionary] = [
	{"x": 0.22, "color": UiTokens.AMBER, "swing": 0.42, "speed": 0.13, "phase": 0.0},
	{"x": 0.78, "color": Color("c6a0ff"), "swing": 0.36, "speed": 0.11, "phase": 2.1},
]
## Половина кута розкриття променя прожектора, радіан.
const SPOT_HALF_ANGLE := 0.13
## Яскравість променя біля прожектора (адитивно; далі згасає до нуля).
const SPOT_ALPHA := 0.07
## Яскравість плями світла там, де промінь доходить до підлоги.
const SPOT_POOL_ALPHA := 0.07
## Наскільки вище стелі кімнати висить прожектор, у тайлах.
const SPOT_HEIGHT_TILES := 2.0

# --- Туман ---

## Колір туману біля підлоги (фіолетово-рожевий, адитивно — ледь висвітлює тло).
const FOG_COLOR := Color("8a4aa8")
## Висота шару туману над підлогою, у тайлах.
const FOG_HEIGHT_TILES := 3.5
## Густота туману біля самої підлоги (альфа).
const FOG_ALPHA := 0.13
## Скільки клубів туману повільно пливе вздовж підлоги.
const FOG_BLOBS := 7
## Швидкість дрейфу клубів туману, од./с.
const FOG_DRIFT := 3.0
## Густота окремого клуба туману (альфа).
const FOG_BLOB_ALPHA := 0.07

# --- Світло героїв ---

## Розмір м'якого світла навколо героя відносно його зросту (герої — найяскравіші на екрані).
const AURA_SIZE := 3.4
## Яскравість світла навколо активного героя (адитивно); неактивного — у 3 рази менше.
const AURA_ALPHA := 0.2
## Яскравість світла навколо відчиненого виходу.
const EXIT_AURA_ALPHA := 0.22

var view: WorldView
## Шари: сам Backdrop малює нерухоме (небо, купол, силуети, дроти) і перемальовується лише
## при русі камери; _twinkle — вогники й лампочки щокадру; _lights — адитивне світло щокадру.
var _twinkle: Node2D
var _lights: Node2D
var _drawn_rect := Rect2()
var _time := 0.0
## Час для руху прожекторів і туману: у режимі «менше руху» (UiMotion.reduced) стоїть — вони завмирають там, де були.
## Мерехтіння зірок і гірлянд (яскравість, не рух) іде за _time далі.
var _motion_time := 0.0
## Вогники-зірки: (x 0..1, y 0..1, фаза) у прямокутнику купола. Генеруються раз, із фіксованим seed.
var _stars := PackedVector3Array()
## Межі кімнати в одиницях: перший вільний ряд згори (стеля) і знизу (верх підлоги).
var _ceil_y := 0.0
var _floor_y := 0.0
var _room := Rect2()

static var _soft_dot: Texture2D


func _ready() -> void:
	scale = Vector2(WorldView.PX_PER_UNIT, WorldView.PX_PER_UNIT)
	var rng := RandomNumberGenerator.new()
	rng.seed = 7 # рендер: однаковий візерунок вогників щоразу
	for i in STAR_COUNT:
		_stars.append(Vector3(rng.randf(), rng.randf() * rng.randf(), rng.randf() * TAU))
	_twinkle = Node2D.new()
	_twinkle.draw.connect(_draw_twinkle)
	add_child(_twinkle)
	_lights = Node2D.new()
	var mat := CanvasItemMaterial.new()
	mat.blend_mode = CanvasItemMaterial.BLEND_MODE_ADD
	_lights.material = mat
	_lights.draw.connect(_draw_lights)
	add_child(_lights)
	reset()


## Після зміни кімнати перераховує межі (стелю й підлогу) для гірлянд і туману.
func reset() -> void:
	var level := view.sim.level
	_room = Rect2(0, 0, level.width * TILE, level.height * TILE)
	_ceil_y = 0.0
	for ty in level.height:
		if _row_has_air(level, ty):
			_ceil_y = ty * TILE
			break
	_floor_y = _room.end.y
	for ty in range(level.height - 1, -1, -1):
		if _row_has_air(level, ty):
			_floor_y = (ty + 1) * TILE
			break
	queue_redraw()


func _row_has_air(level: LevelData, ty: int) -> bool:
	for tx in level.width:
		if not level.solid_at(tx, ty):
			return true
	return false


## М'яка кругла пляма (білий центр, прозорі краї) для ореолів, туману й частинок.
static func soft_dot() -> Texture2D:
	if _soft_dot == null:
		var g := Gradient.new()
		g.offsets = PackedFloat32Array([0.0, 0.35, 1.0])
		g.colors = PackedColorArray([Color(1, 1, 1, 1), Color(1, 1, 1, 0.45), Color(1, 1, 1, 0)])
		var t := GradientTexture2D.new()
		t.gradient = g
		t.width = 64
		t.height = 64
		t.fill = GradientTexture2D.FILL_RADIAL
		t.fill_from = Vector2(0.5, 0.5)
		t.fill_to = Vector2(1.0, 0.5)
		_soft_dot = t
	return _soft_dot


func _process(delta: float) -> void:
	_time += delta
	_motion_time += delta * UiMotion.scale()
	if _view_rect() != _drawn_rect:
		queue_redraw()
	_twinkle.queue_redraw()
	_lights.queue_redraw()


## Видимий прямокутник світу в одиницях (з урахуванням позиції, зуму й трясіння камери).
func _view_rect() -> Rect2:
	return WorldView.visible_local_rect(self)


## Зсув шару з паралаксом: factor 1 — шар прив'язаний до світу, 0 — до екрана.
func _parallax(factor: float) -> Vector2:
	return (_view_rect().get_center() - _room.get_center()) * (1.0 - factor)


func _draw() -> void:
	_drawn_rect = _view_rect()
	var vr := _drawn_rect.grow(TILE)
	_draw_sky(vr)
	_draw_tent(vr)
	_draw_stands()
	for pts in _garland_spans():
		draw_polyline(pts, WIRE_COLOR, 0.5, true)


## Те, що мерехтить щокадру: вогники-зірки й лампочки гірлянд.
func _draw_twinkle() -> void:
	_draw_stars()
	_draw_bulbs()


func _draw_sky(vr: Rect2) -> void:
	# Смуги: над кімнатою — найглибше, у кімнаті — градієнт до відсвіту арени, нижче — як біля підлоги
	var ys := [vr.position.y, _ceil_y, _floor_y, vr.end.y]
	var cs := [SKY_TOP, SKY_TOP, SKY_BOTTOM, SKY_BOTTOM]
	for i in 3:
		var y0: float = maxf(ys[i], vr.position.y)
		var y1: float = minf(ys[i + 1], vr.end.y)
		if y1 <= y0:
			continue
		var c0: Color = cs[i]
		var c1: Color = cs[i + 1]
		draw_polygon(PackedVector2Array([Vector2(vr.position.x, y0), Vector2(vr.end.x, y0),
				Vector2(vr.end.x, y1), Vector2(vr.position.x, y1)]),
				PackedColorArray([c0, c0, c1, c1]))


## Купол шапіто: клини полотна, що розходяться від верхівки над кімнатою.
func _draw_tent(vr: Rect2) -> void:
	var shift := _parallax(FAR_PARALLAX)
	var apex := Vector2(_room.get_center().x, _ceil_y - TENT_APEX_TILES * TILE) + shift
	var reach := vr.size.length()
	var spread := deg_to_rad(150.0)
	for i in TENT_STRIPES:
		if i % 2 == 1:
			continue
		var a0 := PI / 2 - spread / 2 + spread * i / TENT_STRIPES
		var a1 := PI / 2 - spread / 2 + spread * (i + 1) / TENT_STRIPES
		var p0 := apex + Vector2.from_angle(a0) * reach
		var p1 := apex + Vector2.from_angle(a1) * reach
		# Біля верхівки клин світліший — купол «збирається» вгорі
		draw_polygon(PackedVector2Array([apex, p0, p1]),
				PackedColorArray([Color(TENT_STRIPE_COLOR, TENT_STRIPE_COLOR.a * 2.0), TENT_STRIPE_COLOR, TENT_STRIPE_COLOR]))


func _draw_stars() -> void:
	var shift := _parallax(FAR_PARALLAX)
	var area := Rect2(_room.position.x, _ceil_y, _room.size.x, (_floor_y - _ceil_y) * 0.75)
	for s in _stars:
		var twinkle := 0.5 + 0.5 * sin(_time * STAR_TWINKLE_SPEED * (0.6 + s.z / TAU) + s.z)
		var pos := area.position + Vector2(s.x, s.y) * area.size + shift
		var r := 0.25 + 0.3 * fposmod(s.z * 3.7, 1.0)
		# Квадратик без згладжування: на 1–2 px не відрізнити від кола, а вершин у рази менше
		_twinkle.draw_rect(Rect2(pos - Vector2(r, r), Vector2(r, r) * 2.0),
				Color(STAR_COLOR, STAR_ALPHA * (0.25 + 0.75 * twinkle)))


## Силуети трибун біля стін і двох щогл із канатами.
func _draw_stands() -> void:
	var shift := _parallax(MID_PARALLAX)
	var steps := STAND_WIDTH_TILES
	for side in [-1.0, 1.0]:
		var wall_x: float = _room.position.x if side < 0.0 else _room.end.x
		var pts := PackedVector2Array([Vector2(wall_x, _floor_y)])
		for k in steps:
			var h := STAND_HEIGHT_TILES * TILE * (1.0 - float(k) / steps)
			var x0: float = wall_x - side * k * TILE
			var x1: float = wall_x - side * (k + 1) * TILE
			pts.append(Vector2(x0, _floor_y - h))
			pts.append(Vector2(x1, _floor_y - h))
		pts.append(Vector2(wall_x - side * steps * TILE, _floor_y))
		for i in pts.size():
			pts[i] += shift
		draw_colored_polygon(pts, SILHOUETTE_COLOR)
	# Щогли з розтяжками
	for fx in [0.33, 0.67]:
		var x: float = _room.position.x + _room.size.x * fx + shift.x
		var top := _ceil_y + shift.y
		draw_rect(Rect2(x - 0.8, top, 1.6, _floor_y - _ceil_y), SILHOUETTE_COLOR)
		var rope := Color(SILHOUETTE_COLOR.lightened(0.08), 0.8)
		draw_line(Vector2(x, top + 4.0), Vector2(x - 4.0 * TILE, _floor_y + shift.y), rope, 0.4, true)
		draw_line(Vector2(x, top + 4.0), Vector2(x + 4.0 * TILE, _floor_y + shift.y), rope, 0.4, true)


## Точки гірлянд: прольоти-параболи під стелею. Повертає масив прольотів (масивів точок).
func _garland_spans() -> Array[PackedVector2Array]:
	var spans: Array[PackedVector2Array] = []
	var x0 := _room.position.x + TILE
	var x1 := _room.end.x - TILE
	var n := maxi(1, roundi((x1 - x0) / (GARLAND_SPAN_TILES * TILE)))
	var span_w := (x1 - x0) / n
	var y := _ceil_y + 1.5
	for s in n:
		var pts := PackedVector2Array()
		var count := maxi(2, roundi(span_w / BULB_STEP))
		for k in count + 1:
			var u := float(k) / count
			pts.append(Vector2(x0 + span_w * (s + u), y + GARLAND_SAG * 4.0 * u * (1.0 - u)))
		spans.append(pts)
	return spans


func _bulb_brightness(i: int) -> float:
	# Кожна лампочка «дихає» у своєму ритмі; зрідка коротко пригасає, як стара лампа
	var breathe := 0.5 + 0.5 * sin(_time * (1.3 + 0.37 * (i % 5)) + i * 1.7)
	var dip := 1.0 if fposmod(_time * 0.23 + i * 0.618, 1.0) > 0.04 else 0.45
	return (1.0 - BULB_FLICKER + BULB_FLICKER * breathe) * dip


func _draw_bulbs() -> void:
	var i := 0
	for pts in _garland_spans():
		for k in range(1, pts.size() - 1):
			var c: Color = BULB_COLORS[i % BULB_COLORS.size()]
			var b := _bulb_brightness(i)
			_twinkle.draw_circle(pts[k] + Vector2(0, BULB_RADIUS), BULB_RADIUS, Atmosphere.hdr(c, BULB_GLOW * b))
			i += 1


# --- Шар світла (адитивний) ---

func _draw_lights() -> void:
	var dot := soft_dot()
	_draw_spots(dot)
	_draw_fog(dot)
	# Ореоли лампочок
	var i := 0
	for pts in _garland_spans():
		for k in range(1, pts.size() - 1):
			var c: Color = BULB_COLORS[i % BULB_COLORS.size()]
			var a := BULB_HALO_ALPHA * _bulb_brightness(i)
			var half := Vector2(BULB_HALO_SIZE, BULB_HALO_SIZE) / 2
			_lights.draw_texture_rect(dot, Rect2(pts[k] - half, half * 2), false, Color(c, a))
			i += 1
	_draw_auras(dot)


func _draw_spots(dot: Texture2D) -> void:
	var length := _floor_y - _ceil_y + SPOT_HEIGHT_TILES * TILE
	for s: Dictionary in SPOTS:
		var src := Vector2(_room.position.x + _room.size.x * float(s.x), _ceil_y - SPOT_HEIGHT_TILES * TILE)
		var ang := PI / 2 + float(s.swing) * sin(_motion_time * float(s.speed) + float(s.phase))
		var c: Color = s.color
		# Промінь ріжемо по підлозі: довжина вздовж променя, щоб дійти саме до неї
		var reach := length / maxf(0.3, sin(ang))
		var mid := src + Vector2.from_angle(ang) * reach
		var left := src + Vector2.from_angle(ang - SPOT_HALF_ANGLE) * reach
		var right := src + Vector2.from_angle(ang + SPOT_HALF_ANGLE) * reach
		var bright := Color(c, SPOT_ALPHA)
		var core := Color(c, SPOT_ALPHA * 0.45)
		var edge := Color(c, 0.0)
		_lights.draw_polygon(PackedVector2Array([src, left, mid]), PackedColorArray([bright, edge, core]))
		_lights.draw_polygon(PackedVector2Array([src, mid, right]), PackedColorArray([bright, core, edge]))
		# Пляма світла на стіні над підлогою
		var pool_w := (right - left).length() * 1.1
		var pool := Rect2(Vector2(mid.x - pool_w / 2, _floor_y - pool_w * 0.22), Vector2(pool_w, pool_w * 0.35))
		_lights.draw_texture_rect(dot, pool, false, Color(c, SPOT_POOL_ALPHA))


func _draw_fog(dot: Texture2D) -> void:
	var top := _floor_y - FOG_HEIGHT_TILES * TILE
	var none := Color(FOG_COLOR, 0.0)
	var thick := Color(FOG_COLOR, FOG_ALPHA)
	_lights.draw_polygon(PackedVector2Array([Vector2(_room.position.x, top), Vector2(_room.end.x, top),
			Vector2(_room.end.x, _floor_y), Vector2(_room.position.x, _floor_y)]),
			PackedColorArray([none, none, thick, thick]))
	var w := 7.0 * TILE
	var span := _room.size.x + w
	for k in FOG_BLOBS:
		var dir := 1.0 if k % 2 == 0 else -1.0
		var x := _room.position.x - w / 2 + fposmod(k * span / FOG_BLOBS + dir * _motion_time * FOG_DRIFT * (0.7 + 0.15 * k), span)
		var h := TILE * (1.6 + 0.4 * (k % 3))
		_lights.draw_texture_rect(dot, Rect2(x - w / 2, _floor_y - h * 0.75, w, h), false, Color(FOG_COLOR, FOG_BLOB_ALPHA))


## М'яке світло навколо героїв (у їхньому кольорі) і відчиненого виходу.
func _draw_auras(dot: Texture2D) -> void:
	for p in view.sim.players:
		var center := view.interpolated_pos(p) + Vector2(p.w / 2, p.h / 2)
		var size := p.h * AURA_SIZE
		var a := AURA_ALPHA * (1.0 if view.active[p.id] else 0.35)
		_lights.draw_texture_rect(dot, Rect2(center - Vector2(size, size) / 2, Vector2(size, size)), false,
				Color(view.colors[p.id], a))
	var cells := view.sim.level.exit_cells
	if not cells.is_empty() and view.sim.exit_open():
		var rect := Rect2(cells[0] * TILE, Vector2(TILE, TILE))
		for c in cells:
			rect = rect.merge(Rect2(c * TILE, Vector2(TILE, TILE)))
		var pulse := 0.85 + 0.15 * sin(_time * 4.0)
		_lights.draw_texture_rect(dot, rect.grow(TILE * 1.5), false, Color(WorldView.COLOR_EXIT_OPEN, EXIT_AURA_ALPHA * pulse))
